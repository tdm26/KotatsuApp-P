import Foundation
import SwiftSoup

/// Sites with plain pages and a layout of their own, described by where things are on the page.
/// Started from Android's MyComicList and ReadOnePiece parsers.
struct SelectorRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
        var language = "en"
        var coverage = "Manga (ported from Android)"
        let orders: [MangaSortOrder]
        /// Address of a list page, counted from 1. Nil when there is no such page.
        let list: @Sendable (_ query: String, _ order: MangaSortOrder, _ page: Int) -> (path: String, query: [(String, String)])?
        /// The site has no search, so titles are picked from its list here.
        var searchesHere = false
        let item: String
        /// The title's link inside an item.
        let itemLink: String
        /// Where the title is, when the link holds more than that.
        var itemTitle: String?
        var cover: String?
        let summary: String
        var genres: String?
        var status: String?
        var author: String?
        let chapter: String
        /// The link inside a chapter's row.
        let chapterLink: String
        /// Added to a chapter's address for the page that has every image.
        var chapterSuffix = ""
        let image: String
    }

    static let sites = [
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
        Site(id: "MANHWAZ", name: "ManhwaZ", domain: "manhwaz.com", orders: [.popular, .updated, .newest],
             list: { query, order, page in
                 if !query.isEmpty { return ("/search", [("s", query), ("page", String(page))]) }
                 let sort = order == .popular ? "views" : order == .newest ? "new" : "latest"
                 return ("/genre/manhwa", [("page", String(page)), ("m_orderby", sort)])
             },
             item: "div.page-item-detail, div.c-tabs-item__content", itemLink: "h3 a, h4 a", cover: "img",
             summary: "div.summary__content", genres: "div.genres-content a", status: "div.post-status .summary-content", author: "div.author-content a",
             chapter: "li.wp-manga-chapter", chapterLink: "a", image: "div.reading-content img, div.page-break img"),
        Site(id: "READONEPIECE", name: "ReadOnePiece", domain: "ww11.readonepiece.com", coverage: "One Piece and its spin-offs", orders: [.popular],
             list: { _, _, page in page == 1 ? ("/", []) : nil }, searchesHere: true,
             item: "nav ul li", itemLink: "a",
             summary: "div.text-text-muted",
             chapter: "div.bg-bg-secondary.p-3", chapterLink: "a", image: "div.js-pages-container img"),
        Site(id: "SCANTRADUNION", name: "Scantrad Union", domain: "scantrad-union.com", language: "fr", orders: [.alphabetical],
             list: { query, _, page in query.isEmpty ? ("/manga/page/\(page)/", []) : ("/page/\(page)/", [("s", query)]) },
             item: "#main article.post-outer", itemLink: ".index-post-header a", cover: "img",
             summary: "p.sContent", genres: "div.project-details a[href*=tag]", status: ".label.label-primary", author: "div.project-details a[href*=auteur]",
             chapter: "div.chapter-list li", chapterLink: "a[href*=/read/]", image: "#webtoon img"),
        Site(id: "FURYOSOCIETY", name: "FuryoSociety", domain: "furyosociety.com", language: "fr", orders: [.alphabetical],
             list: { _, _, page in page == 1 ? ("/mangas", []) : nil }, searchesHere: true,
             item: "div.fs-card-container div.grid-item-container", itemLink: "a", itemTitle: "div.media-body", cover: "img",
             summary: "div.fs-comic-description",
             chapter: "div.fs-chapter-list div.element", chapterLink: "div.title a", image: "div.main-img img"),
        Site(id: "SADSCANS", name: "SadScans", domain: "sadscans.com", language: "tr", orders: [.alphabetical],
             list: { query, _, page in page == 1 ? ("/series", query.isEmpty ? [] : [("search", query)]) : nil },
             item: ".series-list", itemLink: "a", itemTitle: "h2", cover: "img",
             summary: ".summary", status: ".status span", author: ".author span:last-child",
             chapter: ".chap-section .chap", chapterLink: "a", image: ".swiper-slide img"),
        Site(id: "TRWEBTOON", name: "TrWebtoon", domain: "trwebtoon.com", language: "tr", orders: [.popular, .updated, .alphabetical],
             list: { query, order, page in
                 if query.isEmpty, order == .updated { return ("/son-eklenenler", [("page", String(page))]) }
                 let sort = order == .alphabetical ? [("sort", "name"), ("short_type", "ASC")] : [("sort", "views"), ("short_type", "DESC")]
                 return ("/webtoon-listesi", [("page", String(page))] + (query.isEmpty ? [] : [("q", query)]) + sort)
             },
             item: ".row .col-xl-4 .card-body, .page-content div.bslist_item", itemLink: "a", itemTitle: ".table-responsive a, .title", cover: "img",
             summary: "p.movie__plot", genres: "li.movie__year a", status: ".movie__credits span.rounded-pill",
             chapter: "#chapters tbody tr", chapterLink: "a", image: "#images img"),
        Site(id: "TRUYENQQ", name: "TruyenQQ", domain: "truyenqqgo.com", language: "vi", orders: [.updated, .popular, .newest],
             list: { query, order, page in
                 if !query.isEmpty { return ("/tim-kiem/trang-\(page).html", [("q", query)]) }
                 let sort = order == .popular ? "4" : order == .newest ? "0" : "2"
                 return ("/tim-kiem-nang-cao/trang-\(page).html", [("country", "0"), ("sort", sort), ("status", "-1"), ("category", ""), ("notcategory", ""), ("minchapter", "0")])
             },
             item: "#main_homepage li", itemLink: "a", itemTitle: ".book_name", cover: "img",
             summary: ".story-detail-info", genres: "ul.list01 li", status: ".status p.col-xs-9", author: "li.author a",
             chapter: "div.list_chapter div.works-chapter-item", chapterLink: "a", image: ".chapter_content div.page-chapter img")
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
        MangaSource(id: site.id, name: site.name, language: site.language, coverage: site.coverage, domain: site.domain)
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
            let named = try site.itemTitle.flatMap { try item.select($0).last()?.text() } ?? ""
            let title = named.isEmpty ? try link.text() : named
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
        var heading = try document.select("h1").first()?.text() ?? ""
        if heading.isEmpty { heading = try document.select("meta[property=og:title]").first()?.attr("content") ?? "" }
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
            guard let link = try row.select(site.chapterLink).first(),
                  let id = client.relativePath(try link.attr("href")), seen.insert(id).inserted else { return nil }
            let title = try link.text()
            return Chapter(id: id, title: title, chapterNumber: Self.number(title))
        }
        return chapters.reversed()
    }

    /// Comics count with "#12".
    static func number(_ title: String) -> String? {
        if let range = title.range(of: #"#\d+(?:\.\d+)?"#, options: .regularExpression) { return String(title[range].dropFirst()) }
        return SiteClient.chapterNumber(title)
    }

    static func status(_ text: String?) -> String? {
        let text = text?.lowercased() ?? ""
        if ["ongoing", "publishing", "en cours", "đang cập nhật", "devam ediyor", "güncel"].contains(where: text.contains) { return "Ongoing" }
        return ["completed", "terminé", "hoàn thành", "tamamlandı"].contains(where: text.contains) ? "Completed" : nil
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let urls = try await client.document(client.url(chapterID + site.chapterSuffix)).select(site.image).array().compactMap(SiteClient.imageURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}
