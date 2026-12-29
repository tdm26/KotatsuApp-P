import CoreGraphics
import Vision

/// Finds text written from top to bottom, as in most Japanese comics. Text recognition only reads lines from left to right,
/// so the letters of each column are laid out as a line first.
enum TextColumns {
    /// A page in grey, and which of its pixels are ink.
    struct Ink: Sendable {
        let width: Int
        let height: Int
        let isInk: [Bool]

        init(width: Int, height: Int, grey: [UInt8]) {
            self.width = width
            self.height = height
            isInk = grey.map { $0 < 120 }
        }
    }

    /// In pixels, from the top left.
    struct Box: Equatable, Sendable {
        var left, top, right, bottom: Int
        var width: Int { right - left }
        var height: Int { bottom - top }
        var longest: Int { max(width, height) }
    }

    // MARK: Reading

    /// The columns on a page and what they say. `lines` are the ones already found by reading from left to right.
    static func read(in image: CGImage, besides lines: [SpeechBubbles.Line]) throws -> [SpeechBubbles.Line] {
        guard mayHaveColumns(lines), let page = grey(image) else { return [] }
        let ink = Ink(width: page.picture.width, height: page.picture.height, grey: page.bytes)
        let size = CGSize(width: ink.width, height: ink.height)
        let known = lines.filter { isLine($0, on: size) }.map(\.box)
        let columns = find(in: ink) { box in
            let middle = CGPoint(x: CGFloat(box.left + box.right) / 2 / size.width, y: CGFloat(box.top + box.bottom) / 2 / size.height)
            return known.contains { $0.contains(middle) }
        }
        var found: [SpeechBubbles.Line] = []
        for start in stride(from: 0, to: columns.count, by: 20) {
            let part = Array(columns[start..<min(start + 20, columns.count)])
            let letters = part.map { cells(of: $0, in: ink) }
            guard let sheet = layOut(part, letters: letters, page: page.picture, ink: ink) else { continue }
            for (index, text) in try rows(on: sheet, count: part.count).enumerated() where isPlausible(text, letters: letters[index].count) {
                let box = part[index]
                found.append(.init(text: text, box: CGRect(x: CGFloat(box.left) / size.width, y: CGFloat(box.top) / size.height,
                                                           width: CGFloat(box.width) / size.width, height: CGFloat(box.height) / size.height), isColumn: true))
            }
        }
        return found
    }

    /// The lines that are left once the columns are known: bits of a column are often taken for a short line.
    static func merged(_ lines: [SpeechBubbles.Line], _ columns: [SpeechBubbles.Line]) -> [SpeechBubbles.Line] {
        lines.filter { line in
            let area = line.box.width * line.box.height
            let covered = columns.reduce(0) { sum, column in
                let shared = column.box.intersection(line.box)
                return shared.isNull ? sum : sum + shared.width * shared.height
            }
            return covered < area * 0.4
        } + columns
    }

    /// Not on pages that are clearly in English, Korean or another language written in lines.
    static func mayHaveColumns(_ lines: [SpeechBubbles.Line]) -> Bool {
        let letters = lines.flatMap { $0.text.filter(\.isLetter) }
        return letters.count < 40 || letters.filter(isEastAsian).count * 5 > letters.count
    }

    /// Han characters and both kinds of kana.
    static func isEastAsian(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return (0x3005...0x3007).contains(scalar) || (0x3040...0x30FF).contains(scalar) || (0x3400...0x9FFF).contains(scalar)
    }

    /// Drawings now and then look like a column; what's read there is short or no word at all.
    static func isPlausible(_ text: String, letters: Int) -> Bool {
        let read = text.filter { !$0.isWhitespace }.count, eastAsian = text.filter(isEastAsian).count
        return eastAsian >= 2 && eastAsian * 10 >= read * 6 && eastAsian * 10 >= letters * 4
    }

    private static func isLine(_ line: SpeechBubbles.Line, on size: CGSize) -> Bool {
        !line.isColumn && line.text.count > 2 && line.box.width * size.width > line.box.height * size.height * 2
    }

    private static func grey(_ image: CGImage) -> (picture: CGImage, bytes: [UInt8])? {
        let scale = min(1, 1400 / Double(image.width))
        let width = Int(Double(image.width) * scale), height = Int(Double(image.height) * scale)
        guard width > 50, height > 50 else { return nil }
        var bytes = [UInt8](repeating: 255, count: width * height)
        let picture = bytes.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }
        guard let picture else { return nil }
        return (picture: picture, bytes: bytes)
    }

    private static let cell = 64

    /// Draws every column as a line of letters, one below the other.
    private static func layOut(_ columns: [Box], letters: [[Range<Int>]], page: CGImage, ink: Ink) -> CGImage? {
        let width = ((letters.map(\.count).max() ?? 0) + 1) * cell, height = columns.count * cell * 2
        guard width > cell, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        for (row, column) in columns.enumerated() {
            let scale = CGFloat(cell) * 0.86 / CGFloat(column.width)
            for (place, letter) in letters[row].enumerated() {
                guard let picture = page.cropping(to: CGRect(x: column.left, y: letter.lowerBound, width: column.width, height: letter.count)) else { continue }
                context.saveGState()
                context.translateBy(x: CGFloat(cell + place * cell), y: CGFloat(height - row * cell * 2 - cell))
                if isUprightMark(letter, of: column, in: ink) { context.rotate(by: .pi / 2) }
                let size = CGSize(width: CGFloat(column.width) * scale, height: CGFloat(letter.count) * scale)
                context.draw(picture, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
                context.restoreGState()
            }
        }
        return context.makeImage()
    }

    private static func rows(on sheet: CGImage, count: Int) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["ja-JP", "zh-Hant", "zh-Hans"]
        try VNImageRequestHandler(cgImage: sheet, orientation: .up).perform([request])
        var parts = [[(left: CGFloat, text: String)]](repeating: [], count: count)
        for observation in request.results ?? [] {
            guard let best = observation.topCandidates(1).first, best.confidence >= 0.3 else { continue }
            let row = min(max(Int((1 - observation.boundingBox.midY) * CGFloat(count)), 0), count - 1)
            parts[row].append((observation.boundingBox.minX, best.string))
        }
        return parts.map { row in row.sorted { $0.left < $1.left }.map(\.text).joined() }
    }

    // MARK: Finding

    static func find(in ink: Ink, leavingOut isKnown: (Box) -> Bool = { _ in false }) -> [Box] {
        // Too small is dust, too large is a drawing or the edge of a bubble.
        let pieces = Self.pieces(of: ink).filter { $0.longest * 14 <= ink.width && $0.longest * 280 >= ink.width && !isKnown($0) }
        return blocks(pieces, width: ink.width).filter { $0.count > 2 }.flatMap(columns)
    }

    /// Every connected bit of ink.
    static func pieces(of ink: Ink) -> [Box] {
        var groups = Groups()
        var boxes: [Box] = []
        var above: [Int] = []
        for y in 0..<ink.height {
            var current: [Int] = []
            var x = 0, candidate = 0
            let row = y * ink.width
            while x < ink.width {
                guard ink.isInk[row + x] else { x += 1; continue }
                let start = x
                while x < ink.width, ink.isInk[row + x] { x += 1 }
                let index = groups.add()
                boxes.append(Box(left: start, top: y, right: x, bottom: y + 1))
                current.append(index)
                while candidate < above.count, boxes[above[candidate]].right < start { candidate += 1 }
                var touching = candidate
                while touching < above.count, boxes[above[touching]].left <= x {
                    groups.join(above[touching], index)
                    touching += 1
                }
            }
            above = current
        }
        return groups.members().map { members in members.dropFirst().reduce(boxes[members[0]]) { union($0, boxes[$1]) } }
    }

    /// Bits of ink that are close enough to be the same piece of text.
    private static func blocks(_ pieces: [Box], width: Int) -> [[Box]] {
        let pieces = pieces.sorted { $0.top < $1.top }
        var groups = Groups()
        for _ in pieces { _ = groups.add() }
        for (index, piece) in pieces.enumerated() {
            for next in pieces.indices.dropFirst(index + 1) {
                let other = pieces[next]
                if other.top - piece.bottom > width / 14 { break }
                let large = Double(max(piece.longest, other.longest))
                let across = Double(max(piece.left, other.left) - min(piece.right, other.right))
                let down = Double(max(piece.top, other.top) - min(piece.bottom, other.bottom))
                // Small letters like っ leave more room to the next one in their column.
                if across <= large * 0.6, down <= large * (across < 0 ? 0.9 : 0.5) { groups.join(index, next) }
            }
        }
        return groups.members().map { $0.map { pieces[$0] } }
    }

    /// The columns of one block, from right to left. The small reading aids beside a column are left out.
    private static func columns(_ block: [Box]) -> [Box] {
        var strips: [(left: Int, right: Int)] = []
        for piece in block.sorted(by: { $0.left < $1.left }) {
            if let last = strips.last, piece.left < last.right {
                strips[strips.count - 1].right = max(last.right, piece.right)
            } else {
                strips.append((piece.left, piece.right))
            }
        }
        let widest = strips.map { $0.right - $0.left }.max() ?? 0
        return strips.reversed().compactMap { strip in
            guard (strip.right - strip.left) * 10 >= widest * 6 else { return nil }
            let members = block.filter { $0.left >= strip.left && $0.right <= strip.right }
            guard members.count > 2 else { return nil }
            let box = members.dropFirst().reduce(members[0], union)
            return box.height * 10 >= box.width * 17 ? box : nil
        }
    }

    /// Where each letter of a column is: letters are about as tall as they're wide, with a little room between them.
    static func cells(of column: Box, in ink: Ink) -> [Range<Int>] {
        let rows = (column.top..<column.bottom).map { y in (column.left..<column.right).filter { ink.isInk[y * ink.width + $0] }.count }
        let size = Double(column.width)
        var result: [Range<Int>] = []
        var start = 0
        while Double(rows.count - start) > size * 0.35 {
            guard Double(rows.count - start) > size * 1.35 else {
                result.append(column.top + start..<column.bottom)
                break
            }
            let ideal = Double(start) + size * 1.05
            let choices = (start + max(Int(size * 0.7), 1))...min(start + max(Int(size * 1.35), 1), rows.count - 1)
            let cut = choices.min { Double(rows[$0]) + abs(Double($0) - ideal) * 0.12 < Double(rows[$1]) + abs(Double($1) - ideal) * 0.12 } ?? rows.count
            result.append(column.top + start..<column.top + cut)
            start = cut
            while start < rows.count, rows[start] == 0 { start += 1 }
        }
        return result
    }

    /// ー and … stand upright in a column and lie flat in a line.
    static func isUprightMark(_ letter: Range<Int>, of column: Box, in ink: Ink) -> Bool {
        let used = (column.left..<column.right).filter { x in letter.contains { ink.isInk[$0 * ink.width + x] } }
        guard let first = used.first, let last = used.last else { return false }
        return Double(last - first + 1) < Double(column.width) * 0.32 && Double(letter.count) > Double(column.width) * 0.6
    }

    private static func union(_ one: Box, _ other: Box) -> Box {
        Box(left: min(one.left, other.left), top: min(one.top, other.top), right: max(one.right, other.right), bottom: max(one.bottom, other.bottom))
    }

    /// Keeps track of what belongs together.
    private struct Groups {
        private var parents: [Int] = []

        mutating func add() -> Int {
            parents.append(parents.count)
            return parents.count - 1
        }

        private mutating func root(_ index: Int) -> Int {
            var index = index
            while parents[index] != index {
                parents[index] = parents[parents[index]]
                index = parents[index]
            }
            return index
        }

        mutating func join(_ one: Int, _ other: Int) {
            let first = root(one), second = root(other)
            parents[max(first, second)] = min(first, second)
        }

        mutating func members() -> [[Int]] {
            var result: [Int: [Int]] = [:]
            for index in parents.indices { result[root(index), default: []].append(index) }
            return result.values.sorted { $0[0] < $1[0] }
        }
    }
}
