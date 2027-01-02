import Foundation
import SwiftSoup

/// ManhuaTop (manhuatop.org), ported from the repaired Android `TopManhua` parser.
/// The site renders its catalogue and reader as HTML and loads long chapter lists from
/// its own `/api/reader?resource=chapters` endpoint, which is what the website itself calls.
struct ManhuaTopRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(
        id: "TOPMANHUA",
        name: "ManhuaTop",
        language: "en",
        coverage: "Browse, search, chapters and pages",
        domain: "manhuatop.org"
    )

    private let http: SourceHTTP
    private let baseURL: URL
    private let policyOverride: ContentPolicy?
    private let settingsDefaults: UserDefaults

    init(
        session: URLSession = .shared,
        baseURL: URL = URL(string: "https://manhuatop.org")!,
        policy: ContentPolicy? = nil,
        settingsDefaults: UserDefaults = .standard
    ) {
        self.http = SourceHTTP(session: session, sourceName: "ManhuaTop")
        self.baseURL = baseURL
        self.policyOverride = policy
        self.settingsDefaults = settingsDefaults
    }

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.popular, .updated, .newest, .alphabetical] }

    private var policy: ContentPolicy {
        policyOverride ?? ContentFilterMode.current(settingsDefaults).policy
    }

    // MARK: Catalogue

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL
        if trimmed.isEmpty {
            let sort: String
            switch order {
            case .popular: sort = "views"
            case .updated: sort = "latest_update"
            case .newest: sort = "newest"
            case .alphabetical: sort = "title"
            }
            let path = page == 0 ? "/series/" : "/series/page/\(page + 1)/"
            url = makeURL(path, query: [("sort", sort)])
        } else {
            let slug = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? trimmed
            url = makeURL("/search/\(slug)/", query: page == 0 ? [] : [("page", String(page + 1))])
        }
        let html = try await fetchHTML(url)
        let items = try Self.parseList(html: html, baseURL: baseURL)
        // Without genres the list can't tell adult titles apart; details re-check the rating.
        return policy.allows(.safe) || policy.allows(.unknown) ? items : []
    }

    static func parseList(html: String, baseURL: URL) throws -> [Manga] {
        let document = try SwiftSoup.parse(html, baseURL.absoluteString)
        var cards = try document.select("li.manga-card[data-card-variant=main]").array()
        if cards.isEmpty {
            cards = try document.select("li.manga-card").array().filter { (try? $0.attr("data-card-variant")) != "popular" }
        }
        var seen = Set<String>()
        return cards.compactMap { card -> Manga? in
            guard let link = try? card.select("h3 a[href], a.cover-link[href]").first(),
                  let href = try? link.attr("href"),
                  let path = Self.mangaPath(href),
                  seen.insert(path).inserted else { return nil }
            let heading: String? = try? card.select("h3").first()?.text()
            let label: String? = try? link.attr("aria-label")
            let title = heading ?? label ?? "Untitled"
            let image: Element? = try? card.select("img").first()
            let cover = image.flatMap(Self.imageURL)
            return Manga(
                id: path,
                sourceID: source.id,
                title: title,
                coverURL: cover,
                contentRating: .safe,
                webURL: URL(string: path, relativeTo: baseURL)?.absoluteURL
            )
        }
    }

    // MARK: Details

    func mangaDetails(id: String) async throws -> MangaDetails {
        // Asked for together: long series have dozens of pages of chapters.
        async let list = fetchChapters(path: id)
        let html = try await fetchHTML(makeURL(id, query: []))
        var manga = try Self.parseDetails(html: html, path: id, baseURL: baseURL)
        guard policy.allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        var chapters: [Chapter] = []
        do {
            chapters = try await list
        } catch {
            chapters = try Self.parseChapterList(html: html)
            // "No chapters" would be wrong when the list just didn't load.
            if chapters.isEmpty { throw error }
        }
        if chapters.isEmpty { chapters = try Self.parseChapterList(html: html) }
        manga.webURL = URL(string: id, relativeTo: baseURL)?.absoluteURL
        return MangaDetails(manga: manga, chapters: chapters)
    }

    static func parseDetails(html: String, path: String, baseURL: URL) throws -> Manga {
        let document = try SwiftSoup.parse(html, baseURL.absoluteString)
        let title = try document.select("h1#manga-title, h1").first()?.text()
            ?? document.select("meta[property=og:title]").attr("content")
        let synopsis = try document.select(".synopsis").first()?.text()
        let description = try synopsis ?? document.select("meta[property=og:description]").attr("content")
        let coverString = try document.select("meta[property=og:image]").attr("content")
        let genres = try document.select("dd.genre-chips a, a[href*='/manhua-genre/']").array().compactMap { try? $0.text() }
        var seen = Set<String>()
        let tags = genres.filter { !$0.isEmpty && seen.insert($0).inserted }
        let authorLinks = try document.select("a[href*='/manhua-author/'], a[href*='/manhua-artist/']").array().compactMap { try? $0.text() }
        var seenAuthors = Set<String>()
        let authors = authorLinks.filter { seenAuthors.insert($0).inserted }
        let release = try document.select(".metadata-type-release a[href*='/manhua-release/']").array().compactMap { try? $0.text() }
        let status = release.first { Int($0) == nil }
        return Manga(
            id: path,
            sourceID: source.id,
            title: title.isEmpty ? "Untitled" : title,
            description: description,
            coverURL: URL(string: coverString),
            contentRating: rating(for: tags),
            tags: tags,
            authors: authors,
            status: status?.capitalized
        )
    }

    static func rating(for tags: [String]) -> ContentRating {
        let lower = Set(tags.map { $0.lowercased() })
        if !lower.isDisjoint(with: ["adult", "smut", "hentai", "mature", "18+"]) { return .erotica }
        if !lower.isDisjoint(with: ["ecchi"]) { return .suggestive }
        return .safe
    }

    // MARK: Chapters

    private func fetchChapters(path: String) async throws -> [Chapter] {
        let first = try await fetchChapterPage(path: path, page: 1)
        var collected = first.items
        if first.hasMore == true, !first.items.isEmpty {
            if let total = first.total {
                let last = min(200, (total + first.items.count - 1) / first.items.count)
                collected += try await fetchChapterPages(path: path, pages: Array(2...max(2, last)))
            } else {
                var page = 2
                while page <= 200 {
                    let response = try await fetchChapterPage(path: path, page: page)
                    collected += response.items
                    guard response.hasMore == true, !response.items.isEmpty else { break }
                    page += 1
                }
            }
        }
        var seen = Set<String>()
        let chapters: [Chapter] = collected
            .filter { seen.insert($0.path).inserted }
            .map { item in
                Chapter(
                    id: item.path,
                    title: item.title + ((item.extra ?? "").isEmpty ? "" : " – \(item.extra!)"),
                    chapterNumber: SiteClient.chapterNumber(item.title) ?? SiteClient.chapterNumber(item.slug ?? ""),
                    publishedAt: item.date.flatMap(Self.parseDate)
                )
            }
        return Array(chapters.reversed())
    }

    private func fetchChapterPage(path: String, page: Int) async throws -> ChapterPage {
        let pagePath = page == 1 ? "\(path)?tab=chapters" : "\(path)?tab=chapters&chapter_page=\(page)"
        let url = makeURL("/api/reader", query: [("resource", "chapters"), ("path", pagePath)])
        return try await http.decode(ChapterPage.self, from: url, headers: ["Accept": "application/json", "Referer": makeURL(path, query: []).absoluteString])
    }

    /// Six pages at a time, returned in page order. A page that fails is tried once more.
    private func fetchChapterPages(path: String, pages: [Int]) async throws -> [ChapterItem] {
        var waiting = pages[...]
        var results: [Int: [ChapterItem]] = [:]
        try await withThrowingTaskGroup(of: (Int, [ChapterItem]).self) { group in
            func startNext() {
                guard let page = waiting.popFirst() else { return }
                group.addTask {
                    do {
                        return (page, try await fetchChapterPage(path: path, page: page).items)
                    } catch let error where !(error is CancellationError) && error.verificationURL == nil {
                        try await Task.sleep(nanoseconds: 500_000_000)
                        return (page, try await fetchChapterPage(path: path, page: page).items)
                    }
                }
            }
            for _ in 0..<6 { startNext() }
            while let (page, items) = try await group.next() {
                results[page] = items
                startNext()
            }
        }
        return pages.flatMap { results[$0] ?? [] }
    }

    static func parseChapterList(html: String) throws -> [Chapter] {
        let document = try SwiftSoup.parse(html)
        var seen = Set<String>()
        let chapters = try document.select("article.chapter-item a[href]").array().compactMap { link -> Chapter? in
            let href = try link.attr("href")
            guard seen.insert(href).inserted else { return nil }
            let title = try link.select("strong").first()?.text() ?? link.text()
            let date = try link.select("time").attr("datetime")
            return Chapter(id: href, title: title, chapterNumber: SiteClient.chapterNumber(title), publishedAt: parseDate(date))
        }
        return chapters.reversed()
    }

    // MARK: Pages

    func chapterPages(chapterID: String) async throws -> [Page] {
        let html = try await fetchHTML(makeURL(chapterID, query: []))
        let pages = try Self.parsePages(html: html, baseURL: baseURL)
        if pages.isEmpty {
            throw RepositoryError.signInRequired(message: "ManhuaTop did not return any images for this chapter. It may only be shown to members.", url: makeURL(chapterID, query: []))
        }
        return pages
    }

    static func parsePages(html: String, baseURL: URL) throws -> [Page] {
        let document = try SwiftSoup.parse(html, baseURL.absoluteString)
        var images = try document.select(".reader-content figure.reader-image img, figure.reader-image img").array()
        if images.isEmpty {
            images = try document.select(".reader-content img").array()
        }
        var seen = Set<String>()
        let urls = images.compactMap(imageURL).filter { seen.insert($0.absoluteString).inserted }
        return urls.enumerated().map { Page(index: $0.offset, url: $0.element) }
    }

    // MARK: Helpers

    private func fetchHTML(_ url: URL) async throws -> String {
        let data = try await http.data(for: url, headers: ["Accept": "text/html,application/xhtml+xml"])
        return String(decoding: data, as: UTF8.self)
    }

    private func makeURL(_ path: String, query: [(String, String)]) -> URL {
        let strict = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        var queryParts: [String] = parts.count > 1 ? [String(parts[1])] : []
        queryParts += query.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: strict) ?? $0.1)" }
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        var string = base + String(parts.first ?? "")
        if !queryParts.isEmpty { string += "?" + queryParts.joined(separator: "&") }
        return URL(string: string) ?? baseURL
    }

    /// "/manhua/solo-leveling/" from an absolute or relative link; nil for chapter links.
    static func mangaPath(_ href: String) -> String? {
        let path = URL(string: href)?.path ?? href
        let parts = path.split(separator: "/")
        guard parts.count >= 2, parts[0] == "manhua" else { return nil }
        return "/manhua/\(parts[1])/"
    }

    static func imageURL(_ image: Element) -> URL? {
        for attribute in ["src", "data-src", "data-lazy-src"] {
            if let value = try? image.attr(attribute), value.hasPrefix("http"), let url = URL(string: value) {
                return url
            }
        }
        if let srcset = try? image.attr("srcset"),
           let first = srcset.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }).last?.split(separator: " ").first {
            return URL(string: String(first))
        }
        return nil
    }

    static func chapterNumber(_ text: String) -> String? {
        guard let range = text.range(of: #"\d+(?:[.\-]\d+)?"#, options: .regularExpression) else { return nil }
        // Arabic, full-width and other digits count too.
        return String(text[range].map { character -> Character in character == "-" ? "." : character.wholeNumberValue.flatMap { "\($0)".first } ?? character })
    }

    static func parseDate(_ value: String) -> Date? {
        guard !value.isEmpty else { return nil }
        return isoPlain.date(from: value) ?? isoFractional.date(from: value)
    }

    // Made once: a new formatter for every chapter is slow on titles with thousands of them.
    private static let isoPlain = ISO8601DateFormatter()
    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

private struct ChapterPage: Decodable {
    let items: [ChapterItem]
    let hasMore: Bool?
    let total: Int?
}

private struct ChapterItem: Decodable {
    let id: String?
    let slug: String?
    let title: String
    let extra: String?
    let date: String?
    let path: String
}
