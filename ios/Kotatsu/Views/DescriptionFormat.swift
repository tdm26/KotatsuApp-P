import Foundation
import SwiftSoup

/// Turns a site's description into readable text. MangaDex and others write them in Markdown, some in HTML.
enum DescriptionFormat {
    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString()
        var lines = withoutTags(text).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map(line)
        while lines.last?.characters.isEmpty == true { lines.removeLast() }
        var isAfterGap = true
        for line in lines {
            // One empty line between paragraphs is enough.
            if line.characters.isEmpty, isAfterGap { continue }
            if !result.characters.isEmpty { result += AttributedString("\n") }
            result += line
            isAfterGap = line.characters.isEmpty
        }
        while result.characters.last == "\n" { result.characters.removeLast() }
        return result
    }

    private static func line(_ raw: String) -> AttributedString {
        var text = raw.trimmingCharacters(in: .whitespaces)
        // A line across the page.
        if text.count >= 3, let first = text.first, "-*_".contains(first), text.allSatisfy({ $0 == first || $0 == " " }) { return AttributedString() }
        var isHeading = false
        if let marks = text.range(of: "^#{1,6} +", options: .regularExpression) {
            text.removeSubrange(marks)
            isHeading = true
        } else if let marks = text.range(of: "^[-*+] +", options: .regularExpression) {
            text.replaceSubrange(marks, with: "\u{2022} ")
        } else if let marks = text.range(of: "^> ?", options: .regularExpression) {
            text.removeSubrange(marks)
        }
        var line = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        if isHeading { line.inlinePresentationIntent = .stronglyEmphasized }
        // Only web links; a description shouldn't be able to open other apps.
        for run in line.runs where run.link != nil && !["http", "https"].contains(run.link?.scheme?.lowercased() ?? "") {
            line[run.range].link = nil
        }
        return line
    }

    private static func withoutTags(_ text: String) -> String {
        guard text.range(of: "<(br|/?p|/?i|/?b|/?em|/?strong|/?a)\\b", options: [.regularExpression, .caseInsensitive]) != nil else { return text }
        return paragraphs(html: text) ?? text
    }

    /// The text of a part of a web page, with its paragraphs on lines of their own.
    static func paragraphs(_ element: Element?) -> String? {
        guard let element, let html = try? element.html() else { return nil }
        return paragraphs(html: html)
    }

    static func paragraphs(html: String) -> String? {
        let mark = "\u{E000}"
        let marked = html.replacingOccurrences(of: "<br\\s*/?>|</(p|div|li|h[1-6])>", with: mark, options: [.regularExpression, .caseInsensitive])
        guard let text = try? SwiftSoup.parseBodyFragment(marked).text() else { return nil }
        return text.components(separatedBy: mark).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
