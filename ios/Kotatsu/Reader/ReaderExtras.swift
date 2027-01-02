import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// What a tap in part of the page does (Android's reader tap actions).
enum TapAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case previous, next, menu, none

    var id: String { rawValue }
    var title: String {
        switch self {
        case .previous: return "Previous page"
        case .next: return "Next page"
        case .menu: return "Show controls"
        case .none: return "Nothing"
        }
    }
}

/// The page split into a 3×3 grid; each cell has an action, like Android's tap grid settings.
struct TapZones: Codable, Equatable, Sendable {
    /// Row by row, top-left first.
    var cells: [TapAction]

    static let sides = TapZones(cells: [.previous, .menu, .next, .previous, .menu, .next, .previous, .menu, .next])
    static let lShaped = TapZones(cells: [.previous, .previous, .previous, .previous, .menu, .next, .next, .next, .next])
    static let kindle = TapZones(cells: [.previous, .next, .next, .previous, .menu, .next, .previous, .next, .next])
    static let topBottom = TapZones(cells: [.previous, .previous, .previous, .menu, .menu, .menu, .next, .next, .next])
    static let menuOnly = TapZones(cells: Array(repeating: .menu, count: 9))

    static let presets: [(String, TapZones)] = [
        ("Left and right sides", .sides), ("L-shaped", .lShaped), ("Kindle style", .kindle),
        ("Top and bottom", .topBottom), ("Only show controls", .menuOnly)
    ]

    /// The same grid flipped left to right (for left-handed use).
    var mirrored: TapZones {
        TapZones(cells: stride(from: 0, to: cells.count, by: 3).flatMap { row in
            Array(cells[row..<min(row + 3, cells.count)].reversed())
        })
    }

    /// How much of the page each outer zone takes, across and down.
    static let evenEdge = 1.0 / 3
    static let edges = 0.15...0.45

    /// `point` is in 0...1 on both axes. In right-to-left mode previous and next swap,
    /// so "next" is always the direction the story goes.
    func action(at point: CGPoint, rightToLeft: Bool = false, edge: Double = TapZones.evenEdge) -> TapAction {
        func third(_ position: Double) -> Int { position < edge ? 0 : position >= 1 - edge ? 2 : 1 }
        let column = third(point.x)
        let row = third(point.y)
        let action = cells.indices.contains(row * 3 + column) ? cells[row * 3 + column] : .menu
        guard rightToLeft else { return action }
        switch action {
        case .previous: return .next
        case .next: return .previous
        default: return action
        }
    }
}

/// Sharpening for blurry or low-quality scans, with Core Image's unsharp mask.
enum PageSharpener {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// `amount` 0...1; 0 returns the image unchanged.
    static func sharpen(_ image: UIImage, amount: Double) -> UIImage {
        guard amount > 0.01, let cgImage = image.cgImage else { return image }
        let input = CIImage(cgImage: cgImage)
        let filter = CIFilter.unsharpMask()
        filter.inputImage = input
        filter.radius = Float(1.2 + amount * 1.8)
        filter.intensity = Float(0.3 + amount * 1.2)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let result = context.createCGImage(output, from: input.extent) else { return image }
        return UIImage(cgImage: result, scale: image.scale, orientation: image.imageOrientation)
    }
}

// MARK: - Border cropping

/// Which edges of a page to trim when they are plain margins (Android's "Crop pages").
enum BorderTrim: String, Sendable {
    case none
    /// All four sides, for the paged modes.
    case allSides
    /// Top and bottom only, so webtoon strips join without white gaps.
    case topAndBottom
}

/// Finds and cuts away plain-colored margins (white or black) around a page.
enum BorderCropper {
    /// How far a pixel can be from the margin color and still count as margin (0...255).
    static let tolerance = 24
    /// Never cut more than this share of a side, so pages that are mostly blank stay whole.
    static let maxShare = 0.4

    static func crop(_ image: UIImage, trim: BorderTrim) -> UIImage {
        guard trim != .none, let cgImage = image.cgImage,
              let rect = contentRect(of: cgImage, trim: trim),
              rect.size != CGSize(width: cgImage.width, height: cgImage.height),
              let cropped = cgImage.cropping(to: rect) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }

    /// The part of the image left after trimming, in the image's pixels. Nil if nothing to cut.
    static func contentRect(of cgImage: CGImage, trim: BorderTrim) -> CGRect? {
        let width = cgImage.width, height = cgImage.height
        guard width > 8, height > 8 else { return nil }
        // Scan a small copy: margins don't need full resolution.
        let scale = min(1, 320 / Double(max(width, height)))
        let w = max(Int(Double(width) * scale), 4), h = max(Int(Double(height) * scale), 4)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn, let box = contentBox(pixels: pixels, width: w, height: h, trim: trim) else { return nil }
        // Back to full-size pixels. Rows in the bitmap run top to bottom.
        let sx = Double(width) / Double(w), sy = Double(height) / Double(h)
        let x0 = Int((Double(box.minX) * sx).rounded(.down)), x1 = Int((Double(box.maxX + 1) * sx).rounded(.up))
        let y0 = Int((Double(box.minY) * sy).rounded(.down)), y1 = Int((Double(box.maxY + 1) * sy).rounded(.up))
        let rect = CGRect(x: x0, y: y0, width: min(x1, width) - x0, height: min(y1, height) - y0)
        return rect.width > 0 && rect.height > 0 ? rect : nil
    }

    struct Box: Equatable { var minX, minY, maxX, maxY: Int }

    /// Works on RGBA bytes, rows top to bottom. Returns the inclusive box of the content.
    static func contentBox(pixels: [UInt8], width: Int, height: Int, trim: BorderTrim) -> Box? {
        guard trim != .none else { return nil }
        func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let i = (y * width + x) * 4
            return (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
        }
        // The margin color is taken from the top-left corner; it must be near white or near black.
        let bg = pixel(0, 0)
        let brightness = (bg.0 + bg.1 + bg.2) / 3
        guard brightness > 220 || brightness < 35 else { return nil }
        func isMargin(_ x: Int, _ y: Int) -> Bool {
            let p = pixel(x, y)
            return abs(p.0 - bg.0) <= tolerance && abs(p.1 - bg.1) <= tolerance && abs(p.2 - bg.2) <= tolerance
        }
        func rowIsMargin(_ y: Int) -> Bool { (0..<width).allSatisfy { isMargin($0, y) } }
        func columnIsMargin(_ x: Int, _ rows: ClosedRange<Int>) -> Bool { rows.allSatisfy { isMargin(x, $0) } }

        let maxRows = Int(Double(height) * maxShare), maxColumns = Int(Double(width) * maxShare)
        var top = 0, bottom = height - 1
        while top < maxRows, rowIsMargin(top) { top += 1 }
        while height - 1 - bottom < maxRows, bottom > top, rowIsMargin(bottom) { bottom -= 1 }
        var left = 0, right = width - 1
        if trim == .allSides {
            while left < maxColumns, columnIsMargin(left, top...bottom) { left += 1 }
            while width - 1 - right < maxColumns, right > left, columnIsMargin(right, top...bottom) { right -= 1 }
        }
        // Keep a one-pixel edge so lines touching the margin aren't clipped.
        top = max(top - 1, 0); bottom = min(bottom + 1, height - 1)
        if trim == .allSides { left = max(left - 1, 0); right = min(right + 1, width - 1) }
        let box = Box(minX: left, minY: top, maxX: right, maxY: bottom)
        return box == Box(minX: 0, minY: 0, maxX: width - 1, maxY: height - 1) ? nil : box
    }
}
