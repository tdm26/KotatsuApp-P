import Foundation

/// Atsumaru (atsu.moe): an app of its own that gets everything as JSON from its server.
struct AtsumaruRepository: MangaRepository, @unchecked Sendable {
    private static let kinds = "Manga,Manwha,Manhua,OEL"
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "atsu.moe", name: "Atsumaru", session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: "ATSUMARU", name: "Atsumaru", language: "en", coverage: "Manga, manhwa and manhua", domain: client.host)
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated] }

    func titleIDs(for link: URL) -> [String] {
        let parts = link.pathComponents
        guard let place = parts.firstIndex(where: { $0 == "manga" || $0 == "read" }), parts.indices.contains(place + 1) else { return [] }
        return [parts[place + 1]]
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // The lists don't say which titles are for adults.
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        if !words.isEmpty {
            let answer = try await client.json(client.url("/collections/manga/documents/search", [
                ("q", words), ("query_by", "title,englishTitle,otherNames"), ("limit", "24"), ("page", String(page + 1)),
                ("query_by_weights", "3,2,1"), ("include_fields", "id,title,englishTitle,poster"), ("num_typos", "4,3,2")
            ]))
            return SiteClient.uniqueManga(JSONSite.list(JSONSite.object(answer)["hits"]).compactMap { parseManga(JSONSite.object($0["document"])) })
        }
        let answer = try await client.json(client.url("/api/infinite/" + (order == .updated ? "recentlyUpdated" : "trending"), [("page", String(page)), ("types", Self.kinds)]))
        return SiteClient.uniqueManga(JSONSite.list(JSONSite.object(answer)["items"]).compactMap(parseManga))
    }

    func parseManga(_ item: [String: Any]) -> Manga? {
        guard let id = JSONSite.text(item["id"]), let title = JSONSite.text(item["englishTitle"]) ?? JSONSite.text(item["title"]) else { return nil }
        let tags = Self.names(item["genres"]) + Self.names(item["tags"])
        return Manga(
            id: id, sourceID: source.id, title: title,
            description: JSONSite.text(item["synopsis"]) ?? "",
            coverURL: picture(item["poster"] ?? item["image"]),
            contentRating: (item["isAdult"] as? Bool) == true ? .pornographic : tags.isEmpty ? .unknown : WordPressRepository.rating(for: tags),
            webURL: client.absoluteURL("/manga/\(id)"),
            tags: tags, authors: Self.names(item["authors"]), status: JSONSite.text(item["status"])
        )
    }

    private static func names(_ value: Any?) -> [String] {
        value as? [String] ?? JSONSite.list(value).compactMap { JSONSite.text($0["name"]) }
    }

    /// A path on the site, alone or in an object with sizes.
    private func picture(_ value: Any?) -> URL? {
        guard let path = value as? String ?? JSONSite.text(JSONSite.object(value)["image"]), !path.isEmpty else { return nil }
        if path.hasPrefix("http") { return URL(string: path) }
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return client.absoluteURL("/" + (clean.hasPrefix("static/") ? clean : "static/" + clean))
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let page = JSONSite.object(JSONSite.object(try await client.json(client.url("/api/manga/page", [("id", id)])))["mangaPage"])
        guard let manga = parseManga(page) else { throw RepositoryError.decodingFailed }
        try JSONSite.allow(manga, policyOverride)
        var items: [[String: Any]] = []
        var number = 0
        while number < 100 {
            let answer = JSONSite.object(try await client.json(client.url("/api/manga/chapters", [("id", id), ("filter", "all"), ("sort", "desc"), ("page", String(number))])))
            let found = JSONSite.list(answer["chapters"])
            items += found
            number += 1
            guard !found.isEmpty, let pages = (answer["pages"] as? NSNumber)?.intValue, number < pages else { break }
        }
        return MangaDetails(manga: manga, chapters: Self.parseChapters(items, mangaID: id))
    }

    /// Oldest first; the site lists the newest first.
    static func parseChapters(_ items: [[String: Any]], mangaID: String) -> [Chapter] {
        var seen = Set<String>()
        return items.compactMap { item -> Chapter? in
            guard let id = JSONSite.text(item["id"]), seen.insert(id).inserted else { return nil }
            let number = (item["number"] as? NSNumber).map { $0.doubleValue.formatted(.number.grouping(.never).precision(.fractionLength(0...3)).locale(Locale(identifier: "en_US"))) }
            return Chapter(id: "\(mangaID)/\(id)", title: JSONSite.text(item["title"]) ?? "Chapter \(number ?? "")", chapterNumber: number,
                           publishedAt: JSONSite.date(item["createdAt"]))
        }.reversed()
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let parts = chapterID.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw RepositoryError.decodingFailed }
        let answer = try await client.json(client.url("/api/read/chapter", [("mangaId", parts[0]), ("chapterId", parts[1])]))
        let pages = JSONSite.list(JSONSite.object(JSONSite.object(answer)["readChapter"])["pages"])
        return try JSONSite.pages(pages.compactMap { picture($0["image"]) }, referer: client.referer)
    }
}
