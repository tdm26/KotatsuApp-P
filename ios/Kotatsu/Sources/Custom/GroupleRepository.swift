import Foundation
import SwiftSoup

/// Port of Android's GroupleParser: ReadManga and its Russian sister sites.
struct GroupleRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
        var coverage = "Manga in Russian"
    }

    static let pageSize = 70
    static let sites = [
        Site(id: "READMANGA_RU", name: "ReadManga", domain: "a.zazaza.me"),
        Site(id: "MINTMANGA", name: "MintManga", domain: "2.mintmanga.one", coverage: "Manga for older readers, in Russian"),
        Site(id: "SELFMANGA", name: "SelfManga", domain: "selfmanga.live", coverage: "Comics by Russian authors"),
        Site(id: "SEIMANGA", name: "SeiManga", domain: "1.seimanga.me"),
        Site(id: "USAGI", name: "Usagi", domain: "web.usagi.one")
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
        MangaSource(id: site.id, name: site.name, language: "ru", coverage: site.coverage, domain: site.domain, family: "Grouple")
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/list/genres/sort_name"))
        let tags = try document.select("#mangaBox table.table a.element-link").array().compactMap { link -> FilterTag? in
            guard let key = try link.attr("href").split(separator: "/").last else { return nil }
            return FilterTag(key: String(key), title: try link.text().capitalized)
        }
        return FilterOptions(tags: tags, allowsMultipleTags: false)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        // The list doesn't say which titles are for adults.
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let offset = ("offset", String(page * Self.pageSize))
        guard words.isEmpty else {
            return try parseList(try await client.document(client.url("/search/advancedResults", [("q", words), offset])))
        }
        let sort: String
        switch order {
        case .updated: sort = "updated"
        case .newest: sort = "created"
        case .alphabetical: sort = "name"
        default: sort = "rate"
        }
        let path = filter.tags.first.map { "/list/genre/\($0)" } ?? "/list"
        return try parseList(try await client.document(client.url(path, [("sortType", sort), offset])))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div.tiles div.tile").array().compactMap { tile -> Manga? in
            // Authors and links to other sites are tiles too.
            guard try tile.select("div.desc i.fa-user, div.desc i.fa-external-link").isEmpty(),
                  let link = try tile.select("div.desc h3 a").first(),
                  let path = client.relativePath(try link.attr("href")) else { return nil }
            let tags = SiteClient.texts(try tile.select("div.tile-info a.element-link"))
            return Manga(id: path, sourceID: site.id, title: try link.text(),
                         coverURL: try tile.select("div.img img").first().flatMap(SiteClient.imageURL).flatMap(Self.largeCover),
                         contentRating: .unknown, webURL: client.absoluteURL(path), tags: tags,
                         status: try tile.select("span.mangaCompleted").isEmpty() ? nil : "Completed")
        })
    }

    /// "cover_p.jpg" is the small version of "cover.jpg".
    static func largeCover(_ url: URL) -> URL? {
        URL(string: url.absoluteString.replacingOccurrences(of: "_p.", with: "."))
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url(id))
        let manga = try parseManga(document, id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return MangaDetails(manga: manga, chapters: try parseChapters(document, mangaTitle: manga.title))
    }

    func parseManga(_ document: Document, id: String) throws -> Manga {
        let tags = SiteClient.texts(try document.select("div.subject-meta a[href*=/list/genre/]"))
        let mature = try document.select(".alert-warning").text().contains("сексуальные сцены")
        let rated = WordPressRepository.rating(for: tags)
        var title = try document.select("meta[itemprop=name]").first()?.attr("content") ?? ""
        if title.isEmpty { title = try document.select("h1 .name, h1").first()?.text() ?? id }
        return Manga(
            id: id, sourceID: site.id, title: title,
            description: try document.select("div.manga-description").first()?.text() ?? "",
            coverURL: try document.select("div.subject-cover img").first().flatMap(SiteClient.imageURL),
            contentRating: mature && rated == .safe ? .suggestive : rated,
            webURL: client.absoluteURL(id), tags: tags,
            authors: SiteClient.texts(try document.select(".elem_author a.person-link, .elem_illustrator a.person-link, .elem_screenwriter a.person-link"))
        )
    }

    /// Oldest first; the site lists the newest at the top.
    func parseChapters(_ document: Document, mangaTitle: String) throws -> [Chapter] {
        try document.select("#chapters-list a.chapter-link").array().compactMap { link -> Chapter? in
            guard let id = client.relativePath(try link.attr("href")) else { return nil }
            let row = link.parents().array().first { $0.tagName() == "tr" }
            // Chapters are counted in tenths: "105" is 10.5.
            let number = try row.flatMap { Double(try $0.attr("data-num")) }.map { $0 / 10 }
            let volume = try row?.attr("data-vol") ?? ""
            var title = try link.text()
            if title.hasPrefix(mangaTitle) { title = String(title.dropFirst(mangaTitle.count)).trimmingCharacters(in: .whitespaces) }
            return Chapter(id: id, title: title, chapterNumber: number.map { String(format: "%g", $0) },
                           volumeNumber: volume.isEmpty || volume == "0" ? nil : volume,
                           publishedAt: WordPressDates.parse(try row?.select("td.date").first()?.text(), pattern: "dd.MM.yy", language: "ru"))
        }.reversed()
    }

    static func visitor(in script: String) -> String? {
        guard let range = script.range(of: #"user_hash\s*=\s*'[^']+'"#, options: .regularExpression) else { return nil }
        return String(script[range]).between("'", "'")
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let address = chapterID + (chapterID.contains("?") ? "&" : "?") + "mtr=1"
        var urls = pageURLs(try await client.text(client.url(address)))
        if urls.isEmpty, let title = chapterID.split(separator: "/").first,
           let visitor = Self.visitor(in: try await client.text(client.url("/\(title)"))) {
            // Some chapters open only with the mark the title's page gives its visitor.
            urls = pageURLs(try await client.text(client.url("\(address)&d=\(visitor)")))
        }
        guard !urls.isEmpty else {
            throw RepositoryError.unavailable("No images were found for this chapter. The site may need you to sign in.")
        }
        return SiteClient.pages(urls, headers: client.referer)
    }

    /// Pages are given to the site's reader as ['https://server/','','path.jpg?t=…',width,height].
    func pageURLs(_ html: String) -> [URL] {
        guard let start = html.range(of: #"\.reader(Do)?Init\("#, options: .regularExpression),
              let entry = try? NSRegularExpression(pattern: #"\[\s*['"]([^'"]*)['"]\s*,\s*['"][^'"]*['"]\s*,\s*['"]([^'"]+)['"]"#) else { return [] }
        let script = String(html[start.upperBound...].prefix { $0 != "\n" })
        return entry.matches(in: script, range: NSRange(script.startIndex..., in: script)).compactMap { match in
            guard let server = Range(match.range(at: 1), in: script), let path = Range(match.range(at: 2), in: script) else { return nil }
            var address = String(script[server]) + String(script[path])
            // This server needs no pass in the address.
            if address.contains("one-way.work") { address = String(address.prefix { $0 != "?" }) }
            return client.absoluteURL(address)
        }
    }
}
