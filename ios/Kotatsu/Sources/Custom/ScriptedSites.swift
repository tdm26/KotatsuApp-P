import Foundation
import SwiftSoup

/// Sites with plain lists that keep their chapters or pages in a script on the page.
/// Started from Android's AnimeBootstrap, Sinmh, LikeManga, MangaMana, HangTruyen and MangaIro parsers.
extension SelectorRepository {
    static let scriptedSites: [Site] = [
        animeBootstrap(id: "NEUMANGA", name: "NeuManga", domain: "neumanga.xyz"),
        animeBootstrap(id: "SEKTEKOMIK", name: "SekteKomik", domain: "sektekomik.xyz"),
        animeBootstrap(id: "KOMIKZOID", name: "KomikzoId", domain: "komikzoid.id"),
        Site(id: "YKMH", name: "Ykmh", domain: "www.ykmh.net", language: "zh", orders: [.updated, .popular],
             list: { query, order, page in
                 if !query.isEmpty { return ("/search/", [("keywords", query), ("page", String(page))]) }
                 return ("/list/\(order == .popular ? "click" : "update")/\(page)/", [])
             },
             item: "#contList > li, li.list-comic", itemLink: "p > a, h3 > a", cover: "img",
             summary: "div#intro-all p", genres: "ul.detail-list li:contains(漫画类型) a", status: "ul.detail-list li:contains(漫画状态) a",
             chapter: "ul#chapter-list-1 li", chapterLink: "a", image: "",
             listsOldestFirst: true,
             readPages: { document, client in
                 let settings = try await client.text(client.url("/js/config.js"))
                 return sinmhPages(try script(in: document, with: "chapterImages = "), settings: settings)
             }),
        Site(id: "LIKEMANGA", name: "LikeManga", domain: "likemanga.ink", orders: [.updated, .popular, .newest],
             list: { query, order, page in
                 let sort = order == .popular ? "top-manga" : order == .newest ? "lastest-manga" : "lastest-chap"
                 var items = [("act", "search"), ("f[sortby]", sort)]
                 if !query.isEmpty { items.append(("f[keyword]", query)) }
                 if page > 1 { items.append(("pageNum", String(page))) }
                 return ("/?" + items.map { SiteClient.escaped($0.0) + "=" + SiteClient.escaped($0.1) }.joined(separator: "&"), [])
             },
             item: "div.card-body div.video", itemLink: "a", itemTitle: "p.title-manga", cover: "img",
             summary: "#summary_shortened", genres: "li.kind a", status: "li.status p", author: "li.author p",
             chapter: "li.wp-manga-chapter", chapterLink: "a", image: ".reading-detail img",
             readChapters: likeMangaChapters,
             readPages: { document, _ in try likeMangaPages(document) }),
        Site(id: "MANGAIRO", name: "MangaIro", domain: "w.mangairo.com", orders: [.updated, .popular, .newest],
             list: { query, order, page in
                 if !query.isEmpty { return ("/list/search/\(MangaBoxRepository.searchSlug(query))", [("page", String(page))]) }
                 let sort = order == .popular ? "topview" : order == .newest ? "newest" : "latest"
                 return ("/manga-list/type-\(sort)/ctg-all/state-all/page-\(page)", [])
             },
             item: "div.story-item", itemLink: "h2 a, h3 a", cover: "img",
             summary: "div#story_discription p", genres: "ul.story_info_right li:contains(Genres) a",
             status: "ul.story_info_right li:contains(Status) a", author: "ul.story_info_right li:contains(Author) a",
             chapter: "div.chapter_list li", chapterLink: "a", image: "div.panel-read-story img",
             // Its chapters are on another address, so their whole links are kept.
             readChapters: { _, document, client in
                 try wholeLinks(document.select("div.chapter_list li a"), client: client)
             }),
        Site(id: "MANGAMANA", name: "MangaMana", domain: "www.manga-mana.com", language: "fr", orders: [.updated],
             list: { _, _, page in ("/", [("page", String(page))]) },
             item: "div.row div.col_home", itemLink: "h4 a", cover: "img",
             summary: "dd[itemprop=description]", genres: "ul.list-unstyled li a.category",
             status: "div.show_details div.d-flex:contains(Statut) span", author: "div.show_details span[itemprop=author]",
             chapter: "ul.list-unstyled li:has(a.chapter_link)", chapterLink: "a.chapter_link", image: "",
             find: { query, client in
                 mangaManaResults(try await client.json(client.url("/search-live", [("q", query)])), client: client)
             },
             readChapters: mangaManaChapters,
             readPages: { document, client in
                 try mangaManaPages(try script(in: document, with: "var pages ="), hosts: try script(in: document, with: "var cdn = "),
                                    address: document.location(), domain: client.host)
             }),
        Site(id: "HANGTRUYEN", name: "Hang Truyện", domain: "hangtruyen.org", language: "vi", orders: [.updated, .popular, .newest],
             list: { query, order, page in
                 // "udpated" is how the site spells it.
                 let sort = order == .popular ? "view_desc" : order == .newest ? "created_at_date_desc" : "udpated_at_date_desc"
                 return ("/tim-kiem", [("page", String(page)), ("orderBy", sort)] + (query.isEmpty ? [] : [("keyword", query)]))
             },
             item: "div.m-post", itemLink: "h3.m-name a", cover: "img.lzl",
             summary: "meta[name=description]", genres: "a[href*=genreIds]",
             chapter: "", chapterLink: "a", image: "",
             readChapters: { _, document, _ in
                 hangTruyenChapters(object(after: "const mangaDetail = ", in: try script(in: document, with: "const mangaDetail")))
             },
             readPages: { document, _ in
                 hangTruyenPages(object(after: "const chapterDetail = ", in: try script(in: document, with: "const chapterDetail")))
             })
    ]

    // MARK: AnimeBootstrap

    private static func animeBootstrap(id: String, name: String, domain: String) -> Site {
        Site(id: id, name: name, domain: domain, language: "id", orders: [.updated, .popular, .newest, .alphabetical],
             list: { query, order, page in
                 let sort = order == .popular ? "view" : order == .newest ? "published" : order == .alphabetical ? "default" : "updated"
                 return ("/manga", [("page", String(page)), ("type", "all"), ("sort", sort)] + (query.isEmpty ? [] : [("search", query)]))
             },
             item: "div.product__item", itemLink: "a", itemTitle: "div.product__item__text", cover: "div.product__item__pic",
             summary: "div.anime__details__text p", genres: "div.anime__details__widget li:contains(Categorie) a",
             status: "div.anime__details__widget li:contains(Status)",
             chapter: "div.anime__details__episodes a", chapterLink: "a", image: "",
             coverAttribute: "data-setbg",
             readChapters: { _, document, client in try wholeLinks(document.select("div.anime__details__episodes a"), client: client) },
             readPages: { document, _ in try animeBootstrapPages(document) })
    }

    static func animeBootstrapPages(_ document: Document) throws -> [URL] {
        if let code = try? script(in: document, with: "page_image"),
           let items = json(after: "var pages = ", in: code) as? [[String: Any]] {
            return items.compactMap { ($0["page_image"] as? String).flatMap(address) }
        }
        // The real address is what the image falls back to.
        return try document.select("div.read-img img").array().compactMap { image in
            try image.attr("onerror").between("this.src=`", "`").flatMap(address) ?? SiteClient.imageURL(image)
        }
    }

    // MARK: Sinmh

    static func sinmhPages(_ code: String, settings: String) -> [URL] {
        let host = (settings.between("domain\":[\"", "\"") ?? "").replacingOccurrences(of: "http:", with: "https:")
        let path = (code.between("chapterPath = \"", "\"") ?? "").replacingOccurrences(of: "\\/", with: "/")
        return (json(after: "chapterImages = ", in: code) as? [String] ?? []).compactMap { image in
            if image.hasPrefix("http") { return address(image.replacingOccurrences(of: "http:", with: "https:")) }
            return address(host + (image.hasPrefix("/") ? image : "/" + path + image))
        }
    }

    // MARK: LikeManga

    @Sendable private static func likeMangaChapters(id: String, document: Document, client: SiteClient) async throws -> [Chapter] {
        var links = try document.select("li.wp-manga-chapter a").array()
        let last = try document.select("#nav_list_chapter_id_detail a:not(.next)").array().compactMap { Int(try $0.text()) }.max() ?? 1
        let number = id.trimmingCharacters(in: CharacterSet(charactersIn: "/")).split(separator: "-").last.map(String.init) ?? ""
        // One after the other, so the site isn't asked for everything at once.
        for page in stride(from: 2, through: min(last, 100), by: 1) {
            let answer = try await client.json(client.url("/", [
                ("act", "ajax"), ("code", "load_list_chapter"), ("manga_id", number), ("page_num", String(page)), ("chap_id", "0"), ("keyword", "")
            ]))
            guard let list = (answer as? [String: Any])?["list_chap"] as? String else { throw RepositoryError.decodingFailed }
            links += try SwiftSoup.parse(list).select("li.wp-manga-chapter a").array()
        }
        return try chapters(links) { client.relativePath($0) }
    }

    /// The list of pages is in the middle part of a token, written in Base64 twice.
    static func likeMangaPages(_ document: Document) throws -> [URL] {
        let shown = try document.select(".reading-detail img").array().compactMap(SiteClient.imageURL)
        guard let token = try document.select("div.reading input#next_img_token").first()?.attr("value") else { return shown }
        let parts = token.components(separatedBy: ".")
        guard parts.count > 1, let middle = base64(parts[1]),
              let data = (try? JSONSerialization.jsonObject(with: middle) as? [String: Any])?["data"] as? String,
              let list = base64(data), let images = try? JSONSerialization.jsonObject(with: list) as? [String],
              let first = shown.first?.absoluteString else { return shown }
        var host = first.components(separatedBy: "manga/").first ?? ""
        if host == first { host = URL(string: "/", relativeTo: shown.first)?.absoluteString ?? "" }
        return images.compactMap { $0.hasPrefix("http") ? address($0) : address(host + ($0.hasPrefix("/") ? String($0.dropFirst()) : $0)) }
    }

    private static func base64(_ text: String) -> Data? {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: plain.padding(toLength: (plain.count + 3) / 4 * 4, withPad: "=", startingAt: 0))
    }

    // MARK: MangaMana

    static func mangaManaResults(_ answer: Any, client: SiteClient) -> [Manga] {
        (answer as? [[String: Any]] ?? []).compactMap { item in
            guard let slug = item["slug"] as? String, let title = item["name"] as? String else { return nil }
            let adult = (item["caution"] as? NSNumber)?.intValue == 2
            return Manga(id: "/m/\(slug)", sourceID: "MANGAMANA", title: title,
                         coverURL: address("https://\(cdnHost("cdn", client.host))/uploads/manga/\(slug)/cover/cover_thumb.jpg"),
                         contentRating: adult ? .pornographic : .unknown, webURL: client.absoluteURL("/m/\(slug)"))
        }
    }

    @Sendable private static func mangaManaChapters(id: String, document: Document, client: SiteClient) async throws -> [Chapter] {
        var links = try document.select("a.chapter_link").array()
        let last = try document.select("ul.pagination a.page-link").array()
            .compactMap { Int(try $0.attr("href").components(separatedBy: "page=").last ?? "") }.max() ?? 1
        for page in stride(from: 2, through: min(last, 100), by: 1) {
            links += try await client.document(client.url(id, [("page", String(page))])).select("a.chapter_link").array()
        }
        return try chapters(links) { client.relativePath($0) }
    }

    static func mangaManaPages(_ code: String, hosts: String, address page: String, domain: String) throws -> [URL] {
        guard let path = page.components(separatedBy: "/m/").last?.components(separatedBy: "?").first else { return [] }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2, let cdn = hosts.between("var cdn = \"", "\""),
              let items = json(after: "pages = ", in: code) as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let image = item["image"] as? String else { return nil }
            let version = (item["version"] as? NSNumber)?.stringValue ?? "1"
            return address("https://\(cdnHost(cdn, domain))/uploads/manga/\(parts[0])/chapters_fr/\(parts[1])/\(image)?\(version)")
        }
    }

    /// "cdn" and "www.site.com" make "cdn.site.com".
    private static func cdnHost(_ cdn: String, _ domain: String) -> String {
        cdn + "." + (domain.hasPrefix("www.") ? String(domain.dropFirst(4)) : domain)
    }

    // MARK: HangTruyen

    static func hangTruyenChapters(_ title: [String: Any]?) -> [Chapter] {
        guard let slug = title?["slug"] as? String, let items = title?["chapters"] as? [[String: Any]] else { return [] }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let base = slug.hasPrefix("/") ? slug : "/" + slug
        return items.compactMap { item -> (Double, Chapter)? in
            guard let part = item["slug"] as? String else { return nil }
            let name = item["name"] as? String ?? part
            let index = (item["index"] as? NSNumber)
            return (index?.doubleValue ?? 0, Chapter(id: base + "/" + part, title: name, chapterNumber: index?.stringValue ?? number(name),
                                                    publishedAt: (item["releasedAt"] as? String).flatMap { formatter.date(from: $0) }))
        }.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    static func hangTruyenPages(_ chapter: [String: Any]?) -> [URL] {
        (chapter?["images"] as? [[String: Any]] ?? [])
            .sorted { (($0["index"] as? NSNumber)?.intValue ?? 0) < (($1["index"] as? NSNumber)?.intValue ?? 0) }
            .compactMap { ($0["path"] as? String).flatMap(address) }
    }

    // MARK: Shared

    private static func address(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: text) ?? URL(string: text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
        return url?.scheme == nil ? nil : url
    }

    /// The links' whole addresses, for chapters that can be on another site. The newest is at the top.
    private static func wholeLinks(_ links: Elements, client: SiteClient) throws -> [Chapter] {
        try chapters(links.array()) { client.absoluteURL($0)?.absoluteString }
    }

    private static func chapters(_ links: [Element], id: (String) -> String?) throws -> [Chapter] {
        var seen = Set<String>()
        return try links.compactMap { link -> Chapter? in
            guard let id = id(try link.attr("href")), seen.insert(id).inserted else { return nil }
            let title = try link.text()
            return Chapter(id: id, title: title, chapterNumber: number(title))
        }.reversed()
    }

    static func script(in document: Document, with text: String) throws -> String {
        for script in try document.select("script").array() where script.data().contains(text) { return script.data() }
        throw RepositoryError.unavailable("No images were found for this chapter.")
    }

    private static func object(after start: String, in code: String) -> [String: Any]? {
        json(after: start, in: code) as? [String: Any]
    }

    /// The JSON list or object that follows `start` in a script. Brackets inside its texts don't count.
    static func json(after start: String, in code: String) -> Any? {
        guard let from = code.range(of: start)?.upperBound else { return nil }
        var depth = 0, inText = false, escaped = false
        var bytes: [UInt8] = []
        for byte in code[from...].utf8 {
            bytes.append(byte)
            if inText {
                if escaped { escaped = false } else if byte == UInt8(ascii: "\\") { escaped = true } else if byte == UInt8(ascii: "\"") { inText = false }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): inText = true
            case UInt8(ascii: "["), UInt8(ascii: "{"): depth += 1
            case UInt8(ascii: "]"), UInt8(ascii: "}"):
                depth -= 1
                if depth <= 0 { return try? JSONSerialization.jsonObject(with: Data(bytes)) }
            default: break
            }
        }
        return nil
    }
}
