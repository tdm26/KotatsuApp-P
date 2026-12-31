import Foundation
import Network
import UIKit

/// Whether the phone is on Wi-Fi (or another connection that isn't mobile data).
final class NetworkStatus: @unchecked Sendable {
    static let shared = NetworkStatus()
    /// Posted when the connection is back after being gone.
    static let didReconnect = Notification.Name("kotatsu.network.reconnected")
    /// Posted when Wi-Fi (or another connection without a data limit) is there and wasn't before.
    static let didBecomeUnmetered = Notification.Name("kotatsu.network.unmetered")

    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var path: NWPath?

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.lock()
            let wasOffline = self.path.map { $0.status != .satisfied } ?? false
            let wasUnmetered = self.path.map(Self.isUnmetered) ?? false
            self.path = path
            self.lock.unlock()
            if !wasUnmetered, Self.isUnmetered(path) {
                NotificationCenter.default.post(name: Self.didBecomeUnmetered, object: nil)
            }
            if wasOffline, path.status == .satisfied {
                NotificationCenter.default.post(name: Self.didReconnect, object: nil)
            }
        }
        monitor.start(queue: DispatchQueue(label: "kotatsu.network-status"))
    }

    /// Known to have no connection at all.
    var isOffline: Bool {
        lock.lock(); defer { lock.unlock() }
        guard let path else { return false }
        return path.status != .satisfied
    }

    /// Connected, and not on mobile data or a hotspot marked as limited.
    var isOnUnmeteredNetwork: Bool {
        lock.lock(); defer { lock.unlock() }
        return path.map(Self.isUnmetered) ?? false
    }

    private static func isUnmetered(_ path: NWPath) -> Bool {
        path.status == .satisfied && !path.isExpensive && !path.isConstrained
    }
}

/// Android's download settings: download new chapters automatically, and delete chapters
/// once they are read.
@MainActor
final class SmartDownloads: ObservableObject {
    static let shared = SmartDownloads(waitingFile: JSONFileStore(filename: "waiting-downloads.json"))

    private let defaults: UserDefaults
    private enum Keys {
        static let auto = "kotatsu.downloads.auto-new"
        static let wifi = "kotatsu.downloads.wifi-only"
        static let delete = "kotatsu.downloads.delete-read"
        static let charging = "kotatsu.downloads.charging-only"
        static let ahead = "kotatsu.downloads.ahead"
        static let limit = "kotatsu.downloads.storage-limit-mb"
    }

    /// Storage limit choices in megabytes; 0 means no limit.
    static let storageLimits = [0, 500, 1_000, 2_000, 5_000, 10_000, 20_000]

    /// Choices for how many chapters to save ahead while reading; 0 is off.
    static let aheadChoices = [0, 1, 2, 3, 5, 10]

    /// While reading a library title, keep this many of the next unread chapters downloaded.
    @Published var downloadAhead: Int { didSet { defaults.set(downloadAhead, forKey: Keys.ahead) } }
    /// Download new chapters of library titles when an update check finds them.
    @Published var autoDownloadNew: Bool { didSet { defaults.set(autoDownloadNew, forKey: Keys.auto) } }
    @Published var wifiOnly: Bool {
        didSet {
            defaults.set(wifiOnly, forKey: Keys.wifi)
            if !wifiOnly { Task { DownloadManager.shared.automaticMayStart() } }
        }
    }
    /// Automatic downloads wait until the phone is charging.
    @Published var chargingOnly: Bool { didSet { defaults.set(chargingOnly, forKey: Keys.charging) } }
    /// Downloads stop when downloaded chapters take more than this many megabytes (0 = no limit).
    @Published var storageLimitMB: Int { didSet { defaults.set(storageLimitMB, forKey: Keys.limit) } }
    /// Remove a downloaded chapter after it has been read to the end.
    @Published var deleteAfterReading: Bool { didSet { defaults.set(deleteAfterReading, forKey: Keys.delete) } }

    /// Without a `waitingFile`, waiting chapters are only kept in memory (tests).
    init(defaults: UserDefaults = .standard, waitingFile: JSONFileStore<[Waiting]>? = nil) {
        self.defaults = defaults
        self.waitingFile = waitingFile
        waiting = waitingFile?.load() ?? []
        autoDownloadNew = defaults.bool(forKey: Keys.auto)
        downloadAhead = defaults.integer(forKey: Keys.ahead)
        wifiOnly = defaults.object(forKey: Keys.wifi) as? Bool ?? true
        deleteAfterReading = defaults.bool(forKey: Keys.delete)
        chargingOnly = defaults.bool(forKey: Keys.charging)
        storageLimitMB = defaults.object(forKey: Keys.limit) as? Int ?? 0
    }

    nonisolated static func shouldAutoDownload(enabled: Bool, wifiOnly: Bool, onWiFi: Bool, chargingOnly: Bool = false, charging: Bool = true) -> Bool {
        enabled && (!wifiOnly || onWiFi) && (!chargingOnly || charging)
    }

    /// Whether another download fits under the storage limit.
    nonisolated static func hasRoom(usedBytes: Int, limitMB: Int) -> Bool {
        limitMB <= 0 || usedBytes < limitMB * 1_000_000
    }

    var isCharging: Bool {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let state = UIDevice.current.batteryState
        return state == .charging || state == .full
    }

    struct Waiting: Codable, Sendable {
        let manga: Manga
        let chapters: [Chapter]
    }

    /// New chapters that waited for Wi-Fi or charging; they are queued when both are fine. Kept on disk,
    /// because the check that found them usually ran in the background, long before the app is opened again.
    private(set) var waiting: [Waiting] { didSet { waitingFile?.save(waiting) } }
    private let waitingFile: JSONFileStore<[Waiting]>?

    /// Queues chapters that were waiting, if the conditions are met now. Called when the app becomes active
    /// and when charging starts or Wi-Fi is back.
    /// Chapters read in the meantime, and titles that left the library, are no longer wanted.
    func resumeWaiting(downloads: DownloadManager, library: LibraryStore = .shared, progress: ReadingProgressStore = .shared) {
        guard !waiting.isEmpty else { return }
        let items = waiting.filter { library.entry(for: $0.manga.key) != nil }.map { item in
            Waiting(manga: item.manga, chapters: item.chapters.filter { !progress.isRead(chapterID: $0.id, mangaKey: item.manga.key) })
        }
        waiting = []
        handleNewChapters(items.map { (manga: $0.manga, chapters: $0.chapters) }, downloads: downloads)
    }

    /// Called after every update check with the chapters that are new.
    func handleNewChapters(_ found: [(manga: Manga, chapters: [Chapter])], downloads: DownloadManager, rules: TitleRules = .shared) {
        let items = found.filter { rules[$0.manga.key].downloads(usually: autoDownloadNew) }
        guard !items.isEmpty else { return }
        guard Self.shouldAutoDownload(enabled: true, wifiOnly: wifiOnly, onWiFi: NetworkStatus.shared.isOnUnmeteredNetwork,
                                      chargingOnly: chargingOnly, charging: isCharging) else {
            waiting += items.filter { !$0.chapters.isEmpty }.map { Waiting(manga: $0.manga, chapters: $0.chapters) }
            observeConditions(downloads: downloads)
            return
        }
        for item in items where !item.chapters.isEmpty {
            downloads.enqueue(manga: item.manga, chapters: item.chapters, isAutomatic: true)
        }
    }

    private var observers: [NSObjectProtocol] = []

    private func observeConditions(downloads: DownloadManager) {
        guard observers.isEmpty else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        observers = [UIDevice.batteryStateDidChangeNotification, NetworkStatus.didBecomeUnmetered].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.resumeWaiting(downloads: downloads) }
            }
        }
    }

    /// The next `count` unread chapters after the current one, in reading order.
    nonisolated static func chaptersAhead(of current: Chapter, in chapters: [Chapter], count: Int, skipDuplicates: Bool, isRead: (String) -> Bool) -> [Chapter] {
        var result: [Chapter] = []
        var position = current
        while result.count < count, let next = ChapterNavigator.next(after: position, in: chapters, skipDuplicates: skipDuplicates) {
            if !isRead(next.id) { result.append(next) }
            position = next
        }
        return result
    }

    /// Called when a chapter opens in the reader.
    func saveAhead(manga: Manga, chapter: Chapter, chapters: [Chapter], skipDuplicates: Bool, progress: ReadingProgressStore, downloads: DownloadManager) {
        guard downloadAhead > 0, !progress.isPrivate(manga.key), !wifiOnly || NetworkStatus.shared.isOnUnmeteredNetwork else { return }
        let ahead = Self.chaptersAhead(of: chapter, in: chapters, count: downloadAhead, skipDuplicates: skipDuplicates) {
            progress.isRead(chapterID: $0, mangaKey: manga.key)
        }
        // A chapter that failed is left alone, so it isn't tried again on every chapter.
        let new = ahead.filter { downloads.job(mangaKey: manga.key, chapterID: $0.id) == nil }
        if !new.isEmpty { downloads.enqueue(manga: manga, chapters: new, isAutomatic: true) }
    }

    /// Called when the reader leaves chapters that were read to the end.
    func chaptersFinished(_ chapterIDs: Set<String>, mangaKey: String, downloads: DownloadManager) {
        guard deleteAfterReading else { return }
        for id in chapterIDs where downloads.isDownloaded(mangaKey: mangaKey, chapterID: id) {
            downloads.delete(mangaKey: mangaKey, chapterID: id)
        }
    }
}
