import Foundation
import SwiftSoup

/// Reads sites that run the Madara plugin with a theme of their own. The page layout is unknown there, but the
/// addresses still follow the plugin: "/manga/<title>/", "/manga/<title>/<chapter>/" and pages of one chapter
/// that sit together in one folder. Only used when the usual Madara layout isn't found.
struct AnyThemeParser {
    let repository: WordPressRepository

    private func parts(_ path: String) -> [String] {
        (path.split(separator: "?").first.map(String.init) ?? path).split(separator: "/").map(String.init)
    }

    /// First part of title addresses, "manga" on most sites.
    private var section: String {
        parts(repository.site.listUrl ?? "manga").first ?? "manga"
    }

    /// Titles with a cover. With a search text, only titles that hold one of its words count,
    /// because "popular now" boxes look the same as results.
    func titles(_ document: Document, query: String = "") throws -> [Manga] {
        var order: [String] = []
        var names: [String: String] = [:]
        var covers: [String: URL] = [:]
        for link in try document.select("a[href*=/\(section)/]").array() {
            guard let path = repository.relativePath(try link.attr("href")) else { continue }
            let pieces = parts(path)
            guard pieces.count == 2, pieces[0] == section, !["page", "feed"].contains(pieces[1]) else { continue }
            let key = "/" + pieces.joined(separator: "/") + "/"
            if !order.contains(key) { order.append(key) }
            let image = try link.select("img").first()
            if covers[key] == nil, let image { covers[key] = WordPressRepository.imageURL(image) }
            let heading = try link.select("h1, h2, h3, h4, h5").first()?.text()
            let candidates = [heading, try link.attr("title"), link.ownText(), try image?.attr("alt")]
            let name = candidates.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { $0.count > 1 }
            if names[key] == nil, let name { names[key] = name }
        }
        let words = query.lowercased().split(separator: " ").map(String.init)
        return order.compactMap { key -> Manga? in
            guard let name = names[key], let cover = covers[key] else { return nil }
            if !words.isEmpty, !words.contains(where: { name.lowercased().contains($0) }) { return nil }
            return repository.makeManga(path: key, title: name, cover: cover)
        }
    }

    /// Links one level below the title's own address, oldest first.
    func chapters(_ document: Document, path: String) throws -> [Chapter] {
        let title = parts(path)
        guard !title.isEmpty else { return [] }
        var seen = Set<String>()
        let found = try document.select("a[href]").array().compactMap { link -> Chapter? in
            guard let href = repository.relativePath(try link.attr("href")), !href.contains("?") else { return nil }
            let pieces = parts(href)
            guard pieces.count == title.count + 1, Array(pieces.prefix(title.count)) == title,
                  !["ajax", "feed", "page"].contains(pieces[title.count]),
                  pieces[title.count].contains(where: \.isNumber), seen.insert(href).inserted else { return nil }
            // The address names the chapter without the dates and badges that sit inside the link.
            let slug = pieces[title.count].replacingOccurrences(of: "-", with: " ").capitalized
            let name = slug.contains(where: \.isLetter) ? slug : "Chapter " + slug
            return Chapter(id: href, title: name, chapterNumber: Self.number(inSlug: pieces[title.count]), publishedAt: nil)
        }
        let numbers = found.compactMap { $0.chapterNumber.flatMap(Double.init) }
        guard let first = numbers.first, let last = numbers.last, first > last else { return found }
        return found.reversed()
    }

    /// "capitulo-12-5" is chapter 12.5, "chapter-242-fim" is 242.
    static func number(inSlug slug: String) -> String? {
        guard let range = slug.range(of: #"\d+(?:[.\-]\d+(?!\d))?"#, options: .regularExpression) else { return nil }
        return slug[range].replacingOccurrences(of: "-", with: ".")
    }

    /// The biggest group of images from one folder: covers, icons and ads come from other folders.
    func pages(_ document: Document) throws -> [URL] {
        var groups: [String: [URL]] = [:]
        for image in try document.select("img").array() {
            guard let url = WordPressRepository.imageURL(image) else { continue }
            groups[url.deletingLastPathComponent().absoluteString, default: []].append(url)
        }
        let unique = groups.mapValues(repository.uniqueURLs)
        // A chapter folder made by the plugin wins over any other, so a wall of covers is never shown as pages.
        let plugin = unique.filter { $0.key.localizedCaseInsensitiveContains("wp-manga") }
        let best = (plugin.isEmpty ? unique : plugin).max { $0.value.count < $1.value.count }?.value ?? []
        return best.count >= (plugin.isEmpty ? 4 : 1) ? best : []
    }
}
