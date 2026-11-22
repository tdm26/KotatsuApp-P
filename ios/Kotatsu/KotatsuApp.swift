import SwiftUI

@main
struct KotatsuApp: App {
    private let repository = MangaDexRepository()
    private let progressStore = ReadingProgressStore.shared

    var body: some Scene {
        WindowGroup {
            ContentView(repository: repository, progressStore: progressStore)
        }
    }
}
