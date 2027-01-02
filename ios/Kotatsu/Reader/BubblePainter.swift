import UIKit

/// Letters translated text over the speech bubbles of a page.
enum BubblePainter {
    struct Bubble: Equatable, Sendable {
        /// Where the original words are: parts of the page from 0 to 1, from the top left.
        let box: CGRect
        let text: String
        /// The panel it's in, when the page has several.
        var panel = 0
    }

    /// A small copy of a page to look at its colours.
    struct Pixels: Sendable {
        let width: Int
        let height: Int
        /// RGBA, row by row from the top.
        var bytes: [UInt8]

        func colour(_ x: Int, _ y: Int) -> [Int] {
            let start = (y * width + x) * 4
            return [Int(bytes[start]), Int(bytes[start + 1]), Int(bytes[start + 2])]
        }

        init(width: Int, height: Int, bytes: [UInt8]) {
            self.width = width
            self.height = height
            self.bytes = bytes
        }

        init?(_ image: CGImage) {
            let scale = min(1, 500 / Double(image.width))
            let width = max(Int(Double(image.width) * scale), 4), height = max(Int(Double(image.height) * scale), 4)
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            self.init(width: width, height: height, bytes: bytes)
        }
    }

    /// The room a translation gets, and the colour behind it.
    struct Room: Equatable {
        /// In pixels of the small copy.
        var area: CGRect
        var paper: [Int]
    }

    /// A translation with its place on the page, ready to be drawn. Everything is measured in widths of the page, from its top left,
    /// so a bubble that goes on in the next picture of a webtoon can be drawn on both.
    struct Lettering: Equatable, Sendable {
        var area: CGRect
        let paper: [Int]
        let text: String
        let points: CGFloat
        var panel = 0
        /// Drawn here because it's cut in two, but it belongs to the picture before or after.
        var isCarried = false

        func moved(by y: CGFloat) -> Lettering {
            var copy = self
            copy.area.origin.y += y
            copy.isCarried = true
            return copy
        }
    }

    static func paint(_ bubbles: [Bubble], on image: UIImage) -> UIImage {
        draw(plan(bubbles, on: image), on: image)
    }

    /// Finds the room for each translation and the size of its letters.
    static func plan(_ bubbles: [Bubble], on image: UIImage) -> [Lettering] {
        guard let cgImage = image.cgImage, let pixels = Pixels(cgImage), !bubbles.isEmpty else { return [] }
        // Laid out on a page 1000 points wide.
        let scale = 1000 / CGFloat(pixels.width)
        return zip(bubbles, rooms(for: bubbles.map(\.box), in: pixels)).map { bubble, room in
            var area = room.area.applying(CGAffineTransform(scaleX: scale, y: scale))
            let font = Self.font(for: bubble.text, in: area.size, from: 1000 / 60, to: 1000 / 24)
            let needed = Self.size(of: bubble.text, font: font, width: area.width)
            // Too much text even in the smallest letters: the box grows, so nothing is cut off.
            if needed.height > area.height { area = area.insetBy(dx: 0, dy: (area.height - needed.height) / 2) }
            return Lettering(area: area.applying(CGAffineTransform(scaleX: 0.001, y: 0.001)), paper: room.paper, text: bubble.text,
                             points: font.pointSize / 1000, panel: bubble.panel)
        }
    }

    static func draw(_ letterings: [Lettering], on image: UIImage) -> UIImage {
        guard !letterings.isEmpty else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        // The default can take twice the memory, for colours these pages don't have.
        format.preferredRange = .standard
        let width = image.size.width
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(at: .zero)
            for lettering in letterings {
                let area = lettering.area.applying(CGAffineTransform(scaleX: width, y: width)), paper = lettering.paper
                UIColor(red: CGFloat(paper[0]) / 255, green: CGFloat(paper[1]) / 255, blue: CGFloat(paper[2]) / 255, alpha: 1).setFill()
                UIBezierPath(roundedRect: area, cornerRadius: min(area.width, area.height) * 0.15).fill()
                let isDark = paper[0] * 299 + paper[1] * 587 + paper[2] * 114 < 128_000
                let font = UIFont.systemFont(ofSize: lettering.points * width, weight: .semibold)
                let height = Self.size(of: lettering.text, font: font, width: area.width).height
                let place = CGRect(x: area.minX, y: area.midY - height / 2, width: area.width, height: height)
                (lettering.text as NSString).draw(with: place, options: [.usesLineFragmentOrigin], attributes: attributes(font, ink: isDark ? .white : .black), context: nil)
            }
        }
    }

    /// The end of the picture before, the page, and the start of the one after, all as wide as the page. Also how much there is above the page.
    static func joined(_ page: UIImage, before: UIImage?, after: UIImage?) -> (image: UIImage, above: CGFloat) {
        let width = page.size.width
        guard width > 0, before != nil || after != nil else { return (page, 0) }
        func fitted(_ image: UIImage?) -> CGFloat {
            guard let image, image.size.width > 0 else { return 0 }
            return image.size.height * width / image.size.width
        }
        let above = min(fitted(before), width * 0.7).rounded(.down), below = min(fitted(after), width * 0.7).rounded(.down)
        let format = UIGraphicsImageRendererFormat()
        format.scale = page.scale
        format.opaque = true
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: above + page.size.height + below), format: format).image { _ in
            before?.draw(in: CGRect(x: 0, y: above - fitted(before), width: width, height: fitted(before)))
            after?.draw(in: CGRect(x: 0, y: above + page.size.height, width: width, height: fitted(after)))
            page.draw(at: CGPoint(x: 0, y: above))
        }
        return (image, above)
    }

    private static func attributes(_ font: UIFont, ink: UIColor) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        return [.font: font, .foregroundColor: ink, .paragraphStyle: style]
    }

    private static func size(of text: String, font: UIFont, width: CGFloat) -> CGSize {
        let bounds = (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
                                                     attributes: attributes(font, ink: .black), context: nil)
        return CGSize(width: bounds.width.rounded(.up), height: bounds.height.rounded(.up))
    }

    /// The largest letters that fit without breaking a word.
    static func font(for text: String, in room: CGSize, from smallest: CGFloat, to largest: CGFloat) -> UIFont {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var points = max(largest, smallest)
        while points > smallest {
            let font = UIFont.systemFont(ofSize: points, weight: .semibold)
            let longest = words.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            if longest <= room.width, size(of: text, font: font, width: room.width).height <= room.height { return font }
            points *= 0.92
        }
        return .systemFont(ofSize: smallest, weight: .semibold)
    }

    /// Text columns are narrow and most translations are longer, so each box grows into the empty paper around it.
    static func rooms(for boxes: [CGRect], in pixels: Pixels) -> [Room] {
        let page = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
        let starts = boxes.map { box in
            CGRect(x: box.minX * page.width, y: box.minY * page.height, width: box.width * page.width, height: box.height * page.height)
                .insetBy(dx: -2, dy: -2).integral.intersection(page)
        }
        var rooms: [Room] = []
        for (index, start) in starts.enumerated() {
            let paper = Self.paper(around: start, in: pixels)
            // Never over another bubble, neither its words nor the room it already got.
            let others = starts.enumerated().filter { $0.offset != index }.map(\.element) + rooms.map(\.area)
            rooms.append(Room(area: grown(start, paper: paper, others: others, in: pixels), paper: paper))
        }
        return rooms
    }

    /// The usual colour right around the words.
    static func paper(around box: CGRect, in pixels: Pixels) -> [Int] {
        let ring = edges(of: box, in: pixels).flatMap { $0 }
        guard !ring.isEmpty else { return [255, 255, 255] }
        return (0..<3).map { channel in ring.map { $0[channel] }.sorted()[ring.count / 2] }
    }

    private static func grown(_ start: CGRect, paper: [Int], others: [CGRect], in pixels: Pixels) -> CGRect {
        var box = start
        let most = max(start.width, start.height) * 0.6
        var open = [true, true, true, true]
        while open.contains(true) {
            for side in 0..<4 where open[side] {
                var next = box
                switch side {
                case 0: next.origin.x -= 1; next.size.width += 1
                case 1: next.size.width += 1
                case 2: next.origin.y -= 1; next.size.height += 1
                default: next.size.height += 1
                }
                let isInside = next.minX >= 1 && next.minY >= 1 && next.maxX < CGFloat(pixels.width) && next.maxY < CGFloat(pixels.height)
                let grownBy = max(start.minX - next.minX, next.maxX - start.maxX, start.minY - next.minY, next.maxY - start.maxY)
                guard isInside, grownBy <= most, !others.contains(where: { $0.intersects(next) }) else {
                    open[side] = false
                    continue
                }
                let edge = edges(of: next, in: pixels)[side]
                let empty = edge.filter { colour in zip(colour, paper).allSatisfy { abs($0 - $1) < 40 } }.count
                if empty * 100 >= edge.count * 97 { box = next } else { open[side] = false }
            }
        }
        return box
    }

    /// The colours along the left, right, top and bottom of a box.
    private static func edges(of box: CGRect, in pixels: Pixels) -> [[[Int]]] {
        let left = min(max(Int(box.minX), 0), pixels.width - 1), right = min(max(Int(box.maxX) - 1, left), pixels.width - 1)
        let top = min(max(Int(box.minY), 0), pixels.height - 1), bottom = min(max(Int(box.maxY) - 1, top), pixels.height - 1)
        return [
            (top...bottom).map { pixels.colour(left, $0) }, (top...bottom).map { pixels.colour(right, $0) },
            (left...right).map { pixels.colour($0, top) }, (left...right).map { pixels.colour($0, bottom) },
        ]
    }
}
