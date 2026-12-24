import Foundation
import SwiftSoup

/// Port of Android's MangaboxParser family (MangaKakalot, MangaNelo, MangaBat).
struct MangaBoxRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
    }

    static let sites: [Site] = [
        Site(id: "MANGAKAKALOT", name: "Mangakakalot.gg", domain: "www.mangakakalot.gg"),
        Site(id: "MANGANELO_COM", name: "MangaNelo.com", domain: "www.nelomanga.net"),
        Site(id: "HMANGABAT", name: "MangaBat", domain: "www.mangabats.com")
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
        let pageItem = ("page", String(page + 1))
        if !query.isEmpty {
            // Older and newer layouts of these sites have different search pages.
            let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                let found = try parseList(await client.document(client.url("/search/story/\(Self.searchSlug(words))", [pageItem])))
                if !found.isEmpty || page > 0 { return found }
            } catch let error where error is CancellationError || error.verificationURL != nil {
                throw error
            } catch {}
            return try parseList(await client.document(client.url("/search", [("q", words), pageItem])))
        }
        let list: String
        switch order {
        case .popular: list = "hot-manga"
        case .newest: list = "new-manga"
        default: list = "latest-manga"
        }
        return try parseList(await client.document(client.url("/manga-list/\(list)", [pageItem])))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        var cards = try document.select("div.list-comic-item-wrap, div.list-truyen-item-wrap, div.content-genres-item, div.list-story-item").array()
        if cards.isEmpty { cards = try document.select("div.story_item, div.search-story-item").array() }
        if cards.isEmpty { cards = try document.select("div.grid > div.group").array() }
        return SiteClient.uniqueManga(cards.compactMap { card -> Manga? in
            guard let link = try? card.select("a[href]").first(), let path = client.relativePath(try? link.attr("href")) else { return nil }
            let heading: String? = try? card.select("h3, h2").first()?.text()
            let linkTitle: String? = try? link.attr("title")
            let image: Element? = try? card.select("img").first()
            let imageTitle: String? = try? image?.attr("alt")
            let title = [heading, linkTitle, imageTitle].compactMap { $0 }.first { !$0.isEmpty } ?? "Untitled"
            return Manga(id: path, sourceID: site.id, title: title, coverURL: image.flatMap(SiteClient.imageURL), webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        var result = try parseDetails(await client.document(client.url(id)), path: id)
        guard SiteClient.currentPolicy(policyOverride).allows(result.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        // The page fills in its chapters from here; older pages still carry the list themselves.
        if result.chapters.isEmpty {
            let json = try await client.json(client.url("/api/manga/\(Self.slug(id))/chapters", [("limit", "-1")]))
            result = MangaDetails(manga: result.manga, chapters: Self.parseChapters(json, mangaPath: id))
        }
        return result
    }

    /// "/manga/hero" -> "hero".
    static func slug(_ path: String) -> String {
        path.split(separator: "?").first?.split(separator: "/").last.map(String.init) ?? path
    }

    /// `/api/manga/<slug>/chapters`, newest first -> oldest first.
    static func parseChapters(_ json: Any, mangaPath: String) -> [Chapter] {
        let data = (json as? [String: Any])?["data"] as? [String: Any]
        let items = data?["chapters"] as? [[String: Any]] ?? []
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let iso = ISO8601DateFormatter()
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let chapters = items.compactMap { item -> Chapter? in
            guard let chapterSlug = (item["chapter_slug"] ?? item["chapterSlug"]) as? String, !chapterSlug.isEmpty else { return nil }
            let name = (item["chapter_name"] ?? item["chapterName"]) as? String ?? chapterSlug
            let number = ((item["chapter_num"] ?? item["chapterNum"]) as? NSNumber)?.stringValue
            let date = (item["updated_at"] ?? item["updatedAt"]) as? String
            return Chapter(
                id: "/manga/\(slug(mangaPath))/\(chapterSlug)", title: name,
                chapterNumber: number ?? SiteClient.chapterNumber(name),
                publishedAt: date.flatMap { formatter.date(from: $0) ?? iso.date(from: $0) ?? isoFractional.date(from: $0) }
            )
        }
        return chapters.reversed()
    }

    func parseDetails(_ document: Document, path: String) throws -> MangaDetails {
        let title = try document.select("ul.manga-info-text h1, div.story-info-right h1, h1").first()?.text() ?? ""
        let description = try document.select("div#noidungm, div#panel-story-info-description, div#contentBox").first()?.text() ?? ""
        let statusText = try document.select("li:contains(status), td:containsOwn(status) + td").first()?.text()
        let status = statusText?.replacingOccurrences(of: "Status :", with: "").trimmingCharacters(in: .whitespaces)
        let authors = SiteClient.texts(try document.select("li:contains(author) a, td:contains(author) + td a"))
        let tags = SiteClient.texts(try document.select("div.manga-info-top li:contains(genres) a, td:containsOwn(genres) + td a, li.genres a"))
        let cover = try document.select("div.manga-info-pic img, span.info-image img").first().flatMap(SiteClient.imageURL)
            ?? URL(string: try document.select("meta[property=og:image]").attr("content"))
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
        let images = try document.select("div#vungdoc img, div.container-chapter-reader img, div[data-page] > img").array().compactMap(SiteClient.imageURL)
        if !images.isEmpty { return images }
        // Some chapters list their pages in a script: var cdns = [...], chapterImages = [...].
        for script in try document.select("script").array() {
            let code = script.data()
            guard let host = strings(in: code, named: "cdns").first else { continue }
            let base = host.hasSuffix("/") ? String(host.dropLast()) : host
            return strings(in: code, named: "chapterImages").compactMap { path in
                URL(string: base + (path.hasPrefix("/") ? path : "/" + path))
            }
        }
        return []
    }

    /// The strings of `name = ["a", "b"]` in a script.
    static func strings(in code: String, named name: String) -> [String] {
        guard let range = code.range(of: "\(name)\\s*=\\s*\\[[^\\]]*\\]", options: .regularExpression) else { return [] }
        let text = String(code[range])
        guard let open = text.firstIndex(of: "[") else { return [] }
        return (try? JSONDecoder().decode([String].self, from: Data(text[open...].utf8))) ?? []
    }
}
