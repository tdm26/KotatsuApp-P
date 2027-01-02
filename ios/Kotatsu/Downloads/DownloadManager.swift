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
    /// Where the site asked to check that you're not a robot, when that's why it failed.
    var checkURL: URL?
    /// Queued by the app rather than by hand, so "Only on Wi-Fi" counts for it.
    var isAutomatic = false

    var id: String { manga.key + "/" + chapter.id }
}

/// Saves chapters to the phone for offline reading, like Android's download service.
/// Files go to Documents/Downloads/<source>/<manga>/<chapter>/ with a manifest.json.
@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager(registry: .shared, continuesInBackground: true)

    @Published private(set) var library: [DownloadedManga] = []
    @Published private(set) var queue: [DownloadJob] = [] {
        didSet { saveQueueIfNeeded(old: oldValue) }
    }
    /// Paused by hand; stays paused until resumed, also after the app was closed.
    @Published private(set) var isPaused = false
    /// The connection dropped: the queue goes on by itself when it's back.
    @Published private(set) var isWaitingForNetwork = false

    /// Sites that asked for a break. The other sites' chapters go on meanwhile.
    @Published private var rests = SiteRests()

    private let registry: SourceRegistry
    private let root: URL
    private var worker: Task<Void, Never>?
    private var index: [String: DownloadedChapter] = [:]
    private let queueStore: JSONFileStore<SavedQueue>
    private let fetchPage: (Page) async throws -> Data
    /// Whether chapters the app queued by itself may be fetched over the connection there is now.
    private let mayFetchAutomatic: () -> Bool
    private var wifiObserver: NSObjectProtocol?
    /// iOS ended the app's background time; the queue goes on when the app is opened again.
    private var isSuspended = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var reconnectObserver: NSObjectProtocol?
    /// Asks iOS to let the queue go on after the app is left. Off in tests.
    private let continuesInBackground: Bool
    private var progress = QueueProgress()

    /// The queue as kept on disk, so closing the app doesn't lose it.
    private struct SavedQueue: Codable {
        struct Item: Codable {
            let manga: Manga
            let chapter: Chapter
            let error: String?
            var checkURL: URL?
            var isAutomatic: Bool?
        }
        var isPaused: Bool
        var items: [Item]
    }

    init(registry: SourceRegistry, root: URL? = nil, continuesInBackground: Bool = false,
         mayFetchAutomatic: (() -> Bool)? = nil, fetchPage: ((Page) async throws -> Data)? = nil) {
        self.registry = registry
        self.continuesInBackground = continuesInBackground
        self.mayFetchAutomatic = mayFetchAutomatic ?? { !SmartDownloads.shared.wifiOnly || NetworkStatus.shared.isOnUnmeteredNetwork }
        self.root = root ?? AppPaths.downloadsDirectory
        self.fetchPage = fetchPage ?? { page in
            let data = try await ImageLoader.shared.data(for: page.url, headers: page.headers, keeps: false)
            // Some sites answer with a web page when a picture is missing. Offline that would be a blank page.
            guard Self.isPicture(data) else { throw RepositoryError.unavailable("The site sent something else instead of page \(page.index + 1).") }
            return data
        }
        queueStore = JSONFileStore(filename: "download-queue.json", directory: root ?? AppPaths.dataDirectory)
        reloadFromDisk()
        restoreQueue()
        wifiObserver = NotificationCenter.default.addObserver(forName: NetworkStatus.didBecomeUnmetered, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.automaticMayStart() }
        }
    }

    /// Wi-Fi is back, or "Only on Wi-Fi" was turned off.
    func automaticMayStart() { startIfNeeded() }

    private func mayRun(_ job: DownloadJob) -> Bool { !job.isAutomatic || mayFetchAutomatic() }

    func waitsForWiFi(_ job: DownloadJob) -> Bool { job.state == .queued && !mayRun(job) }

    private var nextJob: DownloadJob? { queue.first { $0.state == .queued && mayRun($0) && rests.end(for: $0.manga.sourceID) == nil } }

    /// Also true while every site with chapters left is having a break.
    private var hasWork: Bool { queue.contains { $0.state == .queued && mayRun($0) } }

    func restsUntil(_ job: DownloadJob) -> Date? { job.state == .queued ? rests.end(for: job.manga.sourceID) : nil }

    nonisolated static func isPicture(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return false }
        return CGImageSourceGetCount(source) > 0
    }

    private func restoreQueue() {
        guard let saved = queueStore.load() else { return }
        isPaused = saved.isPaused
        queue = saved.items
            .filter { !isDownloaded(mangaKey: $0.manga.key, chapterID: $0.chapter.id) }
            .map { DownloadJob(manga: $0.manga, chapter: $0.chapter, state: $0.error.map { .failed($0) } ?? .queued, checkURL: $0.checkURL, isAutomatic: $0.isAutomatic ?? false) }
    }

    /// Page progress changes the queue many times a second; only write when the saved part changed.
    private func saveQueueIfNeeded(old: [DownloadJob]) {
        let changed = old.count != queue.count || zip(old, queue).contains { $0.id != $1.id || $0.isFailed != $1.isFailed || $0.isAutomatic != $1.isAutomatic }
        if changed { saveQueue() }
    }

    private func saveQueue() {
        queueStore.save(SavedQueue(isPaused: isPaused, items: queue.map { job in
            var message: String?
            if case let .failed(text) = job.state { message = text }
            return SavedQueue.Item(manga: job.manga, chapter: job.chapter, error: message, checkURL: job.checkURL, isAutomatic: job.isAutomatic)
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

    func enqueue(manga: Manga, chapters: [Chapter], isAutomatic: Bool = false) {
        for chapter in chapters where !isDownloaded(mangaKey: manga.key, chapterID: chapter.id) {
            let job = DownloadJob(manga: manga, chapter: chapter, state: .queued, isAutomatic: isAutomatic)
            if let existing = queue.firstIndex(where: { $0.id == job.id }) {
                if !isAutomatic, queue[existing].isAutomatic { queue[existing].isAutomatic = false }
                if queue[existing].isFailed { setState(.queued, for: job.id) }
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

    /// Puts a waiting chapter right after the one that's downloading. It no longer waits for Wi-Fi then.
    func downloadNext(_ jobID: String) {
        guard let index = queue.firstIndex(where: { $0.id == jobID }), queue[index].state == .queued else { return }
        var changed = queue
        var job = changed.remove(at: index)
        job.isAutomatic = false
        changed.insert(job, at: changed.firstIndex { $0.state == .queued } ?? changed.endIndex)
        queue = changed
        startIfNeeded()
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
        rests.clear()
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
        rests.clear()
        for job in queue where job.isFailed { setState(.queued, for: job.id) }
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
        askToContinue()
        // A worker that was told to stop checks again when it's done, so there is never more than one.
        guard worker == nil, canRun, hasWork else { return }
        worker = Task { [weak self] in
            await self?.runQueue()
        }
    }

    /// One chapter is mostly done in the time iOS gives anyway.
    private func askToContinue() {
        guard continuesInBackground, canRun else { return }
        let waiting = queue.filter { !$0.isFailed && mayRun($0) }
        guard waiting.count > 1, let first = waiting.first else { return }
        let task = ContinuedWork.downloads, names = lockScreenNames(first)
        task.onStop = { [weak self] in self?.continuedTaskStopped() }
        task.request(title: names.title, subtitle: QueueProgress.subtitle(chapter: names.chapter, remainingChapters: waiting.count))
    }

    /// Anyone can see the Lock Screen, so titles in private categories aren't named there.
    private func lockScreenNames(_ job: DownloadJob) -> (title: String, chapter: String) {
        PrivateCategories.shared.titles(in: LibraryStore.shared.entries).contains(job.manga.key)
            ? ("Kotatsu", "Downloading") : (PersonalLooks.shared.apply(job.manga).title, job.chapter.displayTitle)
    }

    private func continuedTaskStopped() {
        guard worker != nil else { return }
        if UIApplication.shared.applicationState == .background {
            // iOS needed the room, or the user stopped it. Goes on when the app is opened.
            isSuspended = true
            worker?.cancel()
        } else {
            pause()
        }
    }

    private var canRun: Bool { !isPaused && !isSuspended && !isWaitingForNetwork }

    private func runQueue() async {
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Kotatsu downloads") { [weak self] in
            // iOS closes apps that don't stop here. Called on the main thread.
            MainActor.assumeIsolated {
                if !ContinuedWork.downloads.isRunning {
                    self?.isSuspended = true
                    self?.worker?.cancel()
                }
                self?.endBackgroundTask()
            }
        }
        while !Task.isCancelled, canRun, hasWork {
            guard let next = nextJob else {
                // Short steps, so a chapter from another site that's added now doesn't wait along.
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                continue
            }
            await download(next)
            // Put back in line, it isn't finished.
            if job(mangaKey: next.manga.key, chapterID: next.chapter.id)?.state != .queued { progress.finishedChapters += 1 }
        }
        worker = nil
        let isDone = !canRun || !hasWork
        if isDone {
            progress = QueueProgress()
            if continuesInBackground { ContinuedWork.downloads.finish(success: canRun) }
        }
        endBackgroundTask()
        if !canRun {
            DownloadLiveActivity.shared.end(message: isWaitingForNetwork ? "Downloads wait for a connection" : "Downloads paused")
        } else if hasWork {
            startIfNeeded()
        } else if queue.contains(where: { $0.state == .queued }) {
            DownloadLiveActivity.shared.end(message: "Downloads wait for Wi-Fi")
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

    private func setState(_ state: DownloadJob.State, for jobID: String, checkURL: URL? = nil) {
        guard let index = queue.firstIndex(where: { $0.id == jobID }) else { return }
        var job = queue[index]
        job.state = state
        job.checkURL = checkURL
        queue[index] = job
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
            let files = try await savePages(pages, of: job, in: folder)
            let record = DownloadedChapter(manga: job.manga, chapter: job.chapter, pageFiles: files.map(\.name), downloadedAt: Date(),
                                           byteCount: files.reduce(0) { $0 + $1.bytes })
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
            } else if case let RepositoryError.busy(message, wait) = error {
                if rests.refused(by: job.manga.sourceID, wait: wait) {
                    setState(.queued, for: job.id)
                } else {
                    for other in queue where other.id == job.id || (other.state == .queued && other.manga.sourceID == job.manga.sourceID) {
                        setState(.failed(message), for: other.id)
                    }
                }
            } else {
                guard case let RepositoryError.verificationRequired(source, url) = error else {
                    setState(.failed(error.userMessage), for: job.id)
                    return
                }
                let message = "\(source) wants to check that you're not a robot."
                setState(.failed(message), for: job.id, checkURL: url)
                // The site would answer the same for every other chapter, and asking again and again makes it stricter.
                for other in queue where other.state == .queued && other.manga.sourceID == job.manga.sourceID {
                    setState(.failed(message), for: other.id, checkURL: url)
                }
            }
        }
    }

    private struct PageFile: Sendable {
        let name: String
        let bytes: Int
    }

    private static let pagesAtOnce = 3

    /// Fetches the pages that aren't there yet, a few at a time. When one fails, those on their way are still saved for the next try.
    private func savePages(_ pages: [Page], of job: DownloadJob, in folder: URL) async throws -> [PageFile] {
        let saved = try preparePartialFolder(folder, pageCount: pages.count)
        // Kept from an earlier, interrupted try.
        var files = pages.indices.map { saved[Self.pageName($0)] }
        var missing = pages.indices.filter { files[$0] == nil }[...]
        var failure: Error?
        var gone: [Int] = []
        let names = lockScreenNames(job)

        func showProgress() {
            let done = files.count - files.filter { $0 == nil }.count
            setState(.running(done: done, total: pages.count), for: job.id)
            let remaining = queue.filter { !$0.isFailed }.count
            if continuesInBackground, ContinuedWork.downloads.isRunning {
                // iOS shows the progress itself then; two would be one too many.
                DownloadLiveActivity.shared.dismiss()
                let units = progress.units(done: done, of: pages.count, remainingChapters: remaining)
                ContinuedWork.downloads.update(title: names.title, subtitle: QueueProgress.subtitle(chapter: names.chapter, remainingChapters: remaining),
                                                 done: units.done, total: units.total)
            } else {
                DownloadLiveActivity.shared.update(title: names.title, chapter: names.chapter, done: done, total: pages.count, remainingChapters: remaining)
            }
        }
        showProgress()

        try await withThrowingTaskGroup(of: (Int, PageFile?).self) { group in
            func startNext() {
                guard let position = missing.popFirst() else { return }
                let page = pages[position], name = Self.pageName(position)
                group.addTask {
                    let data = try await self.fetchUnlessGone(page)
                    try Task.checkCancellation()
                    guard let data else { return (position, nil) }
                    return (position, try Self.write(data, name: name, page: page, to: folder))
                }
            }
            for _ in 0..<(rests.gentle.contains(job.manga.sourceID) ? 1 : Self.pagesAtOnce) { startNext() }
            while let result = await group.nextResult() {
                // Cancelled while pages were on their way.
                try Task.checkCancellation()
                // Cancelled, or Wi-Fi is gone: what's there stays for later.
                guard let current = queue.first(where: { $0.id == job.id }), mayRun(current) else { throw CancellationError() }
                switch result {
                case let .success((position, file)):
                    if let file {
                        files[position] = file
                        rests.worked(job.manga.sourceID)
                        showProgress()
                    } else {
                        gone.append(position)
                        if gone.count > Self.mayMiss(of: pages.count) {
                            failure = failure ?? RepositoryError.unavailable("The site is missing several pages of this chapter.")
                        }
                    }
                    if failure == nil { startNext() }
                case let .failure(error):
                    failure = failure ?? error
                }
            }
        }
        if let failure { throw failure }
        for position in gone {
            files[position] = try Self.write(Self.emptyPage(position + 1), name: Self.pageName(position), page: pages[position], to: folder)
        }
        return files.compactMap { $0 }
    }

    /// A chapter is still worth having when the site lost a page of it, but not when it lost many.
    nonisolated static func mayMiss(of count: Int) -> Int { count < 4 ? 0 : max(1, count / 10) }

    /// Stands in for a page the site doesn't have.
    private static func emptyPage(_ number: Int) -> Data {
        let size = CGSize(width: 800, height: 1200), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor(white: 0.93, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            ("Page \(number) is missing on the site" as NSString).draw(in: CGRect(x: 60, y: 560, width: 680, height: 160), withAttributes: [
                .font: UIFont.systemFont(ofSize: 36, weight: .medium), .foregroundColor: UIColor(white: 0.35, alpha: 1), .paragraphStyle: style
            ])
        }
    }

    /// Nil when the site doesn't have the picture any more.
    private func fetchUnlessGone(_ page: Page) async throws -> Data? {
        do { return try await fetchWithRetry(page) } catch RepositoryError.gone { return nil }
    }

    /// "0001" for the first page.
    nonisolated private static func pageName(_ position: Int) -> String { String(format: "%04d", position + 1) }

    /// Fails when the folder is gone, which is what happens to a chapter that was cancelled.
    nonisolated private static func write(_ data: Data, name: String, page: Page, to folder: URL) throws -> PageFile {
        let file = name + "." + fileExtension(for: data, url: page.url)
        try data.write(to: folder.appendingPathComponent(file), options: .atomic)
        return PageFile(name: file, bytes: data.count)
    }

    private static let partialMarker = "partial.txt"

    /// Makes the chapter's folder and returns the pages already in it, by number ("0001").
    /// If the site now lists a different number of pages, the old ones are thrown away.
    private func preparePartialFolder(_ folder: URL, pageCount: Int) throws -> [String: PageFile] {
        let fm = FileManager.default
        let marker = folder.appendingPathComponent(Self.partialMarker)
        if (try? String(contentsOf: marker, encoding: .utf8)) != String(pageCount) {
            try? fm.removeItem(at: folder)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try String(pageCount).write(to: marker, atomically: true, encoding: .utf8)
            return [:]
        }
        var saved: [String: PageFile] = [:]
        for url in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) {
            let stem = url.deletingPathExtension().lastPathComponent
            guard Int(stem) != nil, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { continue }
            saved[stem] = PageFile(name: url.lastPathComponent, bytes: size)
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
            switch error {
            // Asking again right away gets the same answer.
            case RepositoryError.verificationRequired, RepositoryError.gone, RepositoryError.busy: throw error
            default: break
            }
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
