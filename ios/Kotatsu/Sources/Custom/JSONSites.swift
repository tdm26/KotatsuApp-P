import Foundation

/// Small helpers for sites that answer in plain JSON.
private enum JSONSite {
    static func object(_ value: Any?) -> [String: Any] { value as? [String: Any] ?? [:] }
    static func list(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }

    static func text(_ value: Any?) -> String? {
        let text = (value as? String) ?? (value as? NSNumber)?.stringValue
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "2026-12-25T10:00:00.000Z" and the same without a time zone or fractions.
    static func date(_ value: Any?) -> Date? {
        guard let text = text(value) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.date(from: String(text.prefix(19)))
    }

    static func allow(_ manga: Manga, _ policy: ContentPolicy?) throws {
        guard SiteClient.currentPolicy(policy).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
    }

    static func pages(_ urls: [URL], referer: [String: String]) throws -> [Page] {
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: referer)
    }
}

/// Port of Android's HoneyMangaParser (Ukrainian).
struct HoneyMangaRepository: MangaRepository, @unchecked Sendable {
    static let images = "https://hmvolumestorage.b-cdn.net/public-resources"
    let client: SiteClient
    let api: SiteClient
    let finder: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "honey-manga.com.ua", name: "HoneyManga", session: session)
        api = SiteClient(domain: "data.api.honey-manga.com.ua", name: "HoneyManga", session: session)
        finder = SiteClient(domain: "search.api.honey-manga.com.ua", name: "HoneyManga", session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: "HONEYMANGA", name: "HoneyManga", language: "uk", coverage: "Manga and manhwa", domain: client.host)
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated] }

    private func post(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: api.url(path))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(SourceHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        client.referer.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        guard let json = try? JSONSerialization.jsonObject(with: try await api.http.data(for: request)) as? [String: Any] else {
            throw RepositoryError.decodingFailed
        }
        return json
    }

    func filterOptions() async throws -> FilterOptions {
        let names = try await api.json(api.url("/genres-tags/genres-list"), headers: client.referer) as? [String] ?? []
        return FilterOptions(tags: names.map { FilterTag(key: $0, title: $0) })
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let found: [[String: Any]]
        if !words.isEmpty {
            // The site's search has one page and needs three letters.
            guard page == 0, words.count >= 3 else { return [] }
            found = JSONSite.list(try await finder.json(finder.url("/v2/manga/pattern", [("query", words)]), headers: client.referer))
        } else {
            let filters: [[String: Any]] = filter.tags.isEmpty ? []
                : [["filterBy": "genres", "filterOperator": "ALL", "filterValue": filter.tags.sorted()]]
            let sort: [String: Any] = ["sortBy": order == .popular ? "likes" : "lastUpdated", "sortOrder": "DESC"]
            let body: [String: Any] = ["page": page + 1, "pageSize": 20, "sort": sort, "filters": filters]
            found = JSONSite.list(try await post("/v2/manga/cursor-list", body)["data"])
        }
        let policy = SiteClient.currentPolicy(policyOverride)
        return SiteClient.uniqueManga(found.compactMap(parseManga)).filter { policy.allows($0.contentRating) }
    }

    func parseManga(_ item: [String: Any]) -> Manga? {
        guard let id = JSONSite.text(item["id"]), let title = JSONSite.text(item["title"]) else { return nil }
        let tags = item["genresAndTags"] as? [String] ?? item["genres"] as? [String] ?? []
        let age = JSONSite.text(item["adult"]).flatMap { Int($0.filter(\.isNumber)) } ?? 0
        return Manga(
            id: id, sourceID: source.id, title: title,
            description: JSONSite.text(item["description"]) ?? "",
            coverURL: JSONSite.text(item["posterUrl"]).flatMap { URL(string: "\(Self.images)/\($0)?optimizer=image&width=512&height=512") },
            contentRating: age >= 18 ? .erotica : WordPressRepository.rating(for: tags),
            webURL: client.absoluteURL("/book/\(id)"),
            tags: tags,
            status: ["Онгоінг": "Ongoing", "Завершено": "Completed"][JSONSite.text(item["titleStatus"]) ?? ""]
        )
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        async let list = post("/v2/chapter/cursor-list", ["mangaId": id, "pageSize": 999_999, "page": 1, "sortOrder": "ASC"])
        let item = JSONSite.object(try await api.json(api.url("/manga/\(id)"), headers: client.referer))
        guard let manga = parseManga(item) else { throw RepositoryError.decodingFailed }
        try JSONSite.allow(manga, policyOverride)
        return MangaDetails(manga: manga, chapters: Self.parseChapters(try await list))
    }

    static func parseChapters(_ json: [String: Any]) -> [Chapter] {
        JSONSite.list(json["data"]).compactMap { item in
            guard let id = JSONSite.text(item["chapterResourcesId"]) else { return nil }
            let number = JSONSite.text(item["chapterNum"])
            return Chapter(id: id, title: JSONSite.text(item["title"]) ?? "Chapter \(number ?? "")", chapterNumber: number,
                           volumeNumber: JSONSite.text(item["volume"]), publishedAt: JSONSite.date(item["lastUpdated"]))
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        try JSONSite.pages(Self.parsePages(try await api.json(api.url("/chapter/frames/\(chapterID)"), headers: client.referer)), referer: client.referer)
    }

    /// Pages come as {"0": "file", "1": "file"}.
    static func parsePages(_ json: Any) -> [URL] {
        JSONSite.object(JSONSite.object(json)["resourceIds"])
            .compactMap { key, value in Int(key).flatMap { number in JSONSite.text(value).map { (number, $0) } } }
            .sorted { $0.0 < $1.0 }
            .compactMap { URL(string: "\(images)/\($0.1)") }
    }
}

/// Port of Android's LibSocialParser: Russian sites that share one server.
struct LibSocialRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
        /// The site's number on the shared server.
        let number: Int
        var coverage = "Manga in Russian"
    }

    static let sites = [
        Site(id: "MANGALIB", name: "MangaLib", domain: "mangalib.org", number: 1),
        Site(id: "YAOILIB", name: "SlashLib", domain: "v2.slashlib.me", number: 2, coverage: "Boys' love in Russian")
    ]
    private static let statuses: [Int: String] = [1: "Ongoing", 2: "Completed", 3: "Upcoming", 4: "Hiatus", 5: "Cancelled"]

    let site: Site
    let client: SiteClient
    let api: SiteClient
    private let policyOverride: ContentPolicy?

    init(site: Site, session: URLSession = .shared, policy: ContentPolicy? = nil) {
        self.site = site
        client = SiteClient(domain: site.domain, name: site.name, session: session)
        api = SiteClient(domain: "api.cdnlibs.org", name: site.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: site.id, name: site.name, language: "ru", coverage: site.coverage, domain: site.domain, family: "LibSocial")
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    /// Titles go by the last part of their address, "7965--chainsaw-man".
    func titleIDs(for link: URL) -> [String] {
        let parts = link.pathComponents
        guard let index = parts.firstIndex(of: "manga"), parts.indices.contains(index + 1) else { return [] }
        return [parts[index + 1]]
    }

    private func load(_ path: String, _ query: [(String, String)] = []) async throws -> [String: Any] {
        var headers = client.referer
        headers["Site-Id"] = String(site.number)
        return JSONSite.object(try await api.json(api.url(path, query), headers: headers))
    }

    func filterOptions() async throws -> FilterOptions {
        async let genres = load("/api/genres")
        async let tags = load("/api/tags")
        let found = parseTags(try await genres, prefix: "g") + parseTags(try await tags, prefix: "t")
        var seen = Set<String>()
        return FilterOptions(tags: found.filter { seen.insert($0.title).inserted }, statuses: MangaStatusFilter.allCases)
    }

    func parseTags(_ json: [String: Any], prefix: String) -> [FilterTag] {
        JSONSite.list(json["data"]).compactMap { item in
            guard let id = JSONSite.text(item["id"]), let name = JSONSite.text(item["name"]),
                  (item["site_ids"] as? [Int] ?? []).contains(site.number) else { return nil }
            return FilterTag(key: prefix + id, title: name)
        }
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        var fields = [("site_id[]", String(site.number)), ("page", String(page + 1))]
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { fields.append(("q", words)) }
        for tag in filter.tags.sorted() {
            fields.append((tag.hasPrefix("g") ? "genres[]" : "tags[]", String(tag.dropFirst())))
        }
        switch filter.status {
        case .ongoing?: fields.append(("status[]", "1"))
        case .completed?: fields.append(("status[]", "2"))
        case .hiatus?: fields.append(("status[]", "4"))
        case .cancelled?: fields.append(("status[]", "5"))
        case nil: break
        }
        switch order {
        case .updated: fields += [("sort_by", "last_chapter_at"), ("sort_type", "desc")]
        case .newest: fields += [("sort_by", "created_at"), ("sort_type", "desc")]
        case .alphabetical: fields += [("sort_by", "rus_name"), ("sort_type", "asc")]
        default: fields += [("sort_by", "views"), ("sort_type", "desc")]
        }
        let found = JSONSite.list(try await load("/api/manga", fields)["data"]).compactMap(parseManga)
        let policy = SiteClient.currentPolicy(policyOverride)
        return SiteClient.uniqueManga(found).filter { policy.allows($0.contentRating) }
    }

    func parseManga(_ item: [String: Any]) -> Manga? {
        guard let id = JSONSite.text(item["slug_url"]),
              let title = JSONSite.text(item["rus_name"]) ?? JSONSite.text(item["name"]) else { return nil }
        let cover = JSONSite.object(item["cover"])
        let names = { (key: String) in JSONSite.list(item[key]).compactMap { JSONSite.text($0["name"]) } }
        let tags = names("genres") + names("tags")
        // 4 and up is "18+".
        let age = JSONSite.object(item["ageRestriction"])["id"] as? Int ?? 0
        return Manga(
            id: id, sourceID: site.id, title: title,
            description: JSONSite.text(item["summary"]) ?? "",
            coverURL: (JSONSite.text(cover["default"]) ?? JSONSite.text(cover["thumbnail"])).flatMap { URL(string: $0) },
            contentRating: age >= 4 ? .erotica : WordPressRepository.rating(for: tags),
            webURL: client.absoluteURL("/ru/manga/\(id)"),
            tags: tags,
            authors: names("authors"),
            status: (JSONSite.object(item["status"])["id"] as? Int).flatMap { Self.statuses[$0] }
        )
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        async let list = load("/api/manga/\(id)/chapters")
        let fields = ["summary", "genres", "tags", "authors"].map { ("fields[]", $0) }
        guard let manga = parseManga(JSONSite.object(try await load("/api/manga/\(id)", fields)["data"])) else { throw RepositoryError.decodingFailed }
        try JSONSite.allow(manga, policyOverride)
        return MangaDetails(manga: manga, chapters: Self.parseChapters(try await list, manga: id))
    }

    /// A chapter can have several translations; paid ones that aren't open yet are left out.
    static func parseChapters(_ json: [String: Any], manga: String) -> [Chapter] {
        JSONSite.list(json["data"]).flatMap { item -> [Chapter] in
            guard let number = JSONSite.text(item["number"]) else { return [] }
            let volume = JSONSite.text(item["volume"]) ?? "0"
            return JSONSite.list(item["branches"]).compactMap { branch in
                if JSONSite.object(branch["restricted_view"])["is_open"] as? Bool == false { return nil }
                var id = "/api/manga/\(manga)/chapter?number=\(number)&volume=\(volume)"
                if let version = JSONSite.text(branch["branch_id"]), version != "0" { id += "&branch_id=\(version)" }
                return Chapter(id: id, title: JSONSite.text(item["name"]) ?? "Глава \(number)", chapterNumber: number,
                               volumeNumber: volume == "0" ? nil : volume, publishedAt: JSONSite.date(branch["created_at"]),
                               scanlator: JSONSite.list(branch["teams"]).first.flatMap { JSONSite.text($0["name"]) })
            }
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        async let constants = load("/api/constants", [("fields[]", "imageServers")])
        let chapter = try await load(chapterID)
        guard let server = imageServer(try await constants) else { throw RepositoryError.decodingFailed }
        return try JSONSite.pages(Self.parsePages(chapter, server: server), referer: client.referer)
    }

    func imageServer(_ json: [String: Any]) -> String? {
        let servers = JSONSite.list(JSONSite.object(json["data"])["imageServers"]).filter {
            ($0["site_ids"] as? [Int] ?? []).contains(site.number)
        }
        for id in ["main", "download", "secondary"] {
            if let server = servers.first(where: { JSONSite.text($0["id"]) == id }) { return JSONSite.text(server["url"]) }
        }
        return nil
    }

    static func parsePages(_ json: [String: Any], server: String) -> [URL] {
        let start = server.hasSuffix("/") ? String(server.dropLast()) : server
        return JSONSite.list(JSONSite.object(json["data"])["pages"]).compactMap { page in
            guard let path = JSONSite.text(page["url"]) else { return nil }
            let rest = String(path.drop { $0 == "/" })
            return URL(string: "\(start)/\(rest.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rest)")
        }
    }
}
