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
        }
    }
}
