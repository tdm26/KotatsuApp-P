import Foundation
import UIKit

struct DownloadedChapter: Codable, Identifiable, Hashable, Sendable {
    let manga: Manga
    let chapter: Chapter
    let pageFiles: [String]
    let downloadedAt: Date
    let byteCount: Int

    var id: String { chapter.id }
}

struct DownloadedManga: Identifiable, Hashable, Sendable {
    let manga: Manga
    let chapters: [DownloadedChapter]
    var id: String { manga.key }
    var byteCount: Int { chapters.reduce(0) { $0 + $1.byteCount } }
}

struct DownloadJob: Identifiable, Hashable, Sendable {
    var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    enum State: Hashable, Sendable {
        case queued
        case running(done: Int, total: Int)
        case failed(String)
    }

    let manga: Manga
    let chapter: Chapter
    var state: State

    var id: String { manga.key + "/" + chapter.id }
}

/// Saves chapters to the phone for offline reading, like Android's download service.
/// Files go to Documents/Downloads/<source>/<manga>/<chapter>/ with a manifest.json.
@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager(registry: .shared)

    @Published private(set) var library: [DownloadedManga] = []
    @Published private(set) var queue: [DownloadJob] = []

    private let registry: SourceRegistry
    private let root: URL
    private var worker: Task<Void, Never>?
    private var index: [String: DownloadedChapter] = [:]

    init(registry: SourceRegistry, root: URL? = nil) {
        self.registry = registry
        self.root = root ?? AppPaths.downloadsDirectory
        reloadFromDisk()
    }

    // MARK: Queries

    func isDownloaded(mangaKey: String, chapterID: String) -> Bool {
        index[mangaKey + "/" + chapterID] != nil
    }

    func job(mangaKey: String, chapterID: String) -> DownloadJob? {
        queue.first { $0.id == mangaKey + "/" + chapterID }
    }

    /// Local page files for a downloaded chapter, or nil if it is not downloaded.
    func localPages(mangaKey: String, chapterID: String) -> [Page]? {
        guard let item = index[mangaKey + "/" + chapterID] else { return nil }
        let folder = chapterFolder(manga: item.manga, chapterID: chapterID)
        let pages = item.pageFiles.enumerated().map { Page(index: $0.offset, url: folder.appendingPathComponent($0.element)) }
        guard pages.allSatisfy({ FileManager.default.fileExists(atPath: $0.url.path) }) else { return nil }
        return pages
    }

    func downloadedChapters(mangaKey: String) -> [DownloadedChapter] {
        library.first { $0.manga.key == mangaKey }?.chapters ?? []
    }

    var totalBytes: Int { library.reduce(0) { $0 + $1.byteCount } }

    // MARK: Actions

    func enqueue(manga: Manga, chapters: [Chapter]) {
        for chapter in chapters where !isDownloaded(mangaKey: manga.key, chapterID: chapter.id) {
            let job = DownloadJob(manga: manga, chapter: chapter, state: .queued)
            if let existing = queue.firstIndex(where: { $0.id == job.id }) {
                if case .failed = queue[existing].state { queue[existing].state = .queued }
            } else {
                queue.append(job)
            }
        }
        startIfNeeded()
    }

    func cancel(_ jobID: String) {
        queue.removeAll { $0.id == jobID }
    }

    func cancelAll() {
        queue.removeAll()
        worker?.cancel()
        worker = nil
    }

    func retryFailed() {
        for index in queue.indices {
            if case .failed = queue[index].state { queue[index].state = .queued }
        }
        startIfNeeded()
    }

    func delete(mangaKey: String, chapterID: String) {
        guard let item = index[mangaKey + "/" + chapterID] else { return }
        try? FileManager.default.removeItem(at: chapterFolder(manga: item.manga, chapterID: chapterID))
        reloadFromDisk()
    }

    func deleteManga(_ manga: Manga) {
        try? FileManager.default.removeItem(at: mangaFolder(manga))
        reloadFromDisk()
    }

    // MARK: Worker

    private func startIfNeeded() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.runQueue()
        }
    }

    private func runQueue() async {
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Kotatsu downloads")
        defer {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            worker = nil
        }
        while !Task.isCancelled, let next = queue.first(where: { $0.state == .queued }) {
            await download(next)
        }
        let failed = queue.filter(\.isFailed).count
        DownloadLiveActivity.shared.end(message: failed == 0 ? "Downloads finished" : "Downloads finished, \(failed) failed")
    }

    private func setState(_ state: DownloadJob.State, for jobID: String) {
        guard let index = queue.firstIndex(where: { $0.id == jobID }) else { return }
        queue[index].state = state
    }

    private func download(_ job: DownloadJob) async {
        guard let repository = registry.repository(for: job.manga.sourceID) else {
            setState(.failed("This source is not available on iPhone."), for: job.id)
            return
        }
        let limit = SmartDownloads.shared.storageLimitMB
        guard SmartDownloads.hasRoom(usedBytes: totalBytes, limitMB: limit) else {
            setState(.failed("Downloads have reached your storage limit (\((limit * 1_000_000).byteString)). Delete some chapters or raise the limit in Settings."), for: job.id)
            return
        }
        setState(.running(done: 0, total: 0), for: job.id)
        let folder = chapterFolder(manga: job.manga, chapterID: job.chapter.id)
        do {
            let pages = try await repository.chapterPages(chapterID: job.chapter.id)
            guard !pages.isEmpty else { throw RepositoryError.unavailable("This chapter has no pages.") }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var files: [String] = []
            var bytes = 0
            for page in pages {
                try Task.checkCancellation()
                guard queue.contains(where: { $0.id == job.id }) else { throw CancellationError() }
                let data = try await fetchWithRetry(page)
                let ext = Self.fileExtension(for: data, url: page.url)
                let name = String(format: "%04d.%@", page.index + 1, ext)
                try data.write(to: folder.appendingPathComponent(name), options: .atomic)
                files.append(name)
                bytes += data.count
                setState(.running(done: files.count, total: pages.count), for: job.id)
                DownloadLiveActivity.shared.update(job: job, done: files.count, total: pages.count, remainingChapters: queue.filter { !$0.isFailed }.count)
            }
            let record = DownloadedChapter(manga: job.manga, chapter: job.chapter, pageFiles: files, downloadedAt: Date(), byteCount: bytes)
            try JSONEncoder.kotatsu.encode(record).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
            queue.removeAll { $0.id == job.id }
            reloadFromDisk()
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: folder)
            queue.removeAll { $0.id == job.id }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            setState(.failed(error.userMessage), for: job.id)
        }
    }

    private func fetchWithRetry(_ page: Page) async throws -> Data {
        do {
            return try await ImageLoader.shared.data(for: page.url, headers: page.headers)
        } catch {
            try await Task.sleep(nanoseconds: 1_500_000_000)
            return try await ImageLoader.shared.data(for: page.url, headers: page.headers)
        }
    }

    // MARK: Disk

    private func mangaFolder(_ manga: Manga) -> URL {
        root.appendingPathComponent(AppPaths.safeName(manga.sourceID), isDirectory: true)
            .appendingPathComponent(AppPaths.safeName(manga.id), isDirectory: true)
    }

    private func chapterFolder(manga: Manga, chapterID: String) -> URL {
        mangaFolder(manga).appendingPathComponent(AppPaths.safeName(chapterID), isDirectory: true)
    }

    func reloadFromDisk() {
        var found: [String: DownloadedChapter] = [:]
        let fm = FileManager.default
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator where url.lastPathComponent == "manifest.json" {
                if let data = try? Data(contentsOf: url),
                   let record = try? JSONDecoder.kotatsu.decode(DownloadedChapter.self, from: data) {
                    found[record.manga.key + "/" + record.chapter.id] = record
                }
            }
        }
        index = found
        let grouped = Dictionary(grouping: found.values, by: { $0.manga.key })
        library = grouped.values.compactMap { chapters -> DownloadedManga? in
            guard let first = chapters.first else { return nil }
            let sorted = chapters.sorted { lhs, rhs in
                let l = Double(lhs.chapter.chapterNumber ?? "") ?? .infinity
                let r = Double(rhs.chapter.chapterNumber ?? "") ?? .infinity
                return l == r ? lhs.downloadedAt < rhs.downloadedAt : l < r
            }
            return DownloadedManga(manga: first.manga, chapters: sorted)
        }
        .sorted { $0.manga.title.localizedCaseInsensitiveCompare($1.manga.title) == .orderedAscending }
    }

    nonisolated static func fileExtension(for data: Data, url: URL) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if bytes.starts(with: [0x47, 0x49, 0x46]) { return "gif" }
        if bytes.count >= 12, Array(bytes[0...3]) == [0x52, 0x49, 0x46, 0x46], Array(bytes[8...11]) == [0x57, 0x45, 0x42, 0x50] { return "webp" }
        let ext = url.pathExtension.lowercased()
        return ext.isEmpty ? "img" : ext
    }
}
