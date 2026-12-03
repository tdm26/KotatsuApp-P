import SwiftUI

/// Bottom tabs, mirroring the Android app's main navigation.
struct MainView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager
    @SceneStorage("main.tab") private var tab = MainTab.library

    enum MainTab: String {
        case library, history, explore, downloads, settings
    }

    var body: some View {
        TabView(selection: $tab) {
            LibraryView()
                .tabItem { Label("Library", systemImage: "heart.text.square") }
                .badge(library.totalNewChapters)
                .tag(MainTab.library)
            HistoryView()
                .tabItem { Label("History", systemImage: "clock") }
                .tag(MainTab.history)
            ExploreView()
                .tabItem { Label("Explore", systemImage: "safari") }
                .tag(MainTab.explore)
            DownloadsView()
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle") }
                .badge(downloads.queue.count)
                .tag(MainTab.downloads)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(MainTab.settings)
        }
    }
}
