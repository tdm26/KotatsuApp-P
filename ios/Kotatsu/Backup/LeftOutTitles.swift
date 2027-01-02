import SwiftUI
import UniformTypeIdentifiers

/// A title from a Tachiyomi or Mihon backup whose site isn't in this app, or didn't answer.
struct LeftOutTitle: Codable, Identifiable, Equatable, Sendable {
    /// Its address on the old site, which no other title has.
    let id: String
    let title: String
    let site: String
    var coverURL: URL?
    /// The highest chapter that was read.
    var read = 0
    var categories: [String] = []
    var note = ""
    /// Its entries on tracking services, by the service's id.
    var links: [String: TrackLink] = [:]
}

/// Kept until each title was found somewhere else or taken off the list.
@MainActor
final class LeftOutTitles: ObservableObject {
    static let shared = LeftOutTitles()
    /// Titles from a pasted list, kept the same way.
    static let pasted = LeftOutTitles(filename: "pasted-titles.json")

    @Published private(set) var titles: [LeftOutTitle]
    private let file: JSONFileStore<[LeftOutTitle]>?

    init(filename: String? = "left-out-titles.json") {
        file = filename.map { JSONFileStore(filename: $0) }
        titles = file?.load() ?? []
    }

    /// The last backup's titles count. Ones the library has under the same name are left off.
    func set(_ found: [LeftOutTitle], library: [FavouriteEntry]) {
        let owned = Set(library.map { LibraryStore.titleKey($0.manga.title) }).subtracting([""])
        var seen = Set<String>()
        titles = found.filter { !owned.contains(LibraryStore.titleKey($0.title)) && seen.insert($0.id).inserted }
        file?.save(titles)
    }

    func remove(_ ids: Set<String>) {
        titles.removeAll { ids.contains($0.id) }
        file?.save(titles)
    }

    /// Adds the copy that was found, with the chapters read, categories, note and tracking from the backup.
    static func add(_ title: LeftOutTitle, as details: MangaDetails, library: LibraryStore, progress: ReadingProgressStore) {
        let key = details.manga.key
        let isNew = !library.isFavourite(details.manga)
        ImportListViewModel.add(details, read: title.read, library: library, progress: progress)
        for (index, name) in title.categories.enumerated() {
            let category = library.categories.first { $0.title.caseInsensitiveCompare(name) == .orderedSame } ?? library.createCategory(title: name)
            // A new title starts in the first category, which may not be one of its own.
            library.assign(mangaKeys: [key], to: category.id, exclusive: isNew && index == 0)
        }
        TachiyomiBackup.addExtras(note: title.note, links: title.links, to: key)
    }
}

extension TachiyomiBackup {
    /// What the reader wrote here, and links made here, go first.
    @MainActor
    static func addExtras(note: String, links: [String: TrackLink], to mangaKey: String) {
        if !note.isEmpty, NotesStore.shared.text(for: mangaKey).isEmpty { NotesStore.shared.set(note, for: mangaKey) }
        for tracker in Tracker.all {
            if let link = links[tracker.id] { tracker.takeOver(link, for: mangaKey) }
        }
    }
}

/// Titles that wait to be found on the sites: from a backup, or from a list that was pasted here.
struct LeftOutTitlesView: View {
    private struct Found {
        var candidates: [MoveTitlesViewModel.Candidate]
        /// Nil leaves the title out.
        var choice: String?
        var chosen: MoveTitlesViewModel.Candidate? { candidates.first { $0.id == choice } }
    }

    @ObservedObject private var store: LeftOutTitles
    private let isPasted: Bool
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @State private var found: [String: Found] = [:]
    @State private var work: Task<Void, Never>?
    @State private var done = 0
    @State private var total = 0
    @State private var message: String?
    @State private var asksToClear = false
    @State private var text = ""
    @State private var choosesFile = false
    @FocusState private var isTyping: Bool

    init(isPasted: Bool = false) {
        self.isPasted = isPasted
        _store = ObservedObject(wrappedValue: isPasted ? LeftOutTitles.pasted : LeftOutTitles.shared)
    }

    private var name: String { isPasted ? "Add from a list" : "Left out of your backup" }
    private var chosenCount: Int { store.titles.filter { found[$0.id]?.chosen != nil }.count }

    var body: some View {
        List {
            if isPasted { input }
            Section {
                if store.titles.isEmpty {
                    Text(isPasted ? "Your titles show up here." : "Nothing is left on this list.").foregroundStyle(.secondary)
                } else if work != nil {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Looking for \(min(done + 1, total)) of \(total)…").font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("Stop") { stop() }
                    }
                } else {
                    Button("Find these on my sites") { search() }
                }
            } footer: {
                Text(isPasted ? "The app looks on up to \(ImportListViewModel.siteLimit) sites you have turned on. Nothing is added until you tap Add." : "These titles were in your backup, but their site isn't in this app or didn't answer. The app looks on up to \(ImportListViewModel.siteLimit) sites you have turned on. Nothing is added until you tap Add. Chapters you read, categories, notes and tracking come along.")
            }
            Section {
                ForEach(store.titles) { row($0) }
                    .onDelete { places in store.remove(Set(places.map { store.titles[$0].id })) }
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add \(chosenCount)") { addChosen() }
                    .disabled(work != nil || chosenCount == 0)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { asksToClear = true } label: { Label("Clear list", systemImage: "trash") }
                    .disabled(work != nil || store.titles.isEmpty)
            }
        }
        .onDisappear { stop() }
        .fileImporter(isPresented: $choosesFile, allowedContentTypes: [.plainText, .commaSeparatedText, .tabSeparatedText]) { open($0) }
        .confirmationDialog("Clear this list?", isPresented: $asksToClear, titleVisibility: .visible) {
            Button("Clear list", role: .destructive) { store.remove(Set(store.titles.map(\.id))) }
        } message: {
            Text(isPasted ? "Your library stays as it is." : "Your library stays as it is. Restoring the backup again brings the list back.")
        }
        .alert(name, isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private var input: some View {
        Section {
            TextField("Moon Ledger\nPaper Comets ch. 41", text: $text, axis: .vertical)
                .lineLimit(4...10)
                .focused($isTyping)
                .autocorrectionDisabled()
                .accessibilityLabel("Titles, one per line")
            Button("Use these titles") {
                isTyping = false
                if take(text) { text = "" }
            }
            .disabled(work != nil || text.allSatisfy(\.isWhitespace))
            Button("Choose a file") { choosesFile = true }
                .disabled(work != nil)
        } header: {
            Text("Your list")
        } footer: {
            Text("One title per line. Put \u{201C}ch. 41\u{201D} after a title to mark the chapters up to 41 as read. A file can be plain text, or a spreadsheet saved as CSV with a Title column.")
        }
    }

    private func open(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if let read = PastedTitles.text(from: try Data(contentsOf: url)) { take(read) } else { message = "This file has no text the app can read." }
        } catch {
            message = error.userMessage
        }
    }

    /// Adds what the text names to the list. False when it names nothing.
    @discardableResult
    private func take(_ text: String) -> Bool {
        let named = PastedTitles.parse(text)
        guard !named.isEmpty else {
            message = "No titles were found in this text."
            return false
        }
        // The newest one counts, in case it has a later chapter.
        let ids = Set(named.map(\.id))
        let waiting = named + store.titles.filter { !ids.contains($0.id) }
        store.set(waiting, library: library.entries)
        let owned = waiting.count - store.titles.count
        if owned > 0 { message = "\(counted(owned, "title")) \(owned == 1 ? "is" : "are") in your library already and \(owned == 1 ? "was" : "were") left off." }
        return true
    }

    private func stop() {
        work?.cancel()
        work = nil
    }

    private func search() {
        let enabled = registry.enabled.filter { $0.source.id != LocalRepository.source.id }
        let sites = Array(MoveTitlesViewModel.sitesToSearch(enabled: enabled, library: library.entries, only: nil).prefix(ImportListViewModel.siteLimit))
        let waiting = store.titles.filter { found[$0.id]?.candidates.isEmpty ?? true }
        (done, total) = (0, waiting.count)
        let silent = SilentSites()
        work = Task {
            for title in waiting {
                let candidates = await MoveTitlesViewModel.candidates(for: Manga(id: "", sourceID: "", title: title.title), on: sites, silent: silent)
                if Task.isCancelled { return }
                found[title.id] = Found(candidates: candidates, choice: candidates.first?.id)
                done += 1
            }
            work = nil
        }
    }

    private func addChosen() {
        var added = Set<String>()
        for title in store.titles {
            guard let target = found[title.id]?.chosen else { continue }
            LeftOutTitles.add(title, as: target.details, library: library, progress: progressStore)
            added.insert(title.id)
        }
        store.remove(added)
        message = "Added \(counted(added.count, "title")) to your library."
    }

    private func row(_ title: LeftOutTitle) -> some View {
        HStack(spacing: 12) {
            CoverImage(url: title.coverURL)
                .frame(width: 44, height: 62)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title.title).font(.subheadline.weight(.medium)).lineLimit(2)
                Text((title.site.isEmpty ? "" : title.site + " · ") + (title.read > 0 ? "Read up to chapter \(title.read)" : "Not started"))
                    .font(.caption).foregroundStyle(.secondary)
                if let match = found[title.id] {
                    if match.candidates.isEmpty {
                        Text("Not found on your sites").font(.caption).foregroundStyle(.orange)
                    } else {
                        Menu {
                            ForEach(match.candidates) { candidate in
                                Button(label(candidate)) { found[title.id]?.choice = candidate.id }
                            }
                            Button("Don't add") { found[title.id]?.choice = nil }
                        } label: {
                            Label(match.chosen.map { label($0) } ?? "Don't add", systemImage: match.chosen == nil ? "circle" : "checkmark.circle.fill")
                                .font(.caption)
                        }
                    }
                }
            }
        }
    }

    private func label(_ candidate: MoveTitlesViewModel.Candidate) -> String {
        "\(candidate.siteName), up to chapter \(candidate.latest.formatted())"
    }
}
