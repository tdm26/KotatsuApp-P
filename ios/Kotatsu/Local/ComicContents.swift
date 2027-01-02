import Foundation
import PDFKit

/// Turns the table of contents of a PDF or EPUB comic into chapters.
enum ComicContents {
    struct Entry: Equatable, Sendable {
        let title: String
        /// The page it starts at, from 0.
        let start: Int
    }

    /// The chapters of a file with this many pages. A file without a useful table of contents is one chapter.
    static func chapters(of file: String, pageCount: Int, entries: [Entry]) -> [Chapter] {
        var parts: [Entry] = []
        for entry in entries where entry.start < pageCount && !entry.title.isEmpty && entry.start > (parts.last?.start ?? -1) { parts.append(entry) }
        // Some books list every page.
        guard parts.count > 1, pageCount >= parts.count * 3 else { return [Chapter(id: "\(file)|", title: "All pages (\(pageCount))")] }
        let numbers = parts.map { SiteClient.chapterNumber($0.title) }
        // Chapters with the same number count as copies of each other, so numbers that don't go up aren't chapter numbers.
        let values = numbers.compactMap { $0.flatMap(Double.init) }
        let areInOrder = zip(values, values.dropFirst()).allSatisfy { $0 < $1 }
        return parts.enumerated().map { index, part in
            // Whatever comes before the first entry belongs to it.
            let start = index == 0 ? 0 : part.start
            let end = index + 1 < parts.count ? parts[index + 1].start : pageCount
            return Chapter(id: "\(file)|pages \(start)-\(end)", title: part.title, chapterNumber: areInOrder ? numbers[index] : nil)
        }
    }

    /// The pages a chapter's id names after the "|", or all of them.
    static func pages(_ part: String, of pageCount: Int) -> Range<Int> {
        let ends = part.hasPrefix("pages ") ? part.dropFirst(6).split(separator: "-").compactMap { Int($0) } : []
        guard ends.count == 2, ends[0] >= 0, ends[0] < min(ends[1], pageCount) else { return 0..<pageCount }
        return ends[0]..<min(ends[1], pageCount)
    }

    static func entries(of document: PDFDocument) -> [Entry] {
        guard var root = document.outlineRoot else { return [] }
        // Often the book's title is the only entry, with the chapters below it.
        while root.numberOfChildren == 1, let child = root.child(at: 0), child.numberOfChildren > 0 { root = child }
        return (0..<root.numberOfChildren).compactMap { index in
            guard let child = root.child(at: index), let title = child.label?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let page = (child.destination ?? (child.action as? PDFActionGoTo)?.destination)?.page else { return nil }
            let start = document.index(for: page)
            return start == NSNotFound ? nil : Entry(title: title, start: start)
        }
    }
}
