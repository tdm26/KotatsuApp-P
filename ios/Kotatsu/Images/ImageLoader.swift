import ImageIO
import SwiftUI
import UIKit

/// Loads and caches cover and page images. Works for web URLs and downloaded (file) pages.
actor ImageLoader {
    static let shared = ImageLoader()

    private let session: URLSession
    private let memory = NSCache<NSString, UIImage>()
    private var decoding = 0
    private var decoderQueue: [CheckedContinuation<Void, Never>] = []
    private var running: [String: Task<UIImage, Error>] = [:]

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForRequest = 45
        session = URLSession(configuration: configuration)
        memory.totalCostLimit = 120 * 1024 * 1024
    }

    /// Raw bytes for a page, used by the downloader so it can reuse the cache.
    func data(for url: URL, headers: [String: String] = [:]) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        var request = URLRequest(url: HomeServers.shared.opened(url))
        request.setValue(SourceHTTP.userAgent(for: url), forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/png,image/jpeg,*/*", forHTTPHeaderField: "Accept")
        for (name, value) in HomeServers.shared.headers(for: url) { request.setValue(value, forHTTPHeaderField: name) }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request = SiteMoves.shared.applied(to: request)
        let data = try await answer(to: request)
        if DownloadManager.isPicture(data) { return data }
        // Sites sometimes send an error page as if it were the picture. It would come from the cache every time from now on.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return try await answer(to: request)
    }

    private func answer(to request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw RepositoryError.requestFailed("The image server returned HTTP \(http.statusCode).")
        }
        return data
    }

    /// `maxWidth` is in pixels; very wide images are scaled down to save memory.
    func image(for url: URL, headers: [String: String] = [:], maxWidth: CGFloat = 2400) async throws -> UIImage {
        let key = "\(url.absoluteString)#\(Int(maxWidth))" as NSString
        if let cached = memory.object(forKey: key) { return cached }
        if let task = running[key as String] { return try await task.value }

        let task = Task<UIImage, Error> {
            let data = try await self.data(for: url, headers: headers)
            // Off this actor: a tall page takes a while, and everything else would wait for it.
            await self.waitForDecoder()
            let decoded = await Task.detached(priority: .userInitiated) { Self.decode(data, maxWidth: maxWidth) }.value
            self.decoderFinished()
            guard let image = decoded else {
                throw RepositoryError.requestFailed("This page image could not be decoded.")
            }
            return image
        }
        running[key as String] = task
        defer { running[key as String] = nil }
        let image = try await task.value
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memory.setObject(image, forKey: key, cost: cost)
        return image
    }

    /// At most three pages are decoded at once, because each can take over a hundred megabytes.
    private func waitForDecoder() async {
        if decoding < 3 {
            decoding += 1
        } else {
            // The one that finishes hands its place on, so the count stays.
            await withCheckedContinuation { decoderQueue.append($0) }
        }
    }

    private func decoderFinished() {
        if decoderQueue.isEmpty { decoding -= 1 } else { decoderQueue.removeFirst().resume() }
    }

    /// `maxWidth` must match what the reader asks for, or the decoded image can't be reused.
    func prefetch(_ pages: [Page], maxWidth: CGFloat) {
        for page in pages {
            Task { _ = try? await image(for: page.url, headers: page.headers, maxWidth: maxWidth) }
        }
    }

    func clearCache() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    func diskUsage() -> Int {
        session.configuration.urlCache?.currentDiskUsage ?? 0
    }

    private static func decode(_ data: Data, maxWidth: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else {
            return UIImage(data: data)
        }
        let scale = min(1, maxWidth / width)
        let longest = max(width, height) * scale
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(longest.rounded()))
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }
}

/// SwiftUI image view backed by `ImageLoader`.
struct RemoteImage: View {
    let url: URL?
    var headers: [String: String] = [:]
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color.secondary.opacity(0.15)
                if failed {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: url) {
            guard let url else { return }
            failed = false
            do {
                image = try await ImageLoader.shared.image(for: url, headers: headers, maxWidth: 600)
            } catch {
                failed = true
            }
        }
    }
}

struct CoverImage: View {
    let url: URL?
    var cornerRadius: CGFloat = 6

    var body: some View {
        // Takes exactly the space it's given. A filled picture alone spills over it, so covers
        // with another shape ran into the text next to them and lost their rounded corners.
        Color.clear
            .overlay { RemoteImage(url: url) }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .contentShape(Rectangle())
    }
}
