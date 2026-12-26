import SwiftUI

/// What to do with one title's new chapters, where it differs from Settings.
struct TitleRule: Codable, Equatable, Sendable {
    enum Download: String, Codable, CaseIterable, Identifiable, Sendable {
        case usual, always, never

        var id: String { rawValue }
        var title: String {
            switch self {
            case .usual: return "As in Settings"
            case .always: return "Always"
            case .never: return "Never"
            }
        }
    }

    var isMuted = false
    var download = Download.usual

    func downloads(usually: Bool) -> Bool {
        switch download {
        case .usual: return usually
        case .always: return true
        case .never: return false
        }
    }
}

@MainActor
final class TitleRules: ObservableObject {
    static let shared = TitleRules()

    /// Only titles that differ from the usual.
    @Published private(set) var rules: [String: TitleRule]
    private let file: JSONFileStore<[String: TitleRule]>?

    /// Pass nil to keep rules in memory only (tests).
    init(filename: String? = "title-rules.json") {
        file = filename.map { JSONFileStore(filename: $0) }
        rules = file?.load() ?? [:]
    }

    subscript(mangaKey: String) -> TitleRule {
        get { rules[mangaKey] ?? TitleRule() }
        set {
            rules[mangaKey] = newValue == TitleRule() ? nil : newValue
            file?.save(rules)
        }
    }

    func move(from oldKey: String, to newKey: String) {
        guard oldKey != newKey, let rule = rules[oldKey] else { return }
        if rules[newKey] == nil { self[newKey] = rule }
        self[oldKey] = TitleRule()
    }
}

/// In a library title's menu: alerts and downloads for this title alone.
struct TitleRulesMenu: View {
    let mangaKey: String
    @ObservedObject private var rules = TitleRules.shared
    @EnvironmentObject private var alerts: ChapterAlerts

    var body: some View {
        Menu {
            Toggle("Notify me", isOn: Binding(
                get: { !rules[mangaKey].isMuted },
                set: { rules[mangaKey].isMuted = !$0 }
            ))
            .disabled(!alerts.isEnabled)
            Picker("Download new chapters", selection: Binding(
                get: { rules[mangaKey].download },
                set: { rules[mangaKey].download = $0 }
            )) {
                ForEach(TitleRule.Download.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
        } label: {
            Label("New chapters", systemImage: rules[mangaKey].isMuted ? "bell.slash" : "bell")
        }
    }
}
