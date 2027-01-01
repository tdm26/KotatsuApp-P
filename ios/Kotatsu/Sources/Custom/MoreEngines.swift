import Foundation
import SwiftSoup

// Ports of five more Android parser families. Each one was checked against the live
// sites in December 2026, and the small changes the sites made since the Android code
// was written are noted where they apply.

private func jsonString(_ value: Any?) -> String? {
    switch value {
    case let string as String: return string.isEmpty ? nil : string
    case let number as NSNumber: return number.stringValue
    default: return nil
    }
}

private func isoDate(_ value: Any?) -> Date? {
    guard let string = value as? String else { return nil }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: string) ?? ISO8601DateFormatter().date(from: string)
}

/// "23.0" -> "23", "23.5" -> "23.5".
private func trimmedNumber(_ value: Any?) -> String? {
    guard let text = jsonString(value), let number = Double(text) else { return jsonString(value) }
    return number == number.rounded() ? String(Int(number)) : String(number)
}

/// Sites whose titles go by "<number>|<name>" here, while their addresses only have the name.
private enum NumberedTitle {
    /// "/series/hero" gives that path, to be looked up when it's opened. Mihon writes the number behind a "#".
    static func ids(for link: URL) -> [String] {
        guard let slug = link.path.split(separator: "/").last(where: { $0 != "series" }) else { return [] }
        if let number = link.fragment, Int64(number) != nil { return ["\(number)|\(slug)"] }
        return ["/series/\(slug)"]
    }

    /// The number and name, found with the site's own search when only the name is known.
    static func resolve(_ id: String, search: (String) async throws -> [Manga]) async throws -> (number: String, slug: String) {
        func split(_ id: String) -> (number: String, slug: String)? {
            let parts = id.split(separator: "|", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
        if let known = split(id) { return known }
        guard let slug = id.split(separator: "/").last.map(String.init) else { throw RepositoryError.invalidResponse }
        let found = try await search(slug.replacingOccurrences(of: "-", with: " ")).compactMap { split($0.id) }.first { $0.slug == slug }
        guard let found else { throw RepositoryError.unavailable("This title was not found on the website.") }
        return found
    }
}

// MARK: - Iken (HiveToons, VortexScans)

/// Port of Android's IkenParser. Lists and chapters come from the site's JSON API;
/// pages are read from the chapter page's reader images.
struct IkenRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
    }

    static let sites: [Site] = [
        Site(id: "HIVECOMIC", name: "HiveToons", domain: "hivetoons.org"),
        Site(id: "VORTEXSCANS", name: "VortexScans", domain: "vortexscans.org")
    ]

    let site: Site
    let client: SiteClient
    let api: SiteClient
    private let policyOverride: ContentPolicy?

    init(site: Site, session: URLSession = .shared, policy: ContentPolicy? = nil) {
        self.site = site
        client = SiteClient(domain: site.domain, name: site.name, session: session)
        api = SiteClient(domain: "api." + site.domain, name: site.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: site.id, name: site.name, language: "en", coverage: "Manhwa (ported from Android)", domain: site.domain, family: "Iken")
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let json = try await api.json(api.url("/api/genres"), headers: client.referer)
        let tags = (json as? [[String: Any]] ?? []).compactMap { item -> FilterTag? in
            guard let id = jsonString(item["id"]), let name = item["name"] as? String else { return nil }
            return FilterTag(key: id, title: name.capitalized)
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed, .cancelled])
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        var items: [(String, String)] = [("page", String(page + 1)), ("perPage", "18"), ("searchTerm", query)]
        if !filter.tags.isEmpty { items.append(("genreIds", filter.tags.sorted().joined(separator: ","))) }
        items.append(("seriesType", ""))
        switch filter.status {
        case .ongoing: items.append(("seriesStatus", "ONGOING"))
        case .completed: items.append(("seriesStatus", "COMPLETED"))
        case .cancelled: items.append(("seriesStatus", "DROPPED"))
        case .hiatus, .none: items.append(("seriesStatus", ""))
        }
        return parseList(try await api.json(api.url("/api/query", items), headers: client.referer))
    }

    func titleIDs(for link: URL) -> [String] { NumberedTitle.ids(for: link) }

    func parseList(_ json: Any) -> [Manga] {
        let posts = (json as? [String: Any])?["posts"] as? [[String: Any]] ?? []
        return posts.compactMap { post in
            guard let id = jsonString(post["id"]), let slug = post["slug"] as? String,
                  let title = post["postTitle"] as? String else { return nil }
            let tags = (post["genres"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            return Manga(
                // The id carries the numeric post id the chapter API needs, plus the slug for the web link.
                id: "\(id)|\(slug)", sourceID: site.id, title: title,
                description: (post["postContent"] as? String).map(Self.plainText) ?? "",
                coverURL: (post["featuredImage"] as? String).flatMap { URL(string: $0) },
                contentRating: (post["hot"] as? Bool) == true ? .erotica : WordPressRepository.rating(for: tags),
                webURL: client.absoluteURL("/series/\(slug)"),
                tags: tags,
                authors: [post["author"] as? String].compactMap { $0 },
                status: Self.status(post["seriesStatus"] as? String)
            )
        }
    }

    static func status(_ value: String?) -> String? {
        switch value {
        case "ONGOING": return "Ongoing"
        case "COMPLETED": return "Completed"
        case "DROPPED", "CANCELLED": return "Cancelled"
        case "COMING_SOON": return "Upcoming"
        default: return nil
        }
    }

    static func plainText(_ html: String) -> String {
        DescriptionFormat.paragraphs(html: html) ?? html
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let (postID, slug) = try await NumberedTitle.resolve(id) { try await listManga(query: $0, order: .popular, page: 0) }
        let fullID = "\(postID)|\(slug)"
        async let list = api.json(api.url("/api/query", [("page", "1"), ("perPage", "18"), ("searchTerm", slug.replacingOccurrences(of: "-", with: " "))]), headers: client.referer)
        let chapters = try await api.json(api.url("/api/chapters", [("postId", postID), ("skip", "0"), ("take", "900"), ("order", "desc"), ("userid", "")]), headers: client.referer)
        let manga = (try? await list).flatMap { parseList($0).first { $0.id == fullID } }
            ?? Manga(id: fullID, sourceID: site.id, title: slug.replacingOccurrences(of: "-", with: " ").capitalized, webURL: client.absoluteURL("/series/\(slug)"))
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return MangaDetails(manga: manga, chapters: parseChapters(chapters, slug: slug), locked: Self.lockedNumbers(chapters))
    }

    private static func isLocked(_ item: [String: Any]) -> Bool {
        (item["isPermanentlyLocked"] as? Bool) == true || (item["price"] as? NSNumber)?.doubleValue ?? 0 > 0
    }

    static func lockedNumbers(_ json: Any) -> [String] {
        let post = (json as? [String: Any])?["post"] as? [String: Any]
        return (post?["chapters"] as? [[String: Any]] ?? []).filter(isLocked).compactMap { trimmedNumber($0["number"]) }
    }

    /// The API lists newest first; chapters that cost coins are left out because they can't be read.
    func parseChapters(_ json: Any, slug: String) -> [Chapter] {
        let post = (json as? [String: Any])?["post"] as? [String: Any]
        let list = post?["chapters"] as? [[String: Any]] ?? []
        return list.compactMap { item -> Chapter? in
            guard let chapterSlug = item["slug"] as? String else { return nil }
            if Self.isLocked(item) { return nil }
            let seriesSlug = (item["mangaPost"] as? [String: Any])?["slug"] as? String ?? slug
            let number = trimmedNumber(item["number"])
            let title = (item["title"] as? String) ?? ""
            return Chapter(
                id: "/series/\(seriesSlug)/\(chapterSlug)",
                title: title.isEmpty ? "Chapter \(number ?? "")" : title,
                chapterNumber: number,
                publishedAt: isoDate(item["createdAt"])
            )
        }.reversed()
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let html = try await client.text(client.url(chapterID))
        let urls = try Self.pageURLs(html: html, baseURL: client.baseURL)
        guard !urls.isEmpty else {
            throw RepositoryError.unavailable(html.contains("lucide-lock") ? "This chapter is locked on the website." : "No images were found for this chapter.")
        }
        return SiteClient.pages(urls, headers: client.referer)
    }

    static func pageURLs(html: String, baseURL: URL) throws -> [URL] {
        let document = try SwiftSoup.parse(html, baseURL.absoluteString)
        for selector in ["img[data-reader-page-image]", "main section img"] {
            let urls = try document.select(selector).array().compactMap(SiteClient.imageURL)
            if !urls.isEmpty { return urls }
        }
        return []
    }
}

// MARK: - HeanCMS (OmegaScans)

/// Port of Android's HeanCms parser.
struct HeanCmsRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "OMEGASCANS", name: "OmegaScans", language: "en", coverage: "Adult manhwa (ported from Android)", isAdultOnly: true, domain: "omegascans.org", family: "HeanCMS")
    let client: SiteClient
    let api: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "omegascans.org", name: Self.source.name, session: session)
        api = SiteClient(domain: "api.omegascans.org", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        FilterOptions(statuses: [.ongoing, .completed, .hiatus, .cancelled])
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        guard SiteClient.currentPolicy(policyOverride).allows(.pornographic) else { return [] }
        var items: [(String, String)] = [("query_string", query), ("series_type", "Comic"), ("perPage", "20")]
        switch filter.status {
        case .ongoing: items.append(("status", "Ongoing"))
        case .completed: items.append(("status", "Completed"))
        case .hiatus: items.append(("status", "Hiatus"))
        case .cancelled: items.append(("status", "Dropped"))
        case .none: break
        }
        switch order {
        case .popular: items += [("orderBy", "total_views"), ("order", "desc")]
        case .updated: items += [("orderBy", "latest"), ("order", "desc")]
        case .newest: items += [("orderBy", "created_at"), ("order", "desc")]
        case .alphabetical: items += [("orderBy", "title"), ("order", "asc")]
        }
        items += [("tags_ids", "[]"), ("page", String(page + 1))]
        return parseList(try await api.json(api.url("/query", items), headers: client.referer))
    }

    func titleIDs(for link: URL) -> [String] { NumberedTitle.ids(for: link) }

    func parseList(_ json: Any) -> [Manga] {
        let data = (json as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return data.compactMap { item in
            guard let id = jsonString(item["id"]), let slug = item["series_slug"] as? String,
                  let title = item["title"] as? String else { return nil }
            let thumbnail = item["thumbnail"] as? String ?? ""
            let cover = thumbnail.hasPrefix("http") ? URL(string: thumbnail) : URL(string: "https://api.omegascans.org/" + thumbnail)
            return Manga(
                id: "\(id)|\(slug)", sourceID: Self.source.id, title: title,
                description: (item["description"] as? String).map(IkenRepository.plainText) ?? "",
                coverURL: cover, contentRating: .pornographic,
                webURL: client.absoluteURL("/series/\(slug)"),
                status: item["status"] as? String
            )
        }
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        guard SiteClient.currentPolicy(policyOverride).allows(.pornographic) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        let (number, slug) = try await NumberedTitle.resolve(id) { try await listManga(query: $0, order: .popular, page: 0) }
        let fullID = "\(number)|\(slug)"
        let document = try? await client.document(client.url("/series/\(slug)"))
        let title: String? = (try? document?.select("h1").first()?.text()) ?? nil
        let description: String? = (try? document?.select("meta[name=description]").first()?.attr("content")) ?? nil
        let coverText: String? = (try? document?.select("meta[property=og:image]").first()?.attr("content")) ?? nil
        let cover = coverText.flatMap { URL(string: $0) }
        let manga = Manga(
            id: fullID, sourceID: Self.source.id,
            title: title ?? slug.replacingOccurrences(of: "-", with: " ").capitalized,
            description: description ?? "", coverURL: cover, contentRating: .pornographic,
            webURL: client.absoluteURL("/series/\(slug)")
        )
        let chapters = try await api.json(api.url("/chapter/query", [("page", "1"), ("perPage", "9999"), ("series_id", number)]), headers: client.referer)
        return MangaDetails(manga: manga, chapters: parseChapters(chapters), locked: Self.lockedNumbers(chapters))
    }

    static func lockedNumbers(_ json: Any) -> [String] {
        let data = (json as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return data.filter { ($0["price"] as? NSNumber)?.doubleValue ?? 0 > 0 }.compactMap { SiteClient.chapterNumber($0["chapter_name"] as? String ?? "") }
    }

    /// Newest first from the API. Paid chapters are left out because they can't be read for free.
    func parseChapters(_ json: Any) -> [Chapter] {
        let data = (json as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return data.compactMap { item -> Chapter? in
            guard let slug = item["chapter_slug"] as? String,
                  let series = (item["series"] as? [String: Any])?["series_slug"] as? String else { return nil }
            if let price = item["price"] as? NSNumber, price.doubleValue > 0 { return nil }
            let name = item["chapter_name"] as? String ?? slug
            return Chapter(id: "/series/\(series)/\(slug)", title: name, chapterNumber: SiteClient.chapterNumber(name), publishedAt: isoDate(item["created_at"]))
        }.reversed()
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        let urls = try Self.pageURLs(document)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found. The chapter may be paid on the website.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    static func pageURLs(_ document: Document) throws -> [URL] {
        let primary = try document.select(".flex > img:not([alt])").array().compactMap(SiteClient.imageURL)
            .filter { $0.path.contains("/uploads/") || $0.path.contains("/file/") }
        if !primary.isEmpty { return primary }
        return try document.select("img").array().compactMap(SiteClient.imageURL).filter { $0.path.contains("/uploads/series/") }
    }
}

// MARK: - Liliana (ManhuaPlus.org)

/// Port of Android's LilianaParser.
struct LilianaRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
        let language: String
    }

    static let sites: [Site] = [
        Site(id: "MANHUAPLUSORG", name: "ManhuaPlus.org", domain: "manhuaplus.org", language: "en"),
        Site(id: "MANHUAGOLD", name: "ManhuaGold", domain: "manhuagold.top", language: "en"),
        Site(id: "RAW1001", name: "Raw1001", domain: "raw1001.net", language: "ja")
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
        MangaSource(id: site.id, name: site.name, language: site.language, coverage: "Manhua (ported from Android)", domain: site.domain, family: "Liliana")
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/filter"))
        let tags = try document.select("div.advanced-genres span[data-genre]").array().compactMap { span -> FilterTag? in
            let key = try span.attr("data-genre")
            let title = try (span.parent()?.text() ?? span.text()).trimmingCharacters(in: .whitespacesAndNewlines)
            return key.isEmpty || title.isEmpty ? nil : FilterTag(key: key, title: title)
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed, .hiatus, .cancelled], allowsExcluding: true)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let url: URL
        if !query.isEmpty {
            url = client.url("/search/\(page + 1)/", [("keyword", query)])
        } else {
            let sort: String
            switch order {
            case .popular: sort = "views"
            case .updated: sort = "latest-updated"
            case .newest: sort = "new"
            case .alphabetical: sort = "az"
            }
            var items = [("sort", sort), ("genres", filter.tags.sorted().joined(separator: ",")), ("notGenres", filter.excluded.sorted().joined(separator: ","))]
            switch filter.status {
            case .ongoing: items.append(("status", "on-going"))
            case .completed: items.append(("status", "completed"))
            case .hiatus: items.append(("status", "on-hold"))
            case .cancelled: items.append(("status", "canceled"))
            case .none: break
            }
            url = client.url("/filter/\(page + 1)/", items)
        }
        return try parseList(await client.document(url))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div#main div.grid > div").array().compactMap { item -> Manga? in
            guard let path = client.relativePath(try item.select("a").first()?.attr("href")) else { return nil }
            let title = try item.select(".text-center a").first()?.text() ?? ""
            guard !title.isEmpty else { return nil }
            return Manga(id: path, sourceID: site.id, title: title, coverURL: try item.select("img").first().flatMap(SiteClient.imageURL), webURL: client.absoluteURL(path))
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
        let title = try document.select("h1").first()?.text() ?? document.select("meta[property=og:title]").attr("content")
        let tags = SiteClient.texts(try document.select(".a2 a[rel=tag], a[rel=tag].label"))
        let author = try document.select("div.y6x11p i.fas.fa-user + span.dt").first()?.text()
        let status = try document.select("div.y6x11p i.fas.fa-rss + span.dt").first()?.text().trimmingCharacters(in: .whitespacesAndNewlines)
        let manga = Manga(
            id: path, sourceID: site.id, title: title,
            description: try document.select("div#syn-target").first()?.text() ?? "",
            coverURL: try document.select(".a1 > figure img").first().flatMap(SiteClient.imageURL),
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path),
            tags: tags, authors: [author].compactMap { $0 }.filter { $0.lowercased() != "updating" },
            status: status.map(Self.status)
        )
        let chapters = try document.select("ul > li.chapter").array().compactMap { item -> Chapter? in
            guard let link = try item.select("a").first(), let chapterPath = client.relativePath(try link.attr("href")) else { return nil }
            let name = try link.text()
            let date = try item.select("time[datetime]").first().flatMap { Double(try $0.attr("datetime")) }.map { Date(timeIntervalSince1970: $0) }
            return Chapter(id: chapterPath, title: name, chapterNumber: SiteClient.chapterNumber(name), publishedAt: date)
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    static func status(_ text: String) -> String {
        switch text.lowercased() {
        case "on-going", "ongoing", "進行中", "đang tiến hành": return "Ongoing"
        case "completed", "完了", "hoàn thành": return "Completed"
        case "on-hold", "一時停止", "tạm dừng": return "On hiatus"
        case "canceled", "キャンセル", "đã huỷ bỏ": return "Cancelled"
        default: return text
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let html = try await client.text(client.url(chapterID))
        guard let chapterNumber = Self.chapterID(html: html) else { throw RepositoryError.unavailable("Could not find this chapter's pages.") }
        let json = try await client.json(client.url("/ajax/image/list/chap/\(chapterNumber)"), headers: ["X-Requested-With": "XMLHttpRequest"])
        guard let object = json as? [String: Any], (object["status"] as? Bool) == true, let fragment = object["html"] as? String else {
            throw RepositoryError.unavailable(((json as? [String: Any])?["msg"] as? String) ?? "Could not load this chapter's pages.")
        }
        let urls = try SwiftSoup.parse(fragment, client.baseURL.absoluteString).select("img").array().compactMap(SiteClient.imageURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    static func chapterID(html: String) -> String? {
        guard let range = html.range(of: #"const CHAPTER_ID\s*=\s*['"]?(\d+)"#, options: .regularExpression) else { return nil }
        return html[range].components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }.last
    }
}

// MARK: - Guya (guya.cubari.moe)

/// Port of Android's GuyaParser: the whole catalogue is one JSON file.
struct GuyaRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
        let coverage: String
        /// The site doesn't rate its titles, so mixed catalogues count as unclassified.
        var rating: ContentRating = .safe
    }

    static let kaguya = Site(id: "GUYACUBARI", name: "Guya.moe (Kaguya-sama)", domain: "guya.cubari.moe", coverage: "Kaguya-sama manga (ported from Android)")
    static let otherSites = [
        Site(id: "DANKE", name: "Danke fürs Lesen", domain: "danke.moe", coverage: "Guya site (ported from Android)", rating: .unknown),
        Site(id: "MAHOUSHOUJOBU", name: "MahouShoujobu", domain: "mahoushoujobu.com", coverage: "Guya site (ported from Android)", rating: .unknown)
    ]

    let site: Site
    private let policyOverride: ContentPolicy?
    let client: SiteClient

    init(site: Site = Self.kaguya, session: URLSession = .shared, policy: ContentPolicy? = nil) {
        self.site = site
        policyOverride = policy
        client = SiteClient(domain: site.domain, name: site.name, session: session)
    }

    var source: MangaSource {
        MangaSource(id: site.id, name: site.name, language: "en", coverage: site.coverage, domain: site.domain, family: "Guya")
    }
    var sortOrders: [MangaSortOrder] { [.alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        guard page == 0, SiteClient.currentPolicy(policyOverride).allows(site.rating) else { return [] }
        let all = parseList(try await client.json(client.url("/api/get_all_series/")))
        guard !query.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    /// "/read/manga/Hero/", with the chapter after it or not.
    func titleIDs(for link: URL) -> [String] {
        let parts = link.path.split(separator: "/").map(String.init)
        guard let index = parts.firstIndex(where: { $0 == "manga" || $0 == "series" }), index + 1 < parts.count else { return [] }
        return [parts[index + 1]]
    }

    func parseList(_ json: Any) -> [Manga] {
        guard let object = json as? [String: Any] else { return [] }
        return object.compactMap { title, value -> Manga? in
            guard let item = value as? [String: Any], let slug = item["slug"] as? String else { return nil }
            return Manga(
                id: slug, sourceID: site.id, title: title,
                description: item["description"] as? String ?? "",
                coverURL: (item["cover"] as? String).flatMap { client.absoluteURL($0) },
                contentRating: site.rating,
                webURL: client.absoluteURL("/read/manga/\(slug)/"),
                authors: [item["author"] as? String].compactMap { $0 }
            )
        }.sorted { $0.title < $1.title }
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let json = try await client.json(client.url("/api/series/\(id)/"))
        let object = json as? [String: Any] ?? [:]
        let manga = Manga(
            id: id, sourceID: site.id, title: object["title"] as? String ?? id,
            description: object["description"] as? String ?? "",
            coverURL: (object["cover"] as? String).flatMap { client.absoluteURL($0) },
            contentRating: site.rating,
            webURL: client.absoluteURL("/read/manga/\(id)/"),
            authors: [object["author"] as? String].compactMap { $0 }
        )
        return MangaDetails(manga: manga, chapters: Self.parseChapters(object, slug: id))
    }

    static func parseChapters(_ series: [String: Any], slug: String) -> [Chapter] {
        let chapters = series["chapters"] as? [String: Any] ?? [:]
        return chapters.keys.sorted { (Double($0) ?? 0) < (Double($1) ?? 0) }.compactMap { key in
            guard let item = chapters[key] as? [String: Any] else { return nil }
            return Chapter(id: "\(slug)|\(key)", title: item["title"] as? String ?? "", chapterNumber: key, volumeNumber: jsonString(item["volume"]))
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let parts = chapterID.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw RepositoryError.invalidResponse }
        let json = try await client.json(client.url("/api/series/\(parts[0])/"))
        let urls = Self.pageURLs(json as? [String: Any] ?? [:], slug: parts[0], key: parts[1], baseURL: client.baseURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    static func pageURLs(_ series: [String: Any], slug: String, key: String, baseURL: URL) -> [URL] {
        guard let chapter = (series["chapters"] as? [String: Any])?[key] as? [String: Any],
              let folder = chapter["folder"] as? String,
              let groups = chapter["groups"] as? [String: Any],
              let group = groups.keys.sorted().first,
              let files = groups[group] as? [String] else { return [] }
        return files.compactMap { URL(string: "\(baseURL.absoluteString)/media/manga/\(slug)/chapters/\(folder)/\(group)/\($0)") }
    }
}

// MARK: - Dynasty Scans

/// Port of Android's DynastyScans parser (yuri manga and doujinshi).
struct DynastyScansRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "DYNASTYSCANS", name: "DynastyScans", language: "en", coverage: "Yuri manga (ported from Android)", domain: "dynasty-scans.com")
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "dynasty-scans.com", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/tags", [("page", "1")]))
        let tags = try document.select(".tag-list a").array().compactMap { link -> FilterTag? in
            let key = try link.attr("href").split(separator: "/").last.map(String.init) ?? ""
            let title = try link.text()
            return key.isEmpty ? nil : FilterTag(key: key, title: title)
        }
        return FilterOptions(tags: tags, allowsMultipleTags: false)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        if !query.isEmpty {
            let document = try await client.document(client.url("/search", [("q", query), ("classes[]", "Series"), ("page", String(page + 1))]))
            return SiteClient.uniqueManga(try document.select("dl.chapter-list dd").array().compactMap { item -> Manga? in
                guard let link = try item.select("a").first(), let path = client.relativePath(try link.attr("href")) else { return nil }
                return Manga(id: path, sourceID: Self.source.id, title: try link.text(), webURL: client.absoluteURL(path), tags: SiteClient.texts(try item.select("span.tags a")))
            })
        }
        let url = filter.tags.first.map { client.url("/tags/\($0)", [("view", "groupings"), ("page", String(page + 1))]) }
            ?? client.url("/series", [("view", "cover"), ("page", String(page + 1))])
        return try parseList(await client.document(url))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("li.span2").array().compactMap { item -> Manga? in
            guard let path = client.relativePath(try item.select("a").first()?.attr("href")) else { return nil }
            let title = try item.select("div.caption").first()?.text() ?? ""
            guard !title.isEmpty else { return nil }
            return Manga(id: path, sourceID: Self.source.id, title: title, coverURL: try item.select("img").first().flatMap(SiteClient.imageURL), webURL: client.absoluteURL(path))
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
        let main = try document.select("#main").first() ?? document.body() ?? document
        let heading = try main.select("h2.tag-title").first()
        let title = try heading?.select("b").first()?.text() ?? heading?.ownText() ?? ""
        let statusText = try main.select("h2.tag-title small").last()?.text() ?? ""
        let tags = SiteClient.texts(try main.select("div.tag-tags a"))
        let manga = Manga(
            id: path, sourceID: Self.source.id, title: title.isEmpty ? path : title,
            description: DescriptionFormat.paragraphs(try main.select("div.description").first()) ?? "",
            coverURL: try main.select("img.thumbnail").first().flatMap(SiteClient.imageURL),
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path),
            tags: tags, status: Self.status(statusText)
        )
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM dd yy"
        let chapters = try main.select("dl.chapter-list dd").array().compactMap { item -> Chapter? in
            guard let link = try item.select("a").first(), let chapterPath = client.relativePath(try link.attr("href")) else { return nil }
            let name = try link.text()
            let dateText = try item.select("small").last()?.text().replacingOccurrences(of: "released ", with: "").replacingOccurrences(of: "'", with: "")
            return Chapter(id: chapterPath, title: name, chapterNumber: SiteClient.chapterNumber(name), publishedAt: dateText.flatMap(formatter.date(from:)))
        }
        return MangaDetails(manga: manga, chapters: chapters)
    }

    static func status(_ text: String) -> String? {
        let value = text.replacingOccurrences(of: "—", with: "").trimmingCharacters(in: .whitespaces)
        switch value {
        case "Ongoing": return "Ongoing"
        case "Completed", "Completed and Licensed": return "Completed"
        case "On Hiatus": return "On hiatus"
        case "Dropped", "Licensed and Removed", "Abandoned": return "Cancelled"
        default: return value.isEmpty ? nil : value
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let html = try await client.text(client.url(chapterID))
        let urls = Self.pageURLs(html: html, baseURL: client.baseURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    static func pageURLs(html: String, baseURL: URL) -> [URL] {
        guard let range = html.range(of: #"var pages\s*=\s*(\[.*?\]);"#, options: .regularExpression) else { return [] }
        let literal = html[range].drop { $0 != "[" }.dropLast()
        guard let list = try? JSONSerialization.jsonObject(with: Data(literal.utf8)) as? [[String: Any]] else { return [] }
        return list.compactMap { ($0["image"] as? String).flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteURL } }
    }
}

// MARK: - MangaDNA

/// Port of Android's MangaDna parser (a reworked Madara site with its own list and reader markup).
struct MangaDNARepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "MANGADNA", name: "MangaDNA", language: "en", coverage: "Manhwa, many adult (ported from Android)", domain: "mangadna.com")
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "mangadna.com", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/"))
        var seen = Set<String>()
        let tags = try document.select("a[href*=/manga-genre/]").array().compactMap { link -> FilterTag? in
            guard let key = try link.attr("href").split(separator: "/").last.map(String.init), seen.insert(key).inserted else { return nil }
            let title = try link.text().trimmingCharacters(in: .whitespaces)
            return title.isEmpty ? nil : FilterTag(key: key, title: title.capitalized)
        }
        return FilterOptions(tags: tags, allowsMultipleTags: false)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let url: URL
        if !query.isEmpty {
            url = client.url("/search", [("q", query), ("page", String(page + 1))])
        } else {
            let sort: String
            switch order {
            case .popular: sort = "trending"
            case .alphabetical: sort = "alphabet"
            case .updated, .newest: sort = "latest"
            }
            let path = filter.tags.first.map { "/manga-genre/\($0)/\(page + 1)" } ?? "/manga/page/\(page + 1)"
            url = client.url(path, [("orderby", sort)])
        }
        return try parseList(await client.document(url))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div.home-item").array().compactMap { item -> Manga? in
            guard let path = client.relativePath(try item.select("a[href]").first()?.attr("href")) else { return nil }
            let title = try item.select(".hcontent h3, h3").first()?.text() ?? ""
            guard !title.isEmpty else { return nil }
            return Manga(id: path, sourceID: Self.source.id, title: title, coverURL: try item.select("img").first().flatMap(SiteClient.imageURL), contentRating: .unknown, webURL: client.absoluteURL(path))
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
        let tags = SiteClient.texts(try document.select("div.genres-content a"))
        var status: String?
        for item in try document.select("div.post-content_item").array() where (try? item.text().contains("Status")) == true {
            status = try item.select("div.summary-content").last()?.text()
        }
        let manga = Manga(
            id: path, sourceID: Self.source.id, title: try document.select("h1").first()?.text() ?? "",
            description: try document.select("div.dsct").first()?.text() ?? "",
            coverURL: try document.select("div.summary_image img, img.img-loading").first().flatMap(SiteClient.imageURL),
            contentRating: WordPressRepository.rating(for: tags), webURL: client.absoluteURL(path),
            tags: tags, status: status
        )
        let chapters = try document.select("div.panel-manga-chapter li.a-h").array().compactMap { item -> Chapter? in
            guard let link = try item.select("a[href]").first(), let chapterPath = client.relativePath(try link.attr("href")) else { return nil }
            let name = try link.text()
            return Chapter(id: chapterPath, title: name, chapterNumber: SiteClient.chapterNumber(name))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        let urls = try document.select("div.read-content img").array().compactMap(SiteClient.imageURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}

// MARK: - XoxoComics

/// Port of Android's XoxoComics parser (western comics: Marvel, DC, Image and more).
struct XoxoComicsRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "XOXOCOMICS", name: "XoxoComics", language: "en", coverage: "Western comics (ported from Android)", domain: "xoxocomic.com")
    let client: SiteClient

    init(session: URLSession = .shared) {
        client = SiteClient(domain: "xoxocomic.com", name: Self.source.name, session: session)
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/comic-list"))
        let tags = try document.select("div.genres ul li:not(.active) a").array().compactMap { link -> FilterTag? in
            let href = try link.attr("href")
            guard let key = href.split(separator: "/").last.map(String.init), key.hasSuffix("-comic"),
                  !["ongoing-comic", "completed-comic"].contains(key) else { return nil }
            return FilterTag(key: String(key.dropLast("-comic".count)), title: try link.text())
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed], allowsMultipleTags: false)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let pageItem = ("page", String(page + 1))
        if !query.isEmpty {
            return try parseList(await client.document(client.url("/search-comic", [("keyword", query), pageItem])))
        }
        let suffix: String
        switch order {
        case .popular: suffix = "/popular"
        case .updated: suffix = "/latest"
        case .newest: suffix = "/newest"
        case .alphabetical: suffix = ""
        }
        let path: String
        if let tag = filter.tags.first {
            path = "/\(tag)-comic" + suffix
        } else if filter.status == .ongoing {
            path = "/ongoing-comic" + suffix
        } else if filter.status == .completed {
            path = "/completed-comic" + suffix
        } else {
            switch order {
            case .popular: path = "/popular-comic"
            case .updated: path = "/comic-update"
            case .newest: path = "/new-comic"
            case .alphabetical: path = "/comic-list"
            }
        }
        return try parseList(await client.document(client.url(path, [pageItem])))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("div.items article.item, div.row div.item, li.row").array().compactMap { item -> Manga? in
            let link = try item.select("figcaption h3 a").first() ?? item.select("h3 a").first() ?? item.select("a[href]").first()
            guard let link, let path = client.relativePath(try link.attr("href")) else { return nil }
            var title = try link.text().trimmingCharacters(in: .whitespaces)
            if title.isEmpty { title = try item.select("img").first()?.attr("alt").replacingOccurrences(of: " cover image", with: "") ?? "" }
            guard !title.isEmpty else { return nil }
            return Manga(id: path, sourceID: Self.source.id, title: title, coverURL: try item.select("img").first().flatMap(SiteClient.imageURL), webURL: client.absoluteURL(path))
        })
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let first = try await client.document(client.url(id, [("page", "1")]))
        let manga = try parseDetails(first, path: id)
        var newestFirst = try parseChapters(first)
        // Long series spread their issues over several pages; read them all (Android does the same).
        var page = 2
        while page <= 60 {
            let more = try parseChapters(await client.document(client.url(id, [("page", String(page))])))
            let fresh = more.filter { item in !newestFirst.contains { $0.id == item.id } }
            if fresh.isEmpty { break }
            newestFirst += fresh
            page += 1
        }
        return MangaDetails(manga: manga, chapters: newestFirst.reversed())
    }

    func parseDetails(_ document: Document, path: String) throws -> Manga {
        var title = try document.select("h1").first()?.text() ?? ""
        if title.hasSuffix(" Comic") { title = String(title.dropLast(" Comic".count)) }
        return Manga(
            id: path, sourceID: Self.source.id, title: title,
            description: try document.select("div.detail-content p").first()?.text() ?? "",
            coverURL: try document.select(".col-image img, .detail-info img").first().flatMap(SiteClient.imageURL),
            webURL: client.absoluteURL(path),
            tags: SiteClient.texts(try document.select("li.kind p.col-xs-8 a")),
            authors: SiteClient.texts(try document.select("li.author p.col-xs-8 a, li.author p.col-xs-8")),
            status: try document.select("li.status p.col-xs-8").first()?.text()
        )
    }

    func parseChapters(_ document: Document) throws -> [Chapter] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM/dd/yyyy"
        return try document.select("#nt_listchapter nav ul li:not(.heading)").array().compactMap { item -> Chapter? in
            guard let link = try item.select("a[href]").first(), let chapterPath = client.relativePath(try link.attr("href")) else { return nil }
            let name = try link.text().trimmingCharacters(in: .whitespaces)
            let date = try item.select("div.col-xs-3").first()?.text()
            return Chapter(id: chapterPath, title: name, chapterNumber: SiteClient.chapterNumber(name), publishedAt: date.flatMap(formatter.date(from:)))
        }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let path = chapterID.hasSuffix("/all") ? chapterID : chapterID + "/all"
        let document = try await client.document(client.url(path))
        let urls = try Self.pageURLs(document)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this issue.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    static func pageURLs(_ document: Document) throws -> [URL] {
        try document.select("img[data-original]").array().compactMap { image -> URL? in
            let value = try image.attr("data-original").replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
            return value.isEmpty ? nil : URL(string: value.trimmingCharacters(in: .whitespaces))
        }
    }
}

// MARK: - PizzaReader (Italian and French scanlation teams)

/// Port of Android's PizzaReaderParser: every site serves the same JSON API.
struct PizzaReaderRepository: MangaRepository, @unchecked Sendable {
    struct Site: Sendable {
        let id: String
        let name: String
        let domain: String
        let language: String
    }

    static let sites: [Site] = [
        Site(id: "FMTEAM", name: "FmTeam", domain: "fmteam.fr", language: "fr"),
        Site(id: "HNISCANTRAD", name: "HniScantrad", domain: "hni-scantrad.net", language: "fr"),
        Site(id: "GTOTHEGREATSITE", name: "GtoTheGreatSite", domain: "reader.gtothegreatsite.net", language: "it"),
        Site(id: "HASTATEAM", name: "HastaTeam DDT", domain: "ddt.hastateam.com", language: "it"),
        Site(id: "HASTATEAM_READER", name: "HastaTeam", domain: "reader.hastateam.com", language: "it"),
        Site(id: "LUPITEAM", name: "LupiTeam", domain: "lupiteam.net", language: "it"),
        Site(id: "PHOENIXSCANS", name: "PhoenixScans", domain: "www.phoenixscans.com", language: "it"),
        Site(id: "TUTTOANIMEMANGA", name: "TuttoAnimeManga", domain: "tuttoanimemanga.net", language: "it")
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
        MangaSource(id: site.id, name: site.name, language: site.language, coverage: "Scanlation team (ported from Android)", domain: site.domain, family: "PizzaReader")
    }
    var sortOrders: [MangaSortOrder] { [.alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let comics = try await allComics()
        var seen = [String: String]()
        for comic in comics {
            for genre in comic["genres"] as? [[String: Any]] ?? [] {
                if let slug = genre["slug"] as? String, let name = genre["name"] as? String { seen[slug] = name }
            }
        }
        return FilterOptions(tags: seen.map { FilterTag(key: $0.key, title: $0.value) }.sorted { $0.title < $1.title }, statuses: [.ongoing, .completed, .hiatus, .cancelled])
    }

    private func allComics() async throws -> [[String: Any]] {
        (try await client.json(client.url("/api/comics")) as? [String: Any])?["comics"] as? [[String: Any]] ?? []
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        guard page == 0 else { return [] }
        var comics: [[String: Any]]
        if !query.isEmpty {
            let path = "/api/search/" + (query.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? query)
            comics = (try await client.json(client.url(path)) as? [String: Any])?["comics"] as? [[String: Any]] ?? []
        } else {
            comics = try await allComics()
        }
        if !filter.tags.isEmpty {
            comics = comics.filter { comic in
                let slugs = Set((comic["genres"] as? [[String: Any]] ?? []).compactMap { $0["slug"] as? String })
                return !filter.tags.isDisjoint(with: slugs)
            }
        }
        var manga = comics.compactMap(parseComic)
        if let status = filter.status {
            manga = manga.filter { FlameComicsRepository.matches(status: $0.status, filter: status) }
        }
        let policy = SiteClient.currentPolicy(policyOverride)
        return manga.filter { policy.allows($0.contentRating) }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func parseComic(_ comic: [String: Any]) -> Manga? {
        guard let url = comic["url"] as? String, let title = comic["title"] as? String else { return nil }
        let adult = (comic["adult"] as? NSNumber)?.intValue ?? Int(comic["adult"] as? String ?? "0") ?? 0
        return Manga(
            id: url, sourceID: site.id, title: title,
            description: comic["description"] as? String ?? "",
            coverURL: (comic["thumbnail"] as? String).flatMap { URL(string: $0) },
            contentRating: adult == 0 ? .safe : .erotica,
            webURL: client.absoluteURL(url),
            tags: (comic["genres"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String },
            authors: [comic["author"] as? String].compactMap { $0 }.filter { !$0.isEmpty },
            status: (comic["status"] as? String).map(Self.status)
        )
    }

    /// Italian and French status words mapped to the app's English ones.
    static func status(_ text: String) -> String {
        let value = text.lowercased()
        if value.contains("pausa") { return "On hiatus" }
        if value.contains("in corso") || value.contains("en cours") { return "Ongoing" }
        if value.contains("concluso") || value.contains("completato") || value.contains("terminé") { return "Completed" }
        if value.contains("droppato") || value.contains("abandon") { return "Cancelled" }
        return text
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let json = try await client.json(client.url("/api" + id))
        guard let comic = (json as? [String: Any])?["comic"] as? [String: Any], let manga = parseComic(comic) else {
            throw RepositoryError.invalidResponse
        }
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return MangaDetails(manga: manga, chapters: Self.parseChapters(comic, baseURL: client.baseURL))
    }

    /// The API lists newest first.
    static func parseChapters(_ comic: [String: Any], baseURL: URL) -> [Chapter] {
        let list = comic["chapters"] as? [[String: Any]] ?? []
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return list.compactMap { item -> Chapter? in
            guard let raw = item["url"] as? String,
                  let path = URL(string: raw, relativeTo: baseURL)?.path, !path.isEmpty else { return nil }
            let title = item["full_title"] as? String ?? item["title"] as? String ?? ""
            let date = (item["published_on"] as? String ?? item["updated_at"] as? String).flatMap { fractional.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
            return Chapter(id: path, title: title, chapterNumber: trimmedNumber(item["chapter"]), volumeNumber: jsonString(item["volume"]), publishedAt: date)
        }.reversed()
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let json = try await client.json(client.url("/api" + chapterID))
        let pages = ((json as? [String: Any])?["chapter"] as? [String: Any])?["pages"] as? [String] ?? []
        let urls = pages.compactMap { URL(string: $0) }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}

// MARK: - MangaWorld (Italian)

/// Port of Android's MangaWorld parser, rewritten for the site's 2026 redesign (mangaworld.me).
struct MangaWorldRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "MANGAWORLD", name: "MangaWorld", language: "it", coverage: "Manga in Italian (ported from Android)", domain: "www.mangaworld.me")
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "www.mangaworld.me", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/"))
        let tags = try document.select(".dd-genres a[href*=genre=]").array().compactMap { link -> FilterTag? in
            let href = try link.attr("href")
            guard let key = href.components(separatedBy: "genre=").last, !key.isEmpty else { return nil }
            return FilterTag(key: key, title: try link.text())
        }
        return FilterOptions(tags: tags, statuses: [.ongoing, .completed, .hiatus, .cancelled])
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        var items: [(String, String)] = [("page", String(page + 1))]
        if !query.isEmpty { items.append(("keyword", query)) }
        items += filter.tags.sorted().map { ("genre", $0) }
        switch order {
        case .popular: items.append(("sort", "most_read"))
        case .updated, .newest: items.append(("sort", "newest"))
        case .alphabetical: items.append(("sort", "a-z"))
        }
        switch filter.status {
        case .ongoing: items.append(("status", "ongoing"))
        case .completed: items.append(("status", "completed"))
        case .hiatus: items.append(("status", "paused"))
        case .cancelled: items.append(("status", "dropped"))
        case .none: break
        }
        if order == .updated && query.isEmpty && filter.isEmpty {
            return try parseList(await client.document(client.url("/", [("page", String(page + 1))])))
        }
        return try parseList(await client.document(client.url("/archive", items)))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("article.card, .comics-grid .entry").array().compactMap { item -> Manga? in
            guard let link = try item.select(".card-title a, a.card-cover, a.thumb").first(),
                  let path = client.relativePath(try link.attr("href")) else { return nil }
            var title = try item.select(".card-title a, .name a.manga-title").first()?.text() ?? ""
            if title.isEmpty { title = try link.attr("title") }
            guard !title.isEmpty else { return nil }
            let status = try item.select("a.status, .status a").first()?.text()
            return Manga(id: path, sourceID: Self.source.id, title: title, coverURL: try item.select("img").first().flatMap(SiteClient.imageURL),
                         webURL: client.absoluteURL(path), status: status.map(Self.status))
        })
    }

    static func status(_ text: String) -> String {
        switch text.lowercased() {
        case "in corso": return "Ongoing"
        case "finito", "concluso": return "Completed"
        case "in pausa": return "On hiatus"
        case "droppato", "cancellato": return "Cancelled"
        default: return text
        }
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let result = try parseDetails(await client.document(client.url(id)), path: id)
        guard SiteClient.currentPolicy(policyOverride).allows(result.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return result
    }

    func parseDetails(_ document: Document, path: String) throws -> MangaDetails {
        let info = try document.select("main").first() ?? document
        // Inside <main> only: the header's genre menu repeats every genre.
        let tags = SiteClient.texts(try info.select("a[href*=genre=]"))
        let status = try info.select("a.status").first()?.text()
        let manga = Manga(
            id: path, sourceID: Self.source.id, title: try document.select("h1").first()?.text() ?? "",
            description: try document.select(".manga-plot, #noidungm").first()?.text() ?? "",
            coverURL: try document.select("img[src*=/mangas/]").first().flatMap(SiteClient.imageURL),
            contentRating: WordPressRepository.rating(for: tags + (tags.contains("Adulti") ? ["Adult"] : [])),
            webURL: client.absoluteURL(path), tags: tags, status: status.map(Self.status)
        )
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "it_IT")
        formatter.dateFormat = "dd MMMM yyyy"
        formatter.isLenient = true
        var seen = Set<String>()
        let chapters = try document.select("a.ch[href*=/read/], .chapters-wrapper .chapter a").array().compactMap { link -> Chapter? in
            guard let chapterPath = client.relativePath(try link.attr("href")), seen.insert(chapterPath).inserted else { return nil }
            let name = try link.select(".ch-name, span.d-inline-block").first()?.text() ?? link.text()
            let date = try link.select(".ch-date, .chap-date").first()?.text()
            let number = name.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).first { !$0.isEmpty }
            return Chapter(id: chapterPath, title: name, chapterNumber: number, publishedAt: date.flatMap(formatter.date(from:)))
        }
        return MangaDetails(manga: manga, chapters: chapters.reversed())
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID, [("style", "list")]))
        var urls = try document.select("img.reader-page, img.page-image").array().compactMap(SiteClient.imageURL)
        if urls.isEmpty { urls = try document.select("img.img-fluid").array().compactMap(SiteClient.imageURL) }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}

// MARK: - TeamX (Arabic)

/// Port of Android's TeamXNovel parser for olympustaff.com. Lists, details and pages are
/// plain HTML; chapter cards carry their number and a unix date.
struct TeamXRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "TEAMXNOVEL", name: "Team-X", language: "ar", coverage: "Manga and manhwa in Arabic (ported from Android)", domain: "olympustaff.com")
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "olympustaff.com", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.updated] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        let document = try await client.document(client.url("/series"))
        let tags = try document.select("#select_genre option").array().compactMap { option -> FilterTag? in
            let key = try option.attr("value")
            guard !key.isEmpty else { return nil }
            return FilterTag(key: key, title: try option.text())
        }
        return FilterOptions(tags: tags, statuses: [], allowsMultipleTags: false)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let pageText = String(page + 1)
        if !query.isEmpty {
            return try parseList(await client.document(client.url("/", [("search", query), ("page", pageText)])))
        }
        var items = [("page", pageText)]
        if let tag = filter.tags.sorted().first { items.append(("genre", tag)) }
        return try parseList(await client.document(client.url("/series", items)))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select(".bsx").array().compactMap { item -> Manga? in
            guard let link = try item.select("a").first(),
                  let path = client.relativePath(try link.attr("href")) else { return nil }
            var title = try item.select(".tt").first()?.text() ?? ""
            if title.isEmpty { title = try link.attr("title") }
            guard !title.isEmpty else { return nil }
            let cover = try item.select("img").first().flatMap(SiteClient.imageURL)
                .flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "thumbnail_", with: "")) }
            let status = try item.select("span.status").first()?.text()
            return Manga(id: path, sourceID: Self.source.id, title: title, coverURL: cover,
                         webURL: client.absoluteURL(path), status: status.map(Self.status))
        })
    }

    static func status(_ text: String) -> String {
        switch text.trimmingCharacters(in: .whitespaces) {
        case "مستمرة", "مستمر": return "Ongoing"
        case "مكتمل", "مكتملة": return "Completed"
        case "متوقف": return "On hiatus"
        case "متروك": return "Cancelled"
        case "قادم قريبًا", "قادم قريبا": return "Upcoming"
        default: return text
        }
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        var result = try parseDetails(await client.document(client.url(id)), path: id)
        guard SiteClient.currentPolicy(policyOverride).allows(result.details.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        // Long series split their chapter list over several pages (newest first).
        var page = 2
        while page <= 40, result.hasMoreChapterPages {
            let next = try parseDetails(await client.document(client.url(id, [("page", String(page))])), path: id)
            let known = Set(result.details.chapters.map(\.id))
            let fresh = next.details.chapters.filter { !known.contains($0.id) }
            if fresh.isEmpty { break }
            result = (MangaDetails(manga: result.details.manga, chapters: fresh + result.details.chapters), next.hasMoreChapterPages)
            page += 1
        }
        return result.details
    }

    func parseDetails(_ document: Document, path: String) throws -> (details: MangaDetails, hasMoreChapterPages: Bool) {
        var status: String?
        var type: String?
        var artists: [String] = []
        for row in try document.select(".full-list-info").array() {
            let text = try row.text()
            guard let colon = text.firstIndex(of: ":") else { continue }
            let label = text[..<colon].trimmingCharacters(in: .whitespaces)
            let value = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch label {
            case "الحالة": status = Self.status(value)
            case "النوع": type = value
            case "الرسام", "المؤلف": if !value.isEmpty, value != "غير معروف" { artists.append(value) }
            default: break
            }
        }
        var tags = SiteClient.texts(try document.select(".review-author-info a"))
        if let type, !tags.contains(type) { tags.append(type) }
        let manga = Manga(
            id: path, sourceID: Self.source.id, title: try document.select("h1").first()?.text() ?? "",
            description: try document.select(".review-content").first()?.text() ?? "",
            coverURL: try document.select("img.shadow-sm, .whitebox img").first().flatMap(SiteClient.imageURL),
            contentRating: WordPressRepository.rating(for: tags),
            webURL: client.absoluteURL(path), tags: tags, authors: artists, status: status
        )
        var seen = Set<String>()
        let chapters = try document.select("#chapter-contact .chapter-card").array().compactMap { card -> Chapter? in
            guard let link = try card.select("a.chapter-link, a").first(),
                  let chapterPath = client.relativePath(try link.attr("href")), seen.insert(chapterPath).inserted else { return nil }
            let title = try card.select(".chapter-number").first()?.text() ?? link.text()
            let number = try card.attr("data-number")
            let date = Double(try card.attr("data-date")).map { Date(timeIntervalSince1970: $0) }
            return Chapter(id: chapterPath, title: title,
                           chapterNumber: number.isEmpty ? SiteClient.chapterNumber(title) : number, publishedAt: date)
        }
        let hasMore = !(try document.select(".pagination a[rel=next], .pagination a[href*=page=]").isEmpty())
        return (MangaDetails(manga: manga, chapters: chapters.reversed()), hasMore)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID))
        let urls = try document.select(".image_list img").array().compactMap(SiteClient.imageURL)
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }
}

// MARK: - InManga (Spanish)

/// Port of Android's InMangaParser. The list is a form POST, chapters come from a JSON API
/// (JSON inside a string), and page images now live on cdn1.intomanga.com, keyed by the
/// manga, chapter and page ids. The Android CDN (pack-yak) no longer serves them.
struct InMangaRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(id: "INMANGA", name: "InManga", language: "es", coverage: "Manga in Spanish (ported from Android)", domain: "inmanga.com")
    let client: SiteClient
    private let policyOverride: ContentPolicy?

    init(session: URLSession = .shared, policy: ContentPolicy? = nil) {
        client = SiteClient(domain: "inmanga.com", name: Self.source.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.updated, .popular, .newest, .alphabetical] }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func filterOptions() async throws -> FilterOptions {
        FilterOptions(tags: [], statuses: [.ongoing, .completed])
    }

    static func form(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) -> [(String, String)] {
        let sort: String
        switch order {
        case .alphabetical: sort = "5"
        case .popular: sort = query.isEmpty ? "1" : "2"
        case .newest: sort = "4"
        case .updated: sort = query.isEmpty ? "3" : "2"
        }
        let status: String
        switch filter.status {
        case .ongoing: status = "1"
        case .completed: status = "2"
        default: status = "0"
        }
        return [
            ("filter[queryString]", query), ("filter[skip]", String(page * 10)), ("filter[take]", "10"),
            ("filter[sortby]", sort), ("filter[broadcastStatus]", status), ("filter[onlyFavorites]", "false"),
            ("filter[generes][]", "-1"), ("d", ""),
        ]
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        let strict = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        let body = Self.form(query: query, order: order, page: page, filter: filter).map {
            "\($0.0.addingPercentEncoding(withAllowedCharacters: strict) ?? $0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: strict) ?? $0.1)"
        }.joined(separator: "&")
        var request = URLRequest(url: client.url("/manga/getMangasConsultResult"))
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue(SourceHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.baseURL.absoluteString + "/", forHTTPHeaderField: "Referer")
        request.setValue(client.baseURL.absoluteString, forHTTPHeaderField: "Origin")
        let html = String(decoding: try await client.http.data(for: request), as: UTF8.self)
        return try parseList(SwiftSoup.parseBodyFragment(html, client.baseURL.absoluteString))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select("a.manga-result, body > a[href*=/ver/manga/]").array().compactMap { link -> Manga? in
            guard let path = client.relativePath(try link.attr("href")) else { return nil }
            let title = try link.select("h4.m0").first()?.text() ?? ""
            guard !title.isEmpty else { return nil }
            let status = try link.select("span.label").first()?.text()
            return Manga(id: path, sourceID: Self.source.id, title: title,
                         coverURL: try link.select("img").first().flatMap(SiteClient.imageURL),
                         webURL: client.absoluteURL(path), status: status.map(Self.status))
        })
    }

    static func status(_ text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("emisi") { return "Ongoing" }
        if lower.contains("finalizado") { return "Completed" }
        return text
    }

    /// "/ver/manga/One-Piece/<uuid>" -> "<uuid>".
    static func mangaIdentification(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let document = try await client.document(client.url(id))
        let mangaID = Self.mangaIdentification(id)
        let json = try await client.json(client.url("/chapter/getall", [("mangaIdentification", mangaID)]),
                                         headers: ["X-Requested-With": "XMLHttpRequest"])
        let result = try parseDetails(document, path: id, chaptersJSON: json)
        guard SiteClient.currentPolicy(policyOverride).allows(result.manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return result
    }

    func parseDetails(_ document: Document, path: String, chaptersJSON: Any) throws -> MangaDetails {
        let info = try document.select("div.col-md-3 div.panel.widget").first()
        var status: String?
        for row in try info?.select("a.list-group-item").array() ?? [] {
            if try row.text().lowercased().contains("estado") {
                status = try row.select("span").first()?.text()
                break
            }
        }
        let content = try document.select("div.col-md-9").first() ?? document
        let manga = Manga(
            id: path, sourceID: Self.source.id, title: try content.select("h1").first()?.text() ?? "",
            description: try content.select("div.panel-body").first()?.text() ?? "",
            coverURL: try info?.select("img").first().flatMap(SiteClient.imageURL),
            webURL: client.absoluteURL(path), status: status.map(Self.status)
        )
        return MangaDetails(manga: manga, chapters: Self.chapters(from: chaptersJSON, mangaID: Self.mangaIdentification(path)))
    }

    /// The API wraps its JSON in a string: {"data": "{\"success\":true,\"result\":[...]}"}.
    static func chapters(from json: Any, mangaID: String) -> [Chapter] {
        guard let wrapper = json as? [String: Any], let inner = wrapper["data"] as? String,
              let data = inner.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let result = object["result"] as? [[String: Any]] else { return [] }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return result.compactMap { item -> (Double, Chapter)? in
            guard let ident = item["Identification"] as? String, !ident.isEmpty else { return nil }
            let number = (item["Number"] as? NSNumber)?.doubleValue ?? 0
            let friendly = (item["FriendlyChapterNumber"] as? String) ?? trimmedNumber(item["Number"]) ?? ""
            let date = (item["RegistrationDate"] as? String).flatMap { formatter.date(from: String($0.prefix(19))) }
            return (number, Chapter(id: "\(mangaID)|\(ident)", title: "Capítulo \(friendly)",
                                    chapterNumber: trimmedNumber(item["Number"]), publishedAt: date))
        }
        .sorted { $0.0 < $1.0 }
        .map(\.1)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let parts = chapterID.split(separator: "|").map(String.init)
        guard parts.count == 2 else { throw RepositoryError.unavailable("This chapter link is not valid.") }
        let document = try await client.document(client.url("/chapter/chapterIndexControls", [("identification", parts[1])]),
                                                 headers: ["X-Requested-With": "XMLHttpRequest"])
        let urls = try Self.pageURLs(document, mangaID: parts[0], chapterID: parts[1])
        guard !urls.isEmpty else { throw RepositoryError.unavailable("No images were found for this chapter.") }
        return SiteClient.pages(urls, headers: client.referer)
    }

    static func pageURLs(_ document: Document, mangaID: String, chapterID: String) throws -> [URL] {
        try document.select("img.ImageContainer").array().compactMap { image -> URL? in
            let id = try image.attr("id")
            guard !id.isEmpty else { return nil }
            return URL(string: "https://cdn1.intomanga.com/i/m/\(mangaID.lowercased())/c/\(chapterID.lowercased())/o/\(id).jpg")
        }
    }
}
