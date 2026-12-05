import Foundation
import SwiftSoup

/// Port of Android's DemonicScans parser.
struct DemonicScansRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "DEMONICSCANS", name: "DemonicScans", language: "en", coverage: "Manhwa and manga (ported from Android)")
    static let tags: [FilterTag] = [
        ("Action", "1"), ("Adventure", "2"), ("Comedy", "3"), ("Cooking", "34"), ("Doujinshi", "25"), ("Drama", "4"),
        ("Ecchi", "19"), ("Fantasy", "5"), ("Gender Bender", "30"), ("Harem", "10"), ("Historical", "28"), ("Horror", "8"),
        ("Isekai", "33"), ("Josei", "31"), ("Martial Arts", "6"), ("Mature", "22"), ("Mecha", "32"), ("Mystery", "15"),
        ("One Shot", "26"), ("Psychological", "11"), ("Romance", "12"), ("School Life", "13"), ("Sci-fi", "16"),
        ("Seinen", "17"), ("Shoujo", "14"), ("Shoujo Ai", "23"), ("Shounen", "7"), ("Shounen Ai", "29"),
        ("Slice of Life", "21"), ("Smut", "27"), ("Sports", "20"), ("Supernatural", "9"), ("Tragedy", "18"), ("Webtoons", "24")
    ].map { FilterTag(key: $0.1, title: $0.0) }

    let client: SiteClient

    init(session: URLSession = .shared) {
        client = SiteClient(domain: "demonicscans.org", name: Self.source.name, session: session)
    }

    var source: MangaSource {
        var value = Self.source
        value.domain = client.host
        return value
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .alphabetical] }

    func filterOptions() async throws -> FilterOptions {
        FilterOptions(tags: Self.tags, statuses: [.ongoing, .completed])
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        if !query.isEmpty {
            guard page == 0 else { return [] }
            return try parseSearch(await client.document(client.url("/search.php", [("manga", query)])))
        }
        if order == .updated && filter.isEmpty {
            return try parseUpdates(await client.document(client.url("/lastupdates.php", [("list", String(page + 1))])))
        }
        var items = [("list", String(page + 1))]
        switch filter.status {
        case .ongoing: items.append(("status", "ongoing"))
        case .completed: items.append(("status", "completed"))
        default: items.append(("status", "all"))
        }
        items.append(("orderby", order == .alphabetical ? "NAME ASC" : (order == .updated ? "ID DESC" : "VIEWS DESC")))
        items += filter.tags.sorted().map { ("genre[]", $0) }
        return try parseAdvanced(await client.document(client.url("/advanced.php", items)))
    }

    static func url(_ raw: String, host: String) -> URL? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        if value.hasPrefix("/") { value = "https://\(host)" + value }
        return URL(string: value) ?? URL(string: value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
    }

    private func manga(path: String, title: String, image: Element?) -> Manga? {
        guard let path = client.relativePath(path), !title.isEmpty else { return nil }
        let cover = (try? image?.attr("src")).flatMap { Self.url($0, host: client.host) }
        return Manga(id: path, sourceID: source.id, title: title, coverURL: cover, webURL: client.absoluteURL(path))
    }

    func parseUpdates(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div#updates-container > div.updates-element").array().compactMap { item in
            guard let link = try item.select("div.updates-element-info a").first() else { return nil }
            return manga(path: try link.attr("href"), title: try link.ownText(), image: try item.select("div.thumb img").first())
        })
    }

    func parseAdvanced(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div#advanced-content > div.advanced-element").array().compactMap { item in
            guard let link = try item.select("a").first() else { return nil }
            let title = try item.select("h1").first()?.ownText() ?? link.attr("title")
            return manga(path: try link.attr("href"), title: title, image: try link.select("img").first())
        })
    }

    func parseSearch(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("body > a[href]").array().compactMap { link in
            let title = try link.select("div.seach-right > div").first()?.text() ?? ""
            return manga(path: try link.attr("href"), title: title, image: try link.select("img").first())
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        try parseDetails(await client.document(client.url(id)), path: id)
    }

    func parseDetails(_ document: Document, path: String) throws -> MangaDetails {
        let info = try document.select("div#manga-info-container").first()
        let title = try info?.select("h1.big-fat-titles").first()?.ownText() ?? ""
        let tags = SiteClient.texts(try document.select("div#manga-info-container div.genres-list > li"))
        var author: String?
        var status: String?
        for row in try document.select("div#manga-info-stats > div").array() {
            let cells = try row.select("li").array()
            guard cells.count >= 2 else { continue }
            let label = try cells[0].text()
            if label.contains("Author") { author = try cells[1].text() }
            if label.contains("Status") { status = try cells[1].text() }
        }
        let cover = (try info?.select("div#manga-page img").first()?.attr("src")).flatMap { Self.url($0, host: client.host) }
        let manga = Manga(
            id: path, sourceID: source.id, title: title,
            description: try info?.select("div#manga-info-rightColumn > div > div.white-font").first()?.text() ?? "",
            coverURL: cover, contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path),
            tags: tags, authors: author.map { $0.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } } ?? [],
            status: status
        )
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let chapters = try document.select("div#chapters-list a.chplinks").array().compactMap { link -> Chapter? in
            guard let chapterPath = client.relativePath(try link.attr("href")) else { return nil }
            let name = try link.ownText().trimmingCharacters(in: .whitespacesAndNewlines)
            let date = try link.select("span").first()?.text()
            return Chapter(id: chapterPath, title: name, chapterNumber: SiteClient.chapterNumber(name),
                           publishedAt: date.flatMap { formatter.date(from: $0.trimmingCharacters(in: .whitespaces)) })
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        let urls = try document.select("div > img.imgholder").array().compactMap { image -> URL? in
            let src = try image.attr("src")
            return Self.url(src.isEmpty ? try image.attr("data-src") : src, host: client.host)
        }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}
