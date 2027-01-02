import Foundation
import SwiftSoup

/// Port of Android's MangaGeko parser (mgeko.cc).
struct MangaGekoRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "MANGAGEKO", name: "MangaGeko", language: "en", coverage: "Manga and manhwa (ported from Android)")
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "www.mgeko.cc", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        var value = Self.source
        value.domain = client.host
        return value
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        let url: URL
        if !query.isEmpty {
            guard page == 0 else { return [] }
            url = client.url("/search/", [("search", query)])
        } else {
            let filter: String
            switch order {
            case .popular: filter = "views"
            case .newest: filter = "New"
            default: filter = "Updated"
            }
            // The browse page loads its cards from a JSON endpoint: {"results_html": "<article class=comic-card>…"}.
            let data = try await client.json(client.url("/browse-comics/data/", [("results", String(page + 1)), ("filter", filter)]),
                                             headers: ["X-Requested-With": "XMLHttpRequest"])
            let html = (data as? [String: Any])?["results_html"] as? String ?? ""
            return try parseList(SwiftSoup.parse(html, client.baseURL.absoluteString))
        }
        return try parseList(await client.document(url))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("li.novel-item, article.comic-card").array().compactMap { item -> Manga? in
            guard let link = try item.select("a[href]").first(), let path = client.relativePath(try link.attr("href")) else { return nil }
            let image = try item.select("img").first()
            let heading = try item.select("h4, h3").first()?.text()
            let title = try [heading, link.attr("title"), image?.attr("alt")].compactMap { $0 }.first { !$0.isEmpty } ?? "Untitled"
            return Manga(id: path, sourceID: source.id, title: title, coverURL: image.flatMap(SiteClient.imageURL), webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url(id))
        let manga = try parseDetails(document, path: id)
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        var base = id
        if !base.hasSuffix("/") { base += "/" }
        let chapters = try parseChapters(await client.document(client.url(base + "all-chapters/")))
        return MangaDetails(manga: manga, chapters: chapters)
    }

    func parseDetails(_ document: Document, path: String) throws -> Manga {
        let title = try document.select("h1").first()?.text() ?? ""
        let description = DescriptionFormat.paragraphs(try document.select(".description").first()) ?? ""
        let authorText = try document.select(".author").first()?.text().replacingOccurrences(of: "Author:", with: "").trimmingCharacters(in: .whitespaces)
        let author = authorText.flatMap { $0.isEmpty || $0.lowercased() == "updating" ? nil : $0 }
        let status = try document.select(".header-stats span:contains(Status) strong").first()?.text()
        let tags = SiteClient.texts(try document.select(".categories ul li a"))
        let cover = try document.select(".cover img, figure.cover img").first().flatMap(SiteClient.imageURL)
        return Manga(
            id: path, sourceID: source.id, title: title, description: description, coverURL: cover,
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path),
            tags: tags, authors: author.map { [$0] } ?? [], status: status
        )
    }

    func parseChapters(_ document: Document) throws -> [Chapter] {
        var seen = Set<String>()
        let chapters = try document.select("#chapters ul.chapter-list li").array().compactMap { item -> Chapter? in
            guard let link = try item.select("a[href]").first(), let path = client.relativePath(try link.attr("href")),
                  seen.insert(path).inserted else { return nil }
            var name = try item.select(".chapter-title").first()?.text() ?? link.text()
            name = name.replacingOccurrences(of: #"-eng-li$"#, with: "", options: .regularExpression)
            if name.first?.isNumber == true { name = "Chapter " + name }
            let rawDate = try item.select(".chapter-update").attr("datetime")
            var date = rawDate
            if let comma = rawDate.range(of: ",", options: .backwards), rawDate.filter({ $0 == "," }).count > 1 {
                date = String(rawDate[..<comma.lowerBound])
            }
            date = date.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: "Sept", with: "Sep")
            return Chapter(id: path, title: name, chapterNumber: SiteClient.chapterNumber(name),
                           publishedAt: WordPressDates.parse(date, pattern: "MMM dd, yyyy", language: "en"))
        }
        return chapters.reversed()
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        let urls = try Self.pageURLs(document)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    static func pageURLs(_ document: Document) throws -> [URL] {
        try document.select("center img").array().compactMap { image -> URL? in
            let src = try image.attr("src")
            guard !src.isEmpty, !src.hasPrefix("data:image"), !src.contains("credits-mgeko.png") else { return nil }
            return URL(string: try image.absUrl("src"))
        }
    }
}
