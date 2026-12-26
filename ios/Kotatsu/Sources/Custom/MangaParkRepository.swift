import Foundation
import SwiftSoup

/// Port of Android's MangaPark parser, for its English titles.
struct MangaParkRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "MANGAPARK", name: "MangaPark", language: "en", coverage: "Manga (ported from Android)")
    private static let adultGenres = ["gore", "bloody", "violence", "ecchi", "adult", "mature", "smut", "hentai"]
    let client: SiteClient
    let id: String
    private let policyOverride: ContentPolicy?

    init(domain: String = "mangapark.net", id: String = "MANGAPARK", session: URLSession = .shared, policy: ContentPolicy? = nil) {
        self.id = id
        client = SiteClient(domain: domain, name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: id, name: Self.source.name, language: "en", coverage: Self.source.coverage, domain: client.host)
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
