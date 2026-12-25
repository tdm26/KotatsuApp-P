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

/// Port of Android's OTruyenParser: a Vietnamese site with a public API.
struct OTruyenRepository: MangaRepository, @unchecked Sendable {
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "otruyenapi.com", name: "Ổ Truyện", session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: "OTRUYEN", name: "Ổ Truyện", language: "vi", coverage: "Manga and manhwa", domain: "otruyen.cc")
    }
    var sortOrders: [MangaSortOrder] { [.updated] }

    func filterOptions() async throws -> FilterOptions {
        let json = JSONSite.object(try await client.json(client.url("/v1/api/the-loai")))
        let tags = JSONSite.list(JSONSite.object(json["data"])["items"]).compactMap { item -> FilterTag? in
            guard let slug = JSONSite.text(item["slug"]), let name = JSONSite.text(item["name"]) else { return nil }
            return FilterTag(key: slug, title: name)
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed], allowsMultipleTags: false)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let paging = [("page", String(page + 1))]
        let url: URL
        if !words.isEmpty {
            url = client.url("/v1/api/tim-kiem", [("keyword", words)] + paging)
        } else if let tag = filter.tags.first {
            url = client.url("/v1/api/the-loai/\(tag)", paging)
        } else {
            let list: String
            switch filter.status {
            case .completed: list = "hoan-thanh"
            case .ongoing: list = "dang-phat-hanh"
            default: list = "truyen-moi"
            }
            url = client.url("/v1/api/danh-sach/\(list)", paging)
        }
        return parseList(try await client.json(url))
    }

    func parseList(_ json: Any) -> [Manga] {
        let policy = SiteClient.currentPolicy(policyOverride)
        return SiteClient.uniqueManga(JSONSite.list(JSONSite.object(JSONSite.object(json)["data"])["items"]).compactMap(parseManga))
            .filter { policy.allows($0.contentRating) }
    }

    func parseManga(_ item: [String: Any]) -> Manga? {
        guard let slug = JSONSite.text(item["slug"]), let title = JSONSite.text(item["name"]) else { return nil }
        let genres = JSONSite.list(item["category"]).compactMap { JSONSite.text($0["name"]) }
        return Manga(
            id: slug, sourceID: source.id, title: title,
            description: JSONSite.text(item["content"]).map(IkenRepository.plainText) ?? "",
            coverURL: JSONSite.text(item["thumb_url"]).flatMap { URL(string: "https://img.otruyenapi.com/uploads/comics/\($0)") },
            contentRating: WordPressRepository.rating(for: genres),
            webURL: URL(string: "https://otruyen.cc/truyen-tranh/\(slug)"),
            tags: genres,
            authors: (item["author"] as? [String] ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty },
            status: ["ongoing": "Ongoing", "completed": "Completed", "coming_soon": "Upcoming"][JSONSite.text(item["status"]) ?? ""]
        )
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let json = try await client.json(client.url("/v1/api/truyen-tranh/\(id)"))
        let item = JSONSite.object(JSONSite.object(JSONSite.object(json)["data"])["item"])
        guard let manga = parseManga(item) else { throw RepositoryError.decodingFailed }
        try JSONSite.allow(manga, policyOverride)
        return MangaDetails(manga: manga, chapters: Self.parseChapters(item))
    }

    /// The same chapters can be on several servers; the first one is used.
    static func parseChapters(_ item: [String: Any]) -> [Chapter] {
        var seen = Set<String>()
        return JSONSite.list(item["chapters"]).flatMap { JSONSite.list($0["server_data"]) }.compactMap { chapter in
            guard let address = JSONSite.text(chapter["chapter_api_data"]) else { return nil }
            let number = JSONSite.text(chapter["chapter_name"])
            guard seen.insert(number ?? address).inserted else { return nil }
            return Chapter(id: address, title: JSONSite.text(chapter["chapter_title"]) ?? "Chapter \(number ?? "")", chapterNumber: number)
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        try JSONSite.pages(Self.parsePages(try await client.json(client.url(chapterID))), referer: ["Referer": "https://otruyen.cc/"])
    }

    static func parsePages(_ json: Any) -> [URL] {
        let data = JSONSite.object(JSONSite.object(json)["data"])
        let item = JSONSite.object(data["item"])
        guard let host = JSONSite.text(data["domain_cdn"]), let path = JSONSite.text(item["chapter_path"]) else { return [] }
        return JSONSite.list(item["chapter_image"]).compactMap { JSONSite.text($0["image_file"]) }.compactMap { URL(string: "\(host)/\(path)/\($0)") }
    }
}

/// Port of Android's Shinigami parser (Indonesian).
struct ShinigamiRepository: MangaRepository, @unchecked Sendable {
    let client: SiteClient
    let api: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "id.shinigami.asia", name: "Shinigami", session: session)
        api = SiteClient(domain: "api.shngm.io", name: "Shinigami", session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: "SHINIGAMI", name: "Shinigami", language: "id", coverage: "Manga, manhwa and manhua", domain: client.host)
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated] }

    private func get(_ path: String, _ query: [(String, String)] = []) async throws -> [String: Any] {
        JSONSite.object(try await api.json(api.url("/v1" + path, query), headers: client.referer))
    }

    func filterOptions() async throws -> FilterOptions {
        let tags = JSONSite.list(try await get("/genre/list")["data"]).compactMap { item -> FilterTag? in
            guard let slug = JSONSite.text(item["slug"]), let name = JSONSite.text(item["name"]) else { return nil }
            return FilterTag(key: slug, title: name.capitalized)
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed, .hiatus])
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        var values = [("page", String(page + 1)), ("page_size", "24"), ("sort", order == .popular ? "popularity" : "latest"), ("sort_order", "desc")]
        if let status = filter.status { values.append(("status", status.rawValue)) }
        if !filter.tags.isEmpty { values += [("genre_include", filter.tags.sorted().joined(separator: ",")), ("genre_include_mode", "and")] }
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { values.append(("q", words)) }
        let policy = SiteClient.currentPolicy(policyOverride)
        return SiteClient.uniqueManga(JSONSite.list(try await get("/manga/list", values)["data"]).compactMap(parseManga))
            .filter { policy.allows($0.contentRating) }
    }

    func parseManga(_ item: [String: Any]) -> Manga? {
        guard let id = JSONSite.text(item["manga_id"]), let title = JSONSite.text(item["title"]) else { return nil }
        let groups = JSONSite.object(item["taxonomy"])
        func names(_ group: String) -> [String] { JSONSite.list(groups[group]).compactMap { JSONSite.text($0["name"]) } }
        let cover = JSONSite.text(item["cover_portrait_url"]) ?? JSONSite.text(item["cover_image_url"])
        return Manga(
            id: "/manga/detail/\(id)", sourceID: source.id, title: title,
            description: JSONSite.text(item["description"]) ?? "",
            coverURL: cover.flatMap(URL.init(string:)),
            contentRating: WordPressRepository.rating(for: names("Genre")),
            webURL: client.absoluteURL("/series/\(id)"),
            tags: names("Genre"), authors: names("Author"),
            status: ["1": "Ongoing", "2": "Completed", "3": "Hiatus"][JSONSite.text(item["status"]) ?? ""]
        )
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let number = id.split(separator: "/").last.map(String.init) ?? id
        async let list = get("/chapter/\(number)/list", [("page", "1"), ("page_size", "9999"), ("sort_by", "chapter_number"), ("sort_order", "asc")])
        guard let manga = parseManga(JSONSite.object(try await get("/manga/detail/\(number)")["data"])) else { throw RepositoryError.decodingFailed }
        try JSONSite.allow(manga, policyOverride)
        return MangaDetails(manga: manga, chapters: Self.parseChapters(try await list))
    }

    static func parseChapters(_ json: [String: Any]) -> [Chapter] {
        JSONSite.list(json["data"]).compactMap { item in
            guard let id = JSONSite.text(item["chapter_id"]) else { return nil }
            let number = JSONSite.text(item["chapter_number"])
            return Chapter(id: "chapter/detail/\(id)", title: JSONSite.text(item["chapter_title"]) ?? "Chapter \(number ?? "")",
                           chapterNumber: number, publishedAt: JSONSite.date(item["release_date"]))
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        try JSONSite.pages(Self.parsePages(try await get("/" + chapterID)), referer: client.referer)
    }

    static func parsePages(_ json: [String: Any]) -> [URL] {
        let data = JSONSite.object(json["data"])
        let chapter = JSONSite.object(data["chapter"])
        let host = JSONSite.text(data["base_url"]) ?? "https://storage.shngm.id"
        guard let path = JSONSite.text(chapter["path"]) else { return [] }
        return (chapter["data"] as? [String] ?? []).compactMap { URL(string: host + path + $0) }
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

/// Port of Android's DesuMeParser (Russian). The site asks apps to say what they are.
struct DesuRepository: MangaRepository, @unchecked Sendable {
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "x.desu.city", name: "Desu", session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: "DESUME", name: "Desu", language: "ru", coverage: "Manga and manhwa", domain: client.host)
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    private func get(_ path: String, _ query: [(String, String)] = []) async throws -> Any? {
        JSONSite.object(try await client.json(client.url(path, query), headers: ["User-Agent": SourceHTTP.appUserAgent]))["response"]
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        let sort: String
        switch order {
        case .popular: sort = "popular"
        case .updated: sort = "updated"
        case .newest: sort = "id"
        case .alphabetical: sort = "name"
        }
        var values = [("limit", "20"), ("order", sort), ("page", String(page + 1))]
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty {
            guard page == 0 else { return [] }
            values.append(("search", words))
        }
        let policy = SiteClient.currentPolicy(policyOverride)
        return SiteClient.uniqueManga(JSONSite.list(try await get("/manga/api/", values)).compactMap(parseManga))
            .filter { policy.allows($0.contentRating) }
    }

    /// Lists name genres as "Action, Drama"; a title's own page has them as objects.
    func parseManga(_ item: [String: Any]) -> Manga? {
        guard let id = JSONSite.text(item["id"]), let title = JSONSite.text(item["russian"]) ?? JSONSite.text(item["name"]) else { return nil }
        let plain = JSONSite.text(item["genres"])?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let genres = plain ?? JSONSite.list(item["genres"]).compactMap { JSONSite.text($0["text"]) }
        let cover = JSONSite.object(item["image"])
        let isAdult = (JSONSite.text(item["age_limit"]) ?? "").hasPrefix("18")
        return Manga(
            id: "/manga/api/\(id)", sourceID: source.id, title: title,
            description: JSONSite.text(item["description"]).map(IkenRepository.plainText) ?? "",
            coverURL: (JSONSite.text(cover["original"]) ?? JSONSite.text(cover["preview"])).flatMap { client.absoluteURL($0) },
            contentRating: isAdult ? .erotica : WordPressRepository.rating(for: genres),
            webURL: JSONSite.text(item["url"]).flatMap { client.absoluteURL($0) },
            tags: genres,
            status: ["ongoing": "Ongoing", "released": "Completed"][JSONSite.text(item["status"]) ?? ""]
        )
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let item = JSONSite.object(try await get(id))
        guard let manga = parseManga(item) else { throw RepositoryError.decodingFailed }
        try JSONSite.allow(manga, policyOverride)
        return MangaDetails(manga: manga, chapters: Self.parseChapters(item, mangaID: id))
    }

    static func parseChapters(_ item: [String: Any], mangaID: String) -> [Chapter] {
        // Newest first on the site.
        JSONSite.list(JSONSite.object(item["chapters"])["list"]).reversed().compactMap { chapter in
            guard let id = JSONSite.text(chapter["id"]) else { return nil }
            let number = JSONSite.text(chapter["ch"])
            return Chapter(
                id: "\(mangaID)/chapter/\(id)", title: JSONSite.text(chapter["title"]) ?? "Chapter \(number ?? "")", chapterNumber: number,
                volumeNumber: JSONSite.text(chapter["vol"]),
                publishedAt: (chapter["date"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            )
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let item = JSONSite.object(try await get(chapterID))
        return try JSONSite.pages(Self.parsePages(item, client: client), referer: client.referer)
    }

    static func parsePages(_ item: [String: Any], client: SiteClient) -> [URL] {
        JSONSite.list(JSONSite.object(item["pages"])["list"]).compactMap { JSONSite.text($0["img"]).flatMap { client.absoluteURL($0) } }
    }
}
