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
