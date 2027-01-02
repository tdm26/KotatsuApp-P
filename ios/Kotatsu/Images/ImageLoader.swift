import ImageIO
import SwiftUI
import UIKit

/// Loads and caches cover and page images. Works for web URLs and downloaded (file) pages.
actor ImageLoader {
    static let shared = ImageLoader()

    private let session: URLSession
    /// Has no cache of its own, for pictures that are saved somewhere else.
    private let passingSession: URLSession
    private let memory = NSCache<NSString, UIImage>()
    private var decoding = 0
    private var decoderQueue: [(key: String, turn: CheckedContinuation<Void, Never>)] = []
    /// Pictures someone is looking at an empty place for, and how many wait for each.
    private var wanted: [String: Int] = [:]
    private var running: [String: Loading] = [:]
    private var refusingHosts = RefusingHosts()
    /// Whether pictures come through the service that makes them smaller.
    private let makesSmaller: @Sendable () -> Bool

    private struct Loading {
        let id = UUID()
        let task: Task<UIImage, Error>
        /// How many wait for it, and whether one of them wants it in any case.
        var waiting = 1
        var isKept: Bool
    }

    /// `configuration` is only given by tests.
    init(configuration: URLSessionConfiguration = .default, makesSmaller: @escaping @Sendable () -> Bool = { SmallerPictures.isOn }) {
        self.makesSmaller = makesSmaller
        configuration.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForRequest = 45
        session = URLSession(configuration: configuration)
        let passing = URLSessionConfiguration.default
        passing.urlCache = nil
        passing.httpMaximumConnectionsPerHost = 4
        passing.timeoutIntervalForRequest = 45
        passingSession = URLSession(configuration: passing)
        memory.totalCostLimit = 120 * 1024 * 1024
    }

    /// Raw bytes for a page. The downloader uses what's in the cache but doesn't add to it (`keeps`):
    /// every page would be on the phone twice, and push out the ones being read.
    func data(for url: URL, headers: [String: String] = [:], keeps: Bool = true) async throws -> Data {
        // Off this actor, so a big file doesn't hold up the other pictures.
        if url.isFileURL { return try await Task.detached(priority: .userInitiated) { try PDFPageFiles.drawIfNeeded(url); return try Data(contentsOf: url) }.value }
        var request = URLRequest(url: HomeServers.shared.opened(url))
        request.setValue(SourceHTTP.userAgent(for: url), forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/png,image/jpeg,*/*", forHTTPHeaderField: "Accept")
        for (name, value) in HomeServers.shared.headers(for: url) { request.setValue(value, forHTTPHeaderField: name) }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request = SiteMoves.shared.applied(to: request)
        if !keeps {
            if let cached = session.configuration.urlCache?.cachedResponse(for: request)?.data, DownloadManager.isPicture(cached) { return cached }
            return try await answer(to: request, from: passingSession)
        }
        if let smaller = try await smallerPicture(for: request, url: url) { return smaller }
        let data: Data
        do {
            data = try await answer(to: request)
        } catch RepositoryError.gone(_) where session.configuration.urlCache?.cachedResponse(for: request) != nil {
            // "Not found" is kept like a picture, so one that was added later would never show.
            request.cachePolicy = .reloadIgnoringLocalCacheData
            return try await answer(to: request)
        }
        if DownloadManager.isPicture(data) { return data }
        // Sites sometimes send an error page as if it were the picture. It would come from the cache every time from now on.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return try await answer(to: request)
    }

    /// Nil when it's off, when the whole picture is here already, or when the service doesn't have it.
    private func smallerPicture(for request: URLRequest, url: URL) async throws -> Data? {
        guard makesSmaller(), let address = request.url.flatMap(SmallerPictures.address), !refusingHosts.refuses(url.host),
              HomeServers.shared.headers(for: url).isEmpty, HomeServers.shared.opened(url) == url,
              session.configuration.urlCache?.cachedResponse(for: request) == nil else { return nil }
        // Without the site's own headers: they're none of the service's business.
        var wanted = URLRequest(url: address)
        wanted.setValue(SourceHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        wanted.timeoutInterval = 20
        let data = try? await answer(to: wanted)
        try Task.checkCancellation()
        let isPicture = data.map(DownloadManager.isPicture) ?? false
        // Without a connection nothing can be said about the site.
        if isPicture || !NetworkStatus.shared.isOffline { refusingHosts.record(url.host, worked: isPicture) }
        return isPicture ? data : nil
    }

    private func answer(to request: URLRequest, from other: URLSession? = nil) async throws -> Data {
        let session = other ?? self.session
        let (data, response) = try await HomeServers.shared.send(request) { try await session.data(for: $0, delegate: HomeServerRedirects.shared) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if http.statusCode == 429 {
                throw RepositoryError.busy(message: "The image server gets too many requests from you right now. Wait a few minutes and try again.", wait: http.secondsToWait)
            }
            let message = "The image server returned HTTP \(http.statusCode)."
            throw [404, 410].contains(http.statusCode) ? RepositoryError.gone(message) : .requestFailed(message)
        }
        return data
    }

    /// `maxWidth` is in pixels; very wide images are scaled down to save memory.
    /// `isAhead`: for later, so pictures on the screen go first.
    /// `givesUp`: stops loading when the caller is cancelled and nobody else waits. Otherwise covers that were
    /// scrolled past stand in line before the ones on the screen.
    func image(for url: URL, headers: [String: String] = [:], maxWidth: CGFloat = 2400, isAhead: Bool = false, givesUp: Bool = false) async throws -> UIImage {
        let key = "\(url.absoluteString)#\(Int(maxWidth))" as NSString
        if let cached = memory.object(forKey: key) { return cached }
        if !isAhead { wanted[key as String, default: 0] += 1 }
        defer { if !isAhead { stopWanting(key as String) } }
        if var loading = running[key as String] {
            loading.waiting += 1
            loading.isKept = loading.isKept || !givesUp
            running[key as String] = loading
            return try await value(of: loading, key: key as String)
        }

        let task = Task<UIImage, Error> {
            let data = try await self.data(for: url, headers: headers)
            // Off this actor: a tall page takes a while, and everything else would wait for it.
            await self.waitForDecoder(key as String)
            let decoded = await Task.detached(priority: .userInitiated) { Self.decode(data, maxWidth: maxWidth) }.value
            self.decoderFinished()
            guard let image = decoded else {
                throw RepositoryError.requestFailed("This page image could not be decoded.")
            }
            return image
        }
        let loading = Loading(task: task, isKept: !givesUp)
        running[key as String] = loading
        defer { if running[key as String]?.id == loading.id { running[key as String] = nil } }
        let image = try await value(of: loading, key: key as String)
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memory.setObject(image, forKey: key, cost: cost)
        return image
    }

    private func value(of loading: Loading, key: String) async throws -> UIImage {
        try await withTaskCancellationHandler {
            try await loading.task.value
        } onCancel: {
            Task { await self.leave(loading.id, key: key) }
        }
    }

    /// Someone who waited is gone.
    private func leave(_ id: UUID, key: String) {
        guard var loading = running[key], loading.id == id else { return }
        loading.waiting -= 1
        running[key] = loading
        guard loading.waiting <= 0, !loading.isKept else { return }
        // Whoever asks from now on starts anew.
        running[key] = nil
        loading.task.cancel()
    }

    /// At most three pages are decoded at once, because each can take over a hundred megabytes.
    private func waitForDecoder(_ key: String) async {
        if decoding < 3 {
            decoding += 1
        } else {
            // The one that finishes hands its place on, so the count stays.
            await withCheckedContinuation { decoderQueue.append((key, $0)) }
        }
    }

    private func decoderFinished() {
        guard !decoderQueue.isEmpty else {
            decoding -= 1
            return
        }
        decoderQueue.remove(at: Self.nextInLine(decoderQueue.map { $0.key }, wanted: Set(wanted.keys))).turn.resume()
    }

    private func stopWanting(_ key: String) {
        guard let count = wanted[key] else { return }
        wanted[key] = count > 1 ? count - 1 : nil
    }

    /// The first picture that's needed on the screen now, or else the one that waited longest.
    static func nextInLine(_ keys: [String], wanted: Set<String>) -> Int {
        keys.firstIndex(where: wanted.contains) ?? 0
    }

    /// `maxWidth` must match what the reader asks for, or the decoded image can't be reused.
    func prefetch(_ pages: [Page], maxWidth: CGFloat) {
        for page in pages {
            Task { _ = try? await image(for: page.url, headers: page.headers, maxWidth: maxWidth, isAhead: true) }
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
            guard let url else {
                image = nil
                return
            }
            failed = false
            do {
                image = try await ImageLoader.shared.image(for: url, headers: headers, maxWidth: 600, givesUp: true)
            } catch {
                // Scrolled past: it's asked for again when it's back.
                if Task.isCancelled { return }
                // Not the picture of the address before.
                image = nil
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
