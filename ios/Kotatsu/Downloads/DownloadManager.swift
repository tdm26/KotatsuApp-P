import Foundation
import ImageIO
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
    @Published private(set) var queue: [DownloadJob] = [] {
        didSet { saveQueueIfNeeded(old: oldValue) }
    }
    /// Paused by hand; stays paused until resumed, also after the app was closed.
    @Published private(set) var isPaused = false
    /// The connection dropped: the queue goes on by itself when it's back.
    @Published private(set) var isWaitingForNetwork = false

    private let registry: SourceRegistry
    private let root: URL
    private var worker: Task<Void, Never>?
    private var index: [String: DownloadedChapter] = [:]
    private let queueStore: JSONFileStore<SavedQueue>
    private let fetchPage: (Page) async throws -> Data
    /// iOS ended the app's background time; the queue goes on when the app is opened again.
    private var isSuspended = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var reconnectObserver: NSObjectProtocol?

    /// The queue as kept on disk, so closing the app doesn't lose it.
    private struct SavedQueue: Codable {
        struct Item: Codable {
            let manga: Manga
            let chapter: Chapter
            let error: String?
        }
        var isPaused: Bool
        var items: [Item]
    }

    init(registry: SourceRegistry, root: URL? = nil, fetchPage: ((Page) async throws -> Data)? = nil) {
        self.registry = registry
        self.root = root ?? AppPaths.downloadsDirectory
        self.fetchPage = fetchPage ?? { page in
            let data = try await ImageLoader.shared.data(for: page.url, headers: page.headers)
            // Some sites answer with a web page when a picture is missing. Offline that would be a blank page.
            guard Self.isPicture(data) else { throw RepositoryError.unavailable("The site sent something else instead of page \(page.index + 1).") }
            return data
        }
        queueStore = JSONFileStore(filename: "download-queue.json", directory: root ?? AppPaths.dataDirectory)
        reloadFromDisk()
        restoreQueue()
    }

    nonisolated static func isPicture(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return false }
        return CGImageSourceGetCount(source) > 0
    }

    private func restoreQueue() {
        guard let saved = queueStore.load() else { return }
        isPaused = saved.isPaused
        queue = saved.items
            .filter { !isDownloaded(mangaKey: $0.manga.key, chapterID: $0.chapter.id) }
            .map { DownloadJob(manga: $0.manga, chapter: $0.chapter, state: $0.error.map { .failed($0) } ?? .queued) }
    }

    /// Page progress changes the queue many times a second; only write when the saved part changed.
    private func saveQueueIfNeeded(old: [DownloadJob]) {
        let changed = old.count != queue.count || zip(old, queue).contains { $0.id != $1.id || $0.isFailed != $1.isFailed }
        if changed { saveQueue() }
    }

    private func saveQueue() {
        queueStore.save(SavedQueue(isPaused: isPaused, items: queue.map { job in
            var message: String?
            if case let .failed(text) = job.state { message = text }
            return SavedQueue.Item(manga: job.manga, chapter: job.chapter, error: message)
        }))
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
        let cancelled = queue.filter { $0.id == jobID }
        queue.removeAll { $0.id == jobID }
        cancelled.forEach(removePartialFiles)
    }

    func cancelAll() {
        let cancelled = queue
        queue.removeAll()
        worker?.cancel()
        cancelled.forEach(removePartialFiles)
        if isPaused {
            isPaused = false
            saveQueue()
        }
    }

    /// Stops after the page being fetched. Finished pages are kept, so resuming goes on from there.
    func pause() {
        isPaused = true
        saveQueue()
        worker?.cancel()
    }

    func resume() {
        isPaused = false
        saveQueue()
        resumeAfterInterruption()
    }

    /// Goes on with the queue after the app was closed, sent to the background or offline.
    func resumeAfterInterruption() {
        isSuspended = false
        isWaitingForNetwork = false
        startIfNeeded()
    }

    func retryFailed() {
        for index in queue.indices {
            if case .failed = queue[index].state { queue[index].state = .queued }
        }
        startIfNeeded()
    }

    func delete(mangaKey: String, chapterID: String) {
        guard let item = index[mangaKey + "/" + chapterID] else { return }
        delete([item])
    }

    func delete(_ chapters: [DownloadedChapter]) {
        for item in chapters {
            let folder = chapterFolder(manga: item.manga, chapterID: item.chapter.id)
            try? FileManager.default.removeItem(at: folder)
            if !FileManager.default.fileExists(atPath: folder.path) { index[item.manga.key + "/" + item.chapter.id] = nil }
        }
        rebuildLibrary()
    }

    func deleteManga(_ manga: Manga) {
        try? FileManager.default.removeItem(at: mangaFolder(manga))
        reloadFromDisk()
    }

    // MARK: Worker

    private func startIfNeeded() {
        // A worker that was told to stop checks again when it's done, so there is never more than one.
        guard worker == nil, canRun, queue.contains(where: { $0.state == .queued }) else { return }
        worker = Task { [weak self] in
            await self?.runQueue()
        }
    }

    private var canRun: Bool { !isPaused && !isSuspended && !isWaitingForNetwork }

    private func runQueue() async {
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Kotatsu downloads") { [weak self] in
            // iOS closes apps that don't stop here. Called on the main thread.
            MainActor.assumeIsolated {
                self?.isSuspended = true
                self?.worker?.cancel()
                self?.endBackgroundTask()
            }
        }
        while !Task.isCancelled, canRun, let next = queue.first(where: { $0.state == .queued }) {
            await download(next)
        }
        endBackgroundTask()
        worker = nil
        if !canRun {
            DownloadLiveActivity.shared.end(message: isWaitingForNetwork ? "Downloads wait for a connection" : "Downloads paused")
        } else if queue.contains(where: { $0.state == .queued }) {
            startIfNeeded()
        } else {
            let failed = queue.filter(\.isFailed).count
            DownloadLiveActivity.shared.end(message: failed == 0 ? "Downloads finished" : "Downloads finished, \(failed) failed")
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func waitForNetwork() {
        isWaitingForNetwork = true
        guard reconnectObserver == nil else { return }
        reconnectObserver = NotificationCenter.default.addObserver(forName: NetworkStatus.didReconnect, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isWaitingForNetwork else { return }
                self.isWaitingForNetwork = false
                self.startIfNeeded()
            }
        }
    }

    private func setState(_ state: DownloadJob.State, for jobID: String) {
        guard let index = queue.firstIndex(where: { $0.id == jobID }) else { return }
        queue[index].state = state
    }

    /// Filling the device up makes other apps, and iOS itself, misbehave.
    static func hasFreeSpace(at folder: URL, atLeast bytes: Int64 = 500_000_000) -> Bool {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        // 0 is what some systems answer when they don't know.
        guard let free = values?.volumeAvailableCapacityForImportantUsage, free > 0 else { return true }
        return free >= bytes
    }

    private func download(_ job: DownloadJob) async {
        guard let repository = registry.filledRepository(for: job.manga.sourceID) else {
            setState(.failed("This source is not available on iPhone."), for: job.id)
            return
        }
        let limit = SmartDownloads.shared.storageLimitMB
        guard SmartDownloads.hasRoom(usedBytes: totalBytes, limitMB: limit) else {
            setState(.failed("Downloads have reached your storage limit (\((limit * 1_000_000).byteString)). Delete some chapters or raise the limit in Settings."), for: job.id)
            return
        }
        guard Self.hasFreeSpace(at: root) else {
            setState(.failed("This device has less than 500 MB of free space left. Make some room and try again."), for: job.id)
            return
        }
        setState(.running(done: 0, total: 0), for: job.id)
        let folder = chapterFolder(manga: job.manga, chapterID: job.chapter.id)
        do {
            let pages = try await repository.chapterPages(chapterID: job.chapter.id)
            guard !pages.isEmpty else { throw RepositoryError.unavailable("This chapter has no pages.") }
            var saved = try preparePartialFolder(folder, pageCount: pages.count)
            var files: [String] = []
            var bytes = 0
            for page in pages {
                try Task.checkCancellation()
                guard queue.contains(where: { $0.id == job.id }) else { throw CancellationError() }
                let stem = String(format: "%04d", page.index + 1)
                if let done = saved.removeValue(forKey: stem) {
                    // Kept from an earlier, interrupted try.
                    files.append(done.name)
                    bytes += done.bytes
                } else {
                    let data = try await fetchWithRetry(page)
                    // Cancelled while the page was on its way: don't write into a deleted folder.
                    try Task.checkCancellation()
                    guard queue.contains(where: { $0.id == job.id }) else { throw CancellationError() }
                    let name = stem + "." + Self.fileExtension(for: data, url: page.url)
                    try data.write(to: folder.appendingPathComponent(name), options: .atomic)
                    files.append(name)
                    bytes += data.count
                }
                setState(.running(done: files.count, total: pages.count), for: job.id)
                DownloadLiveActivity.shared.update(job: job, done: files.count, total: pages.count, remainingChapters: queue.filter { !$0.isFailed }.count)
            }
            let record = DownloadedChapter(manga: job.manga, chapter: job.chapter, pageFiles: files, downloadedAt: Date(), byteCount: bytes)
            try JSONEncoder.kotatsu.encode(record).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(Self.partialMarker))
            queue.removeAll { $0.id == job.id }
            // Looking through every file again after each chapter would make the app stutter.
            index[job.id] = record
            rebuildLibrary()
        } catch {
            guard queue.contains(where: { $0.id == job.id }) else {
                removePartialFiles(job)
                return
            }
            // Pages that were saved stay on disk, so the next try only fetches the rest.
            if Task.isCancelled || error is CancellationError {
                setState(.queued, for: job.id)
            } else if NetworkStatus.shared.isOffline {
                setState(.queued, for: job.id)
                waitForNetwork()
            } else {
                setState(.failed(error.userMessage), for: job.id)
            }
        }
    }

    private static let partialMarker = "partial.txt"

    /// Makes the chapter's folder and returns the pages already in it, by number ("0001").
    /// If the site now lists a different number of pages, the old ones are thrown away.
    private func preparePartialFolder(_ folder: URL, pageCount: Int) throws -> [String: (name: String, bytes: Int)] {
        let fm = FileManager.default
        let marker = folder.appendingPathComponent(Self.partialMarker)
        if (try? String(contentsOf: marker, encoding: .utf8)) != String(pageCount) {
            try? fm.removeItem(at: folder)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try String(pageCount).write(to: marker, atomically: true, encoding: .utf8)
            return [:]
        }
        var saved: [String: (name: String, bytes: Int)] = [:]
        for url in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) {
            let stem = url.deletingPathExtension().lastPathComponent
            guard Int(stem) != nil, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { continue }
            saved[stem] = (url.lastPathComponent, size)
        }
        return saved
    }

    private func removePartialFiles(_ job: DownloadJob) {
        guard !isDownloaded(mangaKey: job.manga.key, chapterID: job.chapter.id) else { return }
        try? FileManager.default.removeItem(at: chapterFolder(manga: job.manga, chapterID: job.chapter.id))
    }

    private func fetchWithRetry(_ page: Page) async throws -> Data {
        do {
            return try await fetchPage(page)
        } catch {
            try await Task.sleep(nanoseconds: 1_500_000_000)
            return try await fetchPage(page)
        }
    }

    // MARK: Disk

    private func mangaFolder(_ manga: Manga) -> URL {
        root.appendingPathComponent(AppPaths.safeName(manga.sourceID), isDirectory: true)
            .appendingPathComponent(AppPaths.safeName(manga.id), isDirectory: true)
    }

    private func chapterFolder(manga: Manga, chapterID: String) -> URL {
        let parent = mangaFolder(manga)
        let folder = parent.appendingPathComponent(Self.folderName(for: chapterID), isDirectory: true)
        // Long names used to be cut off without the code at the end.
        let older = parent.appendingPathComponent(AppPaths.safeName(chapterID), isDirectory: true)
        let isOlder = index[manga.key + "/" + chapterID] != nil && !FileManager.default.fileExists(atPath: folder.path)
        return isOlder ? older : folder
    }

    /// Cutting off a long id can make two chapters look the same, so those end in a code made from the whole id.
    nonisolated static func folderName(for chapterID: String) -> String {
        guard chapterID.unicodeScalars.count > 110 else { return AppPaths.safeName(chapterID) }
        let code = chapterID.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return AppPaths.safeName(String(chapterID.prefix(90))) + "-" + String(code, radix: 16)
    }

    func reloadFromDisk() {
        var found: [String: DownloadedChapter] = [:]
        let fm = FileManager.default
        // Site, title, chapter. The pages inside are left alone: there can be tens of thousands of them.
        func folders(in folder: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []).filter(\.hasDirectoryPath)
        }
        for chapter in folders(in: root).flatMap({ folders(in: $0) }).flatMap({ folders(in: $0) }) {
            if let data = try? Data(contentsOf: chapter.appendingPathComponent("manifest.json")),
               let record = try? JSONDecoder.kotatsu.decode(DownloadedChapter.self, from: data) {
                found[record.manga.key + "/" + record.chapter.id] = record
            }
        }
        index = found
        rebuildLibrary()
    }

    private func rebuildLibrary() {
        let grouped = Dictionary(grouping: index.values, by: { $0.manga.key })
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
