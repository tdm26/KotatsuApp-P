import Foundation
import SwiftSoup

/// Sites with plain pages and a layout of their own, described by where things are on the page.
/// Ports of Android's RoliaScan, VyManga, MyComicList, BeeToon and ReadOnePiece parsers.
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
        /// Added to a title's address for the page that lists its chapters.
        var chapterListSuffix: String?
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
        Site(id: "ROLIASCAN", name: "Rolia Scan", domain: "roliascan.com", orders: [.popular, .newest, .alphabetical],
             list: { query, order, page in
                 let sort = order == .newest ? "update_oldest" : order == .alphabetical ? "title_a_z" : ""
                 var items = [("page", String(page)), ("_sort_posts", sort)]
                 if !query.isEmpty { items.append(("_post_type_search_box", query)) }
                 return ("/manga", items)
             },
             item: "div.post", itemLink: "h6 a", cover: "img",
             summary: "div.card-body:has(h5:contains(Synopsis)) p", genres: "a[href*=genres]", status: "tr:has(th:contains(Status)) > td",
             chapterListSuffix: "/chapterlist/", chapter: "a.seenchapter", image: ".manga-child-the-content img"),
        Site(id: "VYMANGA", name: "VyManga", domain: "vymanga.net", orders: [.popular, .updated, .newest],
             list: { query, order, page in
                 let sort = order == .popular ? "viewed" : order == .newest ? "created_at" : "updated_at"
                 return ("/search", [("search_po", "0"), ("q", query), ("author_po", "0"), ("author", ""), ("completed", ""),
                                     ("sort", sort), ("sort_type", "desc"), ("page", String(page))])
             },
             item: ".comic-item", itemLink: "a", itemTitle: ".comic-title", cover: ".comic-image img",
             summary: "div.summary p.content", genres: "div.col-md-7 p a[href*=genre]", status: "div.col-md-7 p:contains(Status) span",
             chapter: "div.list div.list-group a", chapterTitle: "span", chapterDate: "p", datePattern: "MMM dd, yyyy", image: "img.d-block"),
        Site(id: "MYCOMICLIST", name: "MyComicList", domain: "mycomiclist.org", coverage: "Western comics (ported from Android)", orders: [.popular, .updated, .newest],
             list: { query, order, page in
                 let pages = page > 1 ? [("page", String(page))] : []
                 if !query.isEmpty { return ("/comic-search", [("key", query)] + pages) }
                 return (order == .popular ? "/popular-comic" : order == .newest ? "/new-comic" : "/hot-comic", pages)
             },
             item: "div.manga-box", itemLink: "h3 a", cover: "img",
             summary: "div.manga-desc p.pdesc", genres: "td:contains(Genres:) + td a", status: "td:contains(Status:) + td a", author: "td:contains(Author:) + td",
             chapter: "ul.basic-list li", chapterLink: "a.ch-name", chapterSuffix: "/all", image: "img.chapter_img"),
        Site(id: "BEETOON", name: "BeeToon.net", domain: "bidmanga.com", orders: [.updated, .popular],
             list: { query, order, page in
                 if !query.isEmpty { return page == 1 ? ("/", [("s", query)]) : nil }
                 return ("/\(order == .popular ? "popular-manga" : "latest-update")/page-\(page)/", [])
             },
             item: ".comics-grid .entry", itemLink: "a", itemTitle: ".name", cover: "img",
             summary: "#desc", genres: ".info .genre a", author: ".info .author a",
             chapter: ".items-chapters a", chapterTitle: ".chap", image: ".chapter-content-inner center img"),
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
        guard let suffix = site.chapterListSuffix else { return MangaDetails(manga: manga, chapters: try parseChapters(document)) }
        let trimmed = id.hasSuffix("/") ? String(id.dropLast()) : id
        return MangaDetails(manga: manga, chapters: try parseChapters(try await client.document(client.url(trimmed + suffix))))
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

/// Port of Android's BatCave parser, a large library of Western comics.
struct BatCaveRepository: MangaRepository, @unchecked Sendable {
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "batcave.biz", name: "BatCave", session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: "BATCAVE", name: "BatCave", language: "en", coverage: "Western comics (ported from Android)", domain: client.host)
    }
    var sortOrders: [MangaSortOrder] { [.updated] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        let words = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let strict = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        let folder = words.isEmpty ? "/ComicList/sort" : "/search/" + (words.addingPercentEncoding(withAllowedCharacters: strict) ?? words)
        return try parseList(try await client.document(client.url(folder + (page > 0 ? "/page/\(page + 1)/" : ""))))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div.readed").array().compactMap { item -> Manga? in
            guard let link = try item.select("h2.readed__title a").first(), let path = client.relativePath(try link.attr("href")) else { return nil }
            return Manga(id: path, sourceID: source.id, title: try link.text(),
                         coverURL: try item.select("img").first().flatMap(SiteClient.imageURL),
                         contentRating: .unknown, webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let details = try parseDetails(try await client.document(client.url(id)), id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(details.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return details
    }

    func parseDetails(_ document: Document, id: String) throws -> MangaDetails {
        guard let data = try Self.pageData(document), let comic = (data["news_id"] as? NSNumber)?.stringValue ?? data["news_id"] as? String else {
            throw RepositoryError.decodingFailed
        }
        func fact(_ label: String) throws -> String? {
            try document.select("li:contains(\(label))").last()?.text().components(separatedBy: label).last?
                .trimmingCharacters(in: .whitespaces)
        }
        let tags = SiteClient.texts(try document.select("a[href*=/genres/]"))
        let rated = WordPressRepository.rating(for: tags)
        let picture = try document.select("meta[property=og:image]").first()?.attr("content") ?? ""
        let manga = Manga(
            id: id, sourceID: source.id, title: try document.select("h1").first()?.text() ?? id,
            description: try document.select("div.page__text").first()?.text() ?? "",
            coverURL: picture.isEmpty ? nil : client.absoluteURL(picture),
            contentRating: rated == .safe && tags.isEmpty ? .unknown : rated,
            webURL: client.absoluteURL(id), tags: tags,
            authors: [try fact("Publisher:")].compactMap { $0 }.filter { !$0.isEmpty },
            status: try fact("Release type:").map { $0 == "Ongoing" ? "Ongoing" : "Completed" }
        )
        let chapters = (data["chapters"] as? [[String: Any]] ?? []).compactMap { item -> Chapter? in
            guard let number = (item["id"] as? NSNumber)?.stringValue ?? item["id"] as? String else { return nil }
            let place = (item["posi"] as? NSNumber)?.doubleValue ?? (item["posi"] as? String).flatMap(Double.init)
            let title = item["title"] as? String ?? ""
            return Chapter(id: "/reader/\(comic)/\(number)", title: title,
                           chapterNumber: place.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? SelectorRepository.number(title),
                           publishedAt: WordPressDates.parse(item["date"] as? String, pattern: "dd.MM.yyyy", language: "en"))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    /// What the page keeps in "window.__DATA__ = {…};".
    static func pageData(_ document: Document) throws -> [String: Any]? {
        for script in try document.select("script").array() {
            let text = script.data()
            guard let start = text.range(of: "__DATA__")?.upperBound, let open = text[start...].firstIndex(of: "{") else { continue }
            // The end is the last bracket that still gives valid JSON; more code can follow it.
            let ends = ["};", "}\n"].compactMap { text.range(of: $0, range: open..<text.endIndex)?.lowerBound } + [text.lastIndex(of: "}")].compactMap { $0 }
            for end in ends where end > open {
                if let json = try? JSONSerialization.jsonObject(with: Data(text[open...end].utf8)) as? [String: Any] { return json }
            }
        }
        return nil
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let data = try Self.pageData(try await client.document(client.url(chapterID)))
        let urls = (data?["images"] as? [String] ?? []).compactMap { client.absoluteURL($0.trimmingCharacters(in: .whitespaces)) }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}
