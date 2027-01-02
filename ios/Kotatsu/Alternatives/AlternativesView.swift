import SwiftUI

/// Android's "Find alternatives" and "Migrate": searches the other sites you have turned on
/// for the same title, and can move a library entry (with reading progress) to another site.
@MainActor
final class AlternativesViewModel: ObservableObject {
    struct Result: Identifiable, Hashable {
        let manga: Manga
        let sourceName: String
        let score: Double
        /// Filled in after the search, for close matches.
        var chapters: ChapterSummary?
        /// How many chapters it has that the title's own site doesn't.
        var extraChapters = 0
        var id: String { manga.key }
    }

    /// How far a site is with a title, to pick the best one to read or move to.
    struct ChapterSummary: Hashable, Sendable {
        let count: Int
        let latest: Double
        let updatedAt: Date?

        init(_ chapters: [Chapter]) {
            count = chapters.count
            latest = MoveTitlesViewModel.latestNumber(chapters)
            updatedAt = chapters.compactMap(\.publishedAt).max()
        }

        var text: String {
            if count == 0 { return "No chapters" }
            var parts = [latest > 0 ? "Up to chapter \(latest.formatted(.number.grouping(.never)))" : count == 1 ? "1 chapter" : "\(count) chapters"]
            if let updatedAt { parts.append(updatedAt.formatted(date: .abbreviated, time: .omitted)) }
            return parts.joined(separator: " · ")
        }
    }

    @Published private(set) var results: [Result] = []
    @Published private(set) var searched = 0
    @Published private(set) var total = 0
    @Published private(set) var isSearching = false
    @Published private(set) var failedSources = 0

    let manga: Manga
    /// What the title's own site lists; empty when that isn't known.
    private let ownChapters: [Chapter]
    private var chapterLists: [String: [Chapter]] = [:]

    init(manga: Manga, chapters: [Chapter] = []) {
        self.manga = manga
        ownChapters = chapters.filter { ChapterFills.origin(of: $0.id) == nil }
    }

    /// Shows the chapters `result` has and the title's own site doesn't in the title's own list.
    func fillGaps(from result: Result, fills: ChapterFills = .shared) {
        guard let chapters = chapterLists[result.id] else { return }
        fills.set(.init(manga: result.manga, chapters: chapters), for: manga.key)
    }

    func search(registry: SourceRegistry) async {
        guard !isSearching else { return }
        isSearching = true
        results = []
        searched = 0
        failedSources = 0
        let repositories = registry.enabled.filter { $0.source.id != manga.sourceID }
        total = repositories.count
        let title = manga.title
        let batchSize = 6
        for start in stride(from: 0, to: repositories.count, by: batchSize) {
            if Task.isCancelled { break }
            let batch = Array(repositories[start..<min(start + batchSize, repositories.count)])
            await withTaskGroup(of: (String, [Manga]?).self) { group in
                for repository in batch {
                    group.addTask {
                        let found = try? await GlobalSearchViewModel.withTimeout(GlobalSearchViewModel.siteTimeout) { try await repository.searchManga(query: title) }
                        return (repository.source.name, found)
                    }
                }
                for await (sourceName, found) in group {
                    searched += 1
                    guard let found else { failedSources += 1; continue }
                    let matches = found
                        .map { Result(manga: $0, sourceName: sourceName, score: Self.similarity(title, $0.title)) }
                        .filter { $0.score >= 0.5 }
                        .sorted { $0.score > $1.score }
                        .prefix(2)
                    results.append(contentsOf: matches)
                }
            }
            results.sort(by: Self.isBetter)
        }
        isSearching = false
        await compareChapters(registry: registry)
    }

    /// Likest title first, then the site that is furthest along.
    nonisolated static func isBetter(_ a: Result, _ b: Result) -> Bool {
        if a.score != b.score { return a.score > b.score }
        let left = a.chapters?.latest ?? -1, right = b.chapters?.latest ?? -1
        return left == right ? a.sourceName < b.sourceName : left > right
    }

    /// Opens the closest matches, a few at a time, to show how many chapters each site has.
    private func compareChapters(registry: SourceRegistry) async {
        var waiting: [(manga: Manga, repository: MangaRepository)] = []
        let language = registry.repository(for: manga.sourceID)?.source.language
        for result in results.filter({ $0.score >= 0.85 }).prefix(12) {
            if let repository = registry.repository(for: result.manga.sourceID) { waiting.append((result.manga, repository)) }
        }
        await withTaskGroup(of: (Manga, [Chapter]?).self) { group in
            func startNext() {
                guard !waiting.isEmpty else { return }
                let (candidate, repository) = waiting.removeFirst()
                group.addTask {
                    let details = try? await GlobalSearchViewModel.withTimeout(20) { try await repository.mangaDetails(id: candidate.id) }
                    return (candidate, details?.chapters)
                }
            }
            for _ in 0..<4 { startNext() }
            for await (candidate, chapters) in group {
                if let chapters, let index = results.firstIndex(where: { $0.id == candidate.key }) {
                    results[index].chapters = ChapterSummary(chapters)
                    // Chapters in another language wouldn't help.
                    if !ownChapters.isEmpty, registry.repository(for: candidate.sourceID)?.source.language == language {
                        chapterLists[candidate.key] = chapters
                        results[index].extraChapters = ChapterFills.missing(from: ownChapters, in: chapters).count
                    }
                }
                startNext()
            }
        }
        guard !Task.isCancelled else { return }
        results.sort(by: Self.isBetter)
    }

    /// 0...1 likeness of two titles, ignoring case, punctuation and word order.
    nonisolated static func similarity(_ a: String, _ b: String) -> Double {
        let left = normalize(a), right = normalize(b)
        if left.isEmpty || right.isEmpty { return 0 }
        if left.joined(separator: " ") == right.joined(separator: " ") { return 1 }
        let setA = Set(left), setB = Set(right)
        let common = Double(setA.intersection(setB).count)
        let jaccard = common / Double(setA.union(setB).count)
        // A short title fully inside a longer one ("Solo Leveling" / "Solo Leveling: Ragnarok") is close, not equal.
        let containment = common / Double(min(setA.count, setB.count))
        return max(jaccard, containment * 0.8)
    }

    nonisolated static func normalize(_ title: String) -> [String] {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return folded
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// The chapter on the new site that matches the one the user was on, by chapter number.
    nonisolated static func matchingChapter(for chapter: Chapter, in chapters: [Chapter]) -> Chapter? {
        guard let target = number(of: chapter) else { return nil }
        return chapters.first { number(of: $0) == target }
    }

    nonisolated static func number(of chapter: Chapter) -> Double? {
        chapter.chapterNumber.flatMap { Double($0) } ?? SiteClient.chapterNumber(chapter.title).flatMap { Double($0) }
    }

    /// Moves the library entry, reading position and read chapters to `target`, or copies them and keeps the old entry.
    /// Returns a short message for the user.
    func migrate(
        to target: Manga,
        keepingOld: Bool = false,
        registry: SourceRegistry,
        library: LibraryStore,
        progress: ReadingProgressStore
    ) async -> String {
        guard let repository = registry.repository(for: target.sourceID) else { return "That site is not available." }
        let details: MangaDetails
        do {
            details = try await repository.mangaDetails(id: target.id)
        } catch {
            return error.userMessage
        }
        let old = await TitleMover.savedChapters(of: manga)
        if keepingOld {
            let added = "Added from \(registry.sourceName(target.sourceID)). The old one stays in your library."
            let place = TitleMover.copy(manga, from: old, to: details, library: library, progress: progress)
            return place.map { "\(added) Your place there is \($0.displayTitle)." } ?? added
        }
        let hadPlace = progress.progress(for: manga.key) != nil
        var moved = "Moved to \(registry.sourceName(target.sourceID))."
        if let chapter = TitleMover.move(manga, from: old, to: details, library: library, progress: progress) {
            moved += " Your place is kept at \(chapter.displayTitle)."
        } else if hadPlace {
            moved += " Your reading place could not be matched to a chapter there."
        }
        return moved
    }
}

struct AlternativesView: View {
    let manga: Manga
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @StateObject private var viewModel: AlternativesViewModel
    @State private var migrateTarget: Manga?
    @State private var message: String?
    @State private var isMigrating = false
    @ObservedObject private var fills = ChapterFills.shared

    init(manga: Manga, chapters: [Chapter] = []) {
        self.manga = manga
        _viewModel = StateObject(wrappedValue: AlternativesViewModel(manga: manga, chapters: chapters))
    }

    var body: some View {
        List {
            Section {
                if viewModel.isSearching {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Searching \(viewModel.searched) of \(viewModel.total) sites…")
                            .foregroundStyle(.secondary)
                    }
                } else if viewModel.total == 0 {
                    Text("Turn on more sites in Settings › Sites and content › Sources to search them.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Searched \(viewModel.total) sites" + (viewModel.failedSources > 0 ? ", \(viewModel.failedSources) could not be reached." : "."))
                        .foregroundStyle(.secondary)
                }
            }
            if !viewModel.isSearching && viewModel.results.isEmpty && viewModel.total > 0 {
                Section { Text("No other site has this title.").foregroundStyle(.secondary) }
            }
            if !viewModel.results.isEmpty {
                Section {
                    ForEach(viewModel.results) { result in
                        NavigationLink(value: Screen.manga(result.manga)) {
                            MangaRow(manga: result.manga, subtitle: [result.sourceName, result.chapters?.text].compactMap { $0 }.joined(separator: " · "))
                        }
                        .swipeActions {
                            if library.isFavourite(manga) {
                                Button("Move here") { migrateTarget = result.manga }.tint(.blue)
                            }
                        }
                        .contextMenu {
                            if library.isFavourite(manga) {
                                Button {
                                    migrateTarget = result.manga
                                } label: {
                                    Label("Move library entry here", systemImage: "arrow.right.circle")
                                }
                            }
                        }
                        if result.extraChapters > 0 { fillButton(result) }
                    }
                } footer: {
                    if library.isFavourite(manga) {
                        Text("Swipe left or long-press a result to move this title in your library to that site. Your reading place moves with it.")
                    }
                }
            }
        }
        .navigationTitle("Other sites")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isMigrating { ProgressView("Opening the new site…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) }
        }
        .task { if viewModel.results.isEmpty && !viewModel.isSearching { await viewModel.search(registry: registry) } }
        .confirmationDialog(
            "Move \"\(manga.title)\" to \(migrateTarget.map { registry.sourceName($0.sourceID) } ?? "")?",
            isPresented: Binding(get: { migrateTarget != nil }, set: { if !$0 { migrateTarget = nil } }),
            titleVisibility: .visible
        ) {
            Button("Move") { migrate(keepingOld: false) }
            Button("Keep both") { migrate(keepingOld: true) }
        } message: {
            Text("The library entry and your reading place move to the new site. Keep both adds the new site's copy and leaves this one in your library.")
        }
        .alert("Move", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    @ViewBuilder
    private func fillButton(_ result: AlternativesViewModel.Result) -> some View {
        if fills.fill(for: manga.key)?.manga.key == result.manga.key {
            Label("Its chapters fill the gaps in your title", systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            Button {
                viewModel.fillGaps(from: result)
            } label: {
                Label(result.extraChapters == 1 ? "Add the chapter you're missing" : "Add the \(result.extraChapters) chapters you're missing", systemImage: "puzzlepiece")
                    .font(.footnote)
            }
        }
    }

    private func migrate(keepingOld: Bool) {
        guard let target = migrateTarget else { return }
        isMigrating = true
        Task {
            message = await viewModel.migrate(to: target, keepingOld: keepingOld, registry: registry, library: library, progress: progressStore)
            isMigrating = false
        }
    }
}
