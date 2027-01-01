import Foundation

/// The platform EzManga, GenzToon, MagusToon and Qi Manga moved to in 2026. Everything comes from one JSON API.
struct EzManhwaRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
        /// The name the site gives its API's address.
        var apiPrefix = "vapi"
    }

    /// EZMANGA, SURYASCANS and MAGUSMANGA keep the ids they had on their old platforms, so libraries still match.
    static let sites: [Site] = [
        Site(id: "EZMANGA", name: "EzManga", domain: "ezmanga.org"),
        Site(id: "SURYASCANS", name: "GenzToon", domain: "genztoons.net"),
        Site(id: "MAGUSMANGA", name: "MagusToon", domain: "magustoon.org", apiPrefix: "api"),
        Site(id: "QIMANGA", name: "Qi Manga", domain: "qimanga.com", apiPrefix: "api")
    ]

    let site: Site
    let client: SiteClient
    let api: SiteClient
    private let policyOverride: ContentPolicy?

    init(site: Site, session: URLSession = .shared, policy: ContentPolicy? = nil) {
        self.site = site
        client = SiteClient(domain: site.domain, name: site.name, session: session)
        api = SiteClient(domain: "\(site.apiPrefix).\(site.domain)", name: site.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: site.id, name: site.name, language: "en", coverage: "Manhwa", domain: site.domain, family: "EzManhwa")
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let paging = [("page", String(page + 1)), ("perPage", "20")]
        let url = words.isEmpty
            ? api.url("/api/v1/series", paging + [("sort", order == .popular ? "popular" : "latest")])
            : api.url("/api/v1/series/search", paging + [("q", words)])
        return parseList(try await api.json(url, headers: client.referer))
    }

    func parseList(_ json: Any) -> [Manga] {
        let items = (json as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return SiteClient.uniqueManga(items.compactMap { item in
            guard (item["type"] as? String)?.uppercased() != "NOVEL", let slug = item["slug"] as? String else { return nil }
            return parseManga(item, id: "/series/\(slug)")
        })
    }

    func parseManga(_ item: [String: Any], id: String) -> Manga? {
        guard let title = item["title"] as? String else { return nil }
        let tags = (item["genres"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let people = ["author", "artist"].compactMap { (item[$0] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        var seen = Set<String>()
        return Manga(
            id: id, sourceID: site.id, title: title,
            description: (item["description"] as? String).map(IkenRepository.plainText) ?? "",
            coverURL: (item["cover"] as? String).flatMap { client.absoluteURL($0) },
            contentRating: WordPressRepository.rating(for: tags),
            webURL: client.absoluteURL("/series/\(Self.slug(id))"),
            tags: tags,
            authors: people.filter { !$0.isEmpty && seen.insert($0).inserted },
            status: Self.status(item["status"] as? String)
        )
    }

    static func status(_ value: String?) -> String? {
        switch value {
        case "MASS_RELEASED": return "Ongoing"
        case "HIATUS": return "Hiatus"
        default: return IkenRepository.status(value)
        }
    }

    /// The series part of an id: "/series/hero/", or "12|hero" from MagusToon's old platform.
    static func slug(_ id: String) -> String {
        id.split(whereSeparator: { $0 == "/" || $0 == "|" }).last.map(String.init) ?? id
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let slug = Self.slug(id)
        guard let item = try await api.json(api.url("/api/v1/series/\(slug)"), headers: client.referer) as? [String: Any],
              let manga = parseManga(item, id: id) else { throw RepositoryError.decodingFailed }
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        var newestFirst: [Chapter] = [], locked: [String] = []
        var page = 1
        while true {
            let json = try await api.json(
                api.url("/api/v1/series/\(slug)/chapters", [("page", String(page)), ("perPage", "100"), ("sort", "desc")]),
                headers: client.referer
            )
            newestFirst += Self.parseChapters(json, slug: slug)
            locked += Self.lockedNumbers(json)
            let total = ((json as? [String: Any])?["totalPages"] as? NSNumber)?.intValue ?? 1
            if page >= min(total, 100) { break }
            page += 1
        }
        var seen = Set<String>()
        return MangaDetails(manga: manga, chapters: newestFirst.filter { seen.insert($0.id).inserted }.reversed(), locked: locked)
    }

    static func lockedNumbers(_ json: Any) -> [String] {
        let items = (json as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return items.filter { ($0["requiresPurchase"] as? Bool) == true }.compactMap { ($0["number"] as? NSNumber)?.stringValue }
    }

    /// Chapters that have to be bought are left out because they can't be read here.
    static func parseChapters(_ json: Any, slug: String) -> [Chapter] {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let items = (json as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let chapterSlug = item["slug"] as? String, (item["requiresPurchase"] as? Bool) != true else { return nil }
            let number = (item["number"] as? NSNumber)?.stringValue
            let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let date = (item["becameFreeAt"] as? String) ?? (item["createdAt"] as? String)
            return Chapter(
                id: "/series/\(slug)/\(chapterSlug)",
                title: title.isEmpty ? (number.map { "Chapter \($0)" } ?? "Chapter") : title,
                chapterNumber: number ?? SiteClient.chapterNumber(chapterSlug),
                publishedAt: date.flatMap { fractional.date(from: $0) ?? plain.date(from: $0) }
            )
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let parts = (chapterID.split(separator: "?").first ?? "").split(separator: "/").map(String.init)
        guard parts.count >= 2 else { throw RepositoryError.invalidResponse }
        let path = "/api/v1/series/\(parts[parts.count - 2])/chapters/\(parts[parts.count - 1])"
        let json = try await api.json(api.url(path), headers: client.referer) as? [String: Any]
        if (json?["requiresPurchase"] as? Bool) == true {
            throw RepositoryError.unavailable("This chapter has to be bought on the website.")
        }
        let urls = (json?["images"] as? [[String: Any]] ?? []).compactMap { ($0["url"] as? String).flatMap { client.absoluteURL($0) } }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}
