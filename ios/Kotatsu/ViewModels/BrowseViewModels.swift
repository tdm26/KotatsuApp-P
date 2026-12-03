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

/// Searches every enabled source at once, like Android's global search.
@MainActor
final class GlobalSearchViewModel: ObservableObject {
    struct SourceResult: Identifiable {
        let source: MangaSource
        var items: [Manga]
        var error: String?
        var id: String { source.id }
    }

    @Published private(set) var results: [SourceResult] = []
    @Published private(set) var isSearching = false

    func search(_ query: String, in repositories: [MangaRepository]) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            return
        }
        isSearching = true
        results = []
        await withTaskGroup(of: SourceResult.self) { group in
            for repository in repositories {
                group.addTask {
                    do {
                        let items = try await repository.listManga(query: trimmed, order: .popular, page: 0)
                        return SourceResult(source: repository.source, items: items)
                    } catch {
                        return SourceResult(source: repository.source, items: [], error: error.userMessage)
                    }
                }
            }
            for await result in group {
                results.append(result)
                results.sort { $0.items.count > $1.items.count }
            }
        }
        isSearching = false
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
