import Foundation
import SwiftSoup

/// Sites with plain lists that keep their chapters or pages in a script on the page.
/// Started from Android's MangaMana parser.
extension SelectorRepository {
    static let scriptedSites: [Site] = [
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
        Site(id: "MANGAKATANA", name: "MangaKatana", domain: "mangakatana.com", coverage: "Manga in English", orders: [.updated, .newest, .alphabetical],
             list: { query, order, page in
                 if !query.isEmpty { return ("/page/\(page)", [("search", query), ("search_by", "book_name")]) }
                 let sort = order == .newest ? "new" : order == .alphabetical ? "az" : "latest"
                 return ("/manga/page/\(page)", [("filter", "1"), ("order", sort)])
             },
             item: "div#book_list > div.item", itemLink: "h3.title > a", cover: "div.wrap_img img, img",
             heading: "h1.heading", summary: ".summary > p", genres: ".genres > a", status: ".value.status", author: ".author",
             chapter: "tr:has(.chapter)", chapterLink: ".chapter a", chapterDate: ".update_time", datePattern: "MMM-dd-yyyy", image: "",
             readPages: { document, _ in mangaKatanaPages(try document.select("script").array().map { $0.data() }.joined(separator: "\n")) }),
        Site(id: "MANGAHERE", name: "MangaHere", domain: "www.mangahere.cc", coverage: "Manga in English", orders: [.popular, .updated],
             list: { query, order, page in
                 if !query.isEmpty { return ("/search", [("title", query), ("page", String(page))]) }
                 return ("/directory/\(page).htm" + (order == .updated ? "?latest" : ""), [])
             },
             item: ".manga-list-1-list li, .manga-list-4-list > li", itemLink: ".manga-list-1-item-title a, .manga-list-4-item-title a", cover: "img",
             heading: ".detail-info-right-title-font", summary: ".fullcontent, .detail-info-right-content", genres: ".detail-info-right-tag-list a",
             status: ".detail-info-right-title-tip", author: ".detail-info-right-say a",
             chapter: "ul.detail-main-list > li", chapterLink: "a", chapterTitle: ".title3", chapterDate: ".title2", datePattern: "MMM dd,yyyy", image: "",
             readPages: { document, client in
                 // The site's page for phones has every picture in one list.
                 let place = client.relativePath(document.location()) ?? ""
                 guard place.hasPrefix("/manga/"), let phone = address("https://m.mangahere.cc/roll_manga/" + place.dropFirst(7)) else { return [] }
                 return try await client.document(phone).select("#viewer img").array().compactMap { image in
                     let kept = try image.attr("data-original")
                     let text = kept.isEmpty ? try image.attr("src") : kept
                     return address(text.hasPrefix("//") ? "https:" + text : text)
                 }
             })
    ]

    // MARK: MangaKatana

    /// The pages are in a list of its own name: "var ytaw=['https://…','https://…',];", used as "'data-src', ytaw[i]".
    static func mangaKatanaPages(_ code: String) -> [URL] {
        guard let use = code.range(of: #"data-src['"]\s*,\s*\w+"#, options: .regularExpression),
              let name = code[use].split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).last,
              let list = code.between("var \(name)=[", "]") ?? code.between("var \(name) = [", "]") else { return [] }
        return list.split(separator: ",").compactMap { address($0.trimmingCharacters(in: CharacterSet(charactersIn: "'\" \n\r\t"))) }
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

    // MARK: Shared

    private static func address(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: text) ?? URL(string: text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
        return url?.scheme == nil ? nil : url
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
