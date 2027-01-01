import Foundation
import SwiftSoup

/// A comic sold or saved as an EPUB: a zip whose pages are small web pages with one picture each.
struct EpubComic {
    static let fileExtension = "epub"

    let title: String?
    let authors: [String]
    let summary: String
    /// The pictures in reading order.
    let images: [ZipEntry]
    /// The book's table of contents, by the picture each entry starts at.
    let contents: [ComicContents.Entry]
    let isRightToLeft: Bool

    static func isEpub(_ fileName: String) -> Bool { (fileName as NSString).pathExtension.lowercased() == fileExtension }

    init(_ reader: ZipReader) throws {
        let problem = RepositoryError.unavailable("This EPUB could not be opened.")
        guard let container = try Self.xml("META-INF/container.xml", in: reader),
              let packagePath = try container.getElementsByTag("rootfile").first()?.attr("full-path"),
              let package = try Self.xml(packagePath, in: reader) else { throw problem }

        var files: [String: String] = [:]
        var contentsFile: String?
        for item in try package.getElementsByTag("item").array() {
            files[try item.attr("id")] = Self.path(try item.attr("href"), from: packagePath)
            // EPUB 3 has a page with a list of links, older books have an NCX file.
            let isPage = try item.attr("properties").split(separator: " ").contains("nav")
            let isOlder = try item.attr("media-type") == "application/x-dtbncx+xml"
            if isPage || isOlder && contentsFile == nil { contentsFile = files[try item.attr("id")] }
        }
        let spine = try package.getElementsByTag("itemref").array().compactMap { files[try $0.attr("idref")] }
        var found: [ZipEntry] = [], seen = Set<String>(), words = 0, starts: [String: Int] = [:]
        for page in spine {
            guard let document = try Self.xml(page, in: reader) else { continue }
            if starts[page] == nil { starts[page] = found.count }
            words += try document.getElementsByTag("body").text().split(separator: " ").count
            // Drawn pages use <image xlink:href="…"> inside an SVG.
            for element in try document.select("img, image").array() {
                let link = try ["src", "xlink:href", "href"].map { try element.attr($0) }.first { !$0.isEmpty } ?? ""
                let name = Self.path(link, from: page)
                if LocalRepository.isImage(name), let entry = reader.entry(named: name), seen.insert(name).inserted { found.append(entry) }
            }
        }
        guard !found.isEmpty, words < max(200, found.count * 60) else {
            throw RepositoryError.unavailable("This EPUB is a text book. Only comics made of pictures can be opened.")
        }
        images = found
        isRightToLeft = try package.getElementsByTag("spine").first()?.attr("page-progression-direction") == "rtl"
        contents = try contentsFile.map { try Self.contents(of: $0, starts: starts, in: reader) } ?? []
        title = try package.getElementsByTag("dc:title").first()?.text()
        authors = try package.getElementsByTag("dc:creator").array().map { try $0.text() }.filter { !$0.isEmpty }
        summary = try SwiftSoup.parse(package.getElementsByTag("dc:description").first()?.text() ?? "").text()
    }

    private static func contents(of file: String, starts: [String: Int], in reader: ZipReader) throws -> [ComicContents.Entry] {
        guard let document = try xml(file, in: reader) else { return [] }
        let lists = try document.getElementsByTag("nav").array()
        let list = try lists.first { try $0.attr("epub:type") == "toc" } ?? lists.first
        let links = try list?.getElementsByTag("a").array().map { (title: try $0.text(), link: try $0.attr("href")) }
            ?? document.getAllElements().array().filter { $0.tagName().lowercased() == "navpoint" }.map { point in
                (title: try point.getElementsByTag("text").first()?.text() ?? "", link: try point.getElementsByTag("content").first()?.attr("src") ?? "")
            }
        return links.compactMap { item in starts[path(item.link, from: file)].map { ComicContents.Entry(title: item.title, start: $0) } }
    }

    private static func xml(_ name: String, in reader: ZipReader) throws -> Document? {
        guard let entry = reader.entry(named: name) else { return nil }
        return try SwiftSoup.parse(String(decoding: reader.contents(of: entry), as: UTF8.self), "", Parser.xmlParser())
    }

    /// "../images/1.jpg" on "OEBPS/text/p1.xhtml" is "OEBPS/images/1.jpg".
    static func path(_ link: String, from file: String) -> String {
        let link = link.prefix { $0 != "#" }
        var parts = file.split(separator: "/").dropLast().map(String.init)
        for part in (String(link).removingPercentEncoding ?? String(link)).split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }
}
