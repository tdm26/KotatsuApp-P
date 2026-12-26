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

    static func isEpub(_ fileName: String) -> Bool { (fileName as NSString).pathExtension.lowercased() == fileExtension }

    init(_ reader: ZipReader) throws {
        let problem = RepositoryError.unavailable("This EPUB could not be opened.")
        guard let container = try Self.xml("META-INF/container.xml", in: reader),
              let packagePath = try container.getElementsByTag("rootfile").first()?.attr("full-path"),
              let package = try Self.xml(packagePath, in: reader) else { throw problem }

        var files: [String: String] = [:]
        for item in try package.getElementsByTag("item").array() {
            files[try item.attr("id")] = Self.path(try item.attr("href"), from: packagePath)
        }
        let spine = try package.getElementsByTag("itemref").array().compactMap { files[try $0.attr("idref")] }
        var found: [ZipEntry] = [], seen = Set<String>(), words = 0
        for page in spine {
            guard let document = try Self.xml(page, in: reader) else { continue }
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
        title = try package.getElementsByTag("dc:title").first()?.text()
        authors = try package.getElementsByTag("dc:creator").array().map { try $0.text() }.filter { !$0.isEmpty }
        summary = try SwiftSoup.parse(package.getElementsByTag("dc:description").first()?.text() ?? "").text()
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
