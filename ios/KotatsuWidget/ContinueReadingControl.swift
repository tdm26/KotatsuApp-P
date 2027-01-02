#if !targetEnvironment(macCatalyst)
import AppIntents
import SwiftUI
import WidgetKit

/// The app has an intent with this name (Kotatsu/Shortcuts/AppShortcuts.swift). It opens the app, so the
/// app's own version is the one that runs.
struct ContinueReadingIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue reading"
    static let openAppWhenRun = true
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult { .result() }
}

/// A button for Control Center, the Lock Screen's corners and the Action button.
@available(iOS 18.0, *)
struct ContinueReadingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ContinueReadingControl") {
            ControlWidgetButton(action: ContinueReadingIntent()) {
                Label("Continue reading", systemImage: "book.fill")
            }
        }
        .displayName("Continue reading")
        .description("Opens the chapter you were reading last.")
    }
}
#endif
