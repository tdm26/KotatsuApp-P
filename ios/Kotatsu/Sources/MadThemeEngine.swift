import Foundation
import SwiftSoup

// Port of Android's MadthemeParser (MangaBuddy-style sites).
// Site options: `selectDesc`, `listUrl`, `pagesCdn` (image host that replaces the site's own),
// and `madthemeVariant` = "jinx" (chapter list by book id) or "kaliscan" (different list and details layout).
extension WordPressRepository {

    private var madVariant: String? { site.options["madthemeVariant"] }

    func madthemeList(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter = MangaFilter()) async throws -> [Manga] {
        let sort: String
        switch order {
        case .popular: sort = "views"
        case .updated: sort = "updated_at"
        case .newest: sort = "created_at"
        case .alphabetical: sort = "name"
        }
        var list = madVariant == "kaliscan" ? "search" : (site.listUrl ?? "search/")
        if list.hasPrefix("/") { list.removeFirst() }
        var items: [(String, String)] = [("page", String(page + 1))]
        if !query.isEmpty { items.append(("q", query)) }
        items.append(("sort", sort))
        let statusValue: String? = filter.status == .ongoing ? "ongoing" : filter.status == .completed ? "completed" : nil
        if madVariant == "kaliscan" {
            items += filter.tags.sorted().map { ("include[]", $0) }
            items += [("include_mode", "and"), ("bookmark", "off"), ("status", statusValue ?? "all")]
        } else {
            items += filter.tags.sorted().map { ("genre[]", $0) }
            if let statusValue { items.append(("status", statusValue)) }
        }
        let html = try await getHTML(url(path: "/" + list, query: items))
        return try parseMadthemeList(SwiftSoup.parse(html, baseURL.absoluteString))
    }

    func madthemeFilterOptions() async throws -> FilterOptions {
        var list = madVariant == "kaliscan" ? "search" : (site.listUrl ?? "search/")
        if list.hasPrefix("/") { list.removeFirst() }
        let document = try SwiftSoup.parse(try await getHTML(url(path: "/" + list)), baseURL.absoluteString)
        return FilterOptions(tags: try Self.madthemeTags(document), statuses: [.ongoing, .completed])
    }

    static func madthemeTags(_ document: Document) throws -> [FilterTag] {
        var seen = Set<String>()
        return try document.select("div.genres .checkbox, .checkbox-group.genres .checkbox-wrapper").array().compactMap { box -> FilterTag? in
            guard let value = try box.select("input").first()?.attr("value"), !value.isEmpty, seen.insert(value).inserted else { return nil }
            let label = try box.select("span.radio__label, .radio__label").first()?.text()
            return FilterTag(key: value, title: label ?? value)
        }
    }

    func parseMadthemeList(_ document: Document) throws -> [Manga] {
        var cards = try document.select("div.book-item").array()
        if cards.isEmpty { cards = try document.select(".book-detailed-item").array() }
        return uniqueManga(cards.compactMap { card -> Manga? in
            guard let link = try? card.select("a[href]").first(), let path = relativePath(try? link.attr("href")) else { return nil }
            let metaTitle: String? = try? card.select("div.meta div.title, .title").first()?.text()
            let linkTitle: String? = try? link.attr("title")
            let title = [metaTitle, linkTitle].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            let image: Element? = try? card.select("img").first()
            return makeManga(path: path, title: title ?? "Untitled", cover: image.flatMap(Self.imageURL))
        })
    }

    func parseMadthemeDetails(_ document: Document, path: String) throws -> Manga {
        let kaliscan = madVariant == "kaliscan"
        let title = try document.select(".detail h1, div.name h1, h1").first()?.text() ?? ""
        let description = try document.select(site.selectDesc ?? (kaliscan ? ".summary .content, .summary .content ~ p" : "div.section-body.summary p.content")).text()
        let tags = try document.select(kaliscan ? ".detail .meta > p > strong:contains(Genres) ~ a" : "div.detail p:contains(Genres) a").array()
            .compactMap { try? $0.text().trimmingCharacters(in: CharacterSet(charactersIn: ", ")) }
        let status = try document.select(kaliscan ? ".detail .meta > p > strong:contains(Status) ~ a" : "div.detail p:contains(Status) span").first()?.text()
        let authors = try document.select("div.detail p:contains(Authors) a, .detail .meta > p > strong:contains(Authors) ~ a").array()
            .compactMap { try? $0.text().trimmingCharacters(in: CharacterSet(charactersIn: ", ")) }
        let coverImage: Element? = try document.select("#cover img, div.img-cover img").first()
        let ogImage = try document.select("meta[property=og:image]").attr("content")
        let cover = coverImage.flatMap(Self.imageURL) ?? URL(string: ogImage)
        let warning = try document.getElementById("adt-warning")
        let adult = site.isAdult || warning != nil
        return Manga(
            id: path, sourceID: site.id, title: title, description: description, coverURL: cover,
            contentRating: adult ? .pornographic : Self.rating(for: tags),
            webURL: URL(string: path, relativeTo: baseURL)?.absoluteURL,
            tags: unique(tags), authors: unique(authors), status: status?.capitalized
        )
    }

    func madthemeChapters(document: Document) async throws -> [Chapter] {
        let listDocument: Document
        switch madVariant {
        case "kaliscan":
            listDocument = document
        case "jinx":
            let script = try document.select("script").array().map { $0.data() }.first { $0.contains("bookId") } ?? ""
            guard let id = script.between("bookId = ", ";")?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) else { return [] }
            let html = try await getHTML(url(path: "/service/backend/chaplist/", query: [("manga_id", id)]))
            listDocument = try SwiftSoup.parse(html, baseURL.absoluteString)
        default:
            let script = try document.select("script").array().map { $0.data() }.first { $0.contains("bookSlug") } ?? ""
            guard let slug = script.between("bookSlug = \"", "\";") else { return [] }
            let html = try await getHTML(url(path: "/api/manga/\(slug)/chapters", query: [("source", "detail")]))
            listDocument = try SwiftSoup.parse(html, baseURL.absoluteString)
        }
        return try parseMadthemeChapters(listDocument)
    }

    func parseMadthemeChapters(_ document: Document) throws -> [Chapter] {
        var seen = Set<String>()
        let items = try document.select("ul#chapter-list li, #chapter-list > li, #chapter-list-inner .chapter-list > li").array()
        let chapters = try items.compactMap { item -> Chapter? in
            guard let link = try item.select("a[href]").first(), let path = relativePath(try link.attr("href")),
                  seen.insert(path).inserted else { return nil }
            let title = try item.select(".chapter-title").first()?.text() ?? link.text()
            let date = try item.select(".chapter-update").first()?.text()
            return Chapter(
                id: path, title: title, chapterNumber: ManhuaTopRepository.chapterNumber(title),
                publishedAt: WordPressDates.parse(Self.stripOrdinals(date), pattern: site.datePattern ?? "MMM dd, yyyy", language: site.language)
            )
        }
        return chapters.reversed()
    }

    /// "Jan 3rd, 2024" -> "Jan 3, 2024".
    static func stripOrdinals(_ text: String?) -> String? {
        text?.replacingOccurrences(of: #"(\d)(st|nd|rd|th)\b"#, with: "$1", options: .regularExpression)
    }

    func madthemePageURLs(_ document: Document) throws -> [URL] {
        var raw: [String] = []
        if site.options["pagesCdn"] == nil {
            raw += try document.select("div#chapter-images img").array().compactMap { Self.imageURL($0)?.absoluteString }
        }
        for script in try document.select("script").array() {
            let data = try script.html()
            if let range = data.range(of: #"chapImages\s*=\s*['"][^'"]*['"]"#, options: .regularExpression) {
                let assignment = String(data[range])
                let value = assignment.drop { $0 != "'" && $0 != "\"" }.dropFirst().dropLast()
                raw += value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                break
            }
        }
        let urls = raw.compactMap { item -> URL? in
            if let cdn = site.options["pagesCdn"] {
                let tail = item.components(separatedBy: "/manga").dropFirst().joined(separator: "/manga")
                return URL(string: "https://\(cdn)/manga\(tail)")
            }
            return URL(string: item, relativeTo: baseURL)?.absoluteURL
        }
        return uniqueURLs(urls)
    }
}
