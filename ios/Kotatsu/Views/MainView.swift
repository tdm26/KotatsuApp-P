import CoreSpotlight
import SwiftUI

/// Bottom tabs, mirroring the Android app's main navigation. On iPad and Mac the tabs
/// become a sidebar (iOS 18 and later).
struct MainView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var readerSettings: ReaderSettingsStore
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var crashes = CrashReporter.shared
    @SceneStorage("main.tab") private var tab = MainTab.library
    @AppStorage(Onboarding.doneKey) private var onboardingDone = false
    @State private var importMessage: String?
    @State private var showCrashReports = false
    @AppStorage(StartScreen.key) private var startScreen = StartScreen.lastUsed
    @State private var started = false

    enum MainTab: String {
        case library, history, explore, downloads, settings
    }

    var body: some View {
        tabs
            .modifier(UndoBarModifier())
            .onReceive(router.tabs) { tab = $0 }
            // "Open in Kotatsu" from the Files app or another app.
            .onOpenURL { url in
                if url.scheme == "kotatsu", url.host == "history" { tab = .history; return }
                if let route = AppRoute(url: url) { router.pending = route; return }
                guard url.isFileURL else { return }
                importMessage = LocalImport.handle(.success([url]))
                tab = .explore
            }
            .modifier(ComicDrop { files in
                importMessage = LocalImport.handle(.success(files))
                tab = .explore
            })
            // A library title found with the iPhone's search.
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                guard let key = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
                router.pending = .title(key)
            }
            .onChange(of: router.pending) { _, route in
                handle(route)
            }
            .onAppear {
                if !started, let first = startScreen.tab { tab = first }
                started = true
                handle(router.pending)
            }
            .alert("Import", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importMessage ?? "")
            }
            .alert("Kotatsu closed unexpectedly", isPresented: crashPromptBinding) {
                Button("Look at the report") { showCrashReports = true }
                Button("Not now", role: .cancel) { crashes.markSeen() }
            } message: {
                Text("A crash report was saved. You can send it to help get the problem fixed.")
            }
            .sheet(isPresented: $showCrashReports) {
                NavigationStack {
                    CrashReportsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showCrashReports = false }
                            }
                        }
                }
            }
            .fullScreenCover(isPresented: onboardingBinding) {
                OnboardingView { onboardingDone = true }
                    .environmentObject(registry)
                    .environmentObject(readerSettings)
                    .modifier(AppearanceModifier())
            }
    }

    private var crashPromptBinding: Binding<Bool> {
        Binding(get: { crashes.showCrashPrompt && onboardingDone }, set: { if !$0 { crashes.showCrashPrompt = false } })
    }

    private var onboardingBinding: Binding<Bool> {
        Binding(get: { !onboardingDone }, set: { if !$0 { onboardingDone = true } })
    }

    /// Shortcuts: switch to the tab that handles the request. The tab's screen finishes it.
    private func handle(_ route: AppRoute?) {
        guard let route else { return }
        switch route {
        case .continueReading, .read:
            tab = .history
        case .title, .updates:
            tab = .library
        case .search, .link:
            tab = .explore
        case .library:
            tab = .library
            router.pending = nil
        }
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 18.0, macCatalyst 18.0, *) {
            SidebarTabs(tab: $tab)
        } else {
            classicTabs
        }
    }

    private var classicTabs: some View {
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

/// Tabs at the bottom on iPhone, a sidebar on iPad and Mac.
@available(iOS 18.0, macCatalyst 18.0, *)
private struct SidebarTabs: View {
    @Binding var tab: MainView.MainTab
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager

    var body: some View {
        TabView(selection: $tab) {
            Tab("Library", systemImage: "heart.text.square", value: MainView.MainTab.library) {
                LibraryView()
            }
            .badge(library.totalNewChapters)
            Tab("History", systemImage: "clock", value: MainView.MainTab.history) {
                HistoryView()
            }
            Tab("Explore", systemImage: "safari", value: MainView.MainTab.explore) {
                ExploreView()
            }
            Tab("Downloads", systemImage: "arrow.down.circle", value: MainView.MainTab.downloads) {
                DownloadsView()
            }
            .badge(downloads.queue.count)
            Tab("Settings", systemImage: "gearshape", value: MainView.MainTab.settings) {
                SettingsView()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
}
