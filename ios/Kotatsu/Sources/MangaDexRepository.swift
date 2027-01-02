import Foundation

/// MangaDex through its public JSON API (https://api.mangadex.org/docs/).
struct MangaDexRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(
        id: "mangadex",
        name: "MangaDex",
        language: "multi",
        coverage: "Browse, search, chapters and pages",
        domain: "mangadex.org"
    )

    static let languageKey = "kotatsu.mangadex.language.v1"
    static let dataSaverKey = "kotatsu.mangadex.data-saver.v1"
    static let pageSize = 24

    private let http: SourceHTTP
    private let baseURL: URL
    private let policyOverride: ContentPolicy?
    private let settingsDefaults: UserDefaults

    init(
        session: URLSession = .shared,
        baseURL: URL = URL(string: "https://api.mangadex.org")!,
        policy: ContentPolicy? = nil,
        settingsDefaults: UserDefaults = .standard
    ) {
        self.http = SourceHTTP(session: session, sourceName: "MangaDex")
        self.baseURL = baseURL
        self.policyOverride = policy
        self.settingsDefaults = settingsDefaults
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    private var language: String {
        settingsDefaults.string(forKey: Self.languageKey) ?? "en"
    }

    private var dataSaver: Bool {
        settingsDefaults.bool(forKey: Self.dataSaverKey) || SmallerPictures.isOn
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let data = try await http.data(for: makeURL("manga/tag", []))
        return FilterOptions(tags: Self.parseTags(data), statuses: MangaStatusFilter.allCases, kinds: MangaKind.allCases, allowsExcluding: true)
    }

    /// `/manga/tag` → tags sorted by English name.
    static func parseTags(_ data: Data) -> [FilterTag] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else { return [] }
        return items.compactMap { item -> FilterTag? in
            guard let id = item["id"] as? String,
                  let names = ((item["attributes"] as? [String: Any])?["name"] as? [String: String]),
                  let name = names["en"] ?? names.values.first else { return nil }
            return FilterTag(key: id, title: name)
        }.sorted { $0.title < $1.title }
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let policy = currentPolicy()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [(String, String)] = [
            ("limit", String(Self.pageSize)),
            ("offset", String(max(0, page) * Self.pageSize)),
            ("includes[]", "cover_art"),
            ("hasAvailableChapters", "true"),
            ("availableTranslatedLanguage[]", language)
        ]
        if trimmed.isEmpty {
            switch order {
            case .popular: items.append(("order[followedCount]", "desc"))
            case .updated: items.append(("order[latestUploadedChapter]", "desc"))
            case .newest: items.append(("order[createdAt]", "desc"))
            case .alphabetical: items.append(("order[title]", "asc"))
            }
        } else {
            items.append(("title", trimmed))
            items.append(("order[relevance]", "desc"))
        }
        items += Self.filterItems(filter)
        switch filter.status {
        case .ongoing: items.append(("status[]", "ongoing"))
        case .completed: items.append(("status[]", "completed"))
        case .hiatus: items.append(("status[]", "hiatus"))
        case .cancelled: items.append(("status[]", "cancelled"))
        case .none: break
        }
        // MangaDex only understands its four real ratings.
        items += policy.allowedRatings.filter { $0 != .unknown }.map { ("contentRating[]", $0.rawValue) }
        let url = makeURL("manga", items)
        let response: APIResponse<APIEntity> = try await http.decode(APIResponse<APIEntity>.self, from: url, decoder: .mangaDex)
        return response.data.compactMap { makeManga($0, policy: policy) }
    }

    static func filterItems(_ filter: MangaFilter) -> [(String, String)] {
        let languages: [String]
        switch filter.kind {
        case .manga: languages = ["ja"]
        case .manhwa: languages = ["ko"]
        case .manhua: languages = ["zh", "zh-hk"]
        case .none: languages = []
        }
        return filter.tags.sorted().map { ("includedTags[]", $0) } + filter.excluded.sorted().map { ("excludedTags[]", $0) }
            + languages.map { ("originalLanguage[]", $0) }
    }

    /// "/title/id/name"
    func titleIDs(for link: URL) -> [String] {
        let parts = link.path.split(separator: "/").map(String.init)
        return parts.count >= 2 && parts[0] == "title" ? [parts[1]] : []
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let policy = currentPolicy()
        let mangaURL = makeURL("manga/\(id)", [("includes[]", "cover_art"), ("includes[]", "author"), ("includes[]", "artist")])
        let mangaResponse = try await http.decode(APIObjectResponse<APIEntity>.self, from: mangaURL, decoder: .mangaDex)
        guard let manga = makeManga(mangaResponse.data, policy: policy) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting, or is no longer available.")
        }

        // The feed is paged; walk it so long series show every chapter.
        var chapters: [Chapter] = []
        let limit = 500
        var offset = 0
        while true {
            let feedURL = makeURL("manga/\(id)/feed", [
                ("limit", String(limit)),
                ("offset", String(offset)),
                ("order[volume]", "asc"),
                ("order[chapter]", "asc"),
                ("translatedLanguage[]", language),
                ("includes[]", "scanlation_group"),
                ("includeExternalUrl", "0"),
                ("includeEmptyPages", "0"),
                ("includeFuturePublishAt", "0")
            ])
            let feed = try await http.decode(APIResponse<APIEntity>.self, from: feedURL, decoder: .mangaDex)
            chapters += feed.data.map(makeChapter)
            offset += feed.data.count
            let total = feed.total ?? offset
            if feed.data.count < limit || offset >= total || offset >= 10_000 { break }
        }
        return MangaDetails(manga: manga, chapters: chapters)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let url = baseURL.appendingPathComponent("at-home/server/\(chapterID)")
        let response = try await http.decode(AtHomeResponse.self, from: url, decoder: .mangaDex)
        let useSaver = dataSaver && !(response.chapter.dataSaver ?? []).isEmpty
        let files = useSaver ? (response.chapter.dataSaver ?? []) : response.chapter.data
        let pageBase = response.baseURL
            .appendingPathComponent(useSaver ? "data-saver" : "data")
            .appendingPathComponent(response.chapter.hash)
        return files.enumerated().map { index, filename in
            Page(index: index, url: pageBase.appendingPathComponent(filename))
        }
    }

    private func makeURL(_ path: String, _ values: [(String, String)]) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = values.map { URLQueryItem(name: $0.0, value: $0.1) }
        return components.url!
    }

    private func currentPolicy() -> ContentPolicy {
        policyOverride ?? ContentFilterMode.current(settingsDefaults).policy
    }

    private func makeManga(_ entity: APIEntity, policy: ContentPolicy) -> Manga? {
        guard entity.type == "manga" else { return nil }
        let attributes = entity.attributes
        let rating = ContentRating(rawValue: attributes.contentRating ?? "") ?? .unknown
        guard policy.allows(rating) else { return nil }
        let title = attributes.title?.text(preferredLanguage: true) ?? "Untitled manga"
        let description = attributes.description?.text(preferredLanguage: true) ?? "No description available."
        let coverFileName = entity.relationships?.first(where: { $0.type == "cover_art" })?.attributes?.fileName
        let coverURL = coverFileName.flatMap { URL(string: "https://uploads.mangadex.org/covers/\(entity.id)/\($0).512.jpg") }
        let people = (entity.relationships ?? [])
            .filter { $0.type == "author" || $0.type == "artist" }
            .compactMap { $0.attributes?.name }
        var seen = Set<String>()
        let authors = people.filter { seen.insert($0).inserted }
        let tags = (attributes.tags ?? []).compactMap { $0.attributes.name?.text(preferredLanguage: true) }
        return Manga(
            id: entity.id,
            sourceID: Self.source.id,
            title: title,
            description: description,
            coverURL: coverURL,
            contentRating: rating,
            webURL: URL(string: "https://mangadex.org/title/\(entity.id)"),
            tags: tags,
            authors: authors,
            status: attributes.status?.capitalized
        )
    }

    private func makeChapter(_ entity: APIEntity) -> Chapter {
        let number = entity.attributes.chapter
        let rawTitle = entity.attributes.title?.text(preferredLanguage: false)
        let title = rawTitle ?? (number.map { "Chapter \($0)" } ?? "Oneshot")
        let group = entity.relationships?.first(where: { $0.type == "scanlation_group" })?.attributes?.name
        return Chapter(
            id: entity.id,
            title: title,
            chapterNumber: number,
            volumeNumber: entity.attributes.volume,
            publishedAt: entity.attributes.publishedAt,
            scanlator: group
        )
    }
}

private struct APIResponse<Entity: Decodable>: Decodable {
    let data: [Entity]
    let total: Int?
}

private struct APIObjectResponse<Entity: Decodable>: Decodable {
    let data: Entity
}

private struct APIEntity: Decodable {
    let id: String
    let type: String
    let attributes: APIAttributes
    let relationships: [APIRelationship]?
}

private struct APIAttributes: Decodable {
    let title: APIStringValue?
    let description: APIStringValue?
    let contentRating: String?
    let chapter: String?
    let volume: String?
    let publishedAt: Date?
    let status: String?
    let tags: [APITag]?
}

private struct APITag: Decodable {
    let attributes: APITagAttributes
}

private struct APITagAttributes: Decodable {
    let name: APIStringValue?
}

private enum APIStringValue: Decodable {
    case localized([String: String])
    case plain(String)

    init(from decoder: Decoder) throws {
        if let localized = try? decoder.singleValueContainer().decode([String: String].self) {
            self = .localized(localized)
        } else {
            self = .plain(try decoder.singleValueContainer().decode(String.self))
        }
    }

    func text(preferredLanguage: Bool) -> String? {
        switch self {
        case let .plain(value):
            return value.isEmpty ? nil : value
        case let .localized(values):
            guard !values.isEmpty else { return nil }
            if preferredLanguage {
                return values["en"] ?? values["ja-ro"] ?? values.values.sorted().first
            }
            return values.values.sorted().first
        }
    }
}

private struct APIRelationship: Decodable {
    let type: String
    let attributes: APIRelationshipAttributes?
}

private struct APIRelationshipAttributes: Decodable {
    let fileName: String?
    let name: String?
}

private struct AtHomeResponse: Decodable {
    let baseURL: URL
    let chapter: AtHomeChapter

    enum CodingKeys: String, CodingKey {
        case baseURL = "baseUrl"
        case chapter
    }
}

private struct AtHomeChapter: Decodable {
    let hash: String
    let data: [String]
    let dataSaver: [String]?
}

private extension JSONDecoder {
    static var mangaDex: JSONDecoder {
        let decoder = JSONDecoder()
        // MangaDex sends "2025-01-01T00:00:00+00:00", which .iso8601 handles.
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
