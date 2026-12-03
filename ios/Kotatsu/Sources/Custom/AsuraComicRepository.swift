import Foundation
import SwiftSoup

/// AsuraComic. The Android parser targeted asuracomic.net; the site has since moved to
/// asurascans.com with a new Astro layout, so this follows the live site (checked Dec 2026).
struct AsuraComicRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "ASURASCANS", name: "AsuraComic", language: "en", coverage: "Manhwa (ported from Android)")
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "asurascans.com", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        var value = Self.source
        value.domain = client.host
        return value
    }
    var sortOrders: [MangaSortOrder] { [.updated, .popular, .newest, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    /// Genres from the site's browse filters (asurascans.com, Dec 2026).
    static let genres = ["Action", "Adventure", "Comedy", "Drama", "Fantasy", "Horror", "Martial Arts", "Romance",
                         "Sci-Fi", "School Life", "Slice of Life", "Supernatural"]

    func filterOptions() async throws -> FilterOptions {
        FilterOptions(
            tags: Self.genres.map { FilterTag(key: $0.lowercased().replacingOccurrences(of: " ", with: "-"), title: $0) },
            statuses: [.ongoing, .completed, .hiatus, .cancelled]
        )
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        var items: [(String, String)] = []
        if !query.isEmpty { items.append(("search", query)) }
        if !filter.tags.isEmpty { items.append(("genres", filter.tags.sorted().joined(separator: ","))) }
        switch filter.status {
        case .ongoing: items.append(("status", "ongoing"))
        case .completed: items.append(("status", "completed"))
        case .hiatus: items.append(("status", "hiatus"))
        case .cancelled: items.append(("status", "dropped"))
        case .none: break
        }
        switch order {
        case .popular: items.append(("sort", "popular"))
        case .newest: items.append(("sort", "newest"))
        case .alphabetical: items += [("sort", "name"), ("order", "asc")]
        case .updated: break
        }
        if page > 0 { items.append(("page", String(page + 1))) }
        return try parseList(await client.document(client.url("/browse/comics", items)))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        var cards = try document.select("div.series-card").array()
        if cards.isEmpty { cards = try document.select("div.grid > a[href^='/comics/']").array() }
        return SiteClient.uniqueManga(try cards.compactMap { card -> Manga? in
            guard let link = try card.select("a[href*='/comics/']").first() ?? (card.tagName() == "a" ? card : nil),
                  let path = client.relativePath(try link.attr("href")) else { return nil }
            let image = try card.select("img").first()
            let heading = try card.select("h3").first()?.text()
            let title = try [heading, image?.attr("alt")].compactMap { $0 }.first { !$0.isEmpty } ?? "Untitled"
            return Manga(id: path, sourceID: source.id, title: title, coverURL: image.flatMap(SiteClient.imageURL), webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url(id))
        let result = try parseDetails(document, path: id)
        guard SiteClient.currentPolicy(policyOverride).allows(result.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return result
    }

    func parseDetails(_ document: Document, path: String) throws -> MangaDetails {
        let title = try document.select("h1").first()?.text() ?? ""
        let description = try document.select("#description-text").first()?.text() ?? ""
        let tags = SiteClient.texts(try document.select("a[href*='genres=']"))
        let cover = try document.select("img[src*='/covers/']").array().first { (try? $0.attr("alt")) == title }.flatMap(SiteClient.imageURL)
        let ogImage = try document.select("meta[property=og:image]").attr("content")
        let manga = Manga(
            id: path, sourceID: source.id, title: title, description: description,
            coverURL: cover ?? URL(string: ogImage),
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path), tags: tags
        )
        var seen = Set<String>()
        let chapters = try document.select("a[href*='/chapter/']").array().compactMap { link -> Chapter? in
            if link.hasAttr("data-continue-link") { return nil }
            guard let chapterPath = client.relativePath(try link.attr("href")), seen.insert(chapterPath).inserted else { return nil }
            let spans = try link.select("span").array()
            let name = try spans.first?.text() ?? link.text()
            let subtitle = try link.select("span.truncate").first()?.text()
            let date = try spans.last?.text()
            let title = [name, subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " - ")
            return Chapter(id: chapterPath, title: title, chapterNumber: SiteClient.chapterNumber(name),
                           publishedAt: WordPressDates.parse(date, pattern: "MMMM d, yyyy", language: "en"))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        let urls = try Self.pageURLs(document)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found. This chapter may be locked on the website.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    /// The reader's Astro island props list every page: `"pages":[1,[[0,{"url":[0,"https://…"]…`.
    static func pageURLs(_ document: Document) throws -> [URL] {
        for island in try document.select("astro-island[props*='asura-images/chapters']").array() {
            let props = try island.attr("props")
            let regex = try NSRegularExpression(pattern: #"\"url\":\[0,\"(https?://[^\"]+/chapters/[^\"]+)\"\]"#)
            let urls = regex.matches(in: props, range: NSRange(props.startIndex..., in: props)).compactMap { match -> URL? in
                guard let range = Range(match.range(at: 1), in: props) else { return nil }
                return URL(string: String(props[range]))
            }
            if !urls.isEmpty { return urls }
        }
        return try document.select("img[alt^='Page '], img[src*='/chapters/']").array().compactMap(SiteClient.imageURL)
    }
}
