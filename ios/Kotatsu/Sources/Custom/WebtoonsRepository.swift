import Foundation
import SwiftSoup

/// Port of Android's Webtoons parser. Each language is its own source, as on Android.
struct WebtoonsRepository: MangaRepository, @unchecked Sendable {
    struct Edition: Sendable {
        let id: String
        let name: String
        let language: String
        /// The language part of the site's addresses.
        let path: String

        var source: MangaSource {
            MangaSource(id: id, name: name, language: language, coverage: "Official webtoons (ported from Android)", family: "Webtoons")
        }
    }

    static let english = Edition(id: "WEBTOONS_EN", name: "Webtoons English", language: "en", path: "en")
    static let otherEditions = [
        Edition(id: "WEBTOONS_ES", name: "Webtoons Spanish", language: "es", path: "es"),
        Edition(id: "WEBTOONS_FR", name: "Webtoons French", language: "fr", path: "fr"),
        Edition(id: "WEBTOONS_DE", name: "Webtoons German", language: "de", path: "de"),
        Edition(id: "WEBTOONS_ID", name: "Webtoons Indonesian", language: "id", path: "id"),
        Edition(id: "WEBTOONS_TH", name: "Webtoons Thai", language: "th", path: "th"),
        Edition(id: "WEBTOONS_ZH", name: "Webtoons Chinese", language: "zh", path: "zh-hant")
    ]
    static let tags: [FilterTag] = [
        ("Action", "action"), ("Comedy", "comedy"), ("Drama", "drama"), ("Fantasy", "fantasy"), ("Horror", "horror"),
        ("Romance", "romance"), ("Sci-Fi", "sf"), ("Slice of Life", "slice_of_life"), ("Sports", "sports"),
        ("Supernatural", "supernatural"), ("Thriller", "thriller"), ("Historical", "historical"), ("Mystery", "mystery"),
        ("Superhero", "super_hero"), ("Heartwarming", "heartwarming"), ("Graphic Novel", "graphic_novel"), ("Informative", "tiptoon")
    ].map { FilterTag(key: $0.1, title: $0.0) }
    /// The desktop pages, which the selectors below were checked against.
    static let desktopHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"]

    let client: SiteClient
    let mobileAPI: SiteClient

    let edition: Edition

    init(edition: Edition = Self.english, session: URLSession = .shared) {
        self.edition = edition
        client = SiteClient(domain: "www.webtoons.com", name: edition.source.name, session: session)
        mobileAPI = SiteClient(domain: "m.webtoons.com", name: edition.source.name, session: session)
    }

    var source: MangaSource {
        var value = edition.source
        value.domain = client.host
        return value
    }
    var sortOrders: [MangaSortOrder] { [.popular, .updated] }

    func filterOptions() async throws -> FilterOptions {
        FilterOptions(tags: Self.tags, statuses: [], allowsMultipleTags: false)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        // The site shows each list on one page.
        guard page == 0 else { return [] }
        let url: URL
        if !query.isEmpty {
            url = client.url("/\(edition.path)/search", [("keyword", query)])
        } else if let tag = filter.tags.sorted().first {
            url = client.url("/\(edition.path)/genres/\(tag)", [("sortOrder", order == .updated ? "UPDATE" : "MANA")])
        } else {
            url = client.url(order == .updated ? "/\(edition.path)/ranking/originals" : "/\(edition.path)/ranking/popular")
        }
        return try parseList(await client.document(url, headers: Self.desktopHeaders))
    }

    func parseList(_ document: Document) throws -> [Manga] {
        SiteClient.uniqueManga(try document.select(".webtoon_list li a, .card_wrap .card_item a").array().compactMap { link -> Manga? in
            let href = try link.attr("href")
            guard let titleNo = Self.titleNo(href) else { return nil }
            let title = try link.select(".title, .card_title").first()?.text() ?? ""
            guard !title.isEmpty else { return nil }
            return Manga(id: titleNo, sourceID: source.id, title: title,
                         coverURL: try link.select("img").first().flatMap { URL(string: try $0.attr("src")) },
                         webURL: URL(string: href))
        })
    }

    static func titleNo(_ href: String) -> String? {
        guard let range = href.range(of: "title_no=") else { return nil }
        let digits = href[range.upperBound...].prefix { $0.isNumber }
        return digits.isEmpty ? nil : String(digits)
    }

    /// "/en/action/name/list?title_no=95". Every language has the same address.
    func titleIDs(for link: URL) -> [String] {
        guard link.path.hasPrefix("/\(edition.path)/"), let id = Self.titleNo(link.absoluteString) else { return [] }
        return [id]
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let page = client.url("/\(edition.path)/drama/placeholder/list", [("title_no", id)])
        async let documentTask = client.document(page, headers: Self.desktopHeaders)
        async let episodesTask = mobileAPI.json(mobileAPI.url("/api/v1/webtoon/\(id)/episodes", [("pageSize", "99999")]))
        let document = try await documentTask
        let chapters = Self.parseEpisodes(try await episodesTask)
        let manga = try parseDetails(document, id: id, url: page)
        return MangaDetails(manga: manga, chapters: chapters)
    }

    func parseDetails(_ document: Document, id: String, url: URL) throws -> Manga {
        func meta(_ property: String) throws -> String? {
            let value = try document.select("meta[property='\(property)']").first()?.attr("content") ?? ""
            return value.isEmpty ? nil : value
        }
        let title = try meta("og:title") ?? document.select("h1.subj, h3.subj").first()?.text() ?? ""
        let genres = SiteClient.texts(try document.select(".detail_header .info .genre, h2.genre"))
        let day = try document.select("#_asideDetail p.day_info, .day_info").first()?.text().uppercased() ?? ""
        // Only the English wording is known, so other languages leave out what they can't tell.
        let status = day.contains("COMPLETED") ? "Completed" : (day.contains("HIATUS") ? "Hiatus" : (day.isEmpty || edition.path != "en" ? nil : "Ongoing"))
        return Manga(
            id: id, sourceID: source.id, title: title,
            description: try meta("og:description") ?? "",
            coverURL: try meta("og:image").flatMap(URL.init(string:)),
            contentRating: .safe, webURL: url,
            tags: Array(Set(genres)).sorted(),
            authors: try meta("com-linewebtoon:webtoon:author").map { [$0] } ?? [],
            status: status
        )
    }

    static func parseEpisodes(_ json: Any) -> [Chapter] {
        let list = (((json as? [String: Any])?["result"] as? [String: Any])?["episodeList"] as? [[String: Any]]) ?? []
        let chapters = list.compactMap { item -> Chapter? in
            guard let link = item["viewerLink"] as? String, let number = item["episodeNo"] as? Int else { return nil }
            let date = (item["exposureDateMillis"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
            return Chapter(id: link, title: (item["episodeTitle"] as? String) ?? "Episode \(number)",
                           chapterNumber: String(number), publishedAt: date)
        }
        return chapters.sorted { (Int($0.chapterNumber ?? "") ?? 0) < (Int($1.chapterNumber ?? "") ?? 0) }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let document = try await client.document(client.url(chapterID), headers: Self.desktopHeaders)
        return try SiteClient.pages(Self.pageURLs(document), headers: client.referer)
    }

    static func pageURLs(_ document: Document) throws -> [URL] {
        for selector in ["div#_imageList > img", "canvas[data-url]", "img[data-url*='pstatic.net'], img[src*='pstatic.net']"] {
            let urls = try document.select(selector).array().compactMap { element -> URL? in
                let value = try element.attr("data-url")
                return URL(string: value.isEmpty ? try element.attr("src") : value)
            }
            if !urls.isEmpty { return urls }
        }
        throw RepositoryError.unavailable("No images were found for this episode.")
    }
}
