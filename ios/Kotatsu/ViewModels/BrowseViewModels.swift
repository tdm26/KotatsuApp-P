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
    /// The next page didn't come, but there may well be one.
    @Published private(set) var loadMoreFailed = false
    @Published private(set) var verificationURL: URL?
    @Published var order: MangaSortOrder
    @Published var filter = MangaFilter()
    @Published private(set) var filterOptions: FilterOptions?
    @Published private(set) var filterOptionsError: String?

    let repository: MangaRepository
    private var page = 0
    /// Goes up with every reload, so a slow answer to an older choice doesn't replace a newer one.
    private var reloadCount = 0
    /// What the titles on screen are the answer to.
    private struct Listing: Equatable {
        let query: String
        let order: MangaSortOrder
        let filter: MangaFilter
    }
    private var shown: Listing?

    init(repository: MangaRepository, saved: SavedSearch? = nil) {
        self.repository = repository
        self.order = repository.sortOrders.first ?? .popular
        if let saved { fill(from: saved) }
    }

    /// Takes over a saved search. A sort order the site no longer has is left as it is.
    func fill(from saved: SavedSearch) {
        query = saved.query
        if let wanted = MangaSortOrder(rawValue: saved.order), repository.sortOrders.contains(wanted) { order = wanted }
        filter = saved.filter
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
        loadMoreFailed = false
        isLoadingMore = false
        reloadCount += 1
        let ticket = reloadCount
        let wanted = Listing(query: query.trimmingCharacters(in: .whitespacesAndNewlines), order: order, filter: filter)
        do {
            let items = try await repository.listManga(query: wanted.query, order: wanted.order, page: 0, filter: wanted.filter)
            guard ticket == reloadCount else { return }
            shown = wanted
            results = Self.unique(items)
            canLoadMore = !items.isEmpty
            hasLoaded = true
        } catch is CancellationError {
        } catch {
            guard ticket == reloadCount else { return }
            // The titles of an earlier search would look like the answer to this one.
            if shown != wanted { results = [] }
            errorMessage = error.userMessage
            verificationURL = error.verificationURL
        }
        if ticket == reloadCount { isLoading = false }
    }

    func loadMore() async {
        guard canLoadMore, !isLoading, !isLoadingMore else { return }
        isLoadingMore = true
        let ticket = reloadCount
        defer { if ticket == reloadCount { isLoadingMore = false } }
        do {
            let next = try await repository.listManga(query: query.trimmingCharacters(in: .whitespacesAndNewlines), order: order, page: page + 1, filter: filter)
            guard ticket == reloadCount else { return }
            page += 1
            let before = results.count
            results = Self.unique(results + next)
            canLoadMore = results.count > before
        } catch {
            // Scrolling away cancels the request; that says nothing about the site.
            guard ticket == reloadCount, !Task.isCancelled else { return }
            canLoadMore = false
            loadMoreFailed = !Self.isPastTheEnd(error)
        }
    }

    func retryLoadMore() async {
        loadMoreFailed = false
        canLoadMore = true
        await loadMore()
    }

    /// Many sites answer with "not found", or a page the app can't read, after their last one.
    nonisolated static func isPastTheEnd(_ error: Error) -> Bool {
        switch error as? RepositoryError {
        case let .requestFailed(message)?: return message.contains("returned HTTP 4")
        case .verificationRequired?, .busy?: return false
        default: return true
        }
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
    struct TitleMatch: Identifiable, Hashable {
        struct Hit: Identifiable, Hashable {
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

    /// Sites that found something, in the order they answered, so the list grows live without jumping around.
    var sitesWithResults: [SourceResult] { results.filter { $0.error == nil && !$0.items.isEmpty } }
    /// Sites that answered but don't have the title.
    var sitesWithNothing: [SourceResult] { results.filter { $0.error == nil && $0.items.isEmpty } }
    /// Sites that failed or took too long.
    var sitesWithErrors: [SourceResult] { results.filter { $0.error != nil } }

    /// Sites searched at the same time.
    nonisolated static let parallelSites = 8
    /// A site that hasn't answered by then is skipped, so one slow site can't hold up the rest.
    nonisolated static let siteTimeout: Double = 20

    /// Bumped on every new search so answers from an older search are thrown away.
    private var generation = 0
    private var running: Task<Void, Never>?

    /// Stops the search that is running, keeping what was found so far.
    func cancel() {
        generation += 1
        running?.cancel()
        running = nil
        isSearching = false
    }

    /// Starts a new search, replacing any search still running. Results show up as each site answers.
    func start(_ query: String, in repositories: [MangaRepository]) {
        running?.cancel()
        running = Task { await search(query, in: repositories) }
    }

    func search(_ query: String, in repositories: [MangaRepository]) async {
        generation += 1
        let current = generation
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        results = []
        matches = []
        searched = 0
        guard !trimmed.isEmpty else {
            total = 0
            isSearching = false
            return
        }
        isSearching = true
        total = repositories.count
        var pending = repositories[...]
        await withTaskGroup(of: SourceResult.self) { group in
            for _ in 0..<Self.parallelSites {
                guard let next = pending.popFirst() else { break }
                group.addTask { await Self.searchOne(next, query: trimmed) }
            }
            while let result = await group.next() {
                guard current == generation, !Task.isCancelled else {
                    group.cancelAll()
                    break
                }
                searched += 1
                results.append(result)
                matches = Self.groupMatches(results, query: trimmed, health: SourceHealthChecker.shared.results)
                if let next = pending.popFirst() {
                    group.addTask { await Self.searchOne(next, query: trimmed) }
                }
            }
        }
        if current == generation { isSearching = false }
    }

    nonisolated static func searchOne(_ repository: MangaRepository, query: String, timeout: Double = siteTimeout) async -> SourceResult {
        let start = Date()
        do {
            let found = try await withTimeout(timeout) {
                try await repository.listManga(query: query, order: .popular, page: 0)
            }
            let items = closestFirst(found, query: query)
            return SourceResult(source: repository.source, items: items, seconds: Date().timeIntervalSince(start))
        } catch is SiteTimeout {
            return SourceResult(source: repository.source, items: [], error: "Took longer than \(Int(timeout)) seconds, skipped.", seconds: Date().timeIntervalSince(start))
        } catch {
            return SourceResult(source: repository.source, items: [], error: error.userMessage, seconds: Date().timeIntervalSince(start))
        }
    }

    struct SiteTimeout: Error {}

    /// Puts the titles that match the words typed at the front, keeping the site's own order otherwise.
    nonisolated static func closestFirst(_ items: [Manga], query: String) -> [Manga] {
        items.enumerated()
            .sorted { lhs, rhs in
                let left = closeness(lhs.element.title, query: query)
                let right = closeness(rhs.element.title, query: query)
                if left != right { return left > right }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// Runs `work`, but gives up after `seconds` even if the site never answers.
    nonisolated static func withTimeout<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let box = ResumeOnce<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.set(continuation)
                let worker = Task {
                    do { box.resume(with: .success(try await work())) } catch { box.resume(with: .failure(error)) }
                }
                let timer = Task {
                    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    if !Task.isCancelled { box.resume(with: .failure(SiteTimeout())) }
                    worker.cancel()
                }
                box.onFinish { worker.cancel(); timer.cancel() }
            }
        } onCancel: {
            box.resume(with: .failure(CancellationError()))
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

    /// How closely a title matches the search: 3 exact, 2 starts with it, 1 contains it or all its words, 0 otherwise.
    nonisolated static func closeness(_ title: String, query: String) -> Int {
        let name = normalize(title)
        let wanted = normalize(query)
        if wanted.isEmpty { return 0 }
        if name == wanted { return 3 }
        if name.hasPrefix(wanted) { return 2 }
        if name.contains(wanted) { return 1 }
        // "attack titan" is "Attack on Titan".
        let words = query.split(whereSeparator: \.isWhitespace).map { normalize(String($0)) }.filter { !$0.isEmpty }
        if words.count > 1, words.allSatisfy({ name.contains($0) }) { return 1 }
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
        // Once something actually matches the words typed, hide titles that don't.
        if list.contains(where: { $0.score >= 100 }) {
            list.removeAll { $0.score < 100 }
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

    /// When the shown chapters were saved, while they come from the saved copy and not from the site.
    @Published private(set) var savedCopyDate: Date?
    /// Goes up each time the site answers, also when nothing changed.
    @Published private(set) var refreshCount = 0

    private let repository: MangaRepository?
    private let cache: DetailsCache
    let mangaID: String

    init(mangaID: String, repository: MangaRepository?, cache: DetailsCache = .shared) {
        self.mangaID = mangaID
        self.repository = repository
        self.cache = cache
    }

    func load() async {
        guard let repository else {
            errorMessage = "This source is not available on iPhone yet."
            return
        }
        isLoading = details == nil
        errorMessage = nil
        verificationURL = nil
        let key = MangaKey.make(sourceID: repository.source.id, mangaID: mangaID)
        if details == nil, let saved = await cache.load(key: key) {
            savedCopyDate = saved.date
            details = saved.details
            isLoading = false
        }
        do {
            let fresh = try await repository.mangaDetails(id: mangaID)
            // A site that has trouble sometimes answers with an empty page; keep the saved chapters then.
            if !(fresh.chapters.isEmpty && savedCopyDate != nil) {
                details = fresh
                savedCopyDate = nil
                refreshCount += 1
                WaitingPlaces.shared.settle(fresh, key: key)
                if !ReadingProgressStore.shared.isPrivate(fresh.manga.key) { await cache.save(fresh, key: key) }
                // What was read away from home goes there first, or the server's answer would be out of date.
                if repository is KomgaRepository { await ServerMarks.shared.sendAll() }
                if let server = repository as? ReadingServer, var reading = try? await server.reading(seriesID: mangaID) {
                    if repository is CatalogRepository {
                        // Kavita counts every page that is fetched as read, so for downloaded chapters its marks say nothing.
                        reading.finished.removeAll { DownloadManager.shared.isDownloaded(mangaKey: key, chapterID: $0) }
                    }
                    reading.finished.removeAll { ServerMarks.shared.isWaiting(mangaKey: key, chapterID: $0) }
                    ReadingProgressStore.shared.takeOver(reading, manga: fresh.manga, chapters: fresh.chapters)
                }
            }
        } catch is CancellationError {
        } catch {
            errorMessage = error.userMessage
            verificationURL = error.verificationURL
        }
        isLoading = false
    }
}

/// Hands a result to a continuation exactly once, whichever of the site, the timer or a cancel comes first.
final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var early: Result<T, Error>?
    private var done = false
    private var finish: (() -> Void)?

    func set(_ continuation: CheckedContinuation<T, Error>) {
        lock.lock()
        if let early {
            self.early = nil
            lock.unlock()
            continuation.resume(with: early)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func onFinish(_ action: @escaping () -> Void) {
        lock.lock()
        if done {
            lock.unlock()
            action()
            return
        }
        finish = action
        lock.unlock()
    }

    func resume(with result: Result<T, Error>) {
        lock.lock()
        if done { lock.unlock(); return }
        done = true
        let waiting = continuation
        continuation = nil
        if waiting == nil { early = result }
        let action = finish
        finish = nil
        lock.unlock()
        waiting?.resume(with: result)
        action?()
    }
}
