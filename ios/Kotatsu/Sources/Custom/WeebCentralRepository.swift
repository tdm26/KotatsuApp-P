import Foundation
import SwiftSoup

/// Port of Android's WeebCentral parser. Manga and chapter ids are WeebCentral's own ids.
struct WeebCentralRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "WEEBCENTRAL", name: "Weeb Central", language: "en", coverage: "Manga (ported from Android)")
    let client: SiteClient
    private let policyOverride: ContentPolicy?
    private let pageSize = 32

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "weebcentral.com", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        var value = Self.source
        value.domain = client.host
        return value
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/search"))
        var seen = Set<String>()
        let tags = try document.select("section[x-show=show_filter] div:contains(tags) fieldset label, fieldset label:has(input[name=included_tag])").array().compactMap { label -> FilterTag? in
            // The search takes the genre's name. The first input's own value only says whether it's ticked.
            let title = try (label.select("span").first()?.text() ?? label.text()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, seen.insert(title).inserted else { return nil }
            return FilterTag(key: title, title: title)
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed, .hiatus, .cancelled], kinds: MangaKind.allCases, allowsExcluding: true)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let sort: (String, String)
        switch order {
        case .popular: sort = ("Popularity", "Descending")
        case .updated: sort = ("Latest Updates", "Descending")
        case .newest: sort = ("Recently Added", "Descending")
        case .alphabetical: sort = ("Alphabet", "Ascending")
        }
        var items: [(String, String)] = [("limit", String(pageSize)), ("offset", String(page * pageSize))]
        let cleaned = query.replacingOccurrences(of: #"[^a-zA-Z0-9\s]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if !cleaned.isEmpty { items.append(("text", cleaned)) }
        items += [
            ("sort", cleaned.isEmpty ? sort.0 : "Best Match"), ("order", cleaned.isEmpty ? sort.1 : "Ascending"),
            ("official", "Any"), ("anime", "Any"), ("adult", "Any"), ("display_mode", "Full Display")
        ]
        items += filter.tags.sorted().map { ("included_tag", $0) } + filter.excluded.sorted().map { ("excluded_tag", $0) }
        if let kind = filter.kind { items.append(("included_type", kind.rawValue.capitalized)) }
        switch filter.status {
        case .ongoing: items.append(("included_status", "Ongoing"))
        case .completed: items.append(("included_status", "Complete"))
        case .hiatus: items.append(("included_status", "Hiatus"))
        case .cancelled: items.append(("included_status", "Canceled"))
        case .none: break
        }
        let document = try await client.document(client.url("/search/data", items), headers: ["HX-Request": "true"])
        return try parseList(document)
    }

    /// The id segment of "/series/<id>/<slug>" or "/chapters/<id>".
    static func idSegment(_ href: String) -> String? {
        guard let url = URL(string: href) else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        return parts.count >= 2 ? parts[1] : nil
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("article:has(section)").array().compactMap { article -> Manga? in
            guard let link = try article.select("a[href]").first(), let id = Self.idSegment(try link.absUrl("href")) else { return nil }
            let titleText = try article.select("div.text-ellipsis.truncate.text-white.text-center").first()?.text()
                ?? article.select("a.line-clamp-1, div.line-clamp-1").first()?.text()
            let alt = try article.select("picture img").first()?.attr("alt")
            let title = [titleText, alt?.replacingOccurrences(of: " cover", with: "")].compactMap { $0 }.first { !$0.isEmpty } ?? "Untitled"
            let image = try article.select("picture img").first()
            return Manga(id: id, sourceID: source.id, title: title, coverURL: image.flatMap(SiteClient.imageURL),
                         webURL: URL(string: "https://\(client.host)/series/\(id)"))
        })
    }

    /// "/series/id/name"
    func titleIDs(for link: URL) -> [String] {
        let parts = link.path.split(separator: "/").map(String.init)
        return parts.count >= 2 && parts[0] == "series" ? [parts[1]] : []
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url("/series/\(id)"))
        let manga = try parseDetails(document, id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        var chapterDocument = document
        if try document.select("#chapter-list > button[hx-get*=full-chapter-list]").first() != nil {
            chapterDocument = try await client.document(client.url("/series/\(id)/full-chapter-list"), headers: ["HX-Request": "true"])
        }
        return MangaDetails(manga: manga, chapters: try parseChapters(chapterDocument))
    }

    func parseDetails(_ document: Document, id: String) throws -> Manga {
        let sections = try document.select("section[x-data] > section").array()
        let left = sections.first
        let right = sections.count > 1 ? sections[1] : sections.first
        let title = try right?.select("h1").first()?.text() ?? document.select("h1").first()?.text() ?? ""
        let description = try right?.select("li:has(strong:contains(Description)) > p").first()?.text() ?? ""
        let tags = try left.map { SiteClient.texts(try $0.select("ul > li:has(strong:contains(Tag)) a")) } ?? []
        let authors = try left.map { SiteClient.texts(try $0.select("ul > li:has(strong:contains(Author)) > span > a")) } ?? []
        let status = try left?.select("ul > li:has(strong:contains(Status)) > a").first()?.text()
        let cover = try left?.select("img").first().flatMap(SiteClient.imageURL)
        let adultFlag = try left?.select("ul > li:has(strong:contains(Adult Content)) a").first()?.text()
        let rating: ContentRating = adultFlag == "Yes" || tags.contains { ["Adult", "Hentai", "Smut", "Mature"].contains($0) }
            ? .erotica : WordPressRepository.rating(for: tags)
        return Manga(
            id: id, sourceID: source.id, title: title, description: description, coverURL: cover,
            contentRating: rating, webURL: URL(string: "https://\(client.host)/series/\(id)"),
            tags: tags, authors: authors, status: status
        )
    }

    func parseChapters(_ document: Document) throws -> [Chapter] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var seen = Set<String>()
        let chapters = try document.select("div[x-data] > a[href]").array().compactMap { link -> Chapter? in
            guard let id = Self.idSegment(try link.absUrl("href")), seen.insert(id).inserted else { return nil }
            let name = try link.select("span.flex > span").first()?.text() ?? link.text()
            let date = try link.select("time[datetime]").first()?.attr("datetime")
            return Chapter(id: id, title: name, chapterNumber: SiteClient.chapterNumber(name),
                           publishedAt: date.flatMap { iso.date(from: $0) ?? ManhuaTopRepository.parseDate($0) })
        }
        return chapters.reversed()
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let url = client.url("/chapters/\(chapterID)/images", [("is_prev", "False"), ("reading_style", "long_strip")])
        let document = try await client.document(url, headers: ["HX-Request": "true"])
        let urls = try Self.pageURLs(document)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    static func pageURLs(_ document: Document) throws -> [URL] {
        var images = try document.select("section[x-data] > img").array()
        if images.isEmpty { images = try document.select("img").array() }
        return images.compactMap(SiteClient.imageURL)
    }
}
