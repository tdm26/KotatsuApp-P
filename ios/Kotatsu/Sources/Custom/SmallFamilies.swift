import Foundation
import SwiftSoup

/// Port of Android's NineMangaParser: one catalogue in seven languages.
struct NineMangaRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let language: String
        let domain: String
    }

    static let sites = [
        Site(id: "NINEMANGA_EN", name: "NineManga English", language: "en", domain: "www.ninemanga.com"),
        Site(id: "NINEMANGA_ES", name: "NineManga Español", language: "es", domain: "es.ninemanga.com"),
        Site(id: "NINEMANGA_RU", name: "NineManga Русский", language: "ru", domain: "ru.ninemanga.com"),
        Site(id: "NINEMANGA_DE", name: "NineManga Deutsch", language: "de", domain: "de.ninemanga.com"),
        Site(id: "NINEMANGA_BR", name: "NineManga Brasil", language: "pt", domain: "br.ninemanga.com"),
        Site(id: "NINEMANGA_IT", name: "NineManga Italiano", language: "it", domain: "it.ninemanga.com"),
        Site(id: "NINEMANGA_FR", name: "NineManga Français", language: "fr", domain: "fr.ninemanga.com")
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
        MangaSource(id: site.id, name: site.name, language: site.language, coverage: "Manga (ported from Android)", domain: site.domain, family: "NineManga")
    }
    var sortOrders: [MangaSortOrder] { [.popular] }

    /// The site refuses requests that say which page they come from.
    private func document(_ url: URL) async throws -> Document {
        let data = try await client.http.data(for: url, headers: ["Accept-Language": "en-US;q=0.7,en;q=0.3", "Cookie": "ninemanga_template_desk=yes"])
        return try SwiftSoup.parse(String(decoding: data, as: UTF8.self), url.absoluteString)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let tags = try await document(client.url("/search/", [("type", "high")])).select("li.cate_list").array().compactMap { item -> FilterTag? in
            let key = try item.attr("cate_id"), title = try item.text()
            return key.isEmpty || title.isEmpty ? nil : FilterTag(key: key, title: title.capitalized)
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed])
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        // The list doesn't say which titles are for adults.
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        guard !query.isEmpty || !filter.isEmpty else {
            return try parseList(try await document(client.url("/category/index_\(page + 1).html")))
        }
        var items = [("page", String(page + 1)), ("name_sel", "contain"), ("wd", query),
                     ("category_id", filter.tags.sorted().joined(separator: ",")), ("out_category_id", "")]
        switch filter.status {
        case .ongoing?: items.append(("completed_series", "no"))
        case .completed?: items.append(("completed_series", "yes"))
        default: break
        }
        return try parseList(try await document(client.url("/search/", items)))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("ul.direlist > li").array().compactMap { item -> Manga? in
            guard let path = client.relativePath(try item.select("a").first()?.attr("href")),
                  let title = try item.select("dd a.bookname").first()?.text(), !title.isEmpty else { return nil }
            return Manga(id: path, sourceID: site.id, title: title, description: try item.select("dd p").first()?.text() ?? "",
                         coverURL: try item.select("img").first().flatMap(SiteClient.imageURL), contentRating: .unknown, webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        // Titles for adults ask first; this answers yes, and the app's own content setting decides below.
        let details = try parseDetails(try await document(client.url(id, [("waring", "1")])), id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(details.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return details
    }

    func parseDetails(_ document: Document, id: String) throws -> MangaDetails {
        let tags = SiteClient.texts(try document.select("div.bookintro [itemprop=genre] a"))
        let rated = WordPressRepository.rating(for: tags)
        var title = try document.select("h1[itemprop=name]").first()?.text() ?? id
        if title.hasSuffix(" Manga") { title.removeLast(6) }
        var description = try document.select("div.bookintro [itemprop=description]").first()?.text() ?? ""
        if let label = try document.select("div.bookintro [itemprop=description] b").first()?.text(), description.hasPrefix(label) {
            description = String(description.dropFirst(label.count)).trimmingCharacters(in: .whitespaces)
        }
        let manga = Manga(
            id: id, sourceID: site.id, title: title, description: description,
            coverURL: try document.select("div.bookintro img").first().flatMap(SiteClient.imageURL),
            contentRating: rated == .safe && tags.isEmpty ? .unknown : rated, webURL: client.absoluteURL(id), tags: tags,
            authors: SiteClient.texts(try document.select("div.bookintro a[itemprop=author]")),
            status: Self.status(try document.select("div.bookintro li a.red").text())
        )
        let chapters = try document.select("div.chapterbox ul.sub_vol_ul > li").array().compactMap { row -> Chapter? in
            guard let link = try row.select("a.chapter_list_a").first(), let path = client.relativePath(try link.attr("href")) else { return nil }
            let name = try link.text()
            // "One Piece 1100": the title can have a number of its own.
            let label = name.lowercased().hasPrefix(title.lowercased()) ? String(name.dropFirst(title.count)) : name
            return Chapter(id: path, title: name, chapterNumber: SiteClient.chapterNumber(label),
                           publishedAt: WordPressDates.parse(try row.select("span").first()?.text(), pattern: "MMM d, yyyy", language: "en"))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    static func status(_ text: String) -> String? {
        let ongoing = ["Ongoing", "En curso", "постоянный", "Laufende", "Em tradução", "In corso", "En cours"]
        let completed = ["Completed", "Completado", "завершенный", "Abgeschlossen", "Completo", "Completato", "Complété"]
        if completed.contains(where: { text.contains($0) }) { return "Completed" }
        return ongoing.contains(where: { text.contains($0) }) ? "Ongoing" : nil
    }

    /// Every picture has a page of its own.
    func chapterPages(chapterID: String) async throws -> [Page] {
        var seen = Set<String>()
        let first = try await document(client.url(chapterID))
        let paths = try (first.select("select#page").first()?.select("option").array() ?? [])
            .compactMap { client.relativePath(try $0.attr("value")) }.filter { seen.insert($0).inserted }
        let urls = try await withThrowingTaskGroup(of: (Int, URL?).self) { group in
            var next = 0
            func start() {
                guard next < paths.count else { return }
                let index = next
                next += 1
                group.addTask {
                    let link = try await self.document(self.client.url(paths[index])).select("a.pic_download").first()?.absUrl("href")
                    return (index, link.flatMap { URL(string: $0) })
                }
            }
            for _ in 0..<6 { start() }
            var found: [Int: URL] = [:]
            for try await (index, url) in group {
                found[index] = url
                start()
            }
            return paths.indices.compactMap { found[$0] }
        }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}

/// Port of Android's MangAdventureParser, a reader for small groups with an API.
struct MangAdventureRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
    }

    static let sites = [
        Site(id: "ARCRELIGHT", name: "Arc-Relight", domain: "arc-relight.com"),
        Site(id: "ASSORTEDSCANS", name: "AssortedScans", domain: "assortedscans.com")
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
        MangaSource(id: site.id, name: site.name, language: "en", coverage: "Manga by one group", domain: site.domain, family: "MangAdventure")
    }
    var sortOrders: [MangaSortOrder] { [.updated, .popular, .alphabetical] }

    private func results(_ path: String, _ query: [(String, String)] = []) async throws -> [[String: Any]] {
        let json = try await client.json(client.url("/api/v2/\(path)", query)) as? [String: Any]
        return json?["results"] as? [[String: Any]] ?? []
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        let sort: String
        switch order {
        case .popular: sort = "-views"
        case .alphabetical: sort = "title"
        default: sort = "-latest_upload"
        }
        var items = [("limit", "25"), ("page", String(page + 1)), ("sort", sort)]
        if !query.isEmpty { items.append(("title", query)) }
        do {
            return parseList(try await results("series", items))
        } catch RepositoryError.requestFailed where page > 0 {
            // Past the last page.
            return []
        }
    }

    func parseList(_ items: [[String: Any]]) -> [Manga] {
        items.compactMap { item in
            // Licensed series have no chapters here.
            guard let slug = item["slug"] as? String, let title = item["title"] as? String, !(item["chapters"] is NSNull) else { return nil }
            return Manga(id: slug, sourceID: site.id, title: title, coverURL: (item["cover"] as? String).flatMap(client.absoluteURL),
                         contentRating: .unknown, webURL: (item["url"] as? String).flatMap(client.absoluteURL))
        }
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let info = try await client.json(client.url("/api/v2/series/\(id)")) as? [String: Any] ?? [:]
        let manga = parseManga(info, id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return MangaDetails(manga: manga, chapters: Self.parseChapters(try await results("series/\(id)/chapters", [("date_format", "timestamp")])))
    }

    func parseManga(_ info: [String: Any], id: String) -> Manga {
        let tags = info["categories"] as? [String] ?? []
        let rated = WordPressRepository.rating(for: tags)
        var seen = Set<String>()
        let people = ((info["authors"] as? [String] ?? []) + (info["artists"] as? [String] ?? [])).filter { seen.insert($0).inserted }
        let status = ["ongoing": "Ongoing", "completed": "Completed", "canceled": "Cancelled", "hiatus": "On hiatus"][info["status"] as? String ?? ""]
        return Manga(
            id: id, sourceID: site.id, title: info["title"] as? String ?? id, description: info["description"] as? String ?? "",
            coverURL: (info["cover"] as? String).flatMap(client.absoluteURL),
            contentRating: rated == .safe && tags.isEmpty ? .unknown : rated,
            webURL: (info["url"] as? String).flatMap(client.absoluteURL), tags: tags, authors: people, status: status
        )
    }

    /// Oldest first, whatever the site's order.
    static func parseChapters(_ items: [[String: Any]]) -> [Chapter] {
        let chapters = items.compactMap { item -> (volume: Int, number: Double, chapter: Chapter)? in
            guard let id = item["id"] as? Int else { return nil }
            let number = (item["number"] as? NSNumber)?.doubleValue ?? 0
            let volume = item["volume"] as? Int ?? 0
            let seconds = (item["published"] as? String).flatMap(Double.init) ?? (item["published"] as? NSNumber)?.doubleValue
            return (volume, number, Chapter(
                id: String(id), title: item["title"] as? String ?? item["full_title"] as? String ?? "",
                chapterNumber: number == number.rounded() ? String(Int(number)) : String(number), volumeNumber: volume > 0 ? String(volume) : nil,
                // Some versions of the reader count in milliseconds.
                publishedAt: seconds.map { Date(timeIntervalSince1970: $0 > 100_000_000_000 ? $0 / 1000 : $0) },
                scanlator: (item["groups"] as? [String])?.joined(separator: ", ")
            ))
        }
        // Chapters that aren't in a volume yet are the newest.
        let place = { (volume: Int) -> Int in volume == 0 ? Int.max : volume }
        return chapters.sorted { a, b in
            a.volume == b.volume ? a.number < b.number : place(a.volume) < place(b.volume)
        }.map(\.chapter)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let urls = try await results("chapters/\(chapterID)/pages").compactMap { ($0["image"] as? String).flatMap(client.absoluteURL) }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}

/// Port of Android's FuzzyDoodleParser.
struct FuzzyDoodleRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let language: String
        let domain: String
    }

    static let sites = [
        Site(id: "SCYLLACOMICS", name: "ScyllaComics", language: "en", domain: "scyllacomics.xyz"),
        Site(id: "LELSCANVF", name: "LelScanFr", language: "fr", domain: "lelscanfr.com")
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
        MangaSource(id: site.id, name: site.name, language: site.language, coverage: "Manga (ported from Android)", domain: site.domain, family: "FuzzyDoodle")
    }
    var sortOrders: [MangaSortOrder] { [.newest] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let tags = try await client.document(client.url("/manga")).select("div.mt-1 div.items-center:has(label)").array().compactMap { box -> FilterTag? in
            guard let key = try box.select("input").first()?.attr("value"), !key.isEmpty else { return nil }
            return FilterTag(key: key, title: try box.select("label").first()?.text() ?? key)
        }
        return FilterOptions(tags: tags)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown) else { return [] }
        var items = [("page", String(page + 1)), ("type", ""), ("title", query), ("status", "")]
        items += filter.tags.sorted().map { ("genre%5B%5D", $0) }
        return try parseList(try await client.document(client.url("/manga", items)))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div#card-real").array().compactMap { card -> Manga? in
            guard let path = client.relativePath(try card.select("a").first()?.attr("href")),
                  let title = try card.select("h2").first()?.text(), !title.isEmpty else { return nil }
            return Manga(id: path, sourceID: site.id, title: title, coverURL: try card.select("img").first().flatMap(SiteClient.imageURL),
                         contentRating: .unknown, webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url(id))
        let manga = try parseManga(document, id: id)
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        var chapters = try parseChapters(document)
        let last = try document.select("ul.pagination li[onclick]").array()
            .compactMap { try $0.attr("onclick").components(separatedBy: "=").last.flatMap { Int($0.filter(\.isNumber)) } }.max() ?? 1
        if last > 1 {
            for page in 2...min(last, 60) {
                chapters += try parseChapters(try await client.document(client.url(id, [("page", String(page))])))
            }
        }
        var seen = Set<String>()
        return MangaDetails(manga: manga, chapters: chapters.reversed().filter { seen.insert($0.id).inserted })
    }

    func parseManga(_ document: Document, id: String) throws -> Manga {
        let tags = SiteClient.texts(try document.select("div.flex > a.inline-block"))
        let rated = WordPressRepository.rating(for: tags)
        let status: String?
        switch try document.select("a[href*=status] span").first()?.text().lowercased() {
        case "en cours"?, "ongoing"?: status = "Ongoing"
        case "terminé"?, "completed"?: status = "Completed"
        case "canceled"?, "cancelled"?, "dropped"?, "abandonné"?: status = "Cancelled"
        case "hiatus"?, "on hold"?, "en pause"?, "en attente"?: status = "On hiatus"
        default: status = nil
        }
        return Manga(
            id: id, sourceID: site.id, title: try document.select("h2, h1").first()?.text() ?? id,
            description: try document.select("p#description").first()?.text() ?? "",
            coverURL: try document.select("img.object-cover, img[alt=manga]").first().flatMap(SiteClient.imageURL),
            contentRating: rated == .safe && tags.isEmpty ? .unknown : rated, webURL: client.absoluteURL(id), tags: tags,
            authors: SiteClient.texts(try document.select("div#buttons + div.hidden p:contains(Auteur) span, div#buttons + div.hidden p:contains(Author) span")),
            status: status
        )
    }

    /// Newest first, as the site lists them.
    func parseChapters(_ document: Document) throws -> [Chapter] {
        try document.select("div#chapters-list > a[href]").array().compactMap { link -> Chapter? in
            guard let path = client.relativePath(try link.attr("href")) else { return nil }
            let number = path.split(separator: "/").last.map { $0.replacingOccurrences(of: "-", with: ".").filter { $0.isNumber || $0 == "." } } ?? ""
            let title = try link.select("div.gap-2, #item-title").first()?.text() ?? ""
            return Chapter(id: path, title: title, chapterNumber: Double(number) != nil ? number : SiteClient.chapterNumber(title),
                           publishedAt: WordPressDates.parse(try link.select("div.gap-3 span, div:has(#item-title) span.mt-1").first()?.text(),
                                                             pattern: "MMMM d, yyyy", language: site.language))
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let urls = try await client.document(client.url(chapterID)).select("div#chapter-container > img").array().compactMap(SiteClient.imageURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}
