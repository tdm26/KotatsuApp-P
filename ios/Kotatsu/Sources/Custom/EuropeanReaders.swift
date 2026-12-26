import Foundation
import SwiftSoup

/// Port of Android's MmrcmsParser, a reader many French, Spanish and Turkish groups use.
struct MmrcmsRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let language: String
        let domain: String
        var coverage = "Manga (ported from Android)"
        var datePattern = "dd MMM. yyyy"
    }

    static let sites = [
        Site(id: "READCOMICSONLINE", name: "ReadComicsOnline.ru", language: "en", domain: "readcomicsonline.ru", coverage: "Western comics (ported from Android)"),
        Site(id: "BANANASCAN_COM", name: "BananaScan.Com", language: "en", domain: "bananascans.com"),
        Site(id: "ANZMANGASHD", name: "AnzMangasHd", language: "es", domain: "www.anzmangashd.com"),
        Site(id: "SCANVF", name: "ScanVf", language: "fr", domain: "www.scan-vf.net"),
        Site(id: "MANGA_DENIZI", name: "MangaDenizi", language: "tr", domain: "www.mangadenizi.net", datePattern: "dd.MM.yyyy")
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
        MangaSource(id: site.id, name: site.name, language: site.language, coverage: site.coverage, domain: site.domain, family: "MMRCMS")
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/manga-list"))
        let tags = try document.select("ul.list-category li a").array().compactMap { link -> FilterTag? in
            guard let key = try link.attr("href").components(separatedBy: "cat=").dropFirst().last, !key.isEmpty else { return nil }
            return FilterTag(key: key, title: try link.text())
        }
        return FilterOptions(tags: tags, allowsMultipleTags: false)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        // The list doesn't say which titles are for adults.
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        // The list of new chapters can't be searched or filtered.
        if order == .updated, query.isEmpty, filter.tags.isEmpty {
            return try parseList(try await client.document(client.url("/latest-release", [("page", String(page + 1))])))
        }
        let byName = order == .alphabetical
        return try parseList(try await client.document(client.url("/filterList", [
            ("page", String(page + 1)), ("author", ""), ("tag", ""), ("alpha", query), ("cat", filter.tags.sorted().first ?? ""),
            ("sortBy", byName ? "name" : "views"), ("asc", byName ? "true" : "false")
        ])))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div.media, div.manga-item").array().compactMap { item -> Manga? in
            guard let link = try item.select("h3 a, .media-heading a, a").first(),
                  let path = client.relativePath(try link.attr("href")), path != "/" else { return nil }
            let title = try item.select("div.media-body h5, h3 a").first()?.text() ?? link.text()
            guard !title.isEmpty else { return nil }
            let slug = path.split(separator: "/").last.map(String.init) ?? ""
            return Manga(id: path, sourceID: site.id, title: title,
                         coverURL: try item.select("img").first().flatMap(SiteClient.imageURL) ?? client.absoluteURL("/uploads/manga/\(slug)/cover/cover_250x350.jpg"),
                         contentRating: .unknown, webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let details = try parseDetails(try await client.document(client.url(id)), id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(details.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return details
    }

    func parseDetails(_ document: Document, id: String) throws -> MangaDetails {
        /// The value after the first label that starts with one of these.
        func value(_ labels: [String]) throws -> Element? {
            for label in try document.select("dl.dl-horizontal dt").array() {
                let text = try label.text().lowercased()
                if labels.contains(where: { text.hasPrefix($0) }) { return try label.nextElementSibling() }
            }
            return nil
        }
        let tags = SiteClient.texts(try value(["catégories", "categories", "categorías", "kategoriler", "genres"])?.select("a") ?? Elements())
        let rated = WordPressRepository.rating(for: tags)
        let manga = Manga(
            id: id, sourceID: site.id,
            title: try document.select("h2.widget-title, h1.widget-title").first()?.text() ?? id,
            description: try document.select("div.well p, div.well").first()?.text() ?? "",
            coverURL: try document.select("div.boxed img, img.img-responsive").first().flatMap(SiteClient.imageURL),
            contentRating: rated == .safe && tags.isEmpty ? .unknown : rated,
            webURL: client.absoluteURL(id), tags: tags,
            authors: [try value(["auteur", "author", "autor", "yazar"])?.text()].compactMap { $0 }.filter { !$0.isEmpty },
            status: Self.status(try value(["statut", "status", "estado", "durum"])?.text())
        )
        let chapters = try document.select("ul.chapters > li, ul.chapterszozo > li").array().compactMap { row -> Chapter? in
            guard !row.hasClass("btn"), let link = try row.select("a").first(),
                  let path = client.relativePath(try link.attr("href")) else { return nil }
            let title = try row.select("h5, h3").first()?.text() ?? link.text()
            // The address ends in the number; the title starts with the comic's name, which can have a number of its own.
            let last = path.split(separator: "/").last.map(String.init) ?? ""
            return Chapter(id: path, title: title, chapterNumber: Double(last) != nil ? last : SiteClient.chapterNumber(title),
                           publishedAt: WordPressDates.parse(try row.select("div.date-chapter-title-rtl").first()?.text(), pattern: site.datePattern, language: "en"))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    static func status(_ text: String?) -> String? {
        switch text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "on going"?, "ongoing"?, "en cours"?, "en curso"?, "devam ediyor"?, "devam edi̇yor"?: return "Ongoing"
        case "completed"?, "complete"?, "completo"?, "terminé"?, "tamamlandi"?, "tamamlandı"?: return "Completed"
        default: return nil
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let urls = try await client.document(client.url(chapterID)).select("div#all img").array().compactMap(SiteClient.imageURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}

/// Port of Android's ScanParser (French, Italian and Portuguese sites). Each page of a chapter has an address of its own.
struct ScanRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let language: String
        let domain: String
        var list = "/manga"
        /// The chapters are on a page of their own.
        var hasChapterPage = false
    }

    static let sites = [
        Site(id: "MANGAFR", name: "MangaFr", language: "fr", domain: "www.mangafr.org", list: "/series"),
        Site(id: "SCANTRAD", name: "ScanTrad", language: "fr", domain: "scan-trad.com"),
        Site(id: "SCANVFORG", name: "ScanVf.org", language: "fr", domain: "scanvf.org"),
        Site(id: "MANGAITALIA", name: "MangaItalia", language: "it", domain: "mangaita.io"),
        Site(id: "SCANITA", name: "ScanIta.org", language: "it", domain: "scanita.org", hasChapterPage: true),
        Site(id: "MANGABR", name: "MangaBr", language: "pt", domain: "mangabr.net"),
        Site(id: "MANGATERRA", name: "MangaTerra", language: "pt", domain: "manga-terra.com")
    ]
    /// No chapter is longer; it stops a site that answers every page number from loading forever.
    static let mostPages = 300

    let site: Site
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(site: Site, session: URLSession = .shared, policy: ContentPolicy? = nil) {
        self.site = site
        client = SiteClient(domain: site.domain, name: site.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: site.id, name: site.name, language: site.language, coverage: "Manga (ported from Android)", domain: site.domain, family: "Scan")
    }
    var sortOrders: [MangaSortOrder] { [.updated, .popular, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        if !query.isEmpty {
            guard page == 0 else { return [] }
            let answer = try await client.text(client.url("/search", [("q", query)]))
            return try parseList(try SwiftSoup.parseBodyFragment(Self.html(in: answer), client.baseURL.absoluteString))
        }
        let sort: String
        switch order {
        case .popular: sort = "p"
        case .alphabetical: sort = "a"
        default: sort = "u"
        }
        return try parseList(try await client.document(client.url(site.list, [("q", sort), ("page", String(page + 1))])))
    }

    /// The search answers with HTML inside JSON.
    static func html(in answer: String) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: Data(answer.utf8), options: .fragmentsAllowed) else { return answer }
        if let text = json as? String { return text }
        return ((json as? [String: Any])?.values.compactMap { $0 as? String } ?? []).joined()
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select(".series, .series-paginated .grid-item-series").array().compactMap { item -> Manga? in
            guard let path = client.relativePath(try item.select("a").first()?.attr("href")),
                  let title = try item.select(".link-series h3, .item-title").first()?.text(), !title.isEmpty else { return nil }
            return Manga(id: path, sourceID: site.id, title: title, coverURL: try item.select("img").first().flatMap(SiteClient.imageURL),
                         contentRating: .unknown, webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url(id))
        let manga = try parseManga(document, id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        var list = document
        if site.hasChapterPage, let number = try document.select("button[data-path*='/books']").first()?.attr("data-path").between("/manga/", "/books") {
            list = try await client.document(client.url("/manga/\(number)/books"))
        }
        return MangaDetails(manga: manga, chapters: try parseChapters(list))
    }

    func parseManga(_ document: Document, id: String) throws -> Manga {
        let boxes = ".card-series-detail .col-6, .card-series-about .mb-3"
        func texts(_ label: String) throws -> [String] {
            let box = try document.select(boxes).array().first { try $0.text().lowercased().contains(label) }
            return try box.map { SiteClient.texts(try $0.select("a, div")) } ?? []
        }
        let tags = try texts("categor")
        let rated = WordPressRepository.rating(for: tags)
        return Manga(
            id: id, sourceID: site.id,
            title: try document.select("h1").first()?.text() ?? id,
            description: try document.select(".card div.col-12.mb-4 p, .card-series-desc .mb-4 p").first()?.text() ?? "",
            coverURL: try document.select(".card-series-detail img, .cover img, img.img-fluid").first().flatMap(SiteClient.imageURL),
            contentRating: rated == .safe && tags.isEmpty ? .unknown : rated,
            webURL: client.absoluteURL(id), tags: tags, authors: try texts("autor")
        )
    }

    func parseChapters(_ document: Document) throws -> [Chapter] {
        try document.select(".chapters-list .col-chapter, .card-list-chapter .col-chapter").array().compactMap { row -> Chapter? in
            guard let path = client.relativePath(try row.select("a").first()?.attr("href")) else { return nil }
            let heading = try row.select("h5").first()
            let date = try heading?.select("div").first()?.text()
            var title = try heading?.text() ?? ""
            if let date, !date.isEmpty { title = title.replacingOccurrences(of: date, with: "").trimmingCharacters(in: .whitespaces) }
            return Chapter(id: path, title: title, chapterNumber: SiteClient.chapterNumber(title),
                           publishedAt: WordPressDates.parse(date, pattern: "MM-dd-yyyy", language: "en"))
        }.reversed()
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let base = chapterID.hasSuffix("/") ? String(chapterID.dropLast()) : chapterID
        var urls: [URL] = []
        // A few at a time, until a page number has no picture.
        for start in stride(from: 1, to: Self.mostPages, by: 6) {
            let found = try await withThrowingTaskGroup(of: (Int, URL?).self) { group in
                for number in start..<(start + 6) {
                    group.addTask { (number, try await self.pageImage("\(base)/\(number)", isFirst: number == 1)) }
                }
                return try await group.reduce(into: [Int: URL]()) { $0[$1.0] = $1.1 }
            }
            let batch = (start..<(start + 6)).map { found[$0] }.prefix(while: { $0 != nil }).compactMap { $0 }
            // Some sites answer numbers past the end with the last page.
            let fresh = batch.filter { !urls.contains($0) }
            urls += fresh
            if fresh.count < 6 { break }
        }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    /// Nil past the last page, which some sites answer with an error.
    private func pageImage(_ path: String, isFirst: Bool) async throws -> URL? {
        do {
            return try await client.document(client.url(path)).select(".book-page .img-fluid").first().flatMap(SiteClient.imageURL)
        } catch let error as RepositoryError where !isFirst {
            if case .requestFailed = error { return nil }
            throw error
        }
    }
}
