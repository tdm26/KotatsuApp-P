import Foundation
import Network

/// Whether the phone is on Wi-Fi (or another connection that isn't mobile data).
final class NetworkStatus: @unchecked Sendable {
    static let shared = NetworkStatus()

    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var path: NWPath?

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            self?.lock.lock()
            self?.path = path
            self?.lock.unlock()
        }
        monitor.start(queue: DispatchQueue(label: "kotatsu.network-status"))
    }

    /// Connected, and not on mobile data or a hotspot marked as limited.
    var isOnUnmeteredNetwork: Bool {
        lock.lock(); defer { lock.unlock() }
        guard let path, path.status == .satisfied else { return false }
        return !path.isExpensive && !path.isConstrained
    }
}

/// Android's download settings: download new chapters automatically, and delete chapters
/// once they are read.
@MainActor
final class SmartDownloads: ObservableObject {
    static let shared = SmartDownloads()

    private let defaults: UserDefaults
    private enum Keys {
        static let auto = "kotatsu.downloads.auto-new"
        static let wifi = "kotatsu.downloads.wifi-only"
        static let delete = "kotatsu.downloads.delete-read"
    }

    /// Download new chapters of library titles when an update check finds them.
    @Published var autoDownloadNew: Bool { didSet { defaults.set(autoDownloadNew, forKey: Keys.auto) } }
    @Published var wifiOnly: Bool { didSet { defaults.set(wifiOnly, forKey: Keys.wifi) } }
    /// Remove a downloaded chapter after it has been read to the end.
    @Published var deleteAfterReading: Bool { didSet { defaults.set(deleteAfterReading, forKey: Keys.delete) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoDownloadNew = defaults.bool(forKey: Keys.auto)
        wifiOnly = defaults.object(forKey: Keys.wifi) as? Bool ?? true
        deleteAfterReading = defaults.bool(forKey: Keys.delete)
    }

    nonisolated static func shouldAutoDownload(enabled: Bool, wifiOnly: Bool, onWiFi: Bool) -> Bool {
        enabled && (!wifiOnly || onWiFi)
    }

    /// Called after every update check with the chapters that are new.
    func handleNewChapters(_ items: [(manga: Manga, chapters: [Chapter])], downloads: DownloadManager) {
        guard Self.shouldAutoDownload(enabled: autoDownloadNew, wifiOnly: wifiOnly, onWiFi: NetworkStatus.shared.isOnUnmeteredNetwork) else { return }
        for item in items where !item.chapters.isEmpty {
            downloads.enqueue(manga: item.manga, chapters: item.chapters)
        }
    }

    /// Called when the reader leaves chapters that were read to the end.
    func chaptersFinished(_ chapterIDs: Set<String>, mangaKey: String, downloads: DownloadManager) {
        guard deleteAfterReading else { return }
        for id in chapterIDs where downloads.isDownloaded(mangaKey: mangaKey, chapterID: id) {
            downloads.delete(mangaKey: mangaKey, chapterID: id)
        }
    }
}
