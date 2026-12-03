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

    /// `point` is in 0...1 on both axes. In right-to-left mode previous and next swap,
    /// so "next" is always the direction the story goes.
    func action(at point: CGPoint, rightToLeft: Bool = false) -> TapAction {
        let column = min(2, max(0, Int(point.x * 3)))
        let row = min(2, max(0, Int(point.y * 3)))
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
