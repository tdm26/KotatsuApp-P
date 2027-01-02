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
        let previous = defaults.double(forKey: lastRunKey)
        defaults.set(Date().timeIntervalSince1970, forKey: lastRunKey)
        let found = await library.checkForUpdates(using: registry, isAutomatic: true, since: Date(timeIntervalSinceNow: 60 - TimeInterval(intervalHours * 3600)))
        // iOS ended it early, or there was no connection: the next check goes on with the titles that are left.
        if Task.isCancelled || NetworkStatus.shared.isOffline { defaults.set(previous, forKey: lastRunKey) }
        let hidden = PrivateCategories.shared.titles(in: library.entries)
        await notify(found.filter { !hidden.contains($0.manga.key) && !TitleRules.shared[$0.manga.key].isMuted }.map { ($0.manga, $0.chapters) })
        await updateBadge(library.totalNewChapters)
    }

    /// Called when the app comes to the foreground.
    func checkIfDue(library: LibraryStore, registry: SourceRegistry) async {
        guard isEnabled, isDue(), !library.entries.isEmpty, !NetworkStatus.shared.isOffline else { return }
        await runCheck(library: library, registry: registry)
    }

    static func notificationText(title: String, newChapters: Int) -> String {
        newChapters == 1 ? "1 new chapter of \(title)" : "\(newChapters) new chapters of \(title)"
    }

    private func notify(_ items: [(Manga, [Chapter])]) async {
        guard isEnabled, !items.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        for (found, chapters) in items.prefix(20) {
            let manga = PersonalLooks.shared.apply(found)
            let content = UNMutableNotificationContent()
            content.title = manga.title
            content.body = Self.notificationText(title: manga.title, newChapters: chapters.count)
            content.sound = .default
            content.threadIdentifier = "new-chapters"
            content.userInfo = ["mangaKey": manga.key, "chapters": Array(chapters.prefix(200).map(\.id))]
            content.categoryIdentifier = Self.category
            if let cover = await Self.coverAttachment(manga.coverURL) { content.attachments = [cover] }
            let request = UNNotificationRequest(identifier: "chapters-\(manga.key)-\(Date().timeIntervalSince1970)", content: content, trigger: nil)
            try? await center.add(request)
        }
    }

    nonisolated static let category = "new-chapters"
    nonisolated static let readAction = "read"
    nonisolated static let markReadAction = "mark-read"
    nonisolated static let downloadAction = "download"

    /// Where a tapped notification leads: its Read button to the chapter, the rest to the title's page.
    nonisolated static func route(action: String, userInfo: [AnyHashable: Any]) -> AppRoute? {
        guard action != UNNotificationDismissActionIdentifier, let key = userInfo["mangaKey"] as? String,
              action != markReadAction, action != downloadAction else { return nil }
        return action == readAction ? .read(key) : .title(key)
    }

    /// The buttons of a notification that don't open the app.
    static func perform(_ action: String, mangaKey: String, chapterIDs: [String], library: LibraryStore = .shared,
                        progress: ReadingProgressStore = .shared, downloads: DownloadManager = .shared, feed: UpdatesFeed = .shared) {
        switch action {
        case markReadAction:
            progress.setRead(true, chapterIDs: chapterIDs, mangaKey: mangaKey)
            // The app's screens usually do this, but there may be none now.
            library.trimNewChapters(read: progress.readChapters)
        case downloadAction:
            let wanted = Set(chapterIDs)
            // The feed has the newest first.
            let items = feed.items.filter { $0.manga.key == mangaKey && wanted.contains($0.chapter.id) }.reversed()
            if let manga = items.first?.manga { downloads.enqueue(manga: manga, chapters: items.map(\.chapter)) }
        default:
            break
        }
    }

    nonisolated static func registerActions() {
        let read = UNNotificationAction(identifier: readAction, title: "Read", options: [.foreground])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: category, actions: [
                read,
                UNNotificationAction(identifier: markReadAction, title: "Mark as read"),
                UNNotificationAction(identifier: downloadAction, title: "Download")
            ], intentIdentifiers: [])
        ])
    }

    /// The cover as a small picture beside the text. Skipped when it takes long, background time is short.
    private static func coverAttachment(_ url: URL?) async -> UNNotificationAttachment? {
        guard let url else { return nil }
        let data = try? await GlobalSearchViewModel.withTimeout(5) {
            try await ImageLoader.shared.image(for: url, maxWidth: 600).jpegData(compressionQuality: 0.8)
        }
        guard let data else { return nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        do {
            try data.write(to: file)
            // iOS moves the file to its own storage.
            return try UNNotificationAttachment(identifier: "cover", url: file)
        } catch {
            return nil
        }
    }

    func updateBadge(_ count: Int) async {
        try? await UNUserNotificationCenter.current().setBadgeCount(count)
    }
}
