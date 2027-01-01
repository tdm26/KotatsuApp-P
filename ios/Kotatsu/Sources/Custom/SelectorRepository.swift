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
        /// The title on its own page, when that isn't the page's heading.
        var heading: String?
        let summary: String
        var genres: String?
        var status: String?
        var author: String?
        let chapter: String
        /// The link inside a chapter's row.
        let chapterLink: String
        /// Where the chapter's name is, when the link holds more than that.
        var chapterTitle: String?
        var chapterDate: String?
        var datePattern: String?
        /// Added to a chapter's address for the page that has every image.
        var chapterSuffix = ""
        let image: String
        /// Where the chapters are, for sites that load them after the title's page.
        var chapterList: (@Sendable (_ id: String, _ document: Document) throws -> String?)?
        /// Search results that come as something other than a list page.
        var find: (@Sendable (_ query: String, _ client: SiteClient) async throws -> [Manga])?
        /// Chapters that aren't plain links on the title's page, oldest first.
        var readChapters: (@Sendable (_ id: String, _ document: Document, _ client: SiteClient) async throws -> [Chapter])?
        /// Pages that aren't plain images on the chapter's page.
        var readPages: (@Sendable (_ document: Document, _ client: SiteClient) async throws -> [URL])?
    }

    static let sites: [Site] = plainSites + scriptedSites

    private static let plainSites: [Site] = [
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
        Site(id: "TRUYENQQ", name: "TruyenQQ", domain: "truyenqqko.com", language: "vi", orders: [.updated, .popular, .newest],
             list: { query, order, page in
                 if !query.isEmpty { return ("/tim-kiem/trang-\(page).html", [("q", query)]) }
                 let sort = order == .popular ? "4" : order == .newest ? "0" : "2"
                 return ("/tim-kiem-nang-cao/trang-\(page).html", [("country", "0"), ("sort", sort), ("status", "-1"), ("category", ""), ("notcategory", ""), ("minchapter", "0")])
             },
             item: "#main_homepage li", itemLink: "a", itemTitle: ".book_name", cover: "img",
             summary: ".story-detail-info", genres: "ul.list01 li", status: ".status p.col-xs-9", author: "li.author a",
             chapter: "div.list_chapter div.works-chapter-item", chapterLink: "a", image: ".chapter_content div.page-chapter img"),
        Site(id: "KOMIKU", name: "Komiku", domain: "komiku.org", language: "id", orders: [.updated, .popular, .newest, .alphabetical],
             list: { query, order, page in
                 let start = page > 1 ? "/page/\(page)/" : "/"
                 if !query.isEmpty { return ("https://api.komiku.org" + start + "?post_type=manga&s=" + SiteClient.escaped(query), []) }
                 let sort = order == .popular ? "meta_value_num" : order == .newest ? "date" : order == .alphabetical ? "title" : "modified"
                 return ("https://api.komiku.org/manga" + start + "?orderby=" + sort, [])
             },
             item: "div.bge", itemLink: "a:has(h3)", itemTitle: "h3", cover: "img",
             summary: "#Sinopsis > p", genres: "ul.genre li.genre a", status: "table.inftable td:contains(Status) + td",
             author: "table.inftable td:contains(Pengarang) + td",
             chapter: "#Daftar_Chapter tr:has(td.judulseries)", chapterLink: "td.judulseries a", image: "#Baca_Komik img"),
        Site(id: "NETTRUYENVIE", name: "NetTruyenVie", domain: "nettruyenviet10.com", language: "vi", orders: [.updated, .popular, .newest],
             list: netTruyenList,
             item: "div.items div.item", itemLink: "h3 a", cover: "div.image a img",
             summary: "div.detail-content > div", genres: "li.kind p.col-xs-8 a", status: "li.status p:not(.name)", author: "li.author p.col-xs-8",
             chapter: "div.list-chapter li.row:not(.heading)", chapterLink: "a", image: "div.page-chapter > img",
             chapterList: { id, _ in id.split(separator: "/").last.map { "/Comic/Services/ComicService.asmx/ChapterList?slug=\($0)" } })
    ]

    /// The list NetTruyen and its copies share.
    @Sendable private static func netTruyenList(query: String, order: MangaSortOrder, page: Int) -> (path: String, query: [(String, String)])? {
        if !query.isEmpty { return ("/tim-truyen", [("keyword", query), ("page", String(page))]) }
        return ("/tim-truyen", [("sort", order == .popular ? "10" : order == .newest ? "15" : "0"), ("page", String(page))])
    }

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
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        if !words.isEmpty, let find = site.find { return page == 0 ? try await find(words, client) : [] }
        guard let address = site.list(words, order, page + 1) else { return [] }
        let document = try await client.document(client.url(address.path, address.query))
        let found = try parseList(document)
        if found.isEmpty, !words.isEmpty, page == 0, let only = try onlyResult(document) { return [only] }
        guard site.searchesHere, !words.isEmpty else { return found }
        return found.filter { $0.title.localizedCaseInsensitiveContains(words) }
    }

    /// Some sites open the title at once when a search finds only one.
    func onlyResult(_ document: Document) throws -> Manga? {
        guard try document.select(site.chapter).first() != nil,
              let address = try document.select("link[rel=canonical], meta[property=og:url]").first(),
              let id = client.relativePath(try address.attr(address.tagName() == "link" ? "href" : "content")), id != "/" else { return nil }
        return try parseManga(document, id: id)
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
        if let read = site.readChapters { return MangaDetails(manga: manga, chapters: try await read(id, document, client)) }
        guard let address = try site.chapterList?(id, document) else { 
            let listed = try parseChapters(document)
            return MangaDetails(manga: manga, chapters: listed.isEmpty ? try await allChaptersByAddress(document, id: id) : listed)
        }
        let answer = try await client.text(client.url(address))
        return MangaDetails(manga: manga, chapters: try parseChapterFile(answer, id: id) ?? parseChapters(try SwiftSoup.parse(answer)))
    }

    /// NetTruyen's list of chapters as JSON, newest first. Nil when the answer is a page.
    func parseChapterFile(_ text: String, id: String) throws -> [Chapter]? {
        guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else { return nil }
        return items.compactMap { item -> Chapter? in
            guard let slug = item["chapter_slug"] as? String else { return nil }
            let title = item["chapter_name"] as? String ?? slug
            return Chapter(id: "\(id)/\(slug)", title: title, chapterNumber: Self.number(title),
                           publishedAt: WordPressDates.parse(item["updated_at"] as? String, pattern: "yyyy-MM-dd HH:mm:ss", language: "en"))
        }.reversed()
    }

    func parseManga(_ document: Document, id: String) throws -> Manga {
        let tags = try site.genres.map { SiteClient.texts(try document.select($0)) } ?? []
        let rated = WordPressRepository.rating(for: tags)
        let picture = try document.select("meta[property=og:image]").first()?.attr("content") ?? ""
        var heading = try document.select(site.heading ?? "h1").first()?.text() ?? ""
        if heading.isEmpty { heading = try document.select("meta[property=og:title]").first()?.attr("content") ?? "" }
        var summary = SiteClient.texts(try document.select(site.summary)).joined(separator: "\n")
        if summary.isEmpty { summary = try document.select("meta[name=description]").first()?.attr("content") ?? "" }
        return Manga(
            id: id, sourceID: site.id, title: heading.isEmpty ? id : heading,
            description: summary,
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
            let named = try site.chapterTitle.flatMap { try row.select($0).first()?.text() } ?? ""
            let title = named.isEmpty ? try link.text() : named
            let date = try site.chapterDate.flatMap { try row.select($0).first()?.text() }
            return Chapter(id: id, title: title, chapterNumber: Self.number(title),
                           publishedAt: WordPressDates.parse(date, pattern: site.datePattern, language: site.language))
        }
        return chapters.reversed()
    }

    /// Long lists go on at "?page=2". Newest first on the site, so later pages go in front.
    func allChaptersByAddress(_ first: Document, id: String) async throws -> [Chapter] {
        var chapters = try chaptersByAddress(first, id: id)
        var document = first
        for page in 2...60 where !chapters.isEmpty {
            guard try Self.hasPage(page, document) else { break }
            document = try await client.document(client.url(id, [("page", String(page))]))
            let known = Set(chapters.map(\.id))
            let more = try chaptersByAddress(document, id: id).filter { !known.contains($0.id) }
            guard !more.isEmpty else { break }
            chapters = more + chapters
        }
        return chapters
    }

    static func hasPage(_ page: Int, _ document: Document) throws -> Bool {
        try document.select("a[href]").array().contains { link in
            try link.attr("href").range(of: "[?&]page=\(page)(?![0-9])", options: .regularExpression) != nil
        }
    }

    /// For a page whose layout changed: links to addresses that start with the title's own name,
    /// such as "/the-scorched/issue-3" for "/comic/the-scorched". Only numbered ones and whole books, which leaves out "Read now".
    func chaptersByAddress(_ document: Document, id: String) throws -> [Chapter] {
        guard let name = id.split(separator: "/").last, name.count > 1 else { return [] }
        var seen = Set<String>()
        return try document.select("a[href]").array().compactMap { link -> Chapter? in
            let title = try link.text()
            guard let path = client.relativePath(try link.attr("href")), path.hasPrefix("/\(name)/"),
                  path.split(separator: "/").count == 2, title.contains(where: \.isNumber) || title.contains("TPB"),
                  seen.insert(path).inserted else { return nil }
            return Chapter(id: path, title: title, chapterNumber: Self.number(title))
        }.reversed()
    }

    /// Comics count with "#12".
    static func number(_ title: String) -> String? {
        if let range = title.range(of: #"#\d+(?:\.\d+)?"#, options: .regularExpression) { return String(title[range].dropFirst()) }
        return SiteClient.chapterNumber(title)
    }

    static func status(_ text: String?) -> String? {
        let text = text?.lowercased() ?? ""
        if ["ongoing", "publishing", "en cours", "đang cập nhật", "đang tiến hành"].contains(where: text.contains) { return "Ongoing" }
        return ["completed", "terminé", "hoàn thành", "tamat"].contains(where: text.contains) ? "Completed" : nil
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID + site.chapterSuffix))
        let urls = try await site.readPages?(document, client) ?? document.select(site.image).array().compactMap(SiteClient.imageURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}
