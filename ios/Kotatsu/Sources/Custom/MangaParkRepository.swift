import Foundation
import SwiftSoup

/// Port of Android's MangaPark parser, for its English titles.
struct MangaParkRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "MANGAPARK", name: "MangaPark", language: "en", coverage: "Manga (ported from Android)")
    private static let adultGenres = ["gore", "bloody", "violence", "ecchi", "adult", "mature", "smut", "hentai"]
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "mangapark.net", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        var value = Self.source
        value.domain = client.host
        return value
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/search"))
        return FilterOptions(tags: try parseGenres(document), statuses: [.ongoing, .completed, .hiatus, .cancelled])
    }

    func parseGenres(_ document: Document) throws -> [FilterTag] {
        var seen = Set<String>()
        return try document.select("div.flex-col:contains(Genres) div.whitespace-nowrap").array().compactMap { row in
            let key = try row.attr("q:key"), title = try row.select("span.whitespace-nowrap").first()?.text() ?? ""
            guard !key.isEmpty, !title.isEmpty, seen.insert(key).inserted else { return nil }
            return FilterTag(key: key, title: title)
        }
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        var items = [("page", String(page + 1)), ("lang", "en")]
        if !query.isEmpty { items.append(("word", query)) }
        // The list doesn't say which titles are for adults, but it can leave them out.
        let showsAdult = SiteClient.currentPolicy(policyOverride).allows(.pornographic)
        let hidden = showsAdult ? [] : Self.adultGenres
        if !filter.tags.isEmpty || !hidden.isEmpty {
            items.append(("genres", filter.tags.sorted().joined(separator: ",") + "|" + hidden.joined(separator: ",")))
        }
        if let status = filter.status { items.append(("status", status.rawValue)) }
        let sort: String
        switch order {
        case .popular: sort = "views_d000"
        case .updated: sort = "field_update"
        case .newest: sort = "field_create"
        case .alphabetical: sort = "field_name"
        }
        items.append(("sortby", sort))
        return try parseList(await client.document(client.url("/search", items)), rating: showsAdult ? .unknown : .safe)
    }

    func parseList(_ document: Document, rating: ContentRating = .unknown) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div.grid.gap-5 div.flex.border-b").array().compactMap { row -> Manga? in
            guard let path = client.relativePath(try row.select("a").first()?.attr("href")),
                  let title = try row.select("h3").first()?.text(), !title.isEmpty else { return nil }
            return Manga(id: path, sourceID: source.id, title: title, coverURL: try row.select("img").first().flatMap(SiteClient.imageURL),
                         contentRating: rating, webURL: client.absoluteURL(path))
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
        // The site names its parts only with these keys.
        func part(_ key: String, _ tag: String = "div") throws -> Element? { try document.select("\(tag)[q:key=\(key)]").first() }
        let tags = SiteClient.texts(try document.select("div[q:key=30_2] span.whitespace-nowrap"))
        let status = try part("Yn_5", "span")?.text().lowercased()
        let author = try part("tz_4")?.text() ?? ""
        let picture = try document.select("meta[property=og:image]").first()?.attr("content") ?? ""
        let manga = Manga(
            id: path, sourceID: source.id, title: try document.select("h3").first()?.text() ?? "",
            description: try part("0a_9", "react-island")?.text() ?? "",
            coverURL: picture.isEmpty ? nil : client.absoluteURL(picture),
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path),
            tags: tags, authors: author.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
            status: status.flatMap { ["ongoing", "completed", "hiatus", "cancelled"].contains($0) ? $0.capitalized : nil }
        )
        var seen = Set<String>()
        let chapters = try document.select("div.group.flex div.px-2").array().compactMap { row -> Chapter? in
            guard let link = try row.select("a").first(), let id = client.relativePath(try link.attr("href")), seen.insert(id).inserted else { return nil }
            let name = try link.text()
            return Chapter(id: id, title: name, chapterNumber: SiteClient.chapterNumber(name))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        let urls = Self.images(in: try document.select("script").array().map { $0.data() }, chapterID: chapterID)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    /// The pages are plain addresses in the script that has the chapter's number.
    static func images(in scripts: [String], chapterID: String) -> [URL] {
        let number = String((chapterID.split(separator: "/").last ?? "").prefix { $0 != "-" })
        guard !number.isEmpty, var text = scripts.first(where: { $0.contains(number) }) else { return [] }
        for start in ["\"comic-", "\"manga-"] {
            if let range = text.range(of: start, options: .backwards) {
                text = String(text[range.upperBound...])
                break
            }
        }
        let endings = [".jpg", ".jpeg", ".jfif", ".png", ".webp", ".avif", ".gif"]
        return text.components(separatedBy: "\"").filter { part in part.hasPrefix("http") && endings.contains { part.contains($0) } }
            .compactMap { URL(string: $0) }
    }
}

/// Port of Android's two MangaKawaii parsers: one site, in French and English.
struct MangaKawaiiRepository: MangaRepository, @unchecked Sendable {
    let source: MangaSource
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(language: String, session: URLSession = .shared, policy: ContentPolicy? = nil) {
        let isFrench = language == "fr"
        source = MangaSource(id: isFrench ? "MANGAKAWAII" : "MANGAKAWAII_EN", name: isFrench ? "MangaKawaii" : "MangaKawaii (English)",
                             language: language, coverage: "Manga (ported from Android)", domain: "www.mangakawaii.io")
        client = SiteClient(domain: "www.mangakawaii.io", name: "MangaKawaii", session: session)
        policyOverride = policy
    }

    var sortOrders: [MangaSortOrder] { [.updated, .alphabetical] }
    private var headers: [String: String] { ["Accept-Language": source.language] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        // Only a search has more than one page.
        guard SiteClient.currentPolicy(policyOverride).allows(.unknown), page == 0 || !query.isEmpty else { return [] }
        let address = !query.isEmpty ? client.url("/search", [("query", query), ("search_type", "manga"), ("page", String(page + 1))])
            : client.url(order == .alphabetical ? "/manga-list" : "/")
        return try parseList(await client.document(address, headers: headers))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        var rows = try document.select("li.section__list-group-item").array()
        if rows.isEmpty { rows = try document.select("div.media-thumbnail").array() }
        return SiteClient.uniqueManga(try rows.compactMap { row -> Manga? in
            guard let link = try row.select("a").first(), let path = client.relativePath(try link.attr("href")),
                  let title = try row.select("h4, .media-thumbnail__name").first()?.text(), !title.isEmpty else { return nil }
            let background = try link.attr("data-bg")
            let cover = try row.select("img").first().flatMap(SiteClient.imageURL) ?? (background.isEmpty ? nil : client.absoluteURL(background))
            return Manga(id: path, sourceID: source.id, title: title, coverURL: cover, contentRating: .unknown, webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url(id), headers: headers)
        let tags = SiteClient.texts(try document.select("a[href*=category]"))
        let status = try document.select("span.badge.bg-success.text-uppercase").first()?.text().lowercased()
        let picture = try document.select("meta[property=og:image]").first()?.attr("content") ?? ""
        let manga = Manga(
            id: id, sourceID: source.id, title: try document.select("h1").first()?.text() ?? "",
            description: try document.select("dd.text-justify.text-break").first()?.text() ?? "",
            coverURL: picture.isEmpty ? nil : client.absoluteURL(picture),
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(id), tags: tags,
            authors: SiteClient.texts(try document.select("a[href*=author]")),
            status: status == "ongoing" || status == "en cours" ? "Ongoing" : status == "terminé" ? "Completed" : nil
        )
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        // The whole list is only in the menu on a chapter's page.
        guard let first = client.relativePath(try document.select("tr[class*=volume-] a").first()?.attr("href")) else {
            return MangaDetails(manga: manga, chapters: [])
        }
        return MangaDetails(manga: manga, chapters: try parseChapters(await client.document(client.url(first), headers: headers)))
    }

    func parseChapters(_ document: Document) throws -> [Chapter] {
        var seen = Set<String>()
        let chapters = try document.select("#dropdownMenuOffset + ul li a").array().compactMap { link -> Chapter? in
            guard let id = client.relativePath(try link.attr("href")), seen.insert(id).inserted else { return nil }
            let name = try link.text()
            return Chapter(id: id, title: name, chapterNumber: SiteClient.chapterNumber(name))
        }
        return chapters.reversed()
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let data = try await client.http.data(for: client.url(chapterID), headers: client.referer.merging(headers) { $1 })
        let urls = images(in: String(decoding: data, as: UTF8.self))
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    func images(in html: String) -> [URL] {
        func value(_ name: String) -> String? {
            guard let start = html.range(of: "var \(name) = \"") else { return nil }
            return String(html[start.upperBound...].prefix { $0 != "\"" })
        }
        guard let chapter = value("chapter_slug"), let title = value("oeuvre_slug"), let server = value("chapter_server") else { return [] }
        let folder = "https://\(server)\(client.host.replacingOccurrences(of: "www", with: ""))/uploads/manga/\(title)/chapters_\(source.language)/\(chapter)/"
        return html.components(separatedBy: "\"page_image\":\"").dropFirst().compactMap { URL(string: folder + String($0.prefix { $0 != "\"" })) }
    }
}
