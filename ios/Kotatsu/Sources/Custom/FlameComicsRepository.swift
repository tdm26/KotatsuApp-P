import Foundation
import SwiftSoup

/// Port of Android's FlameComics parser. The site is Next.js; every page embeds its data as
/// `<script id="__NEXT_DATA__">`, which is read directly (checked against the live site, Dec 2026).
struct FlameComicsRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "FLAMECOMICS", name: "FlameComics", language: "en", coverage: "Manhwa (ported from Android)")
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "flamecomics.xyz", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        var value = Self.source
        value.domain = client.host
        return value
    }
    var sortOrders: [MangaSortOrder] { [.updated, .alphabetical] }

    private func nextData(_ path: String) async throws -> [String: Any] {
        let html = try await client.text(client.url(path))
        guard let props = Self.pageProps(html: html) else { throw RepositoryError.unavailable("FlameComics changed its website. Try again later.") }
        return props
    }

    /// `props.pageProps` from a page's `__NEXT_DATA__` script.
    static func pageProps(html: String) -> [String: Any]? {
        guard let document = try? SwiftSoup.parse(html),
              let script = try? document.select("script#__NEXT_DATA__").first(),
              let root = try? JSONSerialization.jsonObject(with: Data(script.data().utf8)) as? [String: Any] else { return nil }
        return (root["props"] as? [String: Any])?["pageProps"] as? [String: Any]
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    /// The whole catalogue is one page, so genres and status are filtered here, as Android does.
    func filterOptions() async throws -> FilterOptions {
        let props = try await nextData("/browse")
        let tags = Set((props["series"] as? [[String: Any]] ?? []).flatMap { Self.stringList($0["categories"]) })
        return FilterOptions(tags: tags.sorted().map { FilterTag(key: $0, title: $0) }, statuses: [.ongoing, .completed, .hiatus, .cancelled])
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        guard page == 0 else { return [] }
        let props = try await nextData("/browse")
        var manga = (props["series"] as? [[String: Any]] ?? []).compactMap(parseSeries)
        if !filter.tags.isEmpty {
            manga = manga.filter { filter.tags.isSubset(of: Set($0.tags)) }
        }
        if let status = filter.status {
            manga = manga.filter { Self.matches(status: $0.status, filter: status) }
        }
        if !query.isEmpty {
            let needle = Self.normalize(query)
            manga = manga.filter { Self.normalize($0.title).contains(needle) }
        }
        if order == .alphabetical { manga.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
        return manga
    }

    static func matches(status: String?, filter: MangaStatusFilter) -> Bool {
        let value = (status ?? "").lowercased()
        switch filter {
        case .ongoing: return value.contains("ongoing")
        case .completed: return value.contains("complet")
        case .hiatus: return value.contains("hiatus")
        case .cancelled: return value.contains("drop") || value.contains("cancel")
        }
    }

    static func normalize(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "[^a-z0-9 ]", with: "", options: .regularExpression)
    }

    /// "23.00" -> "23", "23.50" -> "23.5".
    static func trimNumber(_ raw: String) -> String {
        guard raw.contains(".") else { return raw }
        var text = raw
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    func cdnURL(seriesID: String, file: String) -> URL? {
        URL(string: "https://cdn.\(client.host)/uploads/images/series/\(seriesID)/\(file)")
    }

    static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String: return text
        case let number as NSNumber: return number.stringValue
        case let list as [Any]: return list.compactMap { $0 as? String }.first
        default: return nil
        }
    }

    /// Lists are either JSON arrays or JSON arrays stored as strings.
    static func stringList(_ value: Any?) -> [String] {
        if let list = value as? [Any] { return list.compactMap { $0 as? String } }
        guard let text = value as? String, let data = text.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return list.compactMap { $0 as? String }
    }

    func parseSeries(_ object: [String: Any]) -> Manga? {
        guard let id = Self.string(object["series_id"]), let title = object["title"] as? String else { return nil }
        let tags = Self.stringList(object["categories"])
        let cover = Self.string(object["cover"]).flatMap { cdnURL(seriesID: id, file: $0) }
        return Manga(
            id: id, sourceID: source.id, title: title, description: object["description"] as? String ?? "",
            coverURL: cover, contentRating: WordPressRepository.rating(for: tags),
            webURL: URL(string: "https://\(client.host)/series/\(id)"),
            tags: tags, authors: Self.stringList(object["author"]).isEmpty ? (Self.string(object["author"]).map { [$0] } ?? []) : Self.stringList(object["author"]),
            status: Self.string(object["status"])
        )
    }

    /// "/series/id"
    func titleIDs(for link: URL) -> [String] {
        let parts = link.path.split(separator: "/").map(String.init)
        return parts.count >= 2 && parts[0] == "series" ? [parts[1]] : []
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let result = try parseDetails(await nextData("/series/\(id)"))
        guard SiteClient.currentPolicy(policyOverride).allows(result.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return result
    }

    func parseDetails(_ props: [String: Any]) throws -> MangaDetails {
        guard let seriesObject = props["series"] as? [String: Any], let manga = parseSeries(seriesObject) else {
            throw RepositoryError.decodingFailed
        }
        let chapters = (props["chapters"] as? [[String: Any]] ?? []).compactMap { object -> Chapter? in
            guard let token = Self.string(object["token"]) else { return nil }
            let number = Self.string(object["chapter"]).map(Self.trimNumber)
            let name = ((object["title"] ?? object["name"]) as? String).flatMap { $0.isEmpty ? nil : $0 }
            let title = [number.map { "Chapter \($0)" }, name].compactMap { $0 }.joined(separator: " - ")
            let released = (object["release_date"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return Chapter(id: "\(manga.id)/\(token)", title: title.isEmpty ? "Chapter" : title, chapterNumber: number, publishedAt: released)
        }
        // The site lists newest first.
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let parts = chapterID.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw RepositoryError.invalidResponse }
        let urls = pageURLs(try await nextData("/series/\(parts[0])/\(parts[1])"), seriesID: parts[0], token: parts[1])
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    func pageURLs(_ props: [String: Any], seriesID: String, token: String) -> [URL] {
        let images = (props["chapter"] as? [String: Any])?["images"]
        var entries: [(Int, String)] = []
        if let dict = images as? [String: Any] {
            for (key, value) in dict {
                if let name = (value as? [String: Any])?["name"] as? String { entries.append((Int(key) ?? 0, name)) }
            }
        } else if let list = images as? [Any] {
            for (index, value) in list.enumerated() {
                if let name = (value as? [String: Any])?["name"] as? String { entries.append((index, name)) }
            }
        }
        return entries.sorted { $0.0 < $1.0 }.compactMap { cdnURL(seriesID: seriesID, file: "\(token)/\($0.1)") }
    }
}
