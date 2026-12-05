import BackgroundTasks
import Foundation
import UserNotifications

/// New chapter alerts, like Android's background "Check for new chapters" with notifications.
/// iOS decides when background checks actually run (usually a few times a day when the phone
/// is idle), so the app also checks when it is opened.
@MainActor
final class ChapterAlerts: ObservableObject {
    static let shared = ChapterAlerts()
    static let taskIdentifier = "org.koitharu.kotatsu.ios.check-updates"

    private let defaults: UserDefaults
    private let enabledKey = "kotatsu.chapter-alerts.enabled"
    private let intervalKey = "kotatsu.chapter-alerts.interval-hours"
    private let lastRunKey = "kotatsu.chapter-alerts.last-run"

    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: enabledKey)
            if isEnabled { Task { await requestPermission() }; schedule() } else { cancel() }
        }
    }

    /// Minimum hours between checks.
    @Published var intervalHours: Int {
        didSet { defaults.set(intervalHours, forKey: intervalKey); if isEnabled { schedule() } }
    }

    @Published private(set) var permissionDenied = false

    var lastRun: Date? {
        let value = defaults.double(forKey: lastRunKey)
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    static let intervals = [1, 3, 6, 12, 24]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: enabledKey)
        let saved = defaults.integer(forKey: intervalKey)
        intervalHours = saved > 0 ? saved : 6
    }

    func requestPermission() async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        permissionDenied = !granted
    }

    /// Asks iOS to wake the app for the next check.
    func schedule() {
        guard isEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(intervalHours * 3600))
        try? BGTaskScheduler.shared.submit(request)
    }

    func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
    }

    /// True when enough time passed since the last check to run another one.
    func isDue(now: Date = Date()) -> Bool {
        guard let lastRun else { return true }
        return now.timeIntervalSince(lastRun) >= TimeInterval(intervalHours * 3600) - 60
    }

    /// Runs a check and posts one notification per title with new chapters.
    func runCheck(library: LibraryStore, registry: SourceRegistry) async {
        defaults.set(Date().timeIntervalSince1970, forKey: lastRunKey)
        let found = await library.checkForUpdates(using: registry)
        await notify(found.map { ($0.manga, $0.newChapters) })
        await updateBadge(library.totalNewChapters)
    }

    /// Called when the app comes to the foreground.
    func checkIfDue(library: LibraryStore, registry: SourceRegistry) async {
        guard isEnabled, isDue(), !library.entries.isEmpty else { return }
        await runCheck(library: library, registry: registry)
    }

    static func notificationText(title: String, newChapters: Int) -> String {
        newChapters == 1 ? "1 new chapter of \(title)" : "\(newChapters) new chapters of \(title)"
    }

    private func notify(_ items: [(Manga, Int)]) async {
        guard isEnabled, !items.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        for (manga, count) in items.prefix(20) {
            let content = UNMutableNotificationContent()
            content.title = manga.title
            content.body = Self.notificationText(title: manga.title, newChapters: count)
            content.sound = .default
            content.threadIdentifier = "new-chapters"
            content.userInfo = ["mangaKey": manga.key]
            let request = UNNotificationRequest(identifier: "chapters-\(manga.key)-\(Date().timeIntervalSince1970)", content: content, trigger: nil)
            try? await center.add(request)
        }
    }

    func updateBadge(_ count: Int) async {
        try? await UNUserNotificationCenter.current().setBadgeCount(count)
    }
}
