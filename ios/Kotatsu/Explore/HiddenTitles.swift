import SwiftUI

/// Titles, words and genres the reader doesn't want to see while browsing. Searching still finds them,
/// and nothing disappears from the library.
@MainActor
final class HiddenTitles: ObservableObject {
    static let shared = HiddenTitles()

    struct Rules: Codable, Equatable, Sendable {
        /// Hidden titles by `LibraryStore.titleKey`, so the same title is hidden on every site.
        var titles: [String: String] = [:]
        /// Words in a title, or genres.
        var words: [String] = []
        var hidesLibrary = false

        func hides(title: String, tags: [String]) -> Bool {
            if titles[LibraryStore.titleKey(title)] != nil { return true }
            guard !words.isEmpty else { return false }
            let name = " " + Self.plain(title) + " "
            let genres = Set(tags.map(Self.plain))
            return words.contains { word in
                let wanted = Self.plain(word)
                guard !wanted.isEmpty else { return false }
                // Whole words, so "art" doesn't hide "Heart". Chinese and Japanese titles have no spaces between words.
                let inTitle = wanted.allSatisfy(\.isASCII) ? name.contains(" " + wanted + " ") : name.contains(wanted)
                return inTitle || genres.contains(wanted)
            }
        }

        /// Lowercase words with single spaces: "Slice-of Life!" -> "slice of life".
        static func plain(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split { !$0.isLetter && !$0.isNumber }
                .joined(separator: " ")
        }
    }

    @Published private(set) var rules: Rules
    private let file: JSONFileStore<Rules>?

    /// Pass nil to keep nothing on disk (tests).
    init(filename: String? = "hidden-titles.json") {
        file = filename.map { JSONFileStore<Rules>(filename: $0) }
        rules = file?.load() ?? Rules()
    }

    /// What to show of a site's list. `owned` are the keys of library titles.
    func visible(_ items: [Manga], owned: Set<String>) -> [Manga] {
        guard rules != Rules() else { return items }
        return items.filter { manga in
            !(rules.hidesLibrary && owned.contains(manga.key)) && !rules.hides(title: manga.title, tags: manga.tags)
        }
    }

    func hide(_ title: String) {
        let key = LibraryStore.titleKey(title)
        guard !key.isEmpty else { return }
        rules.titles[key] = title
        file?.save(rules)
        UndoCenter.shared.offer("Hidden \(title)") { [weak self] in self?.show(key) }
    }

    func show(_ key: String) {
        rules.titles[key] = nil
        file?.save(rules)
    }

    func addWord(_ text: String) {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = Rules.plain(word)
        guard !plain.isEmpty, !rules.words.contains(where: { Rules.plain($0) == plain }) else { return }
        rules.words.append(word)
        file?.save(rules)
    }

    func removeWord(_ word: String) {
        rules.words.removeAll { $0 == word }
        file?.save(rules)
    }

    func setHidesLibrary(_ on: Bool) {
        rules.hidesLibrary = on
        file?.save(rules)
    }

    /// Adds a backup's titles and words to the ones here.
    func merge(_ other: Rules) {
        rules.titles.merge(other.titles) { mine, _ in mine }
        file?.save(rules)
        other.words.forEach(addWord)
    }
}

/// Settings › Sites and content › Hidden titles.
struct HiddenTitlesView: View {
    @ObservedObject private var hidden = HiddenTitles.shared
    @State private var newWord = ""

    var body: some View {
        List {
            Section {
                Toggle("Hide titles in my library", isOn: Binding(get: { hidden.rules.hidesLibrary }, set: hidden.setHidesLibrary))
            } footer: {
                Text("Hidden titles are left out when you browse a site, in New on your sites and in recommendations. Searching still finds them.")
            }
            Section {
                ForEach(hidden.rules.words, id: \.self) { word in
                    Text(word)
                        .swipeActions { Button("Remove", role: .destructive) { hidden.removeWord(word) } }
                        .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { hidden.removeWord(word) } }
                }
                HStack {
                    TextField("Word or genre, e.g. horror", text: $newWord)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit(add)
                    Button("Add", action: add)
                        .buttonStyle(.borderless)
                        .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Words and genres")
            } footer: {
                Text("Hides titles with this word in their name, and titles of this genre on sites that list genres while browsing. Many sites only show them on the title's own page.")
            }
            Section("Titles") {
                if hidden.rules.titles.isEmpty {
                    Text("Touch and hold a cover while browsing, then tap Hide this title.").foregroundStyle(.secondary)
                }
                ForEach(hidden.rules.titles.sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }, id: \.key) { key, title in
                    HStack {
                        Text(title)
                        Spacer()
                        Button("Show again") { hidden.show(key) }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .navigationTitle("Hidden titles")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add() {
        hidden.addWord(newWord)
        newWord = ""
    }
}

/// A cover while browsing: a heart when it's in the library, and touch and hold to add or hide it.
struct BrowseCell: View {
    let manga: Manga
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        let isSaved = library.isFavourite(manga)
        MangaGridCell(manga: manga)
            .overlay(alignment: .topLeading) {
                if isSaved {
                    Image(systemName: "heart.fill")
                        .font(.caption2)
                        .padding(5)
                        .background(Circle().fill(Color.black.opacity(0.65)))
                        .foregroundStyle(.white)
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHint(isSaved ? "In your library" : "")
            .contextMenu {
                if isSaved {
                    Button("Remove from library", systemImage: "heart.slash", role: .destructive) {
                        UndoCenter.shared.remove([manga.key], from: library)
                    }
                } else {
                    Button("Add to library", systemImage: "heart") { library.add(manga) }
                }
                Button("Hide this title", systemImage: "eye.slash") { HiddenTitles.shared.hide(manga.title) }
            }
    }
}
