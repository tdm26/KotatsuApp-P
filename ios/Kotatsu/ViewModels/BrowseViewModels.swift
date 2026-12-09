import Foundation

/// One source's catalogue: browse with a sort order, or search, with paging.
@MainActor
final class SearchViewModel: ObservableObject {
    @Published private(set) var query = ""
    @Published private(set) var results: [Manga] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var hasLoaded = false
    @Published private(set) var canLoadMore = true
    @Published private(set) var verificationURL: URL?
    @Published var order: MangaSortOrder
    @Published var filter = MangaFilter()
    @Published private(set) var filterOptions: FilterOptions?
    @Published private(set) var filterOptionsError: String?

    let repository: MangaRepository
    private var page = 0

    init(repository: MangaRepository) {
        self.repository = repository
        self.order = repository.sortOrders.first ?? .popular
    }

    func updateQuery(_ query: String) {
        self.query = query
    }

    func search() async {
        await reload()
    }

    func browse() async {
        query = ""
        await reload()
    }

    func reload() async {
        isLoading = true
        errorMessage = nil
        verificationURL = nil
        page = 0
        do {
            let items = try await repository.listManga(query: query.trimmingCharacters(in: .whitespacesAndNewlines), order: order, page: 0, filter: filter)
            results = Self.unique(items)
            canLoadMore = !items.isEmpty
            hasLoaded = true
        } catch is CancellationError {
        } catch {
            errorMessage = error.userMessage
            verificationURL = error.verificationURL
        }
        isLoading = false
    }

    func loadMoreIfNeeded(current manga: Manga) async {
        guard canLoadMore, !isLoading, !isLoadingMore, manga.id == results.last?.id else { return }
        isLoadingMore = true
        do {
            let next = try await repository.listManga(query: query.trimmingCharacters(in: .whitespacesAndNewlines), order: order, page: page + 1, filter: filter)
            page += 1
            let before = results.count
            results = Self.unique(results + next)
            canLoadMore = results.count > before
        } catch {
            canLoadMore = false
        }
        isLoadingMore = false
    }

    /// Loads the site's genres and statuses once, for the filter sheet.
    func loadFilterOptions() async {
        guard filterOptions == nil else { return }
        filterOptionsError = nil
        do {
            filterOptions = try await repository.filterOptions()
        } catch is CancellationError {
        } catch {
            filterOptionsError = error.userMessage
        }
    }

    private static func unique(_ items: [Manga]) -> [Manga] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.key).inserted }
    }
}

/// Searches every enabled source at once, like Android's global search, and groups the same
/// title found on several sites so the best site can be picked.
@MainActor
final class GlobalSearchViewModel: ObservableObject {
    struct SourceResult: Identifiable {
        let source: MangaSource
        var items: [Manga]
        var error: String?
        /// How long the site took to answer.
        var seconds: Double = 0
        var id: String { source.id }
    }

    /// One title and every site it was found on, best site first.
    struct TitleMatch: Identifiable {
        struct Hit: Identifiable {
            let manga: Manga
            let source: MangaSource
            let seconds: Double
            var id: String { manga.key }
        }

        let key: String
        let title: String
        let coverURL: URL?
        var hits: [Hit]
        var score: Int
        var id: String { key }
        var best: Hit? { hits.first }
    }

    @Published private(set) var results: [SourceResult] = []
    @Published private(set) var matches: [TitleMatch] = []
    @Published private(set) var isSearching = false
    @Published private(set) var searched = 0
    @Published private(set) var total = 0

    /// Sites searched at the same time.
    nonisolated static let parallelSites = 8

    func search(_ query: String, in repositories: [MangaRepository]) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            matches = []
            return
        }
        isSearching = true
        results = []
        matches = []
        searched = 0
        total = repositories.count
        var pending = repositories[...]
        await withTaskGroup(of: SourceResult.self) { group in
            for _ in 0..<Self.parallelSites {
                guard let next = pending.popFirst() else { break }
                group.addTask { await Self.searchOne(next, query: trimmed) }
            }
            while let result = await group.next() {
                searched += 1
                results.append(result)
                results.sort { $0.items.count > $1.items.count }
                matches = Self.groupMatches(results, query: trimmed, health: SourceHealthChecker.shared.results)
                if let next = pending.popFirst() {
                    group.addTask { await Self.searchOne(next, query: trimmed) }
                }
            }
        }
        isSearching = false
    }

    nonisolated static func searchOne(_ repository: MangaRepository, query: String) async -> SourceResult {
        let start = Date()
        do {
            let items = try await repository.listManga(query: query, order: .popular, page: 0)
            return SourceResult(source: repository.source, items: items, seconds: Date().timeIntervalSince(start))
        } catch {
            return SourceResult(source: repository.source, items: [], error: error.userMessage, seconds: Date().timeIntervalSince(start))
        }
    }

    /// "The Beginning After the End!" -> "thebeginningaftertheend"
    nonisolated static func normalize(_ title: String) -> String {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var out = ""
        for scalar in folded.unicodeScalars where CharacterSet.alphanumerics.contains(scalar) {
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    /// How closely a title matches the search: 3 exact, 2 starts with it, 1 contains it, 0 otherwise.
    nonisolated static func closeness(_ title: String, query: String) -> Int {
        let name = normalize(title)
        let wanted = normalize(query)
        if wanted.isEmpty { return 0 }
        if name == wanted { return 3 }
        if name.hasPrefix(wanted) { return 2 }
        if name.contains(wanted) { return 1 }
        return 0
    }

    /// Groups the same title across sites. Sites that are working and answer fast come first.
    nonisolated static func groupMatches(_ results: [SourceResult], query: String, health: [String: SiteHealthResult]) -> [TitleMatch] {
        var groups: [String: TitleMatch] = [:]
        for result in results {
            for manga in result.items {
                let key = normalize(manga.title)
                if key.isEmpty { continue }
                let hit = TitleMatch.Hit(manga: manga, source: result.source, seconds: result.seconds)
                if var group = groups[key] {
                    if !group.hits.contains(where: { $0.source.id == hit.source.id }) {
                        group.hits.append(hit)
                    }
                    groups[key] = group
                } else {
                    let close = closeness(manga.title, query: query)
                    groups[key] = TitleMatch(key: key, title: manga.title, coverURL: manga.coverURL, hits: [hit], score: close)
                }
            }
        }
        var list: [TitleMatch] = []
        for var group in groups.values {
            group.hits.sort { lhs, rhs in
                let left = health[lhs.source.id]?.status.rank ?? 1
                let right = health[rhs.source.id]?.status.rank ?? 1
                if left != right { return left < right }
                return lhs.seconds < rhs.seconds
            }
            group.score = group.score * 100 + group.hits.count
            list.append(group)
        }
        list.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title < rhs.title
        }
        return Array(list.prefix(12))
    }
}

@MainActor
final class MangaDetailsViewModel: ObservableObject {
    @Published private(set) var details: MangaDetails?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var verificationURL: URL?

    private let repository: MangaRepository?
    let mangaID: String

    init(mangaID: String, repository: MangaRepository?) {
        self.mangaID = mangaID
        self.repository = repository
    }

    func load() async {
        guard let repository else {
            errorMessage = "This source is not available on iPhone yet."
            return
        }
        isLoading = details == nil
        errorMessage = nil
        verificationURL = nil
        do {
            details = try await repository.mangaDetails(id: mangaID)
        } catch is CancellationError {
        } catch {
            errorMessage = error.userMessage
            verificationURL = error.verificationURL
        }
        isLoading = false
    }
}
