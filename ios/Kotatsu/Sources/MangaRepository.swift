import Foundation

struct MangaSource: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    /// ISO language code of the source's content, or "multi".
    var language: String = "en"
    let coverage: String
    var isAdultOnly: Bool = false
    /// Website host, shown and searchable in Settings › Sources.
    var domain: String? = nil
    /// Site family ("Madara", "MangaReader", …) or "Custom" for hand-ported sites.
    var family: String = "Custom"
    /// Didn't work in the last check of every site; it stays available but isn't suggested or searched.
    var isDown: Bool = false
}

/// Sort orders offered in Explore, matching the common Android `MangaSortOrder` values.
enum MangaSortOrder: String, CaseIterable, Identifiable, Sendable {
    case popular
    case updated
    case newest
    case alphabetical

    var id: String { rawValue }

    var title: String {
        switch self {
        case .popular: return "Popular"
        case .updated: return "Recently updated"
        case .newest: return "Newest"
        case .alphabetical: return "A–Z"
        }
    }
}

/// A genre or tag a site can filter by.
struct FilterTag: Hashable, Identifiable, Sendable {
    let key: String
    let title: String
    var id: String { key }
}

/// Publication status filter, matching Android's MangaState values.
enum MangaStatusFilter: String, CaseIterable, Identifiable, Sendable {
    case ongoing, completed, hiatus, cancelled

    var id: String { rawValue }
    var title: String {
        switch self {
        case .ongoing: return "Ongoing"
        case .completed: return "Completed"
        case .hiatus: return "On hiatus"
        case .cancelled: return "Cancelled"
        }
    }
}

/// What a site can filter by (Android's MangaListFilterOptions).
struct FilterOptions: Sendable {
    var tags: [FilterTag] = []
    var statuses: [MangaStatusFilter] = []
    var kinds: [MangaKind] = []
    /// Whether the site can leave genres out.
    var allowsExcluding = false
    /// Some sites accept only one genre at a time.
    var allowsMultipleTags = true

    var isEmpty: Bool { tags.isEmpty && statuses.isEmpty && kinds.isEmpty }
}

/// Where a title comes from: Japan, Korea or China.
enum MangaKind: String, CaseIterable, Identifiable, Sendable {
    case manga, manhwa, manhua

    var id: String { rawValue }
    var title: String {
        switch self {
        case .manga: return "Manga (Japan)"
        case .manhwa: return "Manhwa (Korea)"
        case .manhua: return "Manhua (China)"
        }
    }
}

/// The filter the user picked (Android's MangaListFilter).
struct MangaFilter: Hashable, Sendable {
    var tags: Set<String> = []
    var status: MangaStatusFilter?
    /// Genres to leave out.
    var excluded: Set<String> = []
    var kind: MangaKind?

    var isEmpty: Bool { self == MangaFilter() }
    var count: Int { tags.count + excluded.count + (status == nil ? 0 : 1) + (kind == nil ? 0 : 1) }

    /// Tapping a genre: with it, then without it where the site can do that, then neither.
    mutating func cycle(_ tag: String, in options: FilterOptions) {
        if tags.remove(tag) != nil {
            if options.allowsExcluding { excluded.insert(tag) }
        } else if excluded.remove(tag) == nil {
            if !options.allowsMultipleTags { tags.removeAll() }
            tags.insert(tag)
        }
    }
}

/// The iPhone equivalent of Android's `MangaParser` contract. Each site is one implementation.
protocol MangaRepository: Sendable {
    var source: MangaSource { get }
    var sortOrders: [MangaSortOrder] { get }
    /// `page` starts at 0. An empty result means there are no more pages.
    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga]
    /// Chapters are returned oldest first.
    func mangaDetails(id: String) async throws -> MangaDetails
    func chapterPages(chapterID: String) async throws -> [Page]
    /// Genres and statuses this site can filter by. Empty when the site has no filters.
    func filterOptions() async throws -> FilterOptions
    /// Browse with a filter. Sites without filters ignore it.
    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga]
    /// What the title at an address on this site could be called here, best guess first.
    func titleIDs(for link: URL) -> [String]
}

extension MangaRepository {
    var sortOrders: [MangaSortOrder] { [.popular] }

    func filterOptions() async throws -> FilterOptions { FilterOptions() }

    /// Most sites go by the title's path.
    func titleIDs(for link: URL) -> [String] { TitleLink.paths(of: link) }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page)
    }

    func searchManga(query: String) async throws -> [Manga] {
        try await listManga(query: query, order: sortOrders.first ?? .popular, page: 0)
    }
}

/// All sites the iPhone app knows about, plus which ones the user turned on.
@MainActor
final class SourceRegistry: ObservableObject {
    static let shared = {
        let registry = SourceRegistry(repositories: SourceCatalog.all())
        registry.workingIDs = GeneratedSites.workingIDs
        return registry
    }()

    @Published private(set) var repositories: [MangaRepository]
    @Published private(set) var enabledIDs: Set<String>
    /// Sites where a chapter opened in the last check of every site.
    @Published var workingIDs: Set<String> = []

    private let defaults: UserDefaults
    private let key = "kotatsu.sources.enabled.v1"

    init(repositories: [MangaRepository], defaults: UserDefaults = .standard) {
        self.repositories = repositories
        self.defaults = defaults
        if let saved = defaults.stringArray(forKey: key) {
            enabledIDs = Set(saved)
        } else {
            enabledIDs = SourceCatalog.defaultEnabled.intersection(repositories.map(\.source.id))
        }
    }

    var enabled: [MangaRepository] {
        repositories.filter { enabledIDs.contains($0.source.id) }
    }

    /// The same sites with those that worked in the last check first.
    func workingFirst(_ list: [MangaRepository]) -> [MangaRepository] {
        list.filter { workingIDs.contains($0.source.id) } + list.filter { !workingIDs.contains($0.source.id) }
    }

    func repository(for sourceID: String) -> MangaRepository? {
        repositories.first { $0.source.id == sourceID }
    }

    func sourceName(_ sourceID: String) -> String {
        repository(for: sourceID)?.source.name ?? sourceID
    }

    func isEnabled(_ sourceID: String) -> Bool { enabledIDs.contains(sourceID) }

    /// Swaps in a fresh site list (after a site list update). Switched-on sites stay on.
    func replaceRepositories(_ fresh: [MangaRepository]) {
        repositories = fresh
    }

    /// Picks up the switched-on sites again after another device's settings were synced in.
    func reloadEnabledFromDefaults() {
        guard let saved = defaults.stringArray(forKey: key) else { return }
        let fresh = Set(saved)
        if fresh != enabledIDs { enabledIDs = fresh }
    }

    /// Turns sites off in one go (used by the site health check).
    func disable(_ sourceIDs: [String]) {
        enabledIDs.subtract(sourceIDs)
        defaults.set(Array(enabledIDs).sorted(), forKey: key)
    }

    /// Adds (or replaces) a site from "Add a site", saves it and switches it on.
    func addUserSite(_ site: WordPressSite) {
        var saved = UserSites.load(defaults: defaults).filter { $0.id != site.id }
        saved.append(site)
        UserSites.save(saved, defaults: defaults)
        repositories.removeAll { $0.source.id == site.id }
        repositories.append(WordPressRepository(site: site))
        setEnabled(true, sourceID: site.id)
    }

    func removeUserSite(_ sourceID: String) {
        guard UserSites.isUserSite(sourceID) else { return }
        UserSites.save(UserSites.load(defaults: defaults).filter { $0.id != sourceID }, defaults: defaults)
        repositories.removeAll { $0.source.id == sourceID }
        setEnabled(false, sourceID: sourceID)
    }

    /// Connects a home server, or replaces the one at the same address.
    func addServer(_ server: HomeServer, apiKey: String, headers: String = "") {
        HomeServers.shared.add(server, apiKey: apiKey, headers: headers)
        repositories.removeAll { $0.source.id == server.id }
        repositories.append(server.repository)
        setEnabled(true, sourceID: server.id)
    }

    func removeServer(_ sourceID: String) {
        HomeServers.shared.remove(sourceID)
        repositories.removeAll { $0.source.id == sourceID }
        setEnabled(false, sourceID: sourceID)
    }

    /// Turns on every known site in the list. Returns how many were off before.
    @discardableResult
    func enable(_ sourceIDs: [String]) -> Int {
        let known = Set(repositories.map(\.source.id))
        let fresh = Set(sourceIDs).intersection(known).subtracting(enabledIDs)
        guard !fresh.isEmpty else { return 0 }
        enabledIDs.formUnion(fresh)
        defaults.set(Array(enabledIDs).sorted(), forKey: key)
        return fresh.count
    }

    func setEnabled(_ enabled: Bool, sourceID: String) {
        if enabled { enabledIDs.insert(sourceID) } else { enabledIDs.remove(sourceID) }
        defaults.set(Array(enabledIDs).sorted(), forKey: key)
    }
}

/// Shared HTTP helper for sources: consistent errors and a browser-like User-Agent.
struct SourceHTTP: Sendable {
    let session: URLSession
    let sourceName: String

    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// Sent to MangaDex, which asks apps to say what they are: it answers a browser-like User-Agent
    /// with a browser check page instead of data (since November 2026), on its image servers too.
    static let appUserAgent = "Kotatsu-iOS/1.0"

    static func userAgent(for url: URL?) -> String {
        let host = (url?.host ?? "").lowercased()
        let isMangaDex = ["mangadex.org", "mangadex.network"].contains { host == $0 || host.hasSuffix("." + $0) }
        return isMangaDex ? appUserAgent : userAgent
    }

    func data(for url: URL, headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent(for: url), forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return try await data(for: request)
    }

    func data(for request: URLRequest) async throws -> Data {
        do {
            var (data, response) = try await answer(to: request)
            // A short break is often all the site wants.
            if let http = response as? HTTPURLResponse, Self.asksForBreak(http), (http.secondsToWait ?? 2) <= 5 {
                try await Task.sleep(nanoseconds: UInt64((http.secondsToWait ?? 2) * 1_000_000_000))
                (data, response) = try await answer(to: request)
            }
            guard let http = response as? HTTPURLResponse else { throw RepositoryError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else {
                if Self.asksForBreak(http) {
                    throw RepositoryError.busy(message: "\(sourceName) gets too many requests from you right now. Wait a few minutes and try again.", wait: http.secondsToWait)
                }
                if http.statusCode == 403 || http.statusCode == 503 || http.statusCode == 429 {
                    let challenged = http.value(forHTTPHeaderField: "cf-mitigated") != nil
                        || (http.value(forHTTPHeaderField: "Server") ?? "").lowercased().contains("cloudflare")
                    if challenged, let pageURL = http.url ?? request.url {
                        var components = URLComponents(url: pageURL, resolvingAgainstBaseURL: false)
                        components?.path = "/"
                        components?.query = nil
                        throw RepositoryError.verificationRequired(source: sourceName, url: components?.url ?? pageURL)
                    }
                    throw RepositoryError.requestFailed("\(sourceName) blocked the request (HTTP \(http.statusCode)). Try again later.")
                }
                throw RepositoryError.requestFailed("\(sourceName) returned HTTP \(http.statusCode).")
            }
            return data
        } catch let error as RepositoryError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw RepositoryError.requestFailed("\(sourceName) could not be reached. Check your connection and try again.")
        }
    }

    /// Too many requests, and not a check that you're not a robot, which Cloudflare marks.
    private static func asksForBreak(_ response: HTTPURLResponse) -> Bool {
        response.statusCode == 429 && response.value(forHTTPHeaderField: "cf-mitigated") == nil
    }

    /// Copies a big file to this device without holding it in memory.
    func file(for url: URL, headers: [String: String], to target: URL) async throws {
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent(for: url), forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let copy: URL, response: URLResponse
        do {
            (copy, response) = try await HomeServers.shared.send(request) { try await session.download(for: $0, delegate: HomeServerRedirects.shared) }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw RepositoryError.requestFailed("\(sourceName) could not be reached. Check your connection and try again.")
        }
        defer { try? FileManager.default.removeItem(at: copy) }
        guard let http = response as? HTTPURLResponse else { throw RepositoryError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw RepositoryError.requestFailed("\(sourceName) returned HTTP \(http.statusCode).") }
        try FileManager.default.moveItem(at: copy, to: target)
    }

    /// A site that no longer answers may have moved, see `SiteMoves`.
    private func answer(to request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await HomeServers.shared.send(SiteMoves.shared.applied(to: request)) { try await session.data(for: $0, delegate: HomeServerRedirects.shared) }
        } catch let error as URLError where SiteMoves.canMeanMoved(error.code) {
            guard let host = request.url?.host, await SiteMoves.shared.look(for: host, session: session) else { throw error }
            return try await session.data(for: SiteMoves.shared.applied(to: request), delegate: HomeServerRedirects.shared)
        }
    }

    func decode<T: Decodable>(_ type: T.Type, from url: URL, decoder: JSONDecoder = .kotatsu, headers: [String: String] = [:]) async throws -> T {
        let data = try await data(for: url, headers: headers)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw RepositoryError.decodingFailed
        }
    }
}
