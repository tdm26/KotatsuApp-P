import Foundation
import SwiftSoup

/// Port of Android's FoolSlideParser: the reader many scanlation groups host themselves.
struct FoolSlideRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let language: String
        let domain: String
        /// The folder the reader is installed in, such as "/slide".
        var folder = ""
        /// Some answer every page number with the first page.
        var hasPages = true
    }

    static let sites = [
        Site(id: "DEATHTOLLSCANS", name: "DeathTollScans", language: "en", domain: "reader.deathtollscans.net"),
        Site(id: "MANGATELLERS", name: "Mangatellers", language: "en", domain: "reader.mangatellers.gr", hasPages: false),
        Site(id: "SEINAGI", name: "Seinagi", language: "en", domain: "reader.seinagi.org.es", hasPages: false),
        Site(id: "MENUDO_FANSUB", name: "Menudo Fansub", language: "es", domain: "www.menudo-fansub.com", folder: "/slide"),
        Site(id: "READNIFTEAM", name: "ReadNifTeam", language: "it", domain: "read-nifteam.info", folder: "/slide"),
        Site(id: "RAMAREADER", name: "RamaReader", language: "it", domain: "www.ramareader.it", folder: "/read")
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
        MangaSource(id: site.id, name: site.name, language: site.language, coverage: "One translation group", domain: site.domain, family: "FoolSlide")
    }
    var sortOrders: [MangaSortOrder] { [.alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        // The groups don't rate their titles.
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown), page == 0 || (site.hasPages && query.isEmpty) else { return [] }
        if !query.isEmpty {
            return try parseList(try await post("\(site.folder)/search/", field: "search", value: query))
        }
        let number = site.hasPages ? "\(page + 1)/" : ""
        return try parseList(try await client.document(client.url("\(site.folder)/directory/\(number)")))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div.list div.group").array().compactMap { group -> Manga? in
            guard let link = try group.select(".title a").first(),
                  let path = client.relativePath(try link.attr("href")) else { return nil }
            return Manga(id: path, sourceID: site.id, title: try link.text(),
                         coverURL: try group.select("img").first().flatMap(SiteClient.imageURL),
                         contentRating: .unknown, webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        var document = try await client.document(client.url(id))
        // "This may contain adult content. Are you old enough?"
        if try document.select("div.info form").first() != nil {
            document = try await post(id, field: "adult", value: "true")
        }
        return try parseDetails(document, id: id)
    }

    func parseDetails(_ document: Document, id: String) throws -> MangaDetails {
        let info = try document.select("div.info").first()?.text() ?? ""
        let manga = Manga(
            id: id, sourceID: site.id,
            title: try document.select("h1.title").first()?.text() ?? id,
            description: (info.components(separatedBy: "Description: ").last ?? info).trimmingCharacters(in: .whitespaces),
            coverURL: try document.select(".thumbnail img").first().flatMap(SiteClient.imageURL),
            contentRating: .unknown, webURL: client.absoluteURL(id),
            authors: info.between("Author: ", "Art").map { [$0.trimmingCharacters(in: .whitespaces)] } ?? []
        )
        let chapters = try document.select("div.list div.element").array().compactMap { row -> Chapter? in
            guard let link = try row.select(".title a").first(),
                  let path = client.relativePath(try link.attr("href")) else { return nil }
            let title = try link.text()
            // "by Group, 2026.12.24"
            let date = try row.select(".meta_r").first()?.text().components(separatedBy: ", ").last
            return Chapter(id: path, title: title, chapterNumber: SiteClient.chapterNumber(title),
                           publishedAt: WordPressDates.parse(date, pattern: "yyyy.MM.dd", language: "en"))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let pages = Self.pageURLs(try await client.text(client.url(chapterID)))
        guard !pages.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(pages, headers: client.referer)
    }

    static func pageURLs(_ html: String) -> [URL] {
        guard let list = html.components(separatedBy: "var pages = ").dropFirst().last?.components(separatedBy: "];").first,
              let items = try? JSONSerialization.jsonObject(with: Data((list + "]").utf8)) as? [[String: Any]] else { return [] }
        return items.compactMap { ($0["url"] as? String).flatMap { URL(string: $0) } }
    }

    private func post(_ path: String, field: String, value: String) async throws -> Document {
        let url = client.url(path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let encoded = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
        request.httpBody = Data("\(field)=\(encoded)".utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(SourceHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.baseURL.absoluteString + "/", forHTTPHeaderField: "Referer")
        let data = try await client.http.data(for: request)
        return try SwiftSoup.parse(String(decoding: data, as: UTF8.self), url.absoluteString)
    }
}

/// Port of Android's FmreaderParser (Japanese).
struct FmReaderRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
        /// Chapters and pages come from separate addresses instead of being on the page.
        var loadsSeparately = false
    }

    static let sites = [
        Site(id: "WELOMA", name: "Weloma", domain: "weloma.art"),
        Site(id: "WELOVEMANGA", name: "WeLoveManga", domain: "welovemanga.one", loadsSeparately: true)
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
        MangaSource(id: site.id, name: site.name, language: "ja", coverage: "Manga in Japanese", domain: site.domain, family: "FMReader")
    }
    var sortOrders: [MangaSortOrder] { [.updated, .popular, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/manga-list.html"))
        var seen = Set<String>()
        let tags = try document.select("ul.filter-type li a").array().compactMap { link -> FilterTag? in
            let title = try link.text()
            guard let key = try link.attr("href").between("manga-list-genre-", ".html"), !title.isEmpty, seen.insert(key).inserted else { return nil }
            return FilterTag(key: key, title: title.capitalized)
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed, .cancelled])
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        // The list doesn't say which titles are for adults.
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        let sort: (String, String)
        switch order {
        case .popular: sort = ("views", "DESC")
        case .alphabetical: sort = ("name", "ASC")
        default: sort = ("last_update", "DESC")
        }
        let status: String
        switch filter.status {
        case .ongoing: status = "2"
        case .completed: status = "1"
        case .cancelled: status = "3"
        default: status = ""
        }
        return try parseList(try await client.document(client.url("/manga-list.html", [
            ("page", String(page + 1)), ("name", query), ("genre", filter.tags.sorted().joined(separator: ",")),
            ("sort", sort.0), ("sort_type", sort.1), ("m_status", status)
        ])))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div.thumb-item-flow").array().compactMap { item -> Manga? in
            guard let link = try item.select("div.series-title a").first(),
                  let path = client.relativePath(try link.attr("href")) else { return nil }
            let picture = try item.select("div.img-in-ratio").first()
            var cover = try picture?.attr("data-bg") ?? ""
            if cover.isEmpty { cover = try picture?.attr("style").between("(", ")") ?? "" }
            cover = cover.trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
            return Manga(id: path, sourceID: site.id, title: try link.text(),
                         coverURL: cover.isEmpty ? nil : client.absoluteURL(cover), contentRating: .unknown, webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url(id))
        let manga = try parseManga(document, id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        var list = document
        if site.loadsSeparately {
            guard let number = try document.select("div.cmt input").first()?.attr("value") else { throw RepositoryError.invalidResponse }
            list = try await client.document(client.url("/app/manga/controllers/cont.Listchapter.php", [("mid", number)]))
        }
        return MangaDetails(manga: manga, chapters: try parseChapters(list))
    }

    func parseManga(_ document: Document, id: String) throws -> Manga {
        let tags = SiteClient.texts(try document.select("ul.manga-info li:contains(Genre) a"))
        let rated = WordPressRepository.rating(for: tags)
        let status: String?
        switch try document.select("ul.manga-info li:contains(Status) a").first()?.text().lowercased() {
        case "on going"?, "ongoing"?, "incomplete"?: status = "Ongoing"
        case "completed"?: status = "Completed"
        case "canceled"?, "cancelled"?, "drop"?: status = "Cancelled"
        default: status = nil
        }
        return Manga(
            id: id, sourceID: site.id,
            title: try document.select("ul.manga-info h3, ul.manga-info h1").first()?.text() ?? id,
            description: try document.select("div.summary-content").first()?.text() ?? "",
            coverURL: try document.select("img.thumbnail, div.info-cover img").first().flatMap(SiteClient.imageURL),
            contentRating: rated == .safe && tags.isEmpty ? .unknown : rated,
            webURL: client.absoluteURL(id), tags: tags,
            authors: SiteClient.texts(try document.select("ul.manga-info li:contains(Author) a")), status: status
        )
    }

    func parseChapters(_ document: Document) throws -> [Chapter] {
        try document.select("ul.list-chapters a").array().compactMap { link -> Chapter? in
            guard let path = client.relativePath(try link.attr("href")) else { return nil }
            let title = try link.select("div.chapter-name").first()?.text() ?? link.attr("title")
            return Chapter(id: path, title: title, chapterNumber: SiteClient.chapterNumber(title),
                           publishedAt: WordPressDates.parse(try link.select("div.chapter-time").first()?.text(), pattern: nil, language: "en"))
        }.reversed()
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        var document = try await client.document(client.url(chapterID))
        var selector = "div.chapter-content img"
        if site.loadsSeparately {
            guard let number = try document.select("#chapter").first()?.attr("value") else { throw RepositoryError.invalidResponse }
            document = try await client.document(client.url("/app/manga/controllers/cont.listImg.php", [("cid", number)]))
            selector = "img"
        }
        let urls = try document.select(selector).array().compactMap(SiteClient.imageURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}
