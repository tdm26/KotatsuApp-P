import Foundation
import SwiftSoup

/// Port of Android's MmrcmsParser, a reader several French, Spanish and comic sites use.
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
        Site(id: "ANZMANGASHD", name: "AnzMangasHd", language: "es", domain: "www.anzmangashd.com"),
        Site(id: "SCANVF", name: "ScanVf", language: "fr", domain: "www.scan-vf.net")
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
        let found = try parseList(try await client.document(client.url("/filterList", [
            ("page", String(page + 1)), ("author", ""), ("tag", ""), ("alpha", query), ("cat", filter.tags.sorted().first ?? ""),
            ("sortBy", byName ? "name" : "views"), ("asc", byName ? "true" : "false")
        ])))
        guard found.isEmpty, page == 0, !query.isEmpty, filter.tags.isEmpty else { return found }
        // "alpha" only finds names that start with the words. The site's own search box looks inside names too.
        guard let answer = try? await client.json(client.url("/search", [("query", query)])),
              let example = try? await parseList(client.document(client.url("/filterList", [("page", "1"), ("sortBy", "views"), ("asc", "false")]))).first else { return found }
        return suggestions(answer, like: example.id)
    }

    /// The search box answers with names and the last part of their address; `example` is the address of any title.
    func suggestions(_ json: Any, like example: String) -> [Manga] {
        guard let items = (json as? [String: Any])?["suggestions"] as? [[String: Any]] else { return [] }
        let folder = example.split(separator: "/").dropLast().map { "/" + $0 }.joined()
        return SiteClient.uniqueManga(items.compactMap { item in
            guard let title = item["value"] as? String, let slug = item["data"] as? String, !title.isEmpty, !slug.isEmpty else { return nil }
            let path = "\(folder)/\(slug)"
            return Manga(id: path, sourceID: site.id, title: title, coverURL: client.absoluteURL("/uploads/manga/\(slug)/cover/cover_250x350.jpg"),
                         contentRating: .unknown, webURL: client.absoluteURL(path))
        })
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
