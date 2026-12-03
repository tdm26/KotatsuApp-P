import SwiftUI

/// Android's theme settings: light/dark mode and the app's colour.
enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "Same as iPhone"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    static let key = "kotatsu.theme.mode"
}

enum AccentTheme: String, CaseIterable, Identifiable {
    case kotatsu, red, orange, yellow, green, teal, blue, purple, pink

    var id: String { rawValue }
    var title: String { self == .kotatsu ? "Kotatsu blue" : rawValue.capitalized }

    var color: Color {
        switch self {
        case .kotatsu: return Color("AccentColor")
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .teal: return .teal
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        }
    }

    static let key = "kotatsu.theme.accent"
}

/// Settings > Appearance.
struct AppearanceSection: View {
    @AppStorage(ThemeMode.key) private var mode = ThemeMode.system
    @AppStorage(AccentTheme.key) private var accent = AccentTheme.kotatsu

    var body: some View {
        Section("Appearance") {
            Picker("Theme", selection: $mode) {
                ForEach(ThemeMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("Colour", selection: $accent) {
                ForEach(AccentTheme.allCases) { theme in
                    Label {
                        Text(theme.title)
                    } icon: {
                        Image(systemName: "circle.fill").foregroundStyle(theme.color)
                    }
                    .tag(theme)
                }
            }
            .pickerStyle(.navigationLink)
        }
    }
}

/// Applies the chosen theme to the whole app.
struct AppearanceModifier: ViewModifier {
    @AppStorage(ThemeMode.key) private var mode = ThemeMode.system
    @AppStorage(AccentTheme.key) private var accent = AccentTheme.kotatsu

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(mode.colorScheme)
            .tint(accent.color)
    }
}
