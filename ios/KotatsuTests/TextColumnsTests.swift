import UIKit
import XCTest
@testable import Kotatsu

final class TextColumnsTests: XCTestCase {
    /// Blocks of ink of 20 by 20 that stand for letters.
    private func ink(_ letters: [(Int, Int)], width: Int = 600, height: Int = 600) -> TextColumns.Ink {
        var grey = [UInt8](repeating: 255, count: width * height)
        for letter in letters {
            for y in letter.1..<letter.1 + 20 { for x in letter.0..<letter.0 + 20 { grey[y * width + x] = 0 } }
        }
        return .init(width: width, height: height, grey: grey)
    }

    func testFindsColumnsFromTheRight() {
        let right: [(Int, Int)] = (0..<5).map { (300, 100 + $0 * 24) }
        let left: [(Int, Int)] = (0..<4).map { (272, 100 + $0 * 24) }
        let page = ink(right + left)
        let columns = TextColumns.find(in: page)
        XCTAssertEqual(columns, [.init(left: 300, top: 100, right: 320, bottom: 216), .init(left: 272, top: 100, right: 292, bottom: 192)])
        XCTAssertEqual(columns.map { TextColumns.cells(of: $0, in: page).count }, [5, 4])
    }

    func testALineIsNotAColumn() {
        XCTAssertEqual(TextColumns.find(in: ink((0..<6).map { (100 + $0 * 24, 100) })), [])
    }

    func testPiecesTouchingAtACornerAreOne() {
        XCTAssertEqual(TextColumns.pieces(of: ink([(100, 100), (120, 120)])), [.init(left: 100, top: 100, right: 140, bottom: 140)])
    }

    func testOnlyReadsWhatLooksLikeText() {
        XCTAssertTrue(TextColumns.isPlausible("明日学校に", letters: 5))
        XCTAssertFalse(TextColumns.isPlausible("一I\\/ l", letters: 5))
        XCTAssertFalse(TextColumns.isPlausible("はい", letters: 9))
        let english = SpeechBubbles.Line(text: "This page is in English, so there is no need to look for any columns", box: .zero)
        XCTAssertFalse(TextColumns.mayHaveColumns([english]))
        XCTAssertTrue(TextColumns.mayHaveColumns([]))
    }

    func testBitsOfAColumnTakenForALineAreDropped() {
        let column = SpeechBubbles.Line(text: "明日学校に", box: CGRect(x: 0.5, y: 0.1, width: 0.05, height: 0.3), isColumn: true)
        let bit = SpeechBubbles.Line(text: "日", box: CGRect(x: 0.5, y: 0.15, width: 0.05, height: 0.05))
        let line = SpeechBubbles.Line(text: "いいえ", box: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05))
        XCTAssertEqual(TextColumns.merged([bit, line], [column]).map(\.text), ["いいえ", "明日学校に"])
    }

    /// The real thing, with the text recognition of the device.
    func testReadsAJapaneseColumn() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 1000), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1000, height: 1000))
            for (index, column) in ["明日学校に", "行きます"].enumerated() {
                for (row, letter) in column.enumerated() {
                    (String(letter) as NSString).draw(at: CGPoint(x: 500 - index * 56, y: 200 + row * 44),
                                                      withAttributes: [.font: UIFont.systemFont(ofSize: 40, weight: .medium), .foregroundColor: UIColor.black])
                }
            }
        }
        let bubbles = try await PageTextRecognizer.bubbles(in: image, rightToLeft: true)
        XCTAssertEqual(bubbles.map(\.text), ["明日学校に行きます"])
    }
}
