import SwiftUI

/// What changed in the app, newest first. The same lines are on the release page.
@MainActor
final class WhatsNew: ObservableObject {
    static let shared = WhatsNew()

    let notes: [String]
    /// What came with the update that was just installed, until it's hidden.
    @Published private(set) var added: [String]
    private let defaults: UserDefaults
    private static let key = "kotatsu.whats-new.seen"

    init(defaults: UserDefaults = .standard, notes: [String]? = nil) {
        self.defaults = defaults
        let notes = notes ?? Self.bundled()
        self.notes = notes
        if let seen = defaults.stringArray(forKey: Self.key) {
            added = Self.lines(in: notes, newerThan: seen)
        } else {
            // A first install; everything is new then.
            added = []
            defaults.set(Array(notes.prefix(10)), forKey: Self.key)
        }
    }

    func hide() {
        added = []
        defaults.set(Array(notes.prefix(10)), forKey: Self.key)
    }

    /// Nothing when those lines aren't there any more, rather than the whole history.
    nonisolated static func lines(in notes: [String], newerThan seen: [String]) -> [String] {
        notes.firstIndex(where: seen.contains).map { Array(notes[..<$0]) } ?? []
    }

    private static func bundled() -> [String] {
        guard let file = Bundle.main.url(forResource: "whats-new", withExtension: "txt"), let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return parse(text)
    }

    nonisolated static func parse(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).filter { $0.hasPrefix("- ") }.map { $0.dropFirst(2).trimmingCharacters(in: .whitespaces) }
    }
}

/// In the library, the first time after an update.
struct WhatsNewBanner: View {
    @ObservedObject var news: WhatsNew

    var body: some View {
        if !news.added.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("The app was updated", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                ForEach(news.added.prefix(3), id: \.self) { note in
                    Text("• " + note).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                }
                if news.added.count > 3 {
                    Text("\(news.added.count - 3) more in Settings › Updates, help and about › What's new").font(.footnote).foregroundStyle(.secondary)
                }
                Button("Hide") { news.hide() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
        }
    }
}

/// Everything that changed, to look something up.
struct WhatsNewView: View {
    @ObservedObject var news = WhatsNew.shared
    @State private var query = ""

    var body: some View {
        let found = query.isEmpty ? news.notes : news.notes.filter { $0.localizedCaseInsensitiveContains(query) }
        List(Array(found.enumerated()), id: \.offset) { Text($0.element).font(.subheadline) }
            .overlay { if found.isEmpty { ContentUnavailableView.search(text: query) } }
            .searchable(text: $query, prompt: "Find a change")
            .navigationTitle("What's new")
            .navigationBarTitleDisplayMode(.inline)
    }
}
