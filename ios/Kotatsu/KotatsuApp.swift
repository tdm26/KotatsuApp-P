import SwiftUI

@main
struct KotatsuApp: App {
    private let repository = MangaDexRepository()

    var body: some Scene {
        WindowGroup {
            ContentView(repository: repository)
        }
    }
}
