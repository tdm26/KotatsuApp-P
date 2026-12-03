import Foundation
import SwiftSoup

/// Port of Android's MangaboxParser family (MangaKakalot, MangaNelo, MangaBat).
struct MangaBoxRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
        /// MangaKakalot uses /genre/all and /search/story/ instead of /advanced_search.
        let kakalotStyle: Bool
    }

    static let sites: [Site] = [
        Site(id: "MANGAKAKALOT", name: "Mangakakalot.gg", domain: "www.mangakakalot.gg", kakalotStyle: true),
        Site(id: "MANGANELO_COM", name: "MangaNelo.com", domain: "nelomanga.com", kakalotStyle: false),
        Site(id: "HMANGABAT", name: "MangaBat", domain: "mangabats.com", kakalotStyle: false)
    ]

    let site: Site
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(site: Site, session: URLSession = .shared, policy: ContentPolicy? = nil) {
        self.site = site
        client = SiteClient(domain: site.domain, name: site.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource { MangaSource(id: site.id, name: site.name, language: "en", coverage: "Manga (ported from Android)", domain: site.domain, family: "MangaBox") }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest] }

    static func searchSlug(_ query: String) -> String {
        query.replacingOccurrences(of: "[^A-Za-z0-9 ]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " ", with: "_")
            .lowercased()
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        let url: URL
        if !query.isEmpty && site.kakalotStyle {
            url = client.url("/search/story/\(Self.searchSlug(query))/", [("page", String(page + 1))])
        } else if !query.isEmpty {
            url = client.url("/advanced_search/", [("s", "all"), ("keyw", Self.searchSlug(query)), ("page", String(page + 1))])
        } else if site.kakalotStyle {
            let type: String
            switch order {
            case .popular: type = "topview"
            case .newest: type = "newest"
            default: type = "latest"
            }
            url = client.url("/genre/all", [("type", type), ("page", String(page + 1))])
        } else {
            let orby: String
            switch order {
            case .popular: orby = "topview"
            case .newest: orby = "newest"
            case .alphabetical: orby = "az"
            case .updated: orby = ""
            }
            url = client.url("/advanced_search/", [("s", "all"), ("page", String(page + 1)), ("orby", orby)])
        }
        return try parseList(await client.document(url))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        var cards = try document.select("div.list-comic-item-wrap, div.content-genres-item, div.list-story-item").array()
        if cards.isEmpty { cards = try document.select("div.story_item, div.search-story-item").array() }
        return SiteClient.uniqueManga(cards.compactMap { card -> Manga? in
            guard let link = try? card.select("a[href]").first(), let path = client.relativePath(try? link.attr("href")) else { return nil }
            let heading: String? = try? card.select("h3").first()?.text()
            let linkTitle: String? = try? link.attr("title")
            let title = [heading, linkTitle].compactMap { $0 }.first { !$0.isEmpty } ?? "Untitled"
            let image: Element? = try? card.select("img").first()
            return Manga(id: path, sourceID: site.id, title: title, coverURL: image.flatMap(SiteClient.imageURL), webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let result = try parseDetails(await client.document(client.url(id)), path: id)
        guard SiteClient.currentPolicy(policyOverride).allows(result.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return result
    }

    func parseDetails(_ document: Document, path: String) throws -> MangaDetails {
        let title = try document.select("ul.manga-info-text h1, div.story-info-right h1, h1").first()?.text() ?? ""
        let description = try document.select("div#noidungm, div#panel-story-info-description, div#contentBox").first()?.text() ?? ""
        let statusText = try document.select("li:contains(status), td:containsOwn(status) + td").first()?.text()
        let status = statusText?.replacingOccurrences(of: "Status :", with: "").trimmingCharacters(in: .whitespaces)
        let authors = SiteClient.texts(try document.select("li:contains(author) a, td:contains(author) + td a"))
        let tags = SiteClient.texts(try document.select("div.manga-info-top li:contains(genres) a, td:containsOwn(genres) + td a, li.genres a"))
        let cover = try document.select("div.manga-info-pic img, span.info-image img").first().flatMap(SiteClient.imageURL)
        let manga = Manga(
            id: path, sourceID: site.id, title: title, description: description, coverURL: cover,
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path),
            tags: tags, authors: authors, status: status
        )
        var seen = Set<String>()
        let chapters = try document.select("div.chapter-list div.row, ul.row-content-chapter li").array().compactMap { row -> Chapter? in
            guard let link = try row.select("a[href]").first(), let chapterPath = client.relativePath(try link.attr("href")),
                  seen.insert(chapterPath).inserted else { return nil }
            let name = try link.text()
            let date = try row.select("span").last()?.text()
            return Chapter(id: chapterPath, title: name, chapterNumber: SiteClient.chapterNumber(name), publishedAt: Self.parseDate(date))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    static func parseDate(_ text: String?) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if let relative = WordPressDates.relativeDate(text.lowercased(), now: Date()) { return relative }
        for pattern in ["MMM-dd-yyyy HH:mm", "MMM-dd-yy", "MMM dd,yy", "MMM dd,yyyy", "MMM dd,yyyy HH:mm"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = pattern
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        let urls = try Self.pageURLs(document)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    static func pageURLs(_ document: Document) throws -> [URL] {
        try document.select("div#vungdoc img, div.container-chapter-reader img").array().compactMap(SiteClient.imageURL)
    }
}
