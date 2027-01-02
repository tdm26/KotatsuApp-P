import SwiftUI

/// The colour a page has along its sides, so the reader's background can go on in it.
struct PageEdge: Equatable, Sendable {
    let red, green, blue: Int

    var color: Color { Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }

    /// Nil when the drawing goes up to the edge, because then no single colour fits.
    static func find(in pixels: BubblePainter.Pixels) -> PageEdge? {
        let sides = (0..<pixels.height).flatMap { [pixels.colour(1, $0), pixels.colour(pixels.width - 2, $0)] }
        guard !sides.isEmpty else { return nil }
        let usual = (0..<3).map { channel in sides.map { $0[channel] }.sorted()[sides.count / 2] }
        let alike = sides.filter { colour in zip(colour, usual).allSatisfy { abs($0 - $1) < 24 } }.count
        guard alike * 10 >= sides.count * 6 else { return nil }
        return PageEdge(red: usual[0], green: usual[1], blue: usual[2])
    }

    static func of(_ image: UIImage) async -> PageEdge? {
        await Task.detached(priority: .utility) {
            image.cgImage.flatMap { BubblePainter.Pixels($0) }.flatMap { find(in: $0) }
        }.value
    }
}
