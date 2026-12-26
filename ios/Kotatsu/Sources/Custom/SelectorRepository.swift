import Foundation
import SwiftSoup

/// Sites with plain pages and a layout of their own, described by where things are on the page.
/// Ports of Android's VyManga, MyComicList and ReadOnePiece parsers.
struct SelectorRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
        var coverage = "Manga (ported from Android)"
        let orders: [MangaSortOrder]
        /// Address of a list page, counted from 1. Nil when there is no such page.
        let list: @Sendable (_ query: String, _ order: MangaSortOrder, _ page: Int) -> (path: String, query: [(String, String)])?
        /// The site has no search, so titles are picked from its list here.
        var searchesHere = false
        let item: String
        /// The title's link inside an item; its text is the title unless `itemTitle` is given.
        let itemLink: String
        var itemTitle: String?
        var cover: String?
        let summary: String
        var genres: String?
        var status: String?
        var author: String?
        let chapter: String
        /// The link inside a chapter's row. Nil when the row is the link.
        var chapterLink: String?
        var chapterTitle: String?
        var chapterDate: String?
        var datePattern: String?
        /// Added to a chapter's address for the page that has every image.
        var chapterSuffix = ""
        let image: String
    }

    static let sites = [
        Site(id: "VYMANGA", name: "VyManga", domain: "mangavyvy.net", orders: [.popular, .updated, .newest],
             list: { query, order, page in
                 let sort = order == .popular ? "viewed" : order == .newest ? "created_at" : "updated_at"
                 return ("/search", [("search_po", "0"), ("q", query), ("author_po", "0"), ("author", ""), ("completed", ""),
                                     ("sort", sort), ("sort_type", "desc"), ("page", String(page))])
             },
             item: ".comic-item", itemLink: "a", itemTitle: ".comic-title", cover: ".comic-image img",
             summary: "div.summary p.content", genres: "div.col-md-7 p a[href*=genre]", status: "div.col-md-7 p:contains(Status) span",
             chapter: "div.list div.list-group a", chapterTitle: "span", chapterDate: "p", datePattern: "MMM dd, yyyy", image: "img.d-block"),
        // MyComicList moved to ComicHubFree.
        Site(id: "MYCOMICLIST", name: "ComicHubFree", domain: "comichubfree.com", coverage: "Western comics", orders: [.popular, .updated, .newest],
             list: { query, order, page in
                 let pages = page > 1 ? [("page", String(page))] : []
                 if !query.isEmpty { return ("/search-comic", [("key", query)] + pages) }
                 return (order == .popular ? "/popular-comic" : order == .newest ? "/new-comic" : "/hot-comic", pages)
             },
             item: ".cartoon-box:has(.detail), div.manga-box", itemLink: "h3 a", cover: "img",
             summary: "#film-content, div.manga-desc p.pdesc", genres: "dt:contains(Genre) + dd a, td:contains(Genres:) + td a",
             status: "dt:contains(Status) + dd, td:contains(Status:) + td a", author: "dt:contains(Author) + dd, td:contains(Author:) + td",
             chapter: ".episode-list tr, ul.basic-list li", chapterLink: "a", chapterSuffix: "/all", image: "img.chapter_img"),
        Site(id: "READONEPIECE", name: "ReadOnePiece", domain: "ww11.readonepiece.com", coverage: "One Piece and its spin-offs", orders: [.popular],
             list: { _, _, page in page == 1 ? ("/", []) : nil }, searchesHere: true,
             item: "nav ul li", itemLink: "a",
             summary: "div.text-text-muted",
             chapter: "div.bg-bg-secondary.p-3", chapterLink: "a", image: "div.js-pages-container img")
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
        MangaSource(id: site.id, name: site.name, language: "en", coverage: site.coverage, domain: site.domain)
    }
    var sortOrders: [MangaSortOrder] { site.orders }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // The lists don't say which titles are for adults.
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown), let address = site.list(words, order, page + 1) else { return [] }
        let found = try parseList(try await client.document(client.url(address.path, address.query)))
        guard site.searchesHere, !words.isEmpty else { return found }
        return found.filter { $0.title.localizedCaseInsensitiveContains(words) }
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select(site.item).array().compactMap { item -> Manga? in
            guard let link = try item.select(site.itemLink).first(), let path = client.relativePath(try link.attr("href")), path != "/" else { return nil }
            let title = try site.itemTitle.flatMap { try item.select($0).first()?.text() } ?? link.text()
            guard !title.isEmpty else { return nil }
            return Manga(id: path, sourceID: site.id, title: title,
                         coverURL: try site.cover.flatMap { try item.select($0).first() }.flatMap(SiteClient.imageURL),
                         contentRating: .unknown, webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url(id))
        let manga = try parseManga(document, id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return MangaDetails(manga: manga, chapters: try parseChapters(document))
    }

    func parseManga(_ document: Document, id: String) throws -> Manga {
        let tags = try site.genres.map { SiteClient.texts(try document.select($0)) } ?? []
        let rated = WordPressRepository.rating(for: tags)
        let picture = try document.select("meta[property=og:image]").first()?.attr("content") ?? ""
        let heading = try document.select("h1").first()?.text() ?? ""
        return Manga(
            id: id, sourceID: site.id, title: heading.isEmpty ? id : heading,
            description: SiteClient.texts(try document.select(site.summary)).joined(separator: "\n"),
            coverURL: picture.isEmpty ? nil : client.absoluteURL(picture),
            contentRating: rated == .safe && tags.isEmpty ? .unknown : rated,
            webURL: client.absoluteURL(id), tags: tags,
            authors: try site.author.map { SiteClient.texts(try document.select($0)) } ?? [],
            status: Self.status(try site.status.flatMap { try document.select($0).last()?.text() })
        )
    }

    /// Oldest first; the sites list the newest at the top.
    func parseChapters(_ document: Document) throws -> [Chapter] {
        var seen = Set<String>()
        let chapters = try document.select(site.chapter).array().compactMap { row -> Chapter? in
            guard let link = try site.chapterLink.map({ try row.select($0).first() }) ?? row,
                  let id = chapterID(try link.attr("href")), seen.insert(id).inserted else { return nil }
            let own = try site.chapterTitle.flatMap { try row.select($0).first()?.text() } ?? ""
            let title = try own.isEmpty ? link.text() : own
            return Chapter(id: id, title: title, chapterNumber: Self.number(title),
                           publishedAt: WordPressDates.parse(try site.chapterDate.flatMap { try row.select($0).first()?.text() }, pattern: site.datePattern, language: "en"))
        }
        return chapters.reversed()
    }

    /// Chapters can be on another address than the site itself.
    private func chapterID(_ href: String) -> String? {
        if let url = URL(string: href), let host = url.host, host != client.host { return url.scheme == "https" ? href : nil }
        return client.relativePath(href)
    }

    /// Comics count with "#12".
    static func number(_ title: String) -> String? {
        if let range = title.range(of: #"#\d+(?:\.\d+)?"#, options: .regularExpression) { return String(title[range].dropFirst()) }
        return SiteClient.chapterNumber(title)
    }

    static func status(_ text: String?) -> String? {
        let text = text?.lowercased() ?? ""
        if text.contains("ongoing") || text.contains("publishing") { return "Ongoing" }
        return text.contains("completed") ? "Completed" : nil
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let urls = try await client.document(client.url(chapterID + site.chapterSuffix)).select(site.image).array().compactMap(SiteClient.imageURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}
