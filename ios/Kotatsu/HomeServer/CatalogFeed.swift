import Foundation

/// One page of an OPDS catalog: the Atom feed that Kavita, Ubooquity, Calibre and others offer to reading apps.
final class CatalogFeed: NSObject, XMLParserDelegate {
    struct Link: Equatable {
        var rel = "", type = "", href = ""
        /// Only for links that hand out single pages.
        var pageCount = 0
        var lastRead = 0
    }

    struct Entry {
        var title = "", summary = ""
        var authors: [String] = []
        var links: [Link] = []

        /// Hands out the pages one by one.
        var stream: Link? {
            links.first { $0.rel.hasSuffix("opds-pse/stream") && $0.pageCount > 0 && $0.href.contains("{pageNumber}") }
        }
        /// Another page of the catalog.
        var folder: Link? {
            guard stream == nil, file == nil else { return nil }
            let others: Set<String> = ["alternate", "related", "self", "start", "up"]
            return links.first { $0.type.contains("application/atom+xml") && !$0.type.contains("type=entry") && !others.contains($0.rel) }
        }
        /// A whole comic to download, with the ending its file gets.
        var file: (link: Link, ending: String)? {
            for link in links where link.rel.hasPrefix("http://opds-spec.org/acquisition") {
                let type = link.type.lowercased()
                if type.contains("comicbook+zip") || type.contains("x-cbz") { return (link, "cbz") }
                if type.contains("application/zip") { return (link, "zip") }
                if ["x-cbr", "comicbook-rar", "x-rar", "vnd.rar"].contains(where: { type.contains($0) }) { return (link, "cbr") }
                if ["x-cb7", "x-7z"].contains(where: { type.contains($0) }) { return (link, "cb7") }
                if type.contains("application/pdf") { return (link, "pdf") }
                if type.contains("epub+zip") { return (link, "epub") }
            }
            return nil
        }
        var cover: Link? {
            links.first { $0.rel == "http://opds-spec.org/image" } ?? links.first { $0.rel.hasPrefix("http://opds-spec.org/image") }
        }
    }

    private(set) var title = ""
    private(set) var links: [Link] = []
    private(set) var entries: [Entry] = []

    private var root: String?
    private var entry: Entry?
    private var isInAuthor = false
    private var captured: String?
    private var text = ""

    init?(_ data: Data) {
        super.init()
        let parser = XMLParser(data: data)
        parser.delegate = self
        guard parser.parse(), root == "feed" else { return nil }
    }

    var next: String? { links.first { $0.rel == "next" }?.href }
    var search: Link? { links.first { $0.rel == "search" } }

    private static func plain(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        let name = Self.plain(elementName)
        if root == nil { root = name }
        guard captured == nil else { return }
        switch name {
        case "entry": entry = Entry()
        case "author": isInAuthor = true
        case "link":
            var link = Link(rel: attributes["rel"] ?? "", type: attributes["type"] ?? "", href: attributes["href"] ?? "")
            for (key, value) in attributes where !key.hasPrefix("thr:") {
                if key.hasSuffix(":count") { link.pageCount = Int(value) ?? 0 }
                if key.hasSuffix(":lastRead") { link.lastRead = Int(value) ?? 0 }
            }
            if entry != nil { entry?.links.append(link) } else { links.append(link) }
        case "title", "summary", "content", "name":
            captured = elementName
            text = ""
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if captured != nil { text += string }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if captured != nil { text += String(decoding: CDATABlock, as: UTF8.self) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if let captured {
            guard captured == elementName else { return }
            self.captured = nil
            let value = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            switch Self.plain(elementName) {
            case "title" where entry != nil: entry?.title = value
            case "title": title = value
            case "name" where isInAuthor && !value.isEmpty: entry?.authors.append(value)
            case "summary", "content": if entry?.summary.isEmpty == true { entry?.summary = value }
            default: break
            }
            return
        }
        switch Self.plain(elementName) {
        case "author": isInAuthor = false
        case "entry":
            if let entry { entries.append(entry) }
            entry = nil
        default: break
        }
    }

    /// The address to search at, from a search description.
    static func searchTemplate(_ data: Data) -> String? {
        final class Reader: NSObject, XMLParserDelegate {
            var found: [(type: String, template: String)] = []
            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
                guard CatalogFeed.plain(elementName) == "Url", let template = attributes["template"], template.contains("{searchTerms") else { return }
                found.append((attributes["type"] ?? "", template))
            }
        }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        return (reader.found.first { $0.type.contains("atom+xml") } ?? reader.found.first)?.template
    }
}
