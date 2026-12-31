import SwiftUI

extension MainView.MainTab: CaseIterable, Identifiable {
    static let allCases: [Self] = [.library, .history, .explore, .downloads, .settings]

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var systemImage: String {
        switch self {
        case .library: return "heart.text.square"
        case .history: return "clock"
        case .explore: return "safari"
        case .downloads: return "arrow.down.circle"
        case .settings: return "gearshape"
        }
    }

    @MainActor @ViewBuilder
    var screen: some View {
        switch self {
        case .library: LibraryView()
        case .history: HistoryView()
        case .explore: ExploreView()
        case .downloads: DownloadsView()
        case .settings: SettingsView()
        }
    }
}

/// The order of the tabs and which of them are left out. Saved as "explore,library,-history,…".
struct TabChoice: RawRepresentable, Equatable {
    static let key = "kotatsu.theme.tabs"

    var order: [MainView.MainTab]
    private(set) var hidden: Set<MainView.MainTab>

    init(rawValue: String) {
        order = []
        hidden = []
        for part in rawValue.split(separator: ",") {
            let isHidden = part.hasPrefix("-")
            guard let tab = MainView.MainTab(rawValue: String(isHidden ? part.dropFirst() : part)), !order.contains(tab) else { continue }
            order.append(tab)
            if isHidden, tab != .settings { hidden.insert(tab) }
        }
        let missing = MainView.MainTab.allCases.filter { !order.contains($0) }
        order += missing
        // Something to read from has to stay.
        if order.allSatisfy({ $0 == .settings || hidden.contains($0) }) { hidden.remove(.library) }
    }

    init() { self.init(rawValue: "") }

    var rawValue: String { order.map { (hidden.contains($0) ? "-" : "") + $0.rawValue }.joined(separator: ",") }

    /// A tab that was left out still shows while something opened it, such as a shortcut or a widget.
    func shown(with current: MainView.MainTab) -> [MainView.MainTab] { order.filter { !hidden.contains($0) || $0 == current } }

    /// Settings always stays, or there would be no way back, and so does one more.
    func canHide(_ tab: MainView.MainTab) -> Bool {
        tab != .settings && order.contains { $0 != tab && $0 != .settings && !hidden.contains($0) }
    }

    mutating func setShown(_ isShown: Bool, _ tab: MainView.MainTab) {
        if isShown { hidden.remove(tab) } else if canHide(tab) { hidden.insert(tab) }
    }
}

/// Settings › Appearance › Tabs.
struct TabChoiceView: View {
    @AppStorage(TabChoice.key) private var saved = TabChoice()
    /// The tabs change when this page closes, not under the finger.
    @State private var choice: TabChoice?

    private var current: TabChoice { choice ?? saved }

    var body: some View {
        List {
            Section {
                ForEach(current.order) { tab in
                    Toggle(isOn: Binding(get: { !current.hidden.contains(tab) }, set: { isShown in
                        var new = current
                        new.setShown(isShown, tab)
                        choice = new
                    })) {
                        Label(tab.title, systemImage: tab.systemImage)
                    }
                    .disabled(!current.hidden.contains(tab) && !current.canHide(tab))
                }
                .onMove { from, to in
                    var new = current
                    new.order.move(fromOffsets: from, toOffset: to)
                    choice = new
                }
            } footer: {
                Text("Drag to change the order. A tab that's turned off still opens when something needs it, such as a widget or a shortcut.")
            }
            if current != TabChoice() {
                Button("Use the usual tabs") { choice = TabChoice() }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Tabs")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { if let choice, choice != saved { saved = choice } }
    }
}
