import Foundation

/// Port of Android's FlameComics parser. The site is Next.js, so everything comes from `/_next/data/<build>/…json`.
struct FlameComicsRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "FLAMECOMICS", name: "FlameComics", language: "en", coverage: "Manhwa (ported from Android)")
    let client: SiteClient
    private let policyOverride: ContentPolicy?
    private let buildID = BuildIDCache()

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "flamecomics.xyz", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.updated, .alphabetical] }

    private func dataURL(_ path: String, _ query: [(String, String)] = []) async throws -> URL {
        let id = try await currentBuildID()
        return client.url("/_next/data/\(id)/\(path)", query)
    }

    private func currentBuildID() async throws -> String {
        if let cached = await buildID.value { return cached }
        let html = try await client.text(client.url("/"))
        guard let id = Self.buildID(fromHTML: html) else { throw RepositoryError.unavailable("FlameComics changed its website. Try again later.") }
        await buildID.set(id)
        return id
    }

    static func buildID(fromHTML html: String) -> String? {
        guard let range = html.range(of: #"/_next/static/[^/]+/_buildManifest\.js"#, options: .regularExpression) else { return nil }
        return html[range].components(separatedBy: "/").dropFirst(3).first
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        guard page == 0 else { return [] }
        let root = try await client.json(dataURL("browse.json"))
        let series = ((root as? [String: Any])?["pageProps"] as? [String: Any])?["series"] as? [[String: Any]] ?? []
        var manga = series.compactMap(parseSeries)
        if !query.isEmpty {
            let needle = Self.normalize(query)
            manga = manga.filter { Self.normalize($0.title).contains(needle) }
        }
        if order == .alphabetical { manga.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
        return manga
    }

    static func normalize(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "[^a-z0-9 ]", with: "", options: .regularExpression)
    }

    func imageURL(seriesID: String, file: String, width: Int) -> URL? {
        let raw = "https://cdn.\(client.host)/uploads/images/series/\(seriesID)/\(file)"
        return client.url("/_next/image", [("url", raw), ("w", String(width)), ("q", "100")])
    }

    static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String: return text
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }

    /// Some fields are JSON arrays stored as strings.
    static func stringList(_ value: Any?) -> [String] {
        if let list = value as? [String] { return list }
        guard let text = value as? String, let data = text.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return list.compactMap { $0 as? String }
    }

    func parseSeries(_ object: [String: Any]) -> Manga? {
        guard let id = Self.string(object["series_id"]), let title = object["title"] as? String else { return nil }
        let tags = Self.stringList(object["categories"]).map { $0.capitalized }
        let cover = Self.string(object["cover"]).flatMap { imageURL(seriesID: id, file: $0, width: 384) }
        return Manga(
            id: id, sourceID: source.id, title: title, description: object["description"] as? String ?? "",
            coverURL: cover, contentRating: WordPressRepository.rating(for: tags),
            webURL: URL(string: "https://\(client.host)/series/\(id)"),
            tags: tags, authors: Self.string(object["author"]).map { [$0] } ?? [], status: Self.string(object["status"])?.capitalized
        )
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let root = try await client.json(dataURL("series/\(id).json", [("id", id)]))
        let result = try parseDetails(root)
        guard SiteClient.currentPolicy(policyOverride).allows(result.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return result
    }

    func parseDetails(_ root: Any) throws -> MangaDetails {
        guard let props = (root as? [String: Any])?["pageProps"] as? [String: Any],
              let seriesObject = props["series"] as? [String: Any], let manga = parseSeries(seriesObject) else {
            throw RepositoryError.decodingFailed
        }
        let chapters = (props["chapters"] as? [[String: Any]] ?? []).compactMap { object -> Chapter? in
            guard let token = Self.string(object["token"]) else { return nil }
            let number = Self.string(object["chapter"]).map { $0.hasSuffix(".0") ? String($0.dropLast(2)) : $0 }
            let name = (object["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let title = [number.map { "Chapter \($0)" }, name].compactMap { $0 }.joined(separator: " - ")
            let released = (object["release_date"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return Chapter(id: "\(manga.id)?\(token)", title: title.isEmpty ? "Chapter" : title, chapterNumber: number, publishedAt: released)
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let parts = chapterID.split(separator: "?", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw RepositoryError.invalidResponse }
        let root = try await client.json(dataURL("series/\(parts[0])/\(parts[1]).json", [("id", parts[0]), ("token", parts[1])]))
        let urls = pageURLs(root, seriesID: parts[0], token: parts[1])
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    func pageURLs(_ root: Any, seriesID: String, token: String) -> [URL] {
        let images = (((root as? [String: Any])?["pageProps"] as? [String: Any])?["chapter"] as? [String: Any])?["images"]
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
        return entries.sorted { $0.0 < $1.0 }.compactMap { imageURL(seriesID: seriesID, file: "\(token)/\($0.1)", width: 1920) }
    }
}

/// The Next.js build id changes when the site deploys; keep it for the app session.
actor BuildIDCache {
    var value: String?
    func set(_ newValue: String) { value = newValue }
}
