import SwiftUI

/// The menu bar on a Mac, and what shows on an iPad while Command is held.
struct AppCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { AppRouter.shared.tabs.send(.settings) }.keyboardShortcut(",")
        }
        CommandMenu("Go") {
            Button("Library") { AppRouter.shared.tabs.send(.library) }.keyboardShortcut("1")
            Button("History") { AppRouter.shared.tabs.send(.history) }.keyboardShortcut("2")
            Button("Explore") { AppRouter.shared.tabs.send(.explore) }.keyboardShortcut("3")
            Button("Downloads") { AppRouter.shared.tabs.send(.downloads) }.keyboardShortcut("4")
            Divider()
            Button("Check for New Chapters") {
                Task { await LibraryStore.shared.checkForUpdates(using: SourceRegistry.shared) }
            }
            .keyboardShortcut("r")
        }
    }
}
