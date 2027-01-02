import SwiftUI

/// Finds the titles on a tracking service's list on the sites that are turned on, and adds them to the library.
@MainActor
final class ImportListViewModel: ObservableObject {
    typealias Candidate = MoveTitlesViewModel.Candidate

    struct Item: Identifiable {
        enum State: Equatable { case waiting, searching, done }

        let entry: TrackListEntry
        var state = State.waiting
        var candidates: [Candidate] = []
        /// The copy to add; nil leaves the title out.
        var choice: String?
        var id: Int { entry.media.id }
        var chosen: Candidate? { candidates.first { $0.id == choice } }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isSearching = false
    @Published private(set) var progressText: String?
    @Published private(set) var errorMessage: String?
    @Published var status = TrackStatus.current

    /// Every title is looked for on this many sites.
    static let siteLimit = 6

    private let tracker: Tracker

    init(tracker: Tracker) { self.tracker = tracker }

    var shown: [Item] { items.filter { $0.entry.status == status || status == .current && $0.entry.status == .repeating } }
    var chosenCount: Int { items.filter { $0.chosen != nil }.count }

    func count(_ status: TrackStatus) -> Int { items.filter { $0.entry.status == status }.count }

    func load(library: LibraryStore) async {
        guard items.isEmpty, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let list = try await tracker.list()
            let linked = Set(tracker.links.values.map(\.mediaID))
            items = Self.missing(list, linked: linked, library: library.entries).map { Item(entry: $0) }
        } catch {
            if !Task.isCancelled { errorMessage = error.userMessage }
        }
    }

    /// The titles that aren't in the library yet, whatever name it has them under. Novels can't be read here.
    static func missing(_ list: [TrackListEntry], linked: Set<Int>, library: [FavouriteEntry]) -> [TrackListEntry] {
        let owned = Set(library.map { LibraryStore.titleKey($0.manga.title) })
        var seen = linked
        return list.filter { entry in
            let names = Set(names(of: entry.media).map(LibraryStore.titleKey)).subtracting([""])
            return !entry.media.isNovel && names.isDisjoint(with: owned) && seen.insert(entry.media.id).inserted
        }
    }

    /// The names to look for, without repeats.
    nonisolated static func names(of media: TrackMedia) -> [String] {
        var seen = Set<String>()
        return ([media.title] + media.otherTitles).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    func search(registry: SourceRegistry, library: LibraryStore) async {
        guard !isSearching else { return }
        isSearching = true
        defer { isSearching = false; progressText = nil }
        let enabled = registry.enabled.filter { $0.source.id != LocalRepository.source.id }
        let sites = Array(MoveTitlesViewModel.sitesToSearch(enabled: enabled, library: library.entries, only: nil).prefix(Self.siteLimit))
        let silent = SilentSites()
        let waiting = shown.filter { $0.state != .done || $0.candidates.isEmpty }.map(\.id)
        for (offset, id) in waiting.enumerated() {
            guard let index = items.firstIndex(where: { $0.id == id }) else { continue }
            progressText = "Looking for \(offset + 1) of \(waiting.count)…"
            items[index].state = .searching
            var found: [Candidate] = []
            // Sites often use the English name while the list has the Japanese one, or the other way round.
            for name in Self.names(of: items[index].entry.media).prefix(3) where found.isEmpty && !Task.isCancelled {
                found = await MoveTitlesViewModel.candidates(for: Manga(id: "", sourceID: "", title: name), on: sites, silent: silent)
            }
            guard !Task.isCancelled else {
                items[index].state = .waiting
                return
            }
            items[index].candidates = found
            items[index].choice = found.first?.id
            items[index].state = .done
        }
    }

    func choose(_ candidate: String?, for id: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].choice = candidate
    }

    /// Adds the chosen titles with what was read and links them. Returns a message for the user.
    func addChosen(library: LibraryStore, progress: ReadingProgressStore) -> String {
        var added = 0
        for item in items {
            guard let target = item.chosen else { continue }
            Self.add(target.details, read: item.entry.progress, library: library, progress: progress)
            tracker.adopt(item.entry, for: target.details.manga.key)
            added += 1
        }
        items.removeAll { $0.chosen != nil }
        return "Added \(counted(added, "title")) to your library, with the chapters you've read."
    }

    /// Adds a title with everything up to chapter `read` marked as read, so Continue goes to the one after.
    static func add(_ details: MangaDetails, read: Int, library: LibraryStore, progress: ReadingProgressStore) {
        if !library.isFavourite(details.manga) { library.add(details.manga, chapters: details.chapters) }
        guard read > 0, progress.progress(for: details.manga.key) == nil else { return }
        progress.markRead(upTo: read, of: details.manga, chapters: details.chapters)
    }
}

extension ReadingProgressStore {
    /// Marks every chapter up to a number as read and moves the place there, unless it's further on already.
    func markRead(upTo read: Int, of manga: Manga, chapters: [Chapter], now: Date = Date()) {
        // "12 read" includes 12.5: an extra comes with its chapter.
        let done = chapters.filter { AlternativesViewModel.number(of: $0).map { $0 < Double(read) + 1 } ?? false }
        guard let last = done.max(by: { (AlternativesViewModel.number(of: $0) ?? 0) < (AlternativesViewModel.number(of: $1) ?? 0) }) else { return }
        setRead(true, chapterIDs: done.map(\.id), mangaKey: manga.key)
        if let place = progress(for: manga.key), let number = AlternativesViewModel.number(of: place.chapter), number >= Double(read) + 1 { return }
        save(manga: manga, chapter: last, pageIndex: 0, pageCount: 1, now: now)
    }
}

struct ImportListView: View {
    @ObservedObject var tracker: Tracker
    @StateObject private var viewModel: ImportListViewModel
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @State private var work: Task<Void, Never>?
    @State private var message: String?

    init(tracker: Tracker) {
        self.tracker = tracker
        _viewModel = StateObject(wrappedValue: ImportListViewModel(tracker: tracker))
    }

    var body: some View {
        List {
            Section {
                if viewModel.isLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Getting your list from \(tracker.name)…").foregroundStyle(.secondary)
                    }
                } else if let error = viewModel.errorMessage {
                    Label(error, systemImage: "wifi.exclamationmark").foregroundStyle(.secondary)
                    Button("Try again") { work = Task { await viewModel.load(library: library) } }
                } else if viewModel.items.isEmpty {
                    Text("Everything on your \(tracker.name) list is in your library.").foregroundStyle(.secondary)
                } else {
                    Picker("List", selection: $viewModel.status) {
                        ForEach(TrackStatus.allCases.filter { $0 != .repeating }) { status in
                            Text("\(status.title) (\(viewModel.count(status)))").tag(status)
                        }
                    }
                    .disabled(viewModel.isSearching)
                    Button("Find these on my sites") {
                        work = Task { await viewModel.search(registry: registry, library: library) }
                    }
                    .disabled(viewModel.isSearching || viewModel.shown.isEmpty)
                    if let text = viewModel.progressText {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(text).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("Looks on up to \(ImportListViewModel.siteLimit) sites you have turned on. Nothing is added until you tap Add, and nothing changes on \(tracker.name).")
            }
            Section {
                ForEach(viewModel.shown) { row($0) }
            }
        }
        .navigationTitle("Add from \(tracker.name)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add \(viewModel.chosenCount)") {
                    message = viewModel.addChosen(library: library, progress: progressStore)
                }
                .disabled(viewModel.isSearching || viewModel.chosenCount == 0)
            }
        }
        .task { await viewModel.load(library: library) }
        .onDisappear { work?.cancel() }
        .alert(tracker.name, isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func row(_ item: ImportListViewModel.Item) -> some View {
        HStack(spacing: 12) {
            CoverImage(url: item.entry.media.coverURL)
                .frame(width: 44, height: 62)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.entry.media.title).font(.subheadline.weight(.medium)).lineLimit(2)
                Text(item.entry.progress > 0 ? "Read up to chapter \(item.entry.progress)" : "Not started")
                    .font(.caption).foregroundStyle(.secondary)
                switch item.state {
                case .waiting:
                    EmptyView()
                case .searching:
                    ProgressView()
                case .done where item.candidates.isEmpty:
                    Text("Not found on your sites").font(.caption).foregroundStyle(.orange)
                case .done:
                    Menu {
                        ForEach(item.candidates) { candidate in
                            Button(label(candidate)) { viewModel.choose(candidate.id, for: item.id) }
                        }
                        Button("Don't add") { viewModel.choose(nil, for: item.id) }
                    } label: {
                        Label(item.chosen.map { label($0) } ?? "Don't add", systemImage: item.chosen == nil ? "circle" : "checkmark.circle.fill")
                            .font(.caption)
                    }
                }
            }
        }
    }

    private func label(_ candidate: MoveTitlesViewModel.Candidate) -> String {
        "\(candidate.siteName), up to chapter \(candidate.latest.formatted())"
    }
}
