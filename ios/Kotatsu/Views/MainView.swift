import SwiftUI

/// Bottom tabs, mirroring the Android app's main navigation.
struct MainView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager
    @SceneStorage("main.tab") private var tab = MainTab.library
    @State private var importMessage: String?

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
        // "Open in Kotatsu" from the Files app or another app.
        .onOpenURL { url in
            if url.scheme == "kotatsu", url.host == "history" { tab = .history; return }
            guard url.isFileURL else { return }
            importMessage = LocalImport.handle(.success([url]))
            tab = .explore
        }
        .alert("Import", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importMessage ?? "")
        }
    }
}
