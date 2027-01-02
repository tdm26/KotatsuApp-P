import Foundation

/// Port of Android's MangAdventureParser, a reader for small groups with an API.
struct MangAdventureRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
    }

    static let sites = [
        Site(id: "ARCRELIGHT", name: "Arc-Relight", domain: "arc-relight.com"),
        Site(id: "ASSORTEDSCANS", name: "AssortedScans", domain: "assortedscans.com")
    ]

    let site: Site
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(site: Site, session: URLSession = .shared, policy: ContentPolicy? = nil) {
        self.site = site
        client = SiteClient(domain: site.domain, name: site.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: site.id, name: site.name, language: "en", coverage: "Manga by one group", domain: site.domain, family: "MangAdventure")
    }
    var sortOrders: [MangaSortOrder] { [.updated, .popular, .alphabetical] }

    private func results(_ path: String, _ query: [(String, String)] = []) async throws -> [[String: Any]] {
        let json = try await client.json(client.url("/api/v2/\(path)", query)) as? [String: Any]
        return json?["results"] as? [[String: Any]] ?? []
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        let sort: String
        switch order {
        case .popular: sort = "-views"
        case .alphabetical: sort = "title"
        default: sort = "-latest_upload"
        }
        var items = [("limit", "25"), ("page", String(page + 1)), ("sort", sort)]
        if !query.isEmpty { items.append(("title", query)) }
        do {
            return parseList(try await results("series", items))
        } catch RepositoryError.requestFailed where page > 0 {
            // Past the last page.
            return []
        }
    }

    func parseList(_ items: [[String: Any]]) -> [Manga] {
        items.compactMap { item in
            // Licensed series have no chapters here.
            guard let slug = item["slug"] as? String, let title = item["title"] as? String, !(item["chapters"] is NSNull) else { return nil }
            return Manga(id: slug, sourceID: site.id, title: title, coverURL: (item["cover"] as? String).flatMap(client.absoluteURL),
                         contentRating: .unknown, webURL: (item["url"] as? String).flatMap(client.absoluteURL))
        }
    }

    /// "/reader/hero/", with the chapter after it or not.
    func titleIDs(for link: URL) -> [String] {
        let parts = link.path.split(separator: "/").map(String.init)
        return parts.count >= 2 && parts[0] == "reader" ? [parts[1]] : []
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let info = try await client.json(client.url("/api/v2/series/\(id)")) as? [String: Any] ?? [:]
        let manga = parseManga(info, id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return MangaDetails(manga: manga, chapters: Self.parseChapters(try await results("series/\(id)/chapters", [("date_format", "timestamp")])))
    }

    func parseManga(_ info: [String: Any], id: String) -> Manga {
        let tags = info["categories"] as? [String] ?? []
        let rated = WordPressRepository.rating(for: tags)
        var seen = Set<String>()
        let people = ((info["authors"] as? [String] ?? []) + (info["artists"] as? [String] ?? [])).filter { seen.insert($0).inserted }
        let status = ["ongoing": "Ongoing", "completed": "Completed", "canceled": "Cancelled", "hiatus": "On hiatus"][info["status"] as? String ?? ""]
        return Manga(
            id: id, sourceID: site.id, title: info["title"] as? String ?? id, description: info["description"] as? String ?? "",
            coverURL: (info["cover"] as? String).flatMap(client.absoluteURL),
            contentRating: rated == .safe && tags.isEmpty ? .unknown : rated,
            webURL: (info["url"] as? String).flatMap(client.absoluteURL), tags: tags, authors: people, status: status
        )
    }

    /// Oldest first, whatever the site's order.
    static func parseChapters(_ items: [[String: Any]]) -> [Chapter] {
        let chapters = items.compactMap { item -> (volume: Int, number: Double, chapter: Chapter)? in
            guard let id = item["id"] as? Int else { return nil }
            let number = (item["number"] as? NSNumber)?.doubleValue ?? 0
            let volume = item["volume"] as? Int ?? 0
            let seconds = (item["published"] as? String).flatMap(Double.init) ?? (item["published"] as? NSNumber)?.doubleValue
            return (volume, number, Chapter(
                id: String(id), title: item["title"] as? String ?? item["full_title"] as? String ?? "",
                chapterNumber: number == number.rounded() ? String(Int(number)) : String(number), volumeNumber: volume > 0 ? String(volume) : nil,
                // Some versions of the reader count in milliseconds.
                publishedAt: seconds.map { Date(timeIntervalSince1970: $0 > 100_000_000_000 ? $0 / 1000 : $0) },
                scanlator: (item["groups"] as? [String])?.joined(separator: ", ")
            ))
        }
        // Chapters that aren't in a volume yet are the newest.
        let place = { (volume: Int) -> Int in volume == 0 ? Int.max : volume }
        return chapters.sorted { a, b in
            a.volume == b.volume ? a.number < b.number : place(a.volume) < place(b.volume)
        }.map(\.chapter)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let urls = try await results("chapters/\(chapterID)/pages").compactMap { ($0["image"] as? String).flatMap(client.absoluteURL) }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}
