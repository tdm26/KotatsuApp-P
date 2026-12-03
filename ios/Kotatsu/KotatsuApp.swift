import SwiftUI

@main
struct KotatsuApp: App {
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
    @StateObject private var tracker = AniListTracker.shared
    @Environment(\.scenePhase) private var scenePhase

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
                .environmentObject(tracker)
                .appLock(appLock)
                .modifier(AppearanceModifier())
                .task { WidgetBridge.update(progress: progressStore, library: library) }
                .onChange(of: progressStore.entries) { _, _ in
                    WidgetBridge.update(progress: progressStore, library: library)
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background:
                        alerts.schedule()
                    case .active:
                        Task { await alerts.checkIfDue(library: library, registry: registry) }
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
        .backgroundTask(.appRefresh(ChapterAlerts.taskIdentifier)) {
            await ChapterAlerts.shared.schedule()
            await ChapterAlerts.shared.runCheck(library: LibraryStore.shared, registry: SourceRegistry.shared)
        }
    }
}
