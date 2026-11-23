import SwiftUI

@main
struct KotatsuApp: App {
    @StateObject private var contentSettings = ContentSettingsStore.shared
    @StateObject private var progressStore = ReadingProgressStore.shared
    private let repository = MangaDexRepository(settingsDefaults: .standard)

    var body: some Scene {
        WindowGroup {
            ContentView(
                repository: repository,
                progressStore: progressStore,
                contentSettings: contentSettings
            )
        }
    }
}
