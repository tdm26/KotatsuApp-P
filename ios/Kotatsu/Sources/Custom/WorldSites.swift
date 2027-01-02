import Foundation
import SwiftSoup

/// Port of Android's RemangaParser (Russian). Paid chapters are left out.
struct ReMangaRepository: MangaRepository, @unchecked Sendable {
    private static let statuses: [Int: String] = [1: "Completed", 2: "Ongoing", 3: "Hiatus", 4: "Cancelled", 5: "Upcoming"]

    let client: SiteClient
    let api: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "remanga.org", name: "ReManga", session: session)
        api = SiteClient(domain: "api.remanga.org", name: "ReManga", session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: "REMANGA", name: "ReManga", language: "ru", coverage: "Manga, manhwa and manhua in Russian", domain: client.host)
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest] }

    /// Titles go by the part after /manga/.
    func titleIDs(for link: URL) -> [String] {
        let parts = link.pathComponents
        guard let index = parts.firstIndex(of: "manga"), parts.indices.contains(index + 1) else { return [] }
        return [parts[index + 1]]
    }

    func filterOptions() async throws -> FilterOptions {
        let json = JSONSite.object(try await api.json(api.url("/api/forms/titles/", [("get", "genres")]), headers: client.referer))
        let tags = JSONSite.list(JSONSite.object(json["content"])["genres"]).compactMap { item -> FilterTag? in
            guard let id = JSONSite.text(item["id"]), let name = JSONSite.text(item["name"]) else { return nil }
            return FilterTag(key: id, title: name.capitalized)
        }
        return FilterOptions(tags: tags, statuses: MangaStatusFilter.allCases)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        // The list doesn't always say which titles are for adults.
        let policy = SiteClient.currentPolicy(policyOverride)
        guard policy.allows(.unknown) else { return [] }
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sort = order == .updated ? "-chapter_date" : order == .newest ? "-id" : "-rating"
        var fields = [("page", String(page + 1)), ("count", "20"), ("ordering", sort)]
        if !words.isEmpty { fields.append(("query", words)) }
        fields += filter.tags.sorted().map { ("genres", $0) }
        switch filter.status {
        case .ongoing?: fields.append(("status", "2"))
        case .completed?: fields.append(("status", "1"))
        case .hiatus?: fields.append(("status", "3"))
        case .cancelled?: fields.append(("status", "4"))
        case nil: break
        }
        let path = words.isEmpty ? "/api/v2/search/catalog/" : "/api/v2/search/"
        let json = JSONSite.object(try await api.json(api.url(path, fields), headers: client.referer))
        return SiteClient.uniqueManga(JSONSite.list(json["results"]).compactMap(parseManga)).filter { policy.allows($0.contentRating) }
    }

    func parseManga(_ item: [String: Any]) -> Manga? {
        guard let id = JSONSite.text(item["dir"]), let title = JSONSite.text(item["main_name"]) else { return nil }
        let cover = JSONSite.object(item["cover"])
        let tags = JSONSite.list(item["genres"]).compactMap { JSONSite.text($0["name"])?.capitalized }
        let rated = WordPressRepository.rating(for: tags)
        let rating: ContentRating
        switch JSONSite.object(item["age_limit"])["id"] as? Int {
        case 0?: rating = rated
        case 1?: rating = rated == .safe ? .suggestive : rated
        case nil: rating = rated == .safe ? .unknown : rated
        default: rating = .erotica
        }
        return Manga(
            id: id, sourceID: source.id, title: title,
            description: (try? SwiftSoup.parse(JSONSite.text(item["description"]) ?? "").text()) ?? "",
            coverURL: (JSONSite.text(cover["high"]) ?? JSONSite.text(cover["mid"])).flatMap { api.absoluteURL($0) },
            contentRating: rating,
            webURL: client.absoluteURL("/manga/\(id)/main"),
            tags: tags,
            status: (JSONSite.object(item["status"])["id"] as? Int).flatMap { Self.statuses[$0] }
        )
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let item = JSONSite.object(try await api.json(api.url("/api/v2/titles/\(id)/"), headers: client.referer))
        guard let manga = parseManga(item) else { throw RepositoryError.decodingFailed }
        try JSONSite.allow(manga, policyOverride)
        var chapters: [Chapter] = [], locked: [String] = []
        for branch in JSONSite.list(item["branches"]).compactMap({ JSONSite.text($0["id"]) }) {
            var newestFirst: [Chapter] = []
            for page in 1...20 {
                let json = JSONSite.object(try await api.json(api.url("/api/v2/titles/chapters/", [
                    ("branch_id", branch), ("page", String(page)), ("count", "500")
                ]), headers: client.referer))
                let items = JSONSite.list(json["results"])
                newestFirst += Self.parseChapters(items)
                locked += items.filter(Self.isLocked).compactMap { JSONSite.text($0["chapter"]) }
                if items.count < 500 { break }
            }
            chapters += newestFirst.reversed()
        }
        return MangaDetails(manga: manga, chapters: chapters, locked: locked)
    }

    private static func isLocked(_ item: [String: Any]) -> Bool { item["is_paid"] as? Bool == true && item["is_bought"] as? Bool != true }

    static func parseChapters(_ items: [[String: Any]]) -> [Chapter] {
        items.compactMap { item in
            guard let id = JSONSite.text(item["id"]) else { return nil }
            if isLocked(item) { return nil }
            let number = JSONSite.text(item["chapter"])
            return Chapter(id: id, title: JSONSite.text(item["name"]) ?? "Глава \(number ?? "")", chapterNumber: number,
                           volumeNumber: JSONSite.text(item["tome"]), publishedAt: JSONSite.date(item["upload_date"]),
                           scanlator: JSONSite.list(item["publishers"]).first.flatMap { JSONSite.text($0["name"]) })
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        try JSONSite.pages(Self.parsePages(try await api.json(api.url("/api/v2/titles/chapters/\(chapterID)/"), headers: client.referer)), referer: client.referer)
    }

    /// A page cut into strips comes as a list of its own.
    static func parsePages(_ json: Any) -> [URL] {
        (JSONSite.object(json)["pages"] as? [Any] ?? [])
            .flatMap { $0 as? [Any] ?? [$0] }
            .compactMap { JSONSite.text(JSONSite.object($0)["link"]).flatMap { URL(string: $0) } }
    }
}

/// Port of Android's Baozimh parser (Chinese).
struct BaozimhRepository: MangaRepository, @unchecked Sendable {
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "www.baozimh.com", name: "Baozimh", session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: "BAOZIMH", name: "Baozimh (包子漫畫)", language: "zh", coverage: "Manhua, manga and manhwa in Chinese", domain: client.host)
    }
    var sortOrders: [MangaSortOrder] { [.popular] }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/classify"))
        var seen = Set<String>()
        let tags = try document.select("div.nav a.item[href*=type=]").array().compactMap { link -> FilterTag? in
            let address = try link.attr("href") + "&"
            guard let key = address.between("type=", "&"), key != "all", !key.isEmpty, seen.insert(key).inserted else { return nil }
            return FilterTag(key: key, title: try link.text())
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed], allowsMultipleTags: false)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        // The list doesn't say which titles are for adults.
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.isEmpty else {
            // The site's search has one page.
            guard page == 0 else { return [] }
            return try parseSearch(try await client.document(client.url("/search", [("q", words)])))
        }
        let state = filter.status == .ongoing ? "serial" : filter.status == .completed ? "pub" : "all"
        return parseList(try await client.json(client.url("/api/bzmhq/amp_comic_list", [
            ("filter", "*"), ("region", "all"), ("type", filter.tags.first ?? "all"), ("state", state), ("limit", "36"), ("page", String(page + 1))
        ])))
    }

    func parseList(_ json: Any) -> [Manga] {
        SiteClient.uniqueManga(JSONSite.list(JSONSite.object(json)["items"]).compactMap { item in
            guard let slug = JSONSite.text(item["comic_id"]), let title = JSONSite.text(item["name"]) else { return nil }
            let id = "/comic/\(slug)"
            return Manga(id: id, sourceID: source.id, title: title,
                         coverURL: JSONSite.text(item["topic_img"]).flatMap { URL(string: "https://static-tw.baozimh.com/cover/\($0)") },
                         contentRating: .unknown, webURL: client.absoluteURL(id),
                         authors: JSONSite.text(item["author"]).map { [$0] } ?? [])
        })
    }

    func parseSearch(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div.comics-card").array().compactMap { card -> Manga? in
            guard let link = try card.select("a").first(), let id = client.relativePath(try link.attr("href")),
                  let title = try card.select(".comics-card__title h3").first()?.text() else { return nil }
            return Manga(id: id, sourceID: source.id, title: title, coverURL: try card.select("amp-img").first().flatMap(SiteClient.imageURL),
                         contentRating: .unknown, webURL: client.absoluteURL(id))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url(id))
        let manga = try parseManga(document, id: id)
        try JSONSite.allow(manga, policyOverride)
        return MangaDetails(manga: manga, chapters: try parseChapters(document))
    }

    func parseManga(_ document: Document, id: String) throws -> Manga {
        let labels = SiteClient.texts(try document.select(".tag-list span.tag"))
        let title = try document.select("h1.comics-detail__title, h1").first()?.text() ?? ""
        return Manga(
            id: id, sourceID: source.id, title: title.isEmpty ? id : title,
            description: try document.select(".comics-detail__desc").first()?.text() ?? "",
            coverURL: try document.select("meta[property=og:image]").first().flatMap { try URL(string: $0.attr("content")) },
            contentRating: .unknown, webURL: client.absoluteURL(id), tags: Array(labels.dropFirst()),
            authors: SiteClient.texts(try document.select("h2.comics-detail__author")),
            status: labels.first == "連載中" ? "Ongoing" : labels.first == "已完結" ? "Completed" : nil
        )
    }

    /// The first chapters and the rest are in two lists, oldest first. A new title has only its latest ones, newest first.
    func parseChapters(_ document: Document) throws -> [Chapter] {
        let sorted = try document.select("#chapter-items div.comics-chapters a, #chapters_other_list div.comics-chapters a").array()
        let links: [Element] = try sorted.isEmpty ? document.select("a.comics-chapters__item").array().reversed() : sorted
        var seen = Set<String>()
        return try links.compactMap { link -> Chapter? in
            guard let id = client.relativePath(try link.attr("href")), seen.insert(id).inserted else { return nil }
            let title = try link.text()
            return Chapter(id: id, title: title, chapterNumber: Self.number(title))
        }
    }

    /// "第12話 名稱"
    static func number(_ title: String) -> String? {
        guard let range = title.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression) else { return nil }
        return String(title[range])
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        var address = client.url(chapterID)
        var urls: [URL] = []
        // Long chapters go on at name_2.html, name_3.html and so on.
        for part in 2...40 {
            let document = try await client.document(address)
            urls += try Self.parsePages(document)
            guard let next = try Self.nextPart(document, part: part), let link = URL(string: next, relativeTo: address) else { break }
            address = link.absoluteURL
        }
        return try JSONSite.pages(urls, referer: client.referer)
    }

    static func parsePages(_ document: Document) throws -> [URL] {
        let buttons = try document.select("button.pure-button[on]").array().compactMap { button -> URL? in
            guard let address = (try button.attr("on") + "?t=").between(": '", "?t=") else { return nil }
            return URL(string: String(address.prefix { $0 != "'" }))
        }
        return try buttons.isEmpty ? document.select(".comic-contain amp-img, .comic-contain img").array().compactMap(SiteClient.imageURL) : buttons
    }

    static func nextPart(_ document: Document, part: Int) throws -> String? {
        let next = try document.select("a#next-chapter").first()?.attr("href") ?? ""
        return next.hasSuffix("_\(part).html") ? next : nil
    }
}
