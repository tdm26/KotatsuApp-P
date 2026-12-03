import Foundation
import SwiftSoup

/// Port of Android's MangaTown parser.
struct MangaTownRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "MANGATOWN", name: "MangaTown", language: "en", coverage: "Manga (ported from Android)")
    let client: SiteClient

    init(session: URLSession = .shared) {
        client = SiteClient(domain: "www.mangatown.com", name: Self.source.name, session: session)
    }

    var source: MangaSource {
        var value = Self.source
        value.domain = client.host
        return value
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/directory/"))
        var seen = Set<String>()
        let tags = try document.select("aside.right li a[href*='/directory/0-']").array().compactMap { link -> FilterTag? in
            let key = Self.tagKey(try link.attr("href"))
            let title = try link.text()
            guard !key.isEmpty, key != "0", !title.isEmpty, seen.insert(key).inserted else { return nil }
            return FilterTag(key: key, title: title.capitalized)
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed], allowsMultipleTags: false)
    }

    static func tagKey(_ href: String) -> String {
        guard let range = href.range(of: "/directory/0-") else { return "" }
        let rest = href[range.upperBound...]
        return String(rest.components(separatedBy: "-0-").first ?? "")
    }

    static func listPath(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) -> String {
        if !query.isEmpty {
            let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
            return "/search?name=\(encoded)&page=\(page + 1)"
        }
        let tag = filter.tags.sorted().first ?? "0"
        let status: String
        switch filter.status {
        case .ongoing: status = "ongoing"
        case .completed: status = "completed"
        default: status = "0"
        }
        let sort: String
        switch order {
        case .popular: sort = ""
        case .alphabetical: sort = "?name.az"
        default: sort = "?last_chapter_time.za"
        }
        return "/directory/0-\(tag)-0-\(status)-0-0/\(page + 1).htm\(sort)"
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let url = URL(string: "https://\(client.host)" + Self.listPath(query: query, order: order, page: page, filter: filter))!
        return try parseList(await client.document(url))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("ul.manga_pic_list li").array().compactMap { item -> Manga? in
            guard let link = try item.select("a.manga_cover").first(),
                  let path = client.relativePath(try link.attr("href")) else { return nil }
            let title = try link.attr("title")
            guard !title.isEmpty else { return nil }
            return Manga(id: path, sourceID: source.id, title: title,
                         coverURL: Self.cover(try item.select("img").first()), webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        try parseDetails(await client.document(client.url(id)), path: id)
    }

    func parseDetails(_ document: Document, path: String) throws -> MangaDetails {
        let title = try document.select("h1.title-top").first()?.text() ?? document.select("h1").first()?.text() ?? ""
        var tags: [String] = []
        var authors: [String] = []
        var status: String?
        for item in try document.select("div.detail_info ul li").array() {
            let label = try item.select("b").first()?.text() ?? ""
            if label.hasPrefix("Genre") { tags = SiteClient.texts(try item.select("a")) }
            if label.hasPrefix("Author") { authors = SiteClient.texts(try item.select("a")) }
            if label.hasPrefix("Status") { status = try item.ownText().trimmingCharacters(in: .whitespaces).components(separatedBy: .whitespaces).first }
        }
        let description = try document.select("#show").first()?.ownText() ?? ""
        let manga = Manga(
            id: path, sourceID: source.id, title: title, description: description,
            coverURL: Self.cover(try document.select("div.detail_info img").first()),
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path),
            tags: tags, authors: authors, status: status?.capitalized
        )
        let chapters = try document.select("ul.chapter_list li").array().compactMap { item -> Chapter? in
            guard let link = try item.select("a").first(), let chapterPath = client.relativePath(try link.attr("href")) else { return nil }
            let name = try link.text()
            let number = try link.attr("name")
            let extra = try item.select("span").array().filter { (try? $0.className()) == "" }.map { try $0.text() }.joined(separator: " - ")
            return Chapter(
                id: chapterPath,
                title: extra.isEmpty ? name : "\(name) - \(extra)",
                chapterNumber: number.isEmpty ? SiteClient.chapterNumber(name) : number,
                publishedAt: Self.date(try item.select("span.time").first()?.text())
            )
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if text.contains("Today") { return Date() }
        if text.contains("Yesterday") { return Date().addingTimeInterval(-86_400) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM dd,yyyy"
        return formatter.date(from: text)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        // Webtoons show every picture on one page.
        let strip = try document.select("div#viewer.read_img img.image").array().compactMap { try Self.absolute($0.attr("src")) }
        if !strip.isEmpty { return SiteClient.pages(strip, headers: client.referer) }

        var seen = Set<String>()
        let pagePaths = try document.select("div.page_select select option").array().compactMap { option -> String? in
            let value = try option.attr("value")
            guard !value.isEmpty, !value.hasSuffix("featured.html"), seen.insert(value).inserted else { return nil }
            return value
        }
        guard !pagePaths.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        // Each page has its own address; read the picture from every one, a few at a time.
        var found: [Int: URL] = [:]
        if let first = try document.select("#image").first(), let url = Self.absolute(try first.attr("src")) { found[0] = url }
        let client = self.client
        await withTaskGroup(of: (Int, URL?).self) { group in
            for (index, path) in pagePaths.enumerated() where found[index] == nil {
                group.addTask {
                    let page = try? await client.document(client.url(client.relativePath(path) ?? path))
                    let src = try? page?.select("#image").first()?.attr("src")
                    return (index, src.flatMap(Self.absolute))
                }
            }
            for await (index, url) in group { if let url { found[index] = url } }
        }
        let urls = (0..<pagePaths.count).compactMap { found[$0] }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    /// Pictures come as "//host/..." or "http://..."; iOS only loads https.
    static func absolute(_ src: String) -> URL? {
        let trimmed = src.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        if trimmed.hasPrefix("//") { return URL(string: "https:" + trimmed) }
        if trimmed.hasPrefix("http://") { return URL(string: "https://" + trimmed.dropFirst(7)) }
        return URL(string: trimmed)
    }

    static func cover(_ element: Element?) -> URL? {
        guard let element, let src = try? element.attr("src") else { return nil }
        return absolute(src)
    }
}
