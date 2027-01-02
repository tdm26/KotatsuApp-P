import CommonCrypto
import CryptoKit
import Foundation
import SwiftSoup

enum WordPressEngine: String, Codable, Sendable {
    /// The WordPress "Madara" theme (about 550 Android sources).
    case madara
    /// The WordPress "MangaReader"/"MangaThemesia" theme (about 260 Android sources).
    case mangareader
    /// Blogger sites using the "ZeistManga" template.
    case zeistmanga
    /// Single-series Elementor sites ("OneManga").
    case onemanga
    /// Sites built on the Keyoapp theme.
    case keyoapp
    /// MangaBuddy-style "MadTheme" sites.
    case madtheme

    var label: String {
        switch self {
        case .madara: return "Madara"
        case .mangareader: return "MangaReader"
        case .zeistmanga: return "ZeistManga"
        case .onemanga: return "OneManga"
        case .keyoapp: return "Keyoapp"
        case .madtheme: return "MadTheme"
        }
    }
}

/// One generated site: a domain plus the few settings the Android parser overrides.
struct WordPressSite: Codable, Sendable {
    let id: String
    let name: String
    let language: String
    let domain: String
    let engine: WordPressEngine
    let isAdult: Bool
    /// Android parser overrides by property name, for example `["datePattern": "dd/MM/yyyy"]`.
    let options: [String: String]

    init(id: String, name: String, language: String, domain: String, engine: WordPressEngine, isAdult: Bool = false, options: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.language = language
        self.domain = domain
        self.engine = engine
        self.isAdult = isAdult
        self.options = options
    }

    enum CodingKeys: String, CodingKey {
        case id, name, language, domain, engine, isAdult, options
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        language = try c.decode(String.self, forKey: .language)
        domain = try c.decode(String.self, forKey: .domain)
        engine = try c.decode(WordPressEngine.self, forKey: .engine)
        isAdult = try c.decodeIfPresent(Bool.self, forKey: .isAdult) ?? false
        options = try c.decodeIfPresent([String: String].self, forKey: .options) ?? [:]
    }

    /// The day a check of every site found this one closed or changed ("2026-12-24"), see ios/scripts/mark_sites.py.
    var down: String? { options["down"] }

    private func flag(_ key: String) -> Bool { options[key] == "true" }

    var datePattern: String? { options["datePattern"] }
    var detailsDescriptionSelector: String? { options["detailsDescriptionSelector"] }
    var encodedSrc: Bool { flag("encodedSrc") }
    var listUrl: String? { options["listUrl"] }
    var postDataReq: String? { options["postDataReq"] }
    var postReq: Bool { flag("postReq") }
    var selectBodyPage: String? { options["selectBodyPage"] }
    var selectChapter: String? { options["selectChapter"] }
    var selectDate: String? { options["selectDate"] }
    var selectDesc: String? { options["selectDesc"] }
    var selectGenre: String? { options["selectGenre"] }
    var selectMangaList: String? { options["selectMangaList"] }
    var selectMangaListImg: String? { options["selectMangaListImg"] }
    var selectMangaListTitle: String? { options["selectMangaListTitle"] }
    var selectPage: String? { options["selectPage"] }
    var selectTestAsync: String? { options["selectTestAsync"] }
    var selectTestScript: String? { options["selectTestScript"] }
    var stylePage: String? { options["stylePage"] }
    var tagPrefix: String? { options["tagPrefix"] }
    var withoutAjax: Bool { flag("withoutAjax") }
    var mangaCategory: String? { options["mangaCategory"] }
    var selectTags: String? { options["selectTags"] }
    var selectTag: String? { options["selectTag"] }
    var selectAuthor: String? { options["selectAuthor"] }
    var selectState: String? { options["selectState"] }
}

/// Swift port of Android's `MadaraParser` and `MangaReaderParser`, driven by `WordPressSite` settings.
struct WordPressRepository: MangaRepository, @unchecked Sendable {
    let site: WordPressSite
    let http: SourceHTTP
    private let policyOverride: ContentPolicy?
    private let settingsDefaults: UserDefaults

    init(site: WordPressSite, session: URLSession = .shared, policy: ContentPolicy? = nil, settingsDefaults: UserDefaults = .standard) {
        self.site = site
        self.http = SourceHTTP(session: session, sourceName: site.name)
        self.policyOverride = policy
        self.settingsDefaults = settingsDefaults
    }

    var source: MangaSource {
        MangaSource(
            id: site.id,
            name: site.name,
            language: site.language,
            coverage: UserSites.isUserSite(site.id) ? "Added by you (\(site.engine.label) engine)" : "\(site.engine.label) site (ported from Android)",
            isAdultOnly: site.isAdult,
            domain: site.domain,
            family: site.engine.label,
            isDown: site.down != nil
        )
    }

    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    var baseURL: URL { URL(string: "https://\(site.domain)")! }

    var policy: ContentPolicy {
        policyOverride ?? ContentFilterMode.current(settingsDefaults).policy
    }

    var defaultRating: ContentRating { site.isAdult ? .pornographic : .safe }

    var imageHeaders: [String: String] { ["Referer": baseURL.absoluteString + "/"] }

    // MARK: List

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await listManga(query: query, order: order, page: page, filter: MangaFilter())
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        guard policy.allows(defaultRating) else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch site.engine {
        case .zeistmanga: return try await zeistList(query: trimmed, page: page)
        case .onemanga: return page == 0 ? try await oneMangaList(query: trimmed) : []
        case .keyoapp: return page == 0 ? try await keyoappList(query: trimmed, order: order) : []
        case .madtheme: return try await madthemeList(query: trimmed, order: order, page: page, filter: filter)
        default: break
        }
        if site.engine == .madara { return try await madaraList(query: trimmed, order: order, page: page, filter: filter) }
        var found: [Manga] = [], check: Error?
        do {
            let html = try await getHTML(mangaReaderListURL(query: trimmed, order: order, page: page, filter: filter))
            found = try parseMangaReaderList(SwiftSoup.parse(html, baseURL.absoluteString))
        } catch let error as RepositoryError {
            guard case .verificationRequired = error, page == 0, !trimmed.isEmpty, filter.isEmpty else { throw error }
            check = error
        }
        guard found.isEmpty, page == 0, !trimmed.isEmpty, filter.isEmpty else { return found }
        // Some sites replaced or broke the search page, or ask for a robot check only there.
        // Their list of titles can look for a name as well.
        guard let list = try? await getHTML(mangaReaderListURL(query: trimmed, order: order, page: 0, filter: filter, usesList: true)) else {
            if let check { throw check }
            return found
        }
        let words = trimmed.lowercased().split(separator: " ")
        // A list that ignores the name would show every title.
        let named = try parseMangaReaderList(SwiftSoup.parse(list, baseURL.absoluteString)).filter { manga in
            words.contains { manga.title.lowercased().contains($0) }
        }
        if named.isEmpty, let check { throw check }
        return named
    }

    /// Most Madara sites answer the theme's "load more" request. Some have switched it off (HTTP 400 or an
    /// empty answer); those, and every filtered list, go through the search page, which they all have.
    private func madaraList(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        var loadMoreAnswered = false
        if !site.withoutAjax && filter.isEmpty {
            do {
                let html = try await postHTML(url(path: "/wp-admin/admin-ajax.php"), form: madaraAjaxForm(query: query, order: order, page: page))
                let found = try parseMadaraList(SwiftSoup.parse(html, baseURL.absoluteString))
                if !found.isEmpty || page > 0 { return found }
                loadMoreAnswered = true
            } catch {
                if error is CancellationError || error.verificationURL != nil { throw error }
            }
        }
        do {
            let html = try await getHTML(madaraSearchURL(query: query, order: order, page: page, filter: filter))
            let document = try SwiftSoup.parse(html, baseURL.absoluteString)
            let found = try parseMadaraList(document)
            if !found.isEmpty || (page > 0 && (filter.isEmpty || !query.isEmpty)) { return found }
            if !query.isEmpty { return try AnyThemeParser(repository: self).titles(document, query: query) }
            guard filter.isEmpty else { return try await madaraGenrePage(order: order, page: page, filter: filter) }
        } catch {
            if error is CancellationError { throw error }
            // Nothing found, or past the last page.
            if loadMoreAnswered && !query.isEmpty { return [] }
            if error.userMessage.contains("HTTP 404") {
                if query.isEmpty, !filter.isEmpty { return try await madaraGenrePage(order: order, page: page, filter: filter) }
                if page > 0 { return [] }
            }
            guard page == 0, query.isEmpty, filter.isEmpty, error.verificationURL == nil else { throw error }
        }
        // A theme of the site's own: read its list of titles instead.
        var list = site.listUrl ?? "manga/"
        if !list.hasPrefix("/") { list = "/" + list }
        let document = try SwiftSoup.parse(try await getHTML(url(path: list)), baseURL.absoluteString)
        let found = try parseMadaraList(document)
        return found.isEmpty ? try AnyThemeParser(repository: self).titles(document) : found
    }

    /// A few sites only search for words. A single genre still has a page of its own there.
    private func madaraGenrePage(order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        guard filter.tags.count == 1, filter.status == nil, let genre = filter.tags.first else { return [] }
        let path = "/" + (site.tagPrefix ?? "manga-genre/") + genre + (page > 0 ? "/page/\(page + 1)/" : "/")
        let sort = [MangaSortOrder.popular: "views", .updated: "latest", .newest: "new-manga", .alphabetical: "alphabet"][order] ?? "views"
        do {
            let html = try await getHTML(url(path: path, query: [("m_orderby", sort)]))
            return try parseMadaraList(SwiftSoup.parse(html, baseURL.absoluteString))
        } catch {
            // No such page, or past the last one.
            if error.userMessage.contains("HTTP 404") { return [] }
            throw error
        }
    }

    private func madaraSearchURL(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter = MangaFilter()) -> URL {
        let orderValue: String
        switch order {
        case .popular: orderValue = "views"
        case .updated: orderValue = "latest"
        case .newest: orderValue = "new-manga"
        case .alphabetical: orderValue = "alphabet"
        }
        let prefix = page > 0 ? "/page/\(page + 1)/" : "/"
        var items: [(String, String)] = [("s", query), ("post_type", "wp-manga")]
        items += filter.tags.sorted().map { ("genre[]", $0) }
        if !filter.tags.isEmpty { items.append(("op", "1")) }
        if let status = filter.status { items.append(("status[]", Self.madaraStatus(status))) }
        items.append(("m_orderby", orderValue))
        return url(path: prefix, query: items)
    }

    static func madaraStatus(_ status: MangaStatusFilter) -> String {
        switch status {
        case .ongoing: return "on-going"
        case .completed: return "end"
        case .hiatus: return "on-hold"
        case .cancelled: return "canceled"
        }
    }

    func madaraAjaxForm(query: String, order: MangaSortOrder, page: Int) -> [(String, String)] {
        var form: [(String, String)] = [
            ("action", "madara_load_more"),
            ("page", String(page)),
            ("template", "madara-core/content/content-search"),
            ("vars[s]", query),
            ("vars[paged]", "1"),
            ("vars[template]", "search"),
            ("vars[meta_query][0][relation]", "AND"),
            ("vars[meta_query][relation]", "AND"),
            ("vars[post_type]", "wp-manga"),
            ("vars[post_status]", "publish"),
            ("vars[manga_archives_item_layout]", "default")
        ]
        switch order {
        case .popular:
            form += [("vars[meta_key]", "_wp_manga_views"), ("vars[orderby]", "meta_value_num"), ("vars[order]", "desc")]
        case .updated:
            form += [("vars[meta_key]", "_latest_update"), ("vars[orderby]", "meta_value_num"), ("vars[order]", "desc")]
        case .newest:
            form += [("vars[orderby]", "date"), ("vars[order]", "desc")]
        case .alphabetical:
            form += [("vars[orderby]", "post_title"), ("vars[order]", "asc")]
        }
        if !query.isEmpty {
            form = form.filter { $0.0 != "vars[orderby]" && $0.0 != "vars[meta_key]" && $0.0 != "vars[order]" } + [("vars[orderby]", "")]
        }
        return form
    }

    func mangaReaderListURL(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter = MangaFilter(), usesList: Bool = false) -> URL {
        // The search page knows no filters. The list does, and can look for a name too.
        if !query.isEmpty, filter.isEmpty, !usesList {
            return url(path: "/page/\(page + 1)/", query: [("s", query)])
        }
        let orderValue: String
        switch order {
        case .popular: orderValue = "popular"
        case .updated: orderValue = "update"
        case .newest: orderValue = "latest"
        case .alphabetical: orderValue = "title"
        }
        var list = site.listUrl ?? "/manga"
        if !list.hasPrefix("/") { list = "/" + list }
        if !list.hasSuffix("/") { list += "/" }
        var items: [(String, String)] = [("order", orderValue), ("page", String(page + 1))]
        if !query.isEmpty { items.append(("title", query)) }
        items += filter.tags.sorted().map { ("genre[]", $0) } + filter.excluded.sorted().map { ("genre[]", "-" + $0) }
        if let kind = filter.kind { items.append(("type", kind.rawValue)) }
        switch filter.status {
        case .ongoing: items.append(("status", "ongoing"))
        case .completed: items.append(("status", "completed"))
        case .hiatus: items.append(("status", "hiatus"))
        case .cancelled, .none: break
        }
        return url(path: list, query: items)
    }

    // MARK: Filters

    func filterOptions() async throws -> FilterOptions {
        switch site.engine {
        case .madara:
            var list = site.listUrl ?? "manga/"
            if !list.hasPrefix("/") { list = "/" + list }
            let document = try SwiftSoup.parse(try await getHTML(url(path: list)), baseURL.absoluteString)
            var tags = try madaraTags(document)
            // Without genres in the menu there's still the search page, with a box to tick for each.
            if tags.isEmpty, let html = try? await getHTML(madaraSearchURL(query: "", order: .popular, page: 0)) {
                tags = try madaraSearchTags(SwiftSoup.parse(html, baseURL.absoluteString))
            }
            return FilterOptions(tags: tags, statuses: MangaStatusFilter.allCases)
        case .mangareader:
            var list = site.listUrl ?? "/manga"
            if !list.hasPrefix("/") { list = "/" + list }
            if !list.hasSuffix("/") { list += "/" }
            let document = try SwiftSoup.parse(try await getHTML(url(path: list)), baseURL.absoluteString)
            let tags = try mangaReaderTags(document)
            return FilterOptions(tags: tags, statuses: [.ongoing, .completed, .hiatus], kinds: MangaKind.allCases, allowsExcluding: await canExclude(tags))
        case .madtheme:
            return try await madthemeFilterOptions()
        case .zeistmanga, .onemanga, .keyoapp:
            return FilterOptions()
        }
    }

    /// Only some versions of the theme can leave a genre out. Those have no title that is both with and without one.
    /// The ones that go by a genre's name instead of its number never can, but find nothing for such a question either.
    private func canExclude(_ tags: [FilterTag]) async -> Bool {
        let common = ["action", "romance", "drama", "comedy", "fantasy", "adventure"]
        guard let tag = common.lazy.compactMap({ name in tags.first { $0.title.lowercased() == name && Int($0.key) != nil } }).first else { return false }
        let filter = MangaFilter(tags: [tag.key], excluded: [tag.key])
        guard let html = try? await getHTML(mangaReaderListURL(query: "", order: .popular, page: 0, filter: filter)),
              let document = try? SwiftSoup.parse(html, baseURL.absoluteString), let found = try? parseMangaReaderList(document) else { return false }
        return found.isEmpty
    }

    /// Genre links in the header menu or the genres widget, keyed by their slug.
    func madaraTags(_ document: Document) throws -> [FilterTag] {
        let prefix = site.tagPrefix ?? "manga-genre/"
        var seen = Set<String>()
        let links = try document.select("header ul.second-menu li a, div.genres_wrap ul.list-unstyled li a").array()
        return links.compactMap { link -> FilterTag? in
            guard var href = try? link.attr("href") else { return nil }
            while href.hasSuffix("/") { href.removeLast() }
            guard let range = href.range(of: prefix, options: .backwards) else { return nil }
            // Arabic or Thai genres are percent-encoded in a link, and would be encoded again in the search.
            let slug = String(href[range.upperBound...])
            let key = slug.removingPercentEncoding ?? slug
            guard !key.isEmpty, !key.contains("/"), seen.insert(key).inserted else { return nil }
            let own = link.ownText().trimmingCharacters(in: .whitespacesAndNewlines)
            let title = own.isEmpty ? ((try? link.select(".menu-image-title").first()?.text()) ?? key) : own
            return FilterTag(key: key, title: title.capitalized)
        }.sorted { $0.title < $1.title }
    }

    /// The boxes on the search page's advanced form.
    func madaraSearchTags(_ document: Document) throws -> [FilterTag] {
        var seen = Set<String>()
        return try document.select("input[name^=genre]").array().compactMap { input -> FilterTag? in
            let value = try input.attr("value")
            let key = value.removingPercentEncoding ?? value
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            let id = try input.attr("id")
            let label = try (id.isEmpty ? nil : document.select("label").array().first { try $0.attr("for") == id }) ?? input.parent()
            // Some add how many titles there are: "3D 4,348" or "Drama (12)".
            let title = try (label?.text() ?? "").replacingOccurrences(of: #"\s+(\([\d.,]+\)|\d{1,3}(,\d{3})+)\s*$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return FilterTag(key: key, title: (title.isEmpty ? key : title).capitalized)
        }.sorted { $0.title < $1.title }
    }

    func mangaReaderTags(_ document: Document) throws -> [FilterTag] {
        var seen = Set<String>()
        return try document.select("ul.genrez > li").array().compactMap { item -> FilterTag? in
            guard let value = try item.select("input").first()?.attr("value"), !value.isEmpty, seen.insert(value).inserted else { return nil }
            let title = try item.text().trimmingCharacters(in: .whitespacesAndNewlines)
            return FilterTag(key: value, title: title.isEmpty ? value : title)
        }
    }

    func parseMadaraList(_ document: Document) throws -> [Manga] {
        var elements = try document.select("div.row.c-tabs-item__content").array()
        if elements.isEmpty { elements = try document.select("div.page-item-detail").array() }
        if let custom = site.selectMangaList, elements.isEmpty { elements = try document.select(custom).array() }
        return uniqueManga(elements.compactMap { div -> Manga? in
            guard let link = try? div.select("a[href]").first(), let path = relativePath(try? link.attr("href")) else { return nil }
            let summary: Element? = (try? div.select(".tab-summary").first()) ?? (try? div.select(".item-summary").first())
            let heading: Element? = summary.flatMap { try? $0.select("h3, h4").first() }
            let titleElement: Element? = heading ?? (try? div.select(".manga-name, .post-title").first())
            let title: String? = titleElement.flatMap { try? $0.text() }
            let image: Element? = try? div.select(site.selectMangaListImg ?? "img").first()
            return makeManga(path: path, title: title ?? (try? link.attr("title")) ?? "Untitled", cover: image.flatMap(Self.imageURL))
        })
    }

    func parseMangaReaderList(_ document: Document) throws -> [Manga] {
        var elements = try document.select(site.selectMangaList ?? ".postbody .listupd .bs .bsx").array()
        if elements.isEmpty { elements = try document.select(".listupd .bs .bsx, .listupd .bsx").array() }
        return uniqueManga(elements.compactMap { item -> Manga? in
            guard let link = try? item.select("a[href]").first(), let path = relativePath(try? link.attr("href")) else { return nil }
            let titleText: String? = try? item.select(site.selectMangaListTitle ?? "div.tt").first()?.text()
            let linkTitle: String? = try? link.attr("title")
            let image: Element? = (try? item.select(site.selectMangaListImg ?? "img.ts-post-image").first()) ?? (try? item.select("img").first())
            let title = [titleText, linkTitle].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            return makeManga(path: path, title: title ?? "Untitled", cover: image.flatMap(Self.imageURL))
        })
    }

    func makeManga(path: String, title: String, cover: URL?) -> Manga {
        Manga(
            id: path,
            sourceID: site.id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            coverURL: cover,
            contentRating: defaultRating,
            webURL: URL(string: path, relativeTo: baseURL)?.absoluteURL
        )
    }

    func uniqueManga(_ items: [Manga]) -> [Manga] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    // MARK: Details

    func mangaDetails(id: String) async throws -> MangaDetails {
        let pageURL = url(path: id)
        let html = try await getHTML(pageURL)
        let document = try SwiftSoup.parse(html, pageURL.absoluteString)
        let manga: Manga
        let chapters: [Chapter]
        switch site.engine {
        case .madara:
            manga = try parseMadaraDetails(document, path: id)
            chapters = try await madaraChapters(document: document, path: id)
        case .zeistmanga:
            manga = try parseZeistDetails(document, path: id)
            chapters = try await zeistChapters(document: document, path: id)
        case .onemanga:
            manga = try parseOneMangaDetails(document, path: id)
            chapters = try parseOneMangaChapters(document)
        case .keyoapp:
            manga = try parseKeyoappDetails(document, path: id)
            chapters = try parseKeyoappChapters(document)
        case .madtheme:
            manga = try parseMadthemeDetails(document, path: id)
            chapters = try await madthemeChapters(document: document)
        case .mangareader:
            manga = try parseMangaReaderDetails(document, path: id)
            chapters = try parseMangaReaderChapters(document)
        }
        guard policy.allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        return MangaDetails(manga: manga, chapters: chapters)
    }

    func parseMadaraDetails(_ document: Document, path: String) throws -> Manga {
        let title = try document.select("h1").first()?.text() ?? document.select("meta[property=og:title]").attr("content")
        let description = DescriptionFormat.paragraphs(try document.select(site.selectDesc ?? "div.description-summary div.summary__content, div.summary_content div.post-content_item > h5 + div, div.summary_content div.manga-excerpt, div.post-content div.manga-summary, div.post-content div.desc, div.c-page__content div.summary__content").first()) ?? ""
        let tags = try document.select(site.selectGenre ?? "div.genres-content a").array().compactMap { try? $0.text() }
        let authors = try document.select("div.author-content a, div.artist-content a").array().compactMap { try? $0.text() }
        var status: String?
        for item in try document.select("div.post-content_item").array() {
            let heading = (try? item.select(".summary-heading").text()) ?? ""
            if SiteStatus.isLabel(heading) {
                status = try? item.select("div.summary-content").last()?.text()
            }
        }
        let adult = try document.select(".adult-confirm").first() != nil
        let cover = try document.select("div.summary_image img").first().flatMap(Self.imageURL)
            ?? URL(string: document.select("meta[property=og:image]").attr("content"))
        return Manga(
            id: path,
            sourceID: site.id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description,
            coverURL: cover,
            contentRating: site.isAdult ? .pornographic : (adult ? .erotica : Self.rating(for: tags)),
            webURL: URL(string: path, relativeTo: baseURL)?.absoluteURL,
            tags: unique(tags),
            authors: unique(authors),
            status: status?.trimmingCharacters(in: .whitespacesAndNewlines).capitalized
        )
    }

    private func madaraChapters(document: Document, path: String) async throws -> [Chapter] {
        let inline = try parseMadaraChapters(document)
        let hasAsyncHolder = try !document.select(site.selectTestAsync ?? "div.listing-chapters_wrap").array().isEmpty
        if hasAsyncHolder && !inline.isEmpty { return inline }
        // The theme has two ways to ask for chapters; sites switch between them with updates, so try both.
        var failure: Error?
        for byID in [site.postReq, !site.postReq] {
            do {
                let html: String
                if byID {
                    let mangaID = try document.select("div#manga-chapters-holder").attr("data-id")
                    if mangaID.isEmpty && !site.postReq { continue }
                    let prefix = site.postDataReq ?? "action=manga_get_chapters&manga="
                    html = try await postHTML(url(path: "/wp-admin/admin-ajax.php"), rawBody: prefix + mangaID)
                } else {
                    var mangaPath = path
                    while mangaPath.hasSuffix("/") { mangaPath.removeLast() }
                    html = try await postHTML(url(path: mangaPath + "/ajax/chapters/"), form: [])
                }
                let answer = try SwiftSoup.parse(html, baseURL.absoluteString)
                let ajax = try parseMadaraChapters(answer)
                if !ajax.isEmpty { return ajax }
                let links = try AnyThemeParser(repository: self).chapters(answer, path: path)
                if !links.isEmpty { return links }
            } catch {
                if error is CancellationError { throw error }
                failure = failure ?? error
            }
            if !inline.isEmpty { return inline }
        }
        let links = try AnyThemeParser(repository: self).chapters(document, path: path)
        if links.isEmpty, let failure { throw failure }
        return links
    }

    func parseMadaraChapters(_ document: Document) throws -> [Chapter] {
        let style = site.stylePage ?? "?style=list"
        var seen = Set<String>()
        let chapters = try document.select(site.selectChapter ?? "li.wp-manga-chapter").array().compactMap { li -> Chapter? in
            guard let link = try li.select("a[href]").first(), let path = relativePath(try link.attr("href")) else { return nil }
            guard seen.insert(path).inserted else { return nil }
            let paragraph: String? = try link.select("p").first()?.text()
            let name = paragraph ?? link.ownText().trimmingCharacters(in: .whitespacesAndNewlines)
            let dateText = try li.select("a.c-new-tag").first()?.attr("title") ?? li.select(site.selectDate ?? "span.chapter-release-date i").first()?.text()
            let title = try name.isEmpty ? link.text() : name
            return Chapter(
                id: path.contains("?") ? path : path + style,
                title: title,
                chapterNumber: SiteClient.chapterNumber(title),
                publishedAt: WordPressDates.parse(dateText, pattern: site.datePattern, language: site.language)
            )
        }
        return chapters.reversed()
    }

    func parseMangaReaderDetails(_ document: Document, path: String) throws -> Manga {
        let titleCandidates = ["h1.entry-title", "h1", ".entry-title", ".seriestucontent h1", ".postbody h1"]
        var title = ""
        for selector in titleCandidates {
            if let text = try document.select(selector).first()?.text(), !text.isEmpty { title = text; break }
        }
        let description = DescriptionFormat.paragraphs(try document.select(site.detailsDescriptionSelector ?? "div.entry-content").first()) ?? ""
        let tags = try document.select(".seriestugenre > a, .wd-full .mgen > a, .mgen a").array().compactMap { try? $0.text() }
        let nsfw = try document.select(".restrictcontainer, .info-right .alr, .postbody .alr").first() != nil
        var status: String?
        var author: String?
        for item in try document.select(".tsinfo .imptdt, .infotable tr").array() {
            let text = (try? item.text()) ?? ""
            let value: String? = (try? item.select("i, a, td:last-child").last()?.text()) ?? nil
            if SiteStatus.isLabel(text) {
                status = value
            } else if text.localizedCaseInsensitiveContains("author") || text.contains("Auteur") || text.contains("Autor") {
                author = value
            }
        }
        let cover = try document.select(".thumb img, .thumbook img, .seriestucontl img").first().flatMap(Self.imageURL)
            ?? URL(string: document.select("meta[property=og:image]").attr("content"))
        return Manga(
            id: path,
            sourceID: site.id,
            title: title,
            description: description,
            coverURL: cover,
            contentRating: site.isAdult ? .pornographic : (nsfw ? .erotica : Self.rating(for: tags)),
            webURL: URL(string: path, relativeTo: baseURL)?.absoluteURL,
            tags: unique(tags),
            authors: author.map { [$0] } ?? [],
            status: status?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    func parseMangaReaderChapters(_ document: Document) throws -> [Chapter] {
        var seen = Set<String>()
        let chapters = try document.select(site.selectChapter ?? "#chapterlist > ul > li").array().compactMap { li -> Chapter? in
            guard let link = try li.select("a[href]").first(), let path = relativePath(try link.attr("href")) else { return nil }
            guard seen.insert(path).inserted else { return nil }
            let number: String? = try li.select(".chapternum").first()?.text()
            let title = try (number?.isEmpty == false ? number : nil) ?? link.text()
            let date: String? = try li.select(".chapterdate").first()?.text()
            return Chapter(
                id: path,
                title: title,
                chapterNumber: SiteClient.chapterNumber(title),
                publishedAt: WordPressDates.parse(date, pattern: site.datePattern, language: site.language)
            )
        }
        return chapters.reversed()
    }

    // MARK: Pages

    func chapterPages(chapterID: String) async throws -> [Page] {
        let pageURL = url(path: chapterID)
        let html = try await getHTML(pageURL)
        let document = try SwiftSoup.parse(html, pageURL.absoluteString)
        let urls: [URL]
        switch site.engine {
        case .madara:
            if try document.select(".content-blocked, .login-required").first() != nil,
               try document.select("#chapter-protector-data").first() == nil {
                throw RepositoryError.signInRequired(message: "\(site.name) only shows this chapter to members.", url: pageURL)
            }
            urls = try madaraPageURLs(document)
        case .mangareader: urls = try mangaReaderPageURLs(document)
        case .zeistmanga: urls = try zeistPageURLs(document)
        case .onemanga: urls = try oneMangaPageURLs(document)
        case .keyoapp: urls = try keyoappPageURLs(document)
        case .madtheme: urls = try madthemePageURLs(document)
        }
        guard !urls.isEmpty else {
            throw RepositoryError.signInRequired(message: "No pictures were found. \(site.name) may only show this chapter to members.", url: pageURL)
        }
        return urls.enumerated().map { Page(index: $0.offset, url: $0.element, headers: imageHeaders) }
    }

    func madaraPageURLs(_ document: Document) throws -> [URL] {
        if let protector = try document.select("#chapter-protector-data").first() {
            return try Self.decryptProtectedChapter(protector)
        }
        var root = try document.select(site.selectBodyPage ?? "div.main-col-inner div.reading-content").first()
        if root == nil { root = try document.select("div.reading-content").first() }
        guard let root else { return try AnyThemeParser(repository: self).pages(document) }
        let images = try root.select((site.selectPage ?? "div.page-break") + " img").array()
        let fallback = try images.isEmpty ? root.select("img").array() : images
        return uniqueURLs(fallback.compactMap(Self.imageURL))
    }

    func mangaReaderPageURLs(_ document: Document) throws -> [URL] {
        var script: String?
        if site.encodedSrc {
            for element in try document.select("script[src]").array() {
                let src = try element.attr("src")
                let prefix = "data:text/javascript;base64,"
                guard src.hasPrefix(prefix), let data = Data(base64Encoded: String(src.dropFirst(prefix.count))) else { continue }
                let decoded = String(decoding: data, as: UTF8.self)
                if decoded.hasPrefix("ts_reader.run") { script = decoded; break }
            }
        } else {
            for element in try document.select("script").array() {
                let data = element.data()
                if data.contains("ts_reader.run") || data.contains("ts_reader") { script = data; break }
            }
        }
        if let script, let images = Self.tsReaderImages(script), !images.isEmpty {
            return uniqueURLs(images.compactMap { URL(string: $0.hasPrefix("//") ? "https:" + $0 : $0) })
        }
        let images = try document.select(site.selectPage ?? "div#readerarea img").array()
        return uniqueURLs(images.compactMap(Self.imageURL))
    }

    static func tsReaderImages(_ script: String) -> [String]? {
        guard let open = script.firstIndex(of: "("), let close = script.lastIndex(of: ")"), open < close else { return nil }
        // Some sites leave a comma after the last picture, which isn't allowed in JSON.
        let json = String(script[script.index(after: open)..<close])
            .replacingOccurrences(of: #",\s*([\]}])"#, with: "$1", options: .regularExpression)
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sources = object["sources"] as? [[String: Any]],
              let images = sources.first?["images"] as? [String] else { return nil }
        return images
    }

    // MARK: Madara chapter protector (CryptoJS AES with an OpenSSL salt)

    static func decryptProtectedChapter(_ element: Element) throws -> [URL] {
        var script = element.data()
        let src = (try? element.attr("src")) ?? ""
        let prefix = "data:text/javascript;base64,"
        if src.hasPrefix(prefix), let data = Data(base64Encoded: String(src.dropFirst(prefix.count))) {
            script = String(decoding: data, as: UTF8.self)
        }
        guard let password = script.between("wpmangaprotectornonce='", "';"),
              let rawData = script.between("chapter_data='", "';")?.replacingOccurrences(of: "\\/", with: "/"),
              let json = try? JSONSerialization.jsonObject(with: Data(rawData.utf8)) as? [String: Any],
              let ctString = json["ct"] as? String, let ciphertext = Data(base64Encoded: ctString),
              let saltHex = json["s"] as? String, let salt = Data(hex: saltHex),
              let plain = aesDecrypt(ciphertext: ciphertext, password: Data(password.utf8), salt: salt) else {
            throw RepositoryError.unavailable("This chapter's images are protected in a way the iPhone app can't read yet.")
        }
        let text = String(decoding: plain, as: UTF8.self).filter { !"[]\\\"".contains($0) }
        return text.split(separator: ",").compactMap { URL(string: String($0).trimmingCharacters(in: .whitespaces)) }
    }

    static func aesDecrypt(ciphertext: Data, password: Data, salt: Data) -> Data? {
        // OpenSSL EVP_BytesToKey with MD5: 32-byte key + 16-byte IV.
        var derived = Data()
        var block = Data()
        while derived.count < 48 {
            block = Data(Insecure.MD5.hash(data: block + password + salt))
            derived += block
        }
        let key = derived.prefix(32)
        let iv = derived.subdata(in: 32..<48)
        var output = Data(count: ciphertext.count + kCCBlockSizeAES128)
        var outLength = 0
        let outputCapacity = output.count
        let status = output.withUnsafeMutableBytes { outBytes in
            ciphertext.withUnsafeBytes { inBytes in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                keyBytes.baseAddress, key.count, ivBytes.baseAddress,
                                inBytes.baseAddress, ciphertext.count,
                                outBytes.baseAddress, outputCapacity, &outLength)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return output.prefix(outLength)
    }

    // MARK: Helpers

    static func rating(for tags: [String]) -> ContentRating {
        ManhuaTopRepository.rating(for: tags)
    }

    static func imageURL(_ image: Element) -> URL? {
        for attribute in ["data-src", "data-lazy-src", "data-cfsrc", "data-original", "src"] {
            if let value = try? image.attr(attribute).trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty, !value.hasPrefix("data:") {
                if let url = URL(string: value), url.scheme != nil { return url }
                if let absolute = try? image.absUrl(attribute), !absolute.isEmpty, let url = URL(string: absolute.trimmingCharacters(in: .whitespacesAndNewlines)) { return url }
            }
        }
        for attribute in ["data-srcset", "srcset"] {
            if let srcset = try? image.attr(attribute), !srcset.isEmpty,
               let last = srcset.split(separator: ",").last?.trimmingCharacters(in: .whitespaces).split(separator: " ").first {
                return URL(string: String(last))
            }
        }
        return nil
    }

    /// These themes end every address in a slash.
    func titleIDs(for link: URL) -> [String] {
        TitleLink.paths(of: link, endingInSlash: [.madara, .mangareader].contains(site.engine) ? true : nil)
    }

    func relativePath(_ href: String?) -> String? {
        guard let href, !href.isEmpty, !href.hasPrefix("#"), !href.hasPrefix("javascript") else { return nil }
        guard let url = URL(string: href, relativeTo: baseURL) else { return nil }
        var path = url.path.isEmpty ? "/" : url.path
        if href.hasSuffix("/") && !path.hasSuffix("/") { path += "/" }
        if let query = url.query, !query.isEmpty { path += "?" + query }
        return path
    }

    func uniqueURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0.absoluteString).inserted }
    }

    func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    func url(path: String, query: [(String, String)] = []) -> URL {
        let strict = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        var string = baseURL.absoluteString + (path.hasPrefix("/") ? path : "/" + path)
        if !query.isEmpty {
            string += (string.contains("?") ? "&" : "?") + query.map {
                "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: strict) ?? $0.1)"
            }.joined(separator: "&")
        }
        return URL(string: string) ?? URL(string: string.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "") ?? baseURL
    }

    func getHTML(_ url: URL) async throws -> String {
        let data = try await http.data(for: url, headers: ["Accept": "text/html,application/xhtml+xml", "Referer": baseURL.absoluteString + "/"])
        return String(decoding: data, as: UTF8.self)
    }

    private func postHTML(_ url: URL, form: [(String, String)]) async throws -> String {
        let strict = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        let body = form.map { key, value in
            "\(key.addingPercentEncoding(withAllowedCharacters: strict) ?? key)=\(value.addingPercentEncoding(withAllowedCharacters: strict) ?? value)"
        }.joined(separator: "&")
        return try await postHTML(url, rawBody: body)
    }

    private func postHTML(_ url: URL, rawBody: String) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(rawBody.utf8)
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue(SourceHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(baseURL.absoluteString + "/", forHTTPHeaderField: "Referer")
        request.setValue(baseURL.absoluteString, forHTTPHeaderField: "Origin")
        let data = try await http.data(for: request)
        return String(decoding: data, as: UTF8.self)
    }
}

extension String {
    func between(_ start: String, _ end: String) -> String? {
        guard let lower = range(of: start)?.upperBound,
              let upper = range(of: end, range: lower..<endIndex)?.lowerBound else { return nil }
        return String(self[lower..<upper])
    }
}

extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        self = data
    }
}
