import Foundation

/// Reads titles out of a list someone kept elsewhere: one per line, or a spreadsheet with a "Title" column.
enum PastedTitles {
    /// A longer list would take hours to look for.
    static let limit = 1000

    static func parse(_ text: String) -> [LeftOutTitle] {
        var seen = Set<String>()
        let found = (table(text) ?? text.components(separatedBy: .newlines).compactMap(line)).filter { seen.insert($0.id).inserted }
        return Array(found.prefix(limit))
    }

    /// Notes apps don't all save in UTF-8, and Excel's "Unicode text" is UTF-16.
    static func text(from data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
    }

    private static func make(_ name: String, read: Int) -> LeftOutTitle? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return LeftOutTitle(id: title.lowercased(), title: title, site: "", read: read)
    }

    // MARK: One title per line

    /// "3. Moon Ledger - ch. 41" is Moon Ledger, read up to chapter 41.
    private static func line(_ text: String) -> LeftOutTitle? {
        var name = text.replacingOccurrences(of: "\u{FEFF}", with: "")
        for pattern in [#"https?://\S+"#, #"^\s*(?:[-*•–—+]\s+)?(?:\[[ xX]?\]\s*)?(?:\d{1,4}[.)]\s+)?"#] {
            name = name.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        var read = 0
        let place = #"[\s\-–—:,|(\[]+(?:read\s+)?(?:up\s+to\s+)?(?:chapter|chap|ch|episode|ep)s?[.:#\s]*\d{1,5}(?:\.\d+)?\s*[)\]]?\s*$"#
        if let range = name.range(of: place, options: [.regularExpression, .caseInsensitive]) {
            read = number(in: String(name[range]))
            name.removeSubrange(range)
        }
        // What is left around a link or a place that was taken out.
        return make(name.replacingOccurrences(of: #"[\s\-–—:,|(\[]+$"#, with: "", options: .regularExpression), read: read)
    }

    /// The chapter in "Vol. 2 Chapter 41: The Storm", "41.5" or "41 / 120". An extra counts as its chapter.
    static func number(in text: String) -> Int {
        let digits = #"\d{1,5}"#
        if let named = text.range(of: #"(?:chapter|chap|ch|episode|ep)s?[.:#\s]*\d{1,5}"#, options: [.regularExpression, .caseInsensitive]),
           let range = text[named].range(of: digits + "$", options: .regularExpression) {
            return Int(text[range]) ?? 0
        }
        guard let range = text.range(of: #"^\s*#?"# + digits, options: .regularExpression) else { return 0 }
        return Int(text[range].filter(\.isNumber)) ?? 0
    }

    // MARK: Spreadsheets

    private static let titleNames: Set<String> = ["title", "name", "series", "manga", "manga title", "series title"]
    private static let readNames = ["last chapter read", "chapters read", "chapter read", "read chapters", "last read", "progress", "chapter", "chapters", "read"]

    /// Nil when the first line doesn't name a column with titles.
    private static func table(_ text: String) -> [LeftOutTitle]? {
        let text = text.replacingOccurrences(of: "\u{FEFF}", with: "")
        guard let first = text.split(whereSeparator: \.isNewline).first,
              let separator = [",", ";", "\t"].max(by: { left, right in count(left, in: first) < count(right, in: first) }),
              count(separator, in: first) > 0 else { return nil }
        let rows = cells(text, separator: Character(separator))
        guard let header = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }),
              let titleColumn = header.firstIndex(where: { titleNames.contains($0) }) else { return nil }
        let readColumn = readNames.compactMap { header.firstIndex(of: $0) }.first
        return rows.dropFirst().compactMap { row in
            guard row.indices.contains(titleColumn) else { return nil }
            var title = row[titleColumn]
            // The app's own spreadsheets put this mark before signs that would start a formula.
            if title.first == "'", let second = title.dropFirst().first, "=+-@".contains(second) { title.removeFirst() }
            let place = readColumn.flatMap { row.indices.contains($0) ? row[$0] : nil } ?? ""
            return make(title, read: number(in: place))
        }
    }

    private static func count(_ separator: String, in line: Substring) -> Int {
        line.components(separatedBy: separator).count - 1
    }

    private static func cells(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var quoted = false
        var endedQuote = false
        for character in text {
            if quoted {
                if character == "\"" { (quoted, endedQuote) = (false, true) } else { cell.append(character) }
            } else if character == "\"", endedQuote || cell.isEmpty {
                // Two in a row stand for one inside the text.
                if endedQuote { cell.append(character) }
                (quoted, endedQuote) = (true, false)
            } else if character == separator {
                row.append(cell)
                (cell, endedQuote) = ("", false)
            } else if character.isNewline {
                rows.append(row + [cell])
                (row, cell, endedQuote) = ([], "", false)
            } else {
                cell.append(character)
                endedQuote = false
            }
        }
        if !cell.isEmpty || !row.isEmpty { rows.append(row + [cell]) }
        return rows
    }
}
