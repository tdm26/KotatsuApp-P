import SwiftUI

/// Sites that let a search run into its time limit twice in a row. Looking for a long list of titles leaves them out
/// from then on, or a single dead site would hold up every title.
final class SilentSites: @unchecked Sendable {
    private let lock = NSLock()
    private var misses: [String: Int] = [:]

    func isSilent(_ id: String) -> Bool { lock.withLock { misses[id] ?? 0 } >= 2 }

    func note(_ id: String, answered: Bool) {
        lock.withLock { misses[id] = answered ? nil : (misses[id] ?? 0) + 1 }
    }
}

/// Moves several library titles to other sites at once, for when a site shuts down or falls behind.
@MainActor
final class MoveTitlesViewModel: ObservableObject {
    struct Candidate: Identifiable {
        let details: MangaDetails
        let siteName: String
        let score: Double
        var id: String { details.manga.key }
        var latest: Double { MoveTitlesViewModel.latestNumber(details.chapters) }
    }

    enum State { case waiting, searching, done }

    struct Item: Identifiable {
        let entry: FavouriteEntry
        var state = State.waiting
        var candidates: [Candidate] = []
        /// The chosen copy; nil leaves the title where it is.
        var choice: String?
        var id: String { entry.id }
        var chosen: Candidate? { candidates.first { $0.id == choice } }
    }

    @Published private(set) var items: [Item]
    @Published private(set) var isSearching = false
    @Published private(set) var hasSearched = false

    /// Without a chosen site, only this many sites are searched for each title.
    static let siteLimit = 10

    init(entries: [FavouriteEntry]) {
        items = entries.map { Item(entry: $0) }
    }

    var movable: Int { items.filter { $0.chosen != nil }.count }

    func choose(_ candidate: String?, for itemID: String) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[index].choice = candidate
    }

    /// The enabled sites holding the most library titles come first.
    static func sitesToSearch(enabled: [MangaRepository], library: [FavouriteEntry], only: String?) -> [MangaRepository] {
        if let only { return enabled.filter { $0.source.id == only } }
        let counts = Dictionary(library.map { ($0.manga.sourceID, 1) }, uniquingKeysWith: +)
        let ranked = enabled.enumerated().sorted { left, right in
            let a = counts[left.element.source.id] ?? 0, b = counts[right.element.source.id] ?? 0
            return a == b ? left.offset < right.offset : a > b
        }
        return ranked.map(\.element)
    }

    func search(registry: SourceRegistry, library: LibraryStore, only: String?) async {
        guard !isSearching else { return }
        isSearching = true
        defer { isSearching = false; hasSearched = true }
        let sites = Self.sitesToSearch(enabled: registry.enabled, library: library.entries, only: only)
        let silent = SilentSites()
        for index in items.indices {
            items[index].state = .waiting
            items[index].candidates = []
            items[index].choice = nil
        }
        for index in items.indices {
            if Task.isCancelled { return }
            items[index].state = .searching
            let manga = items[index].entry.manga
            let targets = Array(sites.filter { $0.source.id != manga.sourceID }.prefix(Self.siteLimit))
            let found = await Self.candidates(for: manga, on: targets, silent: silent)
            items[index].candidates = found
            items[index].choice = found.first?.id
            items[index].state = .done
        }
    }

    /// Copies of a title with (nearly) the same name that have chapters, most complete first.
    nonisolated static func candidates(for manga: Manga, on sites: [MangaRepository], silent: SilentSites = SilentSites(),
                                       timeout: Double = GlobalSearchViewModel.siteTimeout) async -> [Candidate] {
        let found = await withTaskGroup(of: Candidate?.self) { group in
            for site in sites where !silent.isSilent(site.source.id) {
                group.addTask {
                    let results: [Manga]
                    do {
                        results = try await GlobalSearchViewModel.withTimeout(timeout) { try await site.searchManga(query: manga.title) }
                        silent.note(site.source.id, answered: true)
                    } catch {
                        if error is GlobalSearchViewModel.SiteTimeout { silent.note(site.source.id, answered: false) }
                        return nil
                    }
                    var best: (manga: Manga, score: Double)?
                    for result in results {
                        let score = AlternativesViewModel.similarity(manga.title, result.title)
                        if score >= 0.9, score > (best?.score ?? 0) { best = (result, score) }
                    }
                    guard let id = best?.manga.id, let score = best?.score,
                          let details = try? await GlobalSearchViewModel.withTimeout(timeout, { try await site.mangaDetails(id: id) }),
                          !details.chapters.isEmpty else { return nil }
                    return Candidate(details: details, siteName: site.source.name, score: score)
                }
            }
            var list: [Candidate] = []
            for await candidate in group { if let candidate { list.append(candidate) } }
            return list
        }
        return ranked(found)
    }

    nonisolated static func ranked(_ candidates: [Candidate]) -> [Candidate] {
        candidates.sorted { a, b in
            let left = latestNumber(a.details.chapters), right = latestNumber(b.details.chapters)
            if left != right { return left > right }
            return a.score == b.score ? a.siteName < b.siteName : a.score > b.score
        }
    }

    nonisolated static func latestNumber(_ chapters: [Chapter]) -> Double {
        chapters.compactMap { $0.chapterNumber.flatMap(Double.init) }.max() ?? Double(chapters.count)
    }

    /// Moves every title with a chosen copy and takes it off the list. Returns a message for the user.
    func moveChosen(library: LibraryStore, progress: ReadingProgressStore) async -> String {
        var chapters: [String: [Chapter]] = [:]
        for item in items where item.chosen != nil { chapters[item.entry.id] = await TitleMover.savedChapters(of: item.entry.manga) }
        // From here on at once, so nothing can be chosen halfway.
        var moved = 0, lostPlace = 0
        for item in items {
            guard let target = item.chosen else { continue }
            let hadPlace = progress.progress(for: item.entry.id) != nil
            let place = TitleMover.move(item.entry.manga, from: chapters[item.entry.id] ?? [], to: target.details, library: library, progress: progress)
            if hadPlace && place == nil { lostPlace += 1 }
            moved += 1
        }
        items.removeAll { $0.chosen != nil }
        var message = "Moved \(counted(moved, "title"))."
        if lostPlace > 0 { message += " The reading place of \(lostPlace) could not be matched, so it stays in History under the old site." }
        return message
    }
}

struct MoveTitlesView: View {
    @StateObject private var viewModel: MoveTitlesViewModel
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @Environment(\.dismiss) private var dismiss
    @State private var site: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var message: String?

    init(entries: [FavouriteEntry]) {
        _viewModel = StateObject(wrappedValue: MoveTitlesViewModel(entries: entries))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Move to", selection: $site) {
                        Text("Best match").tag(String?.none)
                        ForEach(registry.enabled.map(\.source)) { source in
                            Text(source.name).tag(Optional(source.id))
                        }
                    }
                    .disabled(viewModel.isSearching)
                    Button(viewModel.hasSearched ? "Search again" : "Find these titles") { startSearch() }
                        .disabled(viewModel.isSearching || viewModel.items.isEmpty)
                } footer: {
                    Text("Best match looks on up to \(MoveTitlesViewModel.siteLimit) sites you have turned on and picks the copy with the newest chapter. Nothing moves until you tap Move.")
                }
                Section {
                    ForEach(viewModel.items) { item in row(item) }
                }
            }
            .navigationTitle("Move to another site")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move \(viewModel.movable)") {
                        Task { message = await viewModel.moveChosen(library: library, progress: progressStore) }
                    }
                    .disabled(viewModel.isSearching || viewModel.movable == 0)
                }
            }
            .alert("Move", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { if viewModel.items.isEmpty { dismiss() } }
            } message: {
                Text(message ?? "")
            }
            .onDisappear { searchTask?.cancel() }
        }
    }

    private func startSearch() {
        searchTask = Task { await viewModel.search(registry: registry, library: library, only: site) }
    }

    private func row(_ item: MoveTitlesViewModel.Item) -> some View {
        HStack(spacing: 12) {
            CoverImage(url: item.entry.manga.coverURL)
                .frame(width: 44, height: 62)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.entry.manga.title).font(.subheadline.weight(.medium)).lineLimit(2)
                Text("Now on \(registry.sourceName(item.entry.manga.sourceID))").font(.caption).foregroundStyle(.secondary)
                switch item.state {
                case .waiting:
                    EmptyView()
                case .searching:
                    ProgressView()
                case .done where item.candidates.isEmpty:
                    Text("Not found on other sites").font(.caption).foregroundStyle(.orange)
                case .done:
                    Menu {
                        ForEach(item.candidates) { candidate in
                            Button(label(candidate)) { viewModel.choose(candidate.id, for: item.id) }
                        }
                        Button("Don't move") { viewModel.choose(nil, for: item.id) }
                    } label: {
                        Label(item.chosen.map { label($0) } ?? "Don't move", systemImage: "arrow.right.circle").font(.caption)
                    }
                }
            }
        }
    }

    private func label(_ candidate: MoveTitlesViewModel.Candidate) -> String {
        "\(candidate.siteName), up to chapter \(candidate.latest.formatted())"
    }
}
