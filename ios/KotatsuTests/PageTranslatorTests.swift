import XCTest
@testable import Kotatsu

final class PageTranslatorTests: XCTestCase {
    /// White paper with a black frame around the given bubble.
    private func page(bubble: ClosedRange<Int>) -> BubblePainter.Pixels {
        var bytes = [UInt8](repeating: 0, count: 100 * 100 * 4)
        for y in bubble { for x in bubble { for channel in 0..<3 { bytes[(y * 100 + x) * 4 + channel] = 255 } } }
        return .init(width: 100, height: 100, bytes: bytes)
    }

    func testTranslationsUseTheEmptyRoomInTheBubble() throws {
        let pixels = page(bubble: 20...79)
        let room = try XCTUnwrap(BubblePainter.rooms(for: [CGRect(x: 0.45, y: 0.3, width: 0.1, height: 0.4)], in: pixels).first)
        XCTAssertEqual(room.paper, [255, 255, 255])
        XCTAssertGreaterThan(room.area.width, 40)
        // Never over the bubble's edge.
        XCTAssertTrue(CGRect(x: 20, y: 20, width: 60, height: 60).contains(room.area), "\(room.area)")
    }

    func testTranslationsDoNotCoverEachOther() {
        let boxes = [CGRect(x: 0.3, y: 0.3, width: 0.1, height: 0.4), CGRect(x: 0.6, y: 0.3, width: 0.1, height: 0.4)]
        let rooms = BubblePainter.rooms(for: boxes, in: page(bubble: 5...94))
        XCTAssertEqual(rooms.count, 2)
        XCTAssertFalse(rooms[0].area.intersects(rooms[1].area))
    }

    func testLettersShrinkUntilTheTextFits() {
        let room = CGSize(width: 120, height: 60)
        let short = BubblePainter.font(for: "Hi!", in: room, from: 8, to: 40)
        let long = BubblePainter.font(for: "I never thought I would see you here again after all this time", in: room, from: 8, to: 40)
        XCTAssertEqual(short.pointSize, 40)
        XCTAssertLessThan(long.pointSize, 20)
    }

    func testColumnsAreReadFromTheRight() {
        func column(_ text: String, _ x: Double) -> SpeechBubbles.Line {
            .init(text: text, box: CGRect(x: x, y: 0.1, width: 0.04, height: 0.3), isColumn: true)
        }
        let lines = [column("行きます", 0.1), column("学校に", 0.15), column("私は", 0.2), column("はい", 0.7)]
        let bubbles = SpeechBubbles.make(lines, panels: PanelFinder.wholePage, rightToLeft: true)
        XCTAssertEqual(bubbles.map(\.text), ["はい", "私は学校に行きます"])
        XCTAssertEqual(bubbles.last?.box.minX ?? 0, 0.1, accuracy: 0.001)
    }

    @MainActor
    func testTranslationIsRememberedForEachTitle() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "translator-\(UUID().uuidString)"))
        PageTranslator.remember(true, for: "a", in: defaults)
        PageTranslator.remember(true, for: "a", in: defaults)
        XCTAssertTrue(PageTranslator.remembers("a", in: defaults))
        XCTAssertFalse(PageTranslator.remembers("b", in: defaults))
        PageTranslator.remember(false, for: "a", in: defaults)
        XCTAssertFalse(PageTranslator.remembers("a", in: defaults))
    }

    func testBackgroundTakesTheColourOfThePagesSides() {
        XCTAssertEqual(PageEdge.find(in: .init(width: 10, height: 10, bytes: [UInt8](repeating: 250, count: 400))), PageEdge(red: 250, green: 250, blue: 250))
        // A drawing up to the edge has no single colour.
        let drawing = (0..<400).map { UInt8($0 / 40 * 25) }
        XCTAssertNil(PageEdge.find(in: .init(width: 10, height: 10, bytes: drawing)))
    }

    @MainActor
    func testTooManyLongPagesAreLetGo() {
        let pages = (1...3).map { URL(string: "https://example.org/\($0)")! }
        XCTAssertEqual(PageTranslator.dropped(from: pages, sizes: [pages[0]: 60, pages[1]: 10], limit: 50), [pages[1]])
        XCTAssertEqual(PageTranslator.dropped(from: pages, sizes: [pages[0]: 20, pages[1]: 10, pages[2]: 30], limit: 50), [pages[2]])
        XCTAssertEqual(PageTranslator.dropped(from: [pages[0]], sizes: [pages[0]: 1, pages[1]: 1], limit: 50), [pages[1]])
    }

    @MainActor
    func testLanguageOfAPage() {
        XCTAssertEqual(PageTranslator.language(of: "私は明日学校に行きます。一緒に行きませんか")?.languageCode, "ja")
        XCTAssertNil(PageTranslator.language(of: "Ah!"))
        XCTAssertEqual(PageTranslator.sentence(" where are you?"), "Where are you?")
    }
}
