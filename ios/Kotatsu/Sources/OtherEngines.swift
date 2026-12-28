import Foundation
import SwiftSoup

// Ports of Android's ZeistMangaParser (Blogger), OneMangaParser and KeyoappParser.
extension WordPressRepository {

    // MARK: ZeistManga (Blogger JSON feeds)

    private var zeistCategory: String { site.mangaCategory ?? "Series" }

    func zeistList(query: String, page: Int) async throws -> [Manga] {
        let pageSize = 20
        var items: [(String, String)] = [
            ("alt", "json"), ("orderby", "published"),
            ("max-results", String(pageSize + 1)), ("start-index", String(pageSize * page + 1))
        ]
        if !query.isEmpty { items.append(("q", "label:\(zeistCategory) \(query)")) }
        let feedURL = url(path: "/feeds/posts/default/-/" + (zeistCategory.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? zeistCategory), query: items)
        let data = try await http.data(for: feedURL, headers: ["Accept": "application/json"])
        return Self.parseZeistFeed(data, baseURL: baseURL).map { entry in
            var manga = makeManga(path: relativePath(entry.href) ?? entry.href, title: entry.title, cover: entry.cover)
            manga.webURL = URL(string: entry.href)
            return manga
        }
    }

    struct ZeistEntry {
        let title: String
        let href: String
        let cover: URL?
        let published: Date?
    }

    static func parseZeistFeed(_ data: Data, baseURL: URL) -> [ZeistEntry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let feed = root["feed"] as? [String: Any],
              let entries = feed["entry"] as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let title = (entry["title"] as? [String: Any])?["$t"] as? String,
                  let links = entry["link"] as? [[String: Any]],
                  let href = links.first(where: { $0["rel"] as? String == "alternate" })?["href"] as? String else { return nil }
            var cover: URL?
            if let thumb = (entry["media$thumbnail"] as? [String: Any])?["url"] as? String {
                // Ask Blogger for a 600px image instead of the tiny thumbnail.
                var large = thumb
                for (pattern, replacement) in [(#"/s\d+[^/]*-c(-rw)?/"#, "/w600/"), (#"=s\d+[^=]*-c(-rw)?$"#, "=w600")] {
                    large = large.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
                }
                cover = URL(string: large)
            } else if let content = (entry["content"] as? [String: Any])?["$t"] as? String,
                      let image = try? SwiftSoup.parse(content).select("img").first() {
                cover = imageURL(image)
            }
            let publishedText = (entry["published"] as? [String: Any])?["$t"] as? String
            let published = publishedText.flatMap { ISO8601DateFormatter().date(from: $0) ?? WordPressDates.parse(String($0.prefix(10)), pattern: "yyyy-MM-dd", language: "en") }
            return ZeistEntry(title: title, href: href, cover: cover, published: published)
        }
    }

    func parseZeistDetails(_ document: Document, path: String) throws -> Manga {
        let title = try document.select("h1").first()?.text() ?? document.select("meta[property=og:title]").attr("content")
        var description = ""
        for selector in ["#synopsis", "#Sinopse", "#sinopas", ".sinopsis", ".sinopas"] {
            if let text = try document.select(selector).first()?.text(), !text.isEmpty { description = text; break }
        }
        let tags = try document.select(site.selectTags ?? "article div.mt-15 a, .info-genre a, dl:contains(Genre) dd a").array().compactMap { try? $0.text() }
        var status: String?
        for selector in ["div.y6x11p:contains(Status) .dt", "div.y6x11p:contains(Estado) .dt", "ul.infonime li:contains(Status) span", "span.status-novel", "span[data-status]"] {
            if let text = try document.select(selector).first()?.text(), !text.isEmpty { status = text; break }
        }
        var author: String?
        for selector in ["div.y6x11p:contains(Author) .dt", "dl:contains(Author) dd", "div.y6x11p:contains(Autor) .dt", "ul.infonime li:contains(Author) span"] {
            if let text = try document.select(selector).first()?.text(), !text.isEmpty { author = text; break }
        }
        let cover = URL(string: try document.select("meta[property=og:image]").attr("content"))
        return Manga(
            id: path, sourceID: site.id, title: title, description: description, coverURL: cover,
            contentRating: site.isAdult ? .pornographic : Self.rating(for: tags),
            webURL: URL(string: path, relativeTo: baseURL)?.absoluteURL,
            tags: unique(tags), authors: author.map { [$0] } ?? [], status: status?.capitalized
        )
    }

    /// Finds the Blogger label that holds the chapter posts, using the same places Android checks.
    static func zeistChapterLabel(_ document: Document) throws -> String? {
        if let src = try document.select("#myUL script[src]").first()?.attr("src"), let range = src.range(of: "/-/") {
            let tail = src[range.upperBound...].split(separator: "?").first.map(String.init) ?? ""
            return tail.removingPercentEncoding ?? tail
        }
        for selector in ["#latest > script", "#clwd > script"] {
            if let script = try document.select(selector).first()?.data() {
                for pattern in [#"label\s*=\s*'([^']+)'"#, #"clwd\.run\('([^']+)'"#] {
                    if let match = script.range(of: pattern, options: .regularExpression) {
                        let found = String(script[match])
                        return found.between("'", "'")
                    }
                }
            }
        }
        if let title = try document.select("#chapterlist").first()?.attr("data-post-title"), !title.isEmpty {
            return title
        }
        for script in try document.select("script").array() where script.data().contains("var label_chapter") {
            return script.data().between("label_chapter = \"", "\"")
        }
        return nil
    }

    func zeistChapters(document: Document, path: String) async throws -> [Chapter] {
        guard let label = try Self.zeistChapterLabel(document) else { return [] }
        let encoded = label.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? label
        let feedURL = url(path: "/feeds/posts/default/-/" + encoded, query: [("alt", "json"), ("orderby", "published"), ("max-results", "9999")])
        let data = try await http.data(for: feedURL, headers: ["Accept": "application/json"])
        let mangaSlug = path.split(separator: "/").last.map(String.init) ?? path
        return Self.parseZeistFeed(data, baseURL: baseURL)
            .reversed()
            .compactMap { entry -> Chapter? in
                guard let chapterPath = relativePath(entry.href) else { return nil }
                if chapterPath.split(separator: "/").last.map(String.init) == mangaSlug { return nil }
                return Chapter(id: chapterPath, title: entry.title, chapterNumber: ManhuaTopRepository.chapterNumber(entry.title), publishedAt: entry.published)
            }
    }

    func zeistPageURLs(_ document: Document) throws -> [URL] {
        for script in try document.select("script").array() {
            let data = script.data()
            if data.contains("chapterImage =") || data.contains("chapterImage=") {
                let list = data.between("[", "]") ?? ""
                let urls = list.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\"", with: "")
                    .split(separator: ",").compactMap { URL(string: String($0)) }
                if !urls.isEmpty { return uniqueURLs(urls) }
            }
            if let list = data.between("config['chapterImage'] = [", "]") {
                let urls = list.components(separatedBy: "\"").compactMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }.filter { $0.scheme != nil }
                if !urls.isEmpty { return uniqueURLs(urls) }
            }
            if data.contains("const content = ") {
                let content = data.between("`", "`;") ?? ""
                let urls = content.components(separatedBy: "src=\"").dropFirst().compactMap { URL(string: $0.components(separatedBy: "\"").first ?? "") }
                if !urls.isEmpty { return uniqueURLs(urls) }
            }
        }
        let selector = site.selectPage ?? "div.check-box img, article#reader .separator img, article.container .separator img, #readarea img, #reader img, #readerarea img"
        return uniqueURLs(try document.select(selector).array().compactMap(Self.imageURL))
    }

    // MARK: OneManga (one series per site)

    func oneMangaList(query: String) async throws -> [Manga] {
        let html = try await getHTML(url(path: "/"))
        let document = try SwiftSoup.parse(html, baseURL.absoluteString)
        var manga = try parseOneMangaDetails(document, path: "/")
        if manga.title.isEmpty { manga = makeManga(path: "/", title: site.name, cover: manga.coverURL) }
        if !query.isEmpty && !manga.title.localizedCaseInsensitiveContains(query) && !site.name.localizedCaseInsensitiveContains(query) {
            return []
        }
        return [manga]
    }

    func parseOneMangaDetails(_ document: Document, path: String) throws -> Manga {
        let title = try document.select("ul.elementor-nav-menu li a").first()?.text() ?? site.name
        let cover = try document.select("div.elementor-widget-container img").first().flatMap(Self.imageURL)
        let description = try document.select("div.elementor-widget-text-editor ul li").last()?.text() ?? ""
        return Manga(
            id: path, sourceID: site.id, title: title.isEmpty ? site.name : title, description: description,
            coverURL: cover, contentRating: defaultRating, webURL: baseURL
        )
    }

    func parseOneMangaChapters(_ document: Document) throws -> [Chapter] {
        var seen = Set<String>()
        let chapters = try document.select("#All_chapters ul li a").array().compactMap { link -> Chapter? in
            guard let path = relativePath(try link.attr("href")), seen.insert(path).inserted else { return nil }
            let title = try link.text()
            return Chapter(id: path, title: title, chapterNumber: ManhuaTopRepository.chapterNumber(title))
        }
        return chapters.reversed()
    }

    func oneMangaPageURLs(_ document: Document) throws -> [URL] {
        uniqueURLs(try document.select("div.elementor-widget-container img").array().compactMap(Self.imageURL))
    }

    // MARK: Keyoapp

    func keyoappList(query: String, order: MangaSortOrder) async throws -> [Manga] {
        let path = order == .updated ? "/latest" : "/series"
        let html = try await getHTML(url(path: path))
        let all = try parseKeyoappList(SwiftSoup.parse(html, baseURL.absoluteString))
        guard !query.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    func parseKeyoappList(_ document: Document) throws -> [Manga] {
        var cards = try document.select("#searched_series_page button").array()
        if cards.isEmpty { cards = try document.select("div.grid > div.group").array() }
        return uniqueManga(cards.compactMap { card -> Manga? in
            guard let link = try? card.select("a[href]").first(), let path = relativePath(try? link.attr("href")) else { return nil }
            let heading: String? = try? card.select("h3").first()?.text()
            let linkTitle: String? = try? link.attr("title")
            let style: String? = try? card.select("a div.bg-cover").first()?.attr("style")
            return makeManga(path: path, title: heading ?? linkTitle ?? "Untitled", cover: style.flatMap(Self.cssBackgroundURL))
        })
    }

    static func cssBackgroundURL(_ style: String) -> URL? {
        guard let start = style.range(of: "url(")?.upperBound,
              let end = style.range(of: ")", range: start..<style.endIndex)?.lowerBound else { return nil }
        let raw = style[start..<end].trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
        return URL(string: raw)
    }

    func parseKeyoappDetails(_ document: Document, path: String) throws -> Manga {
        let title = try document.select("h1").first()?.text() ?? ""
        let description = try document.select(site.selectDesc ?? "div.grid > div.overflow-hidden > p").first()?.text() ?? ""
        let tags = try document.select(site.selectTag ?? "div.grid:has(h1) > div > a").array().compactMap { try? $0.text() }
        let status = try document.select(site.selectState ?? "div[alt=Status]").first()?.text()
        let author = try document.select(site.selectAuthor ?? "div[alt=Author]").first()?.text()
        let style: String? = try document.select("div.bg-cover").first()?.attr("style")
        let cover = try style.flatMap(Self.cssBackgroundURL) ?? URL(string: document.select("meta[property=og:image]").attr("content"))
        return Manga(
            id: path, sourceID: site.id, title: title, description: description, coverURL: cover,
            contentRating: site.isAdult ? .pornographic : Self.rating(for: tags),
            webURL: URL(string: path, relativeTo: baseURL)?.absoluteURL,
            tags: unique(tags), authors: author.map { [$0] } ?? [], status: status?.capitalized
        )
    }

    func parseKeyoappChapters(_ document: Document) throws -> [Chapter] {
        var seen = Set<String>()
        let links = try document.select(site.selectChapter ?? "#chapters > a").array()
        let chapters = try links.compactMap { link -> Chapter? in
            if (try link.text()).contains("Upcoming") { return nil }
            guard let path = relativePath(try link.attr("href")), seen.insert(path).inserted else { return nil }
            let title = try link.select("span.truncate").first()?.text() ?? link.text()
            let date: String? = try link.select("div.text-xs.w-fit").last()?.text()
            return Chapter(
                id: path, title: title, chapterNumber: ManhuaTopRepository.chapterNumber(title),
                publishedAt: WordPressDates.parse(date, pattern: site.datePattern ?? "MMM d, yyyy", language: site.language)
            )
        }
        return chapters.reversed()
    }

    func keyoappPageURLs(_ document: Document) throws -> [URL] {
        let images = try document.select(site.selectPage ?? "#pages > img").array()
        var cdnHost: String?
        for script in try document.select("script").array() {
            let data = script.data()
            if let match = data.range(of: #"realUrl\s*=\s*`[^`]+//[^/`]+"#, options: .regularExpression) {
                cdnHost = String(data[match]).components(separatedBy: "//").last
                break
            }
        }
        if let cdnHost {
            let uids = images.compactMap { try? $0.attr("uid") }.filter { !$0.isEmpty }
            let urls = uids.compactMap { URL(string: "https://\(cdnHost)/uploads/\($0)") }
            if !urls.isEmpty { return uniqueURLs(urls) }
        }
        return uniqueURLs(images.compactMap(Self.imageURL))
    }
}
