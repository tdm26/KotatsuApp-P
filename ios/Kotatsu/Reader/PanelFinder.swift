import CoreGraphics
import Foundation

/// Finds the panels of a comic page by the empty strips between them, so the reader can zoom from one to the next.
/// Pages without clear strips (slanted panels, pictures over the whole page) count as one panel.
enum PanelFinder {
    /// A small gray copy of a page, rows top to bottom.
    struct GrayPage {
        let width: Int
        let height: Int
        let pixels: [UInt8]
    }

    /// Pixels, first and last included.
    private struct Box {
        var minX, minY, maxX, maxY: Int
        var width: Int { maxX - minX + 1 }
        var height: Int { maxY - minY + 1 }
    }

    static let wholePage = [CGRect(x: 0, y: 0, width: 1, height: 1)]
    /// More than this is text or noise rather than panels.
    static let mostPanels = 14
    /// A part narrower than this share of the page belongs to the panel next to it.
    static let smallestShare = 0.08

    /// Parts of the page from 0 to 1, in reading order.
    static func panels(in image: CGImage, rightToLeft: Bool) -> [CGRect] {
        guard let page = gray(image) else { return wholePage }
        return panels(in: page, rightToLeft: rightToLeft)
    }

    static func panels(in page: GrayPage, rightToLeft: Bool) -> [CGRect] {
        guard page.width > 8, page.height > 8, page.pixels.count == page.width * page.height,
              let isLight = background(of: page) else { return wholePage }
        let finder = Finder(page: page, isLight: isLight, rightToLeft: rightToLeft)
        guard let content = finder.trimmed(Box(minX: 0, minY: 0, maxX: page.width - 1, maxY: page.height - 1)) else { return wholePage }
        let boxes = finder.split(content, depth: 0)
        guard boxes.count > 1, boxes.count <= mostPanels else { return wholePage }
        let width = Double(page.width), height = Double(page.height)
        return boxes.map { CGRect(x: Double($0.minX) / width, y: Double($0.minY) / height, width: Double($0.width) / width, height: Double($0.height) / height) }
    }

    /// True for white strips, false for black ones, nil when the edge of the page is neither.
    private static func background(of page: GrayPage) -> Bool? {
        var light = 0, dark = 0, total = 0
        func count(_ x: Int, _ y: Int) {
            let value = page.pixels[y * page.width + x]
            if value >= 225 { light += 1 } else if value <= 30 { dark += 1 }
            total += 1
        }
        for x in 0..<page.width { count(x, 0); count(x, page.height - 1) }
        for y in 0..<page.height { count(0, y); count(page.width - 1, y) }
        if light * 2 > total { return true }
        return dark * 2 > total ? false : nil
    }

    private struct Finder {
        let page: GrayPage
        let isLight: Bool
        let rightToLeft: Bool

        private func isEmpty(_ x: Int, _ y: Int) -> Bool {
            let value = page.pixels[y * page.width + x]
            return isLight ? value >= 225 : value <= 30
        }

        /// One stray pixel is allowed. A strip that crosses a panel meets at least its two side lines.
        private func isEmptyRow(_ y: Int, in box: Box) -> Bool {
            var marks = 0
            for x in box.minX...box.maxX where !isEmpty(x, y) {
                marks += 1
                if marks > 1 { return false }
            }
            return true
        }

        private func isEmptyColumn(_ x: Int, in box: Box) -> Bool {
            var marks = 0
            for y in box.minY...box.maxY where !isEmpty(x, y) {
                marks += 1
                if marks > 1 { return false }
            }
            return true
        }

        func trimmed(_ box: Box) -> Box? {
            var box = box
            while box.minY <= box.maxY, isEmptyRow(box.minY, in: box) { box.minY += 1 }
            guard box.minY <= box.maxY else { return nil }
            while isEmptyRow(box.maxY, in: box) { box.maxY -= 1 }
            while box.minX <= box.maxX, isEmptyColumn(box.minX, in: box) { box.minX += 1 }
            guard box.minX <= box.maxX else { return nil }
            while isEmptyColumn(box.maxX, in: box) { box.maxX -= 1 }
            return box
        }

        /// Rows first, because that's how a page is read; then the panels of a row.
        func split(_ box: Box, depth: Int) -> [Box] {
            guard depth < 6 else { return [box] }
            let rows = parts(from: box.minY, to: box.maxY, of: page.height) { isEmptyRow($0, in: box) }
            if rows.count > 1 {
                return rows.compactMap { trimmed(Box(minX: box.minX, minY: $0.lowerBound, maxX: box.maxX, maxY: $0.upperBound)) }
                    .flatMap { split($0, depth: depth + 1) }
            }
            let columns = parts(from: box.minX, to: box.maxX, of: page.width) { isEmptyColumn($0, in: box) }
            guard columns.count > 1 else { return [box] }
            return (rightToLeft ? columns.reversed() : columns)
                .compactMap { trimmed(Box(minX: $0.lowerBound, minY: box.minY, maxX: $0.upperBound, maxY: box.maxY)) }
                .flatMap { split($0, depth: depth + 1) }
        }

        /// The stretches between empty strips. A strip is at least two pixels, so a thin light line isn't one.
        private func parts(from start: Int, to end: Int, of side: Int, isEmpty: (Int) -> Bool) -> [ClosedRange<Int>] {
            var found: [ClosedRange<Int>] = []
            var partStart = start, emptyFrom: Int?
            for position in start...end {
                if isEmpty(position) {
                    if emptyFrom == nil { emptyFrom = position }
                } else if let from = emptyFrom {
                    if position - from >= 2, from > partStart {
                        found.append(partStart...(from - 1))
                        partStart = position
                    }
                    emptyFrom = nil
                }
            }
            found.append(partStart...end)
            // Loose text and page numbers go with the panel nearest to them.
            let smallest = max(2, Int(Double(side) * PanelFinder.smallestShare))
            while found.count > 1, let index = found.firstIndex(where: { $0.count < smallest }) {
                let before = index > 0 ? found[index].lowerBound - found[index - 1].upperBound : Int.max
                let after = index + 1 < found.count ? found[index + 1].lowerBound - found[index].upperBound : Int.max
                let first = before <= after ? index - 1 : index
                found[first] = found[first].lowerBound...found[first + 1].upperBound
                found.remove(at: first + 1)
            }
            return found
        }
    }

    private static func gray(_ image: CGImage) -> GrayPage? {
        guard image.width > 8, image.height > 8 else { return nil }
        let scale = min(1, 700 / Double(max(image.width, image.height)))
        let width = max(Int(Double(image.width) * scale), 9), height = max(Int(Double(image.height) * scale), 9)
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? GrayPage(width: width, height: height, pixels: pixels) : nil
    }
}

/// Where the reader is on a page that's read panel by panel.
struct PanelPlace: Equatable {
    var page = 0
    /// Past the last panel means the last one, for turning back to a page whose panels aren't known yet.
    var panel = 0

    func index(of count: Int) -> Int { min(max(panel, 0), max(count - 1, 0)) }

    /// The next place on the same page, or nil when the page has to turn.
    func step(forward: Bool, count: Int) -> PanelPlace? {
        let next = index(of: count) + (forward ? 1 : -1)
        return (0..<max(count, 1)).contains(next) ? PanelPlace(page: page, panel: next) : nil
    }

    static func entering(_ page: Int, forward: Bool) -> PanelPlace {
        PanelPlace(page: page, panel: forward ? 0 : .max)
    }
}
