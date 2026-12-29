import Foundation

/// Port of Android's Komiic parser (Chinese), which answers GraphQL questions.
struct KomiicRepository: MangaRepository, @unchecked Sendable {
    private static let fields = "id title status imageUrl sexyLevel authors { name } categories { id name }"
    /// The site's own genres; it has no list to ask for.
    private static let genres: [(String, String)] = [
        ("1", "愛情"), ("3", "神鬼"), ("4", "校園"), ("5", "搞笑"), ("6", "生活"), ("7", "懸疑"), ("8", "冒險"), ("10", "職場"), ("11", "魔幻"),
        ("2", "後宮"), ("12", "魔法"), ("13", "格鬥"), ("14", "宅男"), ("15", "勵志"), ("16", "耽美"), ("17", "科幻"), ("18", "百合"),
        ("19", "治癒"), ("20", "萌系"), ("21", "熱血"), ("22", "競技"), ("23", "推理"), ("24", "雜誌"), ("25", "偵探"), ("26", "偽娘"),
        ("27", "美食"), ("9", "恐怖"), ("28", "四格"), ("31", "社會"), ("32", "歷史"), ("33", "戰爭"), ("34", "舞蹈"), ("35", "武俠"),
        ("36", "機戰"), ("37", "音樂"), ("40", "體育"), ("42", "黑道")
    ]

    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "komiic.com", name: "Komiic", session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: "KOMIIC", name: "Komiic", language: "zh", coverage: "Manga in Chinese", domain: client.host)
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated] }

    /// https://komiic.com/comic/123/chapter/456 leads to the title 123.
    func titleIDs(for link: URL) -> [String] {
        let parts = link.pathComponents
        guard let index = parts.firstIndex(of: "comic"), parts.indices.contains(index + 1) else { return [] }
        return [parts[index + 1]]
    }

    private func ask(_ name: String, _ query: String, _ variables: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: client.url("/api/query"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["operationName": name, "variables": variables, "query": query])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(SourceHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        client.referer.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        guard let json = try? JSONSerialization.jsonObject(with: try await client.http.data(for: request)) as? [String: Any],
              let data = json["data"] as? [String: Any] else { throw RepositoryError.decodingFailed }
        return data
    }

    func filterOptions() async throws -> FilterOptions {
        FilterOptions(tags: Self.genres.map { FilterTag(key: $0.0, title: $0.1) }, statuses: [.ongoing, .completed])
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let found: [[String: Any]]
        if !words.isEmpty {
            // The site's search has one page.
            guard page == 0 else { return [] }
            let data = try await ask("searchComicAndAuthorQuery",
                                     "query searchComicAndAuthorQuery($keyword: String!) { searchComicsAndAuthors(keyword: $keyword) { comics { \(Self.fields) } } }",
                                     ["keyword": words])
            found = JSONSite.list(JSONSite.object(data["searchComicsAndAuthors"])["comics"])
        } else {
            let status = filter.status == .ongoing ? "ONGOING" : filter.status == .completed ? "END" : ""
            let pagination: [String: Any] = ["limit": 20, "offset": page * 20, "orderBy": order == .updated ? "DATE_UPDATED" : "MONTH_VIEWS",
                                             "status": status, "asc": filter.tags.isEmpty]
            if !filter.tags.isEmpty {
                let data = try await ask("comicByCategories",
                                         "query comicByCategories($categoryId: [ID!]!, $pagination: Pagination!) { comicByCategories(categoryId: $categoryId, pagination: $pagination) { \(Self.fields) } }",
                                         ["categoryId": filter.tags.sorted(), "pagination": pagination])
                found = JSONSite.list(data["comicByCategories"])
            } else {
                let name = order == .updated ? "recentUpdate" : "hotComics"
                let data = try await ask(name, "query \(name)($pagination: Pagination!) { \(name)(pagination: $pagination) { \(Self.fields) } }",
                                         ["pagination": pagination])
                found = JSONSite.list(data[name])
            }
        }
        let policy = SiteClient.currentPolicy(policyOverride)
        return SiteClient.uniqueManga(found.compactMap(parseManga)).filter { policy.allows($0.contentRating) }
    }

    func parseManga(_ item: [String: Any]) -> Manga? {
        guard let id = JSONSite.text(item["id"]), let title = JSONSite.text(item["title"]) else { return nil }
        let level = item["sexyLevel"] as? Int ?? 0
        return Manga(
            id: id, sourceID: source.id, title: title,
            description: JSONSite.text(item["description"]) ?? "",
            coverURL: JSONSite.text(item["imageUrl"]).flatMap { client.absoluteURL($0) },
            contentRating: level >= 4 ? .erotica : level >= 1 ? .suggestive : .safe,
            webURL: client.absoluteURL("/comic/\(id)"),
            tags: JSONSite.list(item["categories"]).compactMap { JSONSite.text($0["name"]) },
            authors: JSONSite.list(item["authors"]).compactMap { JSONSite.text($0["name"]) },
            status: ["ONGOING": "Ongoing", "END": "Completed"][JSONSite.text(item["status"]) ?? ""]
        )
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        async let list = ask("chapterByComicId",
                             "query chapterByComicId($comicId: ID!) { chaptersByComicId(comicId: $comicId) { id serial type dateUpdated } }", ["comicId": id])
        let data = try await ask("comicById", "query comicById($comicId: ID!) { comicById(comicId: $comicId) { \(Self.fields) description } }", ["comicId": id])
        guard let manga = parseManga(JSONSite.object(data["comicById"])) else { throw RepositoryError.decodingFailed }
        try JSONSite.allow(manga, policyOverride)
        return MangaDetails(manga: manga, chapters: Self.parseChapters(try await list, manga: id))
    }

    /// Whole volumes come first and the single chapters after them, because the chapters go on where the volumes end.
    static func parseChapters(_ json: [String: Any], manga: String) -> [Chapter] {
        let items = JSONSite.list(json["chaptersByComicId"]).compactMap { item -> (isVolume: Bool, number: Double, chapter: Chapter)? in
            guard let id = JSONSite.text(item["id"]), let serial = JSONSite.text(item["serial"]) else { return nil }
            let isVolume = JSONSite.text(item["type"]) == "book"
            let chapter = Chapter(id: "\(manga)/\(id)", title: isVolume ? "第\(serial)卷" : "第\(serial)話", chapterNumber: isVolume ? nil : serial,
                                  volumeNumber: isVolume ? serial : nil, publishedAt: JSONSite.date(item["dateUpdated"]))
            return (isVolume, Double(serial) ?? 0, chapter)
        }
        return (items.filter(\.isVolume).sorted { $0.number < $1.number } + items.filter { !$0.isVolume }.sorted { $0.number < $1.number }).map(\.chapter)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let parts = chapterID.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw RepositoryError.invalidResponse }
        let data = try await ask("imagesByChapterId", "query imagesByChapterId($chapterId: ID!) { imagesByChapterId(chapterId: $chapterId) { kid } }", ["chapterId": parts[1]])
        // The site only gives a picture to the page that shows the chapter.
        let referer = client.url("/comic/\(parts[0])/chapter/\(parts[1])/images/all").absoluteString
        return try JSONSite.pages(parsePages(data), referer: ["Referer": referer])
    }

    func parsePages(_ json: [String: Any]) -> [URL] {
        JSONSite.list(json["imagesByChapterId"]).compactMap { JSONSite.text($0["kid"]).flatMap { client.absoluteURL("/api/image/\($0)") } }
    }
}
