import Foundation
import SwiftSoup

/// Port of Android's AsuraScansParser (asuracomic.net).
struct AsuraComicRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "ASURASCANS", name: "AsuraComic", language: "en", coverage: "Manhwa (ported from Android)")
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "asuracomic.net", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.updated, .popular, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        let sort: String
        switch order {
        case .popular: sort = "bookmarks"
        case .alphabetical: sort = "asc"
        default: sort = "update"
        }
        var items: [(String, String)] = [("page", String(page + 1))]
        if !query.isEmpty { items.append(("name", query)) }
        items.append(("order", sort))
        return try parseList(await client.document(client.url("/series", items)))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div.grid > a[href]").array().compactMap { link -> Manga? in
            guard let path = seriesPath(try link.attr("href")) else { return nil }
            let title = try link.select("div.block > span.block").first()?.text() ?? link.select("span").first()?.text() ?? "Untitled"
            let image = try link.select("img").first()
            return Manga(id: path, sourceID: source.id, title: title, coverURL: image.flatMap(SiteClient.imageURL), webURL: client.absoluteURL(path))
        })
    }

    /// Links on Asura are relative to /series/ ("slug" or "slug/chapter/3").
    func seriesPath(_ href: String) -> String? {
        let trimmed = href.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("http") || trimmed.hasPrefix("/") { return client.relativePath(trimmed) }
        return trimmed.hasPrefix("series/") ? "/" + trimmed : "/series/" + trimmed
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
        let title = try document.select("span.text-xl.font-bold, h1").first()?.text() ?? document.select("meta[property=og:title]").attr("content")
        let description = try document.select("span.font-medium.text-sm").first()?.text() ?? ""
        let tags = SiteClient.texts(try document.select("div[class^=space] > div.flex > button.text-white"))
        let author = try document.select("div.grid > div:has(h3:eq(0):containsOwn(Author)) > h3:eq(1)").first()?.text()
        let status = try document.select("div.flex:has(h3:containsOwn(Status)) > h3:eq(1)").first()?.text()
        let coverImage = try document.select("img[alt=poster]").first()
        let ogImage = try document.select("meta[property=og:image]").attr("content")
        let manga = Manga(
            id: path, sourceID: source.id, title: title, description: description,
            coverURL: coverImage.flatMap(SiteClient.imageURL) ?? URL(string: ogImage),
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path),
            tags: tags, authors: author.map { [$0] } ?? [], status: status
        )
        var seen = Set<String>()
        let chapters = try document.select("div.scrollbar-thumb-themecolor > div.group").array().compactMap { group -> Chapter? in
            guard let link = try group.select("a[href]").last(), let chapterPath = seriesPath(try link.attr("href")),
                  seen.insert(chapterPath).inserted else { return nil }
            let name = try group.select("h3").first()?.text() ?? link.text()
            let date = try group.select("h3").last()?.text()
            return Chapter(id: chapterPath, title: name, chapterNumber: ManhuaTopRepository.chapterNumber(name), publishedAt: Self.parseDate(date))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    static func parseDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        let clean = text.replacingOccurrences(of: #"(\d+)(st|nd|rd|th)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: ",", with: "")
        return WordPressDates.parse(clean, pattern: "MMMM d yyyy", language: "en")
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        let urls = try Self.pageURLs(document)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found. This chapter may be locked on the website.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    /// Pages live in Next.js flight data: `self.__next_f.push([1,"..."])` chunks with `{"order":n,"url":"..."}` items.
    static func pageURLs(_ document: Document) throws -> [URL] {
        var flight = ""
        for script in try document.select("script").array() {
            let data = script.data()
            guard let start = data.range(of: "self.__next_f.push(")?.upperBound,
                  let end = data.range(of: ")", options: .backwards)?.lowerBound, start < end else { continue }
            let payload = String(data[start..<end])
            if let array = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [Any] {
                flight += array.compactMap { $0 as? String }.joined()
            }
        }
        var byOrder: [(Int, String)] = []
        var seenOrder = Set<Int>()
        let regex = try NSRegularExpression(pattern: #"\"order\"\s*:\s*(\d+)\s*,\s*\"url\"\s*:\s*\"(https?:[^\"]+)\""#)
        let range = NSRange(flight.startIndex..., in: flight)
        for match in regex.matches(in: flight, range: range) {
            guard let orderRange = Range(match.range(at: 1), in: flight), let urlRange = Range(match.range(at: 2), in: flight),
                  let order = Int(flight[orderRange]), seenOrder.insert(order).inserted else { continue }
            byOrder.append((order, flight[urlRange].replacingOccurrences(of: "\\/", with: "/")))
        }
        let urls = byOrder.sorted { $0.0 < $1.0 }.compactMap { URL(string: $0.1) }
        if !urls.isEmpty { return urls }
        return try document.select("img[alt*=chapter], div.w-full.mx-auto.center img").array().compactMap(SiteClient.imageURL)
    }
}
