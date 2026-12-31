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
    case kotatsu, red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown

    var id: String { rawValue }
    var title: String { self == .kotatsu ? "Kotatsu blue" : rawValue.capitalized }

    var color: Color {
        switch self {
        case .kotatsu: return Color("AccentColor")
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .mint: return .mint
        case .teal: return .teal
        case .cyan: return .cyan
        case .indigo: return .indigo
        case .brown: return .brown
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        }
    }

    static let key = "kotatsu.theme.accent"
}

enum PureBlack {
    static let key = "kotatsu.theme.pure-black"

    /// Black bars and window behind the app, for OLED screens. iOS dark mode already uses
    /// true black for screen backgrounds; this also turns the tab and navigation bars black.
    @MainActor
    static func applyBars(_ enabled: Bool) {
        let tab = UITabBarAppearance()
        let nav = UINavigationBarAppearance()
        if enabled {
            tab.configureWithOpaqueBackground()
            tab.backgroundColor = .black
            nav.configureWithOpaqueBackground()
            nav.backgroundColor = .black
            nav.titleTextAttributes = [.foregroundColor: UIColor.white]
            nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        } else {
            tab.configureWithDefaultBackground()
            nav.configureWithDefaultBackground()
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = enabled ? nav : nil
        UINavigationBar.appearance().compactAppearance = nav
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.backgroundColor = enabled ? .black : nil
                // Appearance proxies only reach new bars; re-add the root view to refresh them.
                if let root = window.rootViewController {
                    window.rootViewController = nil
                    window.rootViewController = root
                }
            }
        }
    }
}

/// Settings > Appearance.
struct AppearanceSection: View {
    @AppStorage(ThemeMode.key) private var mode = ThemeMode.system
    @AppStorage(AccentTheme.key) private var accent = AccentTheme.kotatsu
    @AppStorage(PureBlack.key) private var pureBlack = false
    @AppStorage(StartScreen.key) private var start = StartScreen.lastUsed
    @AppStorage(CoverBackdrop.isOnKey) private var coverBackdrop = true

    var body: some View {
        Section("Appearance") {
            Picker("Theme", selection: $mode) {
                ForEach(ThemeMode.allCases) { Text($0.title).tag($0) }
            }
            .disabled(pureBlack)
            Toggle("Pure black (AMOLED)", isOn: $pureBlack)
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
            Toggle("Cover colours on title pages", isOn: $coverBackdrop)
            AppIconPicker()
        }
        Section {
            Picker("Open the app on", selection: $start) {
                ForEach(StartScreen.allCases) { Text($0.title).tag($0) }
            }
            NavigationLink("Tabs") { TabChoiceView() }
        }
    }
}

/// The tab the app opens on, also when the iPhone had closed it in the background.
enum StartScreen: String, CaseIterable, Identifiable {
    case lastUsed, library, history, explore, downloads

    var id: String { rawValue }
    var title: String { self == .lastUsed ? "Last used" : rawValue.capitalized }
    var tab: MainView.MainTab? { MainView.MainTab(rawValue: rawValue) }

    static let key = "kotatsu.theme.start-screen"
}

/// Applies the chosen theme to the whole app.
struct AppearanceModifier: ViewModifier {
    @AppStorage(ThemeMode.key) private var mode = ThemeMode.system
    @AppStorage(AccentTheme.key) private var accent = AccentTheme.kotatsu
    @AppStorage(PureBlack.key) private var pureBlack = false

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(pureBlack ? .dark : mode.colorScheme)
            .tint(accent.color)
            .onAppear { if pureBlack { PureBlack.applyBars(true) } }
            .onChange(of: pureBlack) { _, value in PureBlack.applyBars(value) }
    }
}
