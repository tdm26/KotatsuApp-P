import SwiftUI

@main
struct KotatsuApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var contentSettings = ContentSettingsStore.shared
    @StateObject private var readerSettings = ReaderSettingsStore.shared
    @StateObject private var progressStore = ReadingProgressStore.shared
    @StateObject private var registry = SourceRegistry.shared
    @StateObject private var library = LibraryStore.shared
    @StateObject private var downloads = DownloadManager.shared
    @StateObject private var bookmarks = BookmarksStore.shared
    @StateObject private var alerts = ChapterAlerts.shared
    @StateObject private var appLock = AppLock.shared
    @StateObject private var stats = ReadingStatsStore.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        CrashReporter.shared.start()
        Onboarding.skipForExistingUsers()
        if PrivateDNS.chosen != .off { PrivateDNS.chosen.apply() }
    }

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(contentSettings)
                .environmentObject(readerSettings)
                .environmentObject(progressStore)
                .environmentObject(registry)
                .environmentObject(library)
                .environmentObject(downloads)
                .environmentObject(bookmarks)
                .environmentObject(alerts)
                .environmentObject(appLock)
                .environmentObject(stats)
                .appLock(appLock)
                .modifier(AppearanceModifier())
                .task { WidgetBridge.update(progress: progressStore, library: library) }
                .task { PhoneSearch.shared.update(library: library, registry: registry, isLocked: appLock.isEnabled) }
                .task { await SiteListUpdater.shared.checkIfDue(registry: registry) }
                .task { await AppUpdates.shared.checkIfDue() }
                .task { progressStore.marksChanged = KomgaRepository.sendMarks }
                .task { await autoSyncLoop() }
                #if DEBUG
                .task { HangWatch.startIfAsked() }
                #endif
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    CrashReporter.shared.markRunning(false)
                    BackgroundSaver.flushAll()
                }
                .onChange(of: progressStore.entries) { _, _ in
                    WidgetBridge.update(progress: progressStore, library: library)
                }
                .onReceive(progressStore.$readChapters) { library.trimNewChapters(read: $0) }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background:
                        CrashReporter.shared.markRunning(false)
                        BackgroundSaver.flushAll()
                        WidgetBridge.update(progress: progressStore, library: library, isLeaving: true)
                        PhoneSearch.shared.update(library: library, registry: registry, isLocked: appLock.isEnabled)
                        QuickActions.update(progress: progressStore, library: library, isLocked: appLock.isEnabled)
                        FolderSync.shared.appIsActive = false
                        alerts.schedule()
                        ReadingReminder.plan()
                        syncFolder()
                    case .active:
                        CrashReporter.shared.markRunning(true)
                        FolderSync.shared.appIsActive = true
                        downloads.resumeAfterInterruption()
                        SmartDownloads.shared.resumeWaiting(downloads: downloads)
                        // Before syncing, so a removal that comes from another device can be undone too.
                        AutoBackup.shared.backUpIfDue(library: library, progress: progressStore, bookmarks: bookmarks, registry: registry)
                        Task {
                            await FolderSync.shared.sync(library: library, progress: progressStore, bookmarks: bookmarks, registry: registry)
                            await alerts.checkIfDue(library: library, registry: registry)
                        }
                        Task { await Tracker.sendPendingEverywhere() }
                        Task { await ServerMarks.shared.sendAll() }
                    default:
                        break
                    }
                }
                .onChange(of: library.totalNewChapters) { _, count in
                    WidgetBridge.update(progress: progressStore, library: library)
                    guard alerts.isEnabled else { return }
                    Task { await alerts.updateBadge(count) }
                }
        }
        .commands { AppCommands() }
        .backgroundTask(.appRefresh(ChapterAlerts.taskIdentifier)) {
            await ChapterAlerts.shared.schedule()
            // The library looks empty then. If the app stayed around like that, it would save the empty library after the unlock.
            if AppPaths.isLocked() { exit(0) }
            await ChapterAlerts.shared.runCheck(library: LibraryStore.shared, registry: SourceRegistry.shared)
            await WidgetBridge.update(progress: .shared, library: .shared)
            BackgroundSaver.flushAll()
        }
    }

    /// Syncs every few minutes while the app is open, so a second device sees changes soon.
    private func autoSyncLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: FolderSync.autoSyncMinutes * 60 * 1_000_000_000)
            let sync = FolderSync.shared
            guard sync.isEnabled, sync.appIsActive else { continue }
            await sync.sync(library: library, progress: progressStore, bookmarks: bookmarks, registry: registry)
        }
    }

    /// Writes this device's sync file while iOS still gives the app a moment in the background.
    private func syncFolder() {
        guard FolderSync.shared.isEnabled else { return }
        let moment = BackgroundMoment("kotatsu-sync")
        Task {
            await FolderSync.shared.sync(library: library, progress: progressStore, bookmarks: bookmarks, registry: registry)
            BackgroundSaver.flushAll()
            moment.end()
        }
    }
}

/// The time iOS gives an app that was just left. iOS closes apps that don't end it when it's up.
@MainActor
private final class BackgroundMoment {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
