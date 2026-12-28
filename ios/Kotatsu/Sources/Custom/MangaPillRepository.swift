import Foundation
import SwiftSoup

/// Port of Android's MangaPill parser.
struct MangaPillRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "MANGAPILL", name: "MangaPill", language: "en", coverage: "Manga (ported from Android)")
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "mangapill.com", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        var value = Self.source
        value.domain = client.host
        return value
    }
    var sortOrders: [MangaSortOrder] { [.updated] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/search"))
        var seen = Set<String>()
        let tags = try document.select("div.m-1 label input, input[name=genre]").array().compactMap { input -> FilterTag? in
            let value = try input.attr("value")
            guard !value.isEmpty, seen.insert(value).inserted else { return nil }
            return FilterTag(key: value, title: value)
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed, .hiatus, .cancelled], kinds: MangaKind.allCases)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        var items: [(String, String)] = []
        let status: String
        switch filter.status {
        case .ongoing: status = "publishing"
        case .completed: status = "finished"
        case .hiatus: status = "on hiatus"
        case .cancelled: status = "discontinued"
        case .none: status = query.isEmpty && filter.isEmpty ? "publishing" : ""
        }
        items = [("type", filter.kind?.rawValue ?? ""), ("status", status)]
        if !query.isEmpty { items.append(("q", query)) }
        items += filter.tags.sorted().map { ("genre", $0) }
        items.append(("page", String(page + 1)))
        return try parseList(await client.document(client.url("/search", items)))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("a.relative.block").array().compactMap { link -> Manga? in
            guard let path = client.relativePath(try link.attr("href")) else { return nil }
            let title = try link.parent()?.select("div.mt-3.font-black").first()?.text()
                ?? link.parent()?.select("div.font-black").first()?.text()
            guard let title, !title.isEmpty else { return nil }
            let image = try link.select("img").first()
            return Manga(id: path, sourceID: source.id, title: title, coverURL: image.flatMap(SiteClient.imageURL), webURL: client.absoluteURL(path))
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
        let title = try document.select("h1").first()?.text() ?? ""
        let description = try document.select("p.text-sm.text--secondary").first()?.text() ?? ""
        var status: String?
        var tags: [String] = []
        for label in try document.select("label.text-secondary").array() {
            let name = try label.text()
            if name == "Status" { status = try label.nextElementSibling()?.text() }
            if name == "Genres", let parent = label.parent() { tags = SiteClient.texts(try parent.select("a")) }
        }
        let coverImage = try document.select("div.container img").first()
        let manga = Manga(
            id: path, sourceID: source.id, title: title, description: description,
            coverURL: coverImage.flatMap(SiteClient.imageURL),
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path),
            tags: tags, status: status?.capitalized
        )
        var seen = Set<String>()
        let chapters = try document.select("div#chapters a").array().compactMap { link -> Chapter? in
            guard let chapterPath = client.relativePath(try link.attr("href")), seen.insert(chapterPath).inserted else { return nil }
            let name = try link.text()
            return Chapter(id: chapterPath, title: name, chapterNumber: SiteClient.chapterNumber(name))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        let urls = try document.select("img.js-page").array().compactMap(SiteClient.imageURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}
