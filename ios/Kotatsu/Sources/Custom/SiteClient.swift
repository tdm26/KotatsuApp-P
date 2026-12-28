import Foundation
import SwiftSoup

/// Shared plumbing for hand-ported Android parsers that don't belong to a theme family.
struct SiteClient: Sendable {
    let baseURL: URL
    let http: SourceHTTP

    init(domain: String, name: String, session: URLSession = .shared) {
        self.init(baseURL: URL(string: "https://\(domain)")!, name: name, session: session)
    }

    init(baseURL: URL, name: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        http = SourceHTTP(session: session, sourceName: name)
    }

    var host: String { baseURL.host ?? "" }
    var referer: [String: String] { ["Referer": baseURL.absoluteString + "/"] }

    func url(_ path: String, _ query: [(String, String)] = []) -> URL {
        if let absolute = URL(string: path), absolute.scheme != nil { return absolute }
        var string = baseURL.absoluteString + (path.hasPrefix("/") ? path : "/" + path)
        if !query.isEmpty {
            string += (string.contains("?") ? "&" : "?") + query.map {
                "\($0.0)=\(Self.escaped($0.1))"
            }.joined(separator: "&")
        }
        return URL(string: string) ?? URL(string: string.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "") ?? baseURL
    }

    /// Text as it can stand in the query of an address.
    static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))) ?? text
    }

    func document(_ url: URL, headers: [String: String] = [:]) async throws -> Document {
        var all = ["Accept": "text/html,application/xhtml+xml"]
        all.merge(referer) { $1 }
        all.merge(headers) { $1 }
        let data = try await http.data(for: url, headers: all)
        return try SwiftSoup.parse(String(decoding: data, as: UTF8.self), url.absoluteString)
    }

    func json(_ url: URL, headers: [String: String] = [:]) async throws -> Any {
        var all = ["Accept": "application/json"]
        all.merge(referer) { $1 }
        all.merge(headers) { $1 }
        let data = try await http.data(for: url, headers: all)
        do {
            return try JSONSerialization.jsonObject(with: data)
        } catch {
            throw RepositoryError.decodingFailed
        }
    }

    func text(_ url: URL) async throws -> String {
        String(decoding: try await http.data(for: url, headers: referer), as: UTF8.self)
    }

    /// Site-relative path ("/series/x") for a link, or nil for anchors and scripts.
    func relativePath(_ href: String?) -> String? {
        guard let href, !href.isEmpty, !href.hasPrefix("#"), !href.hasPrefix("javascript") else { return nil }
        guard let url = URL(string: href.trimmingCharacters(in: .whitespaces), relativeTo: baseURL) else { return nil }
        var path = url.path.isEmpty ? "/" : url.path
        if href.hasSuffix("/") && !path.hasSuffix("/") { path += "/" }
        if let query = url.query, !query.isEmpty { path += "?" + query }
        return path
    }

    func absoluteURL(_ path: String) -> URL? {
        URL(string: path, relativeTo: baseURL)?.absoluteURL
    }

    static func imageURL(_ element: Element) -> URL? { WordPressRepository.imageURL(element) }

    static func texts(_ elements: Elements) -> [String] {
        var seen = Set<String>()
        return elements.array().compactMap { try? $0.text().trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func uniqueManga(_ items: [Manga]) -> [Manga] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    static func pages(_ urls: [URL], headers: [String: String]) -> [Page] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0.absoluteString).inserted }
            .enumerated().map { Page(index: $0.offset, url: $0.element, headers: headers) }
    }

    /// The words for "chapter" the sites use, so that "Tome 3 Chapitre 12" isn't taken for chapter 3.
    private static let chapterWords = "chapter|chapitre|chap|ch|episode|épisode|episodio|episódio|ep|capítulo|capitulo|capitolo|cap|kapitel|rozdział|bölüm|bolum"
        + "|глава|розділ|эпизод|chương|chuong|bab|الفصل|فصل|บทที่|ตอนที่|ตอน"

    /// Chapter number from a label, preferring the number after "Chapter"/"Ch." ("Group 2 Chapter 386" -> "386") or before "話".
    static func chapterNumber(_ text: String) -> String? {
        let number = #"\d+(?:[.\-]\d+)?"#
        for pattern in [#"(?i)(?:\#(chapterWords))[.:#\s\-]*\#(number)"#, #"\#(number)\s*[話话章回화]"#] {
            if let range = text.range(of: pattern, options: .regularExpression) {
                return ManhuaTopRepository.chapterNumber(String(text[range]))
            }
        }
        return ManhuaTopRepository.chapterNumber(text)
    }

    static func currentPolicy(_ override: ContentPolicy?) -> ContentPolicy {
        override ?? ContentFilterMode.current(.standard).policy
    }
}
