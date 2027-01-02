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

    func testABubbleCutInTwoIsDrawnOnBothPictures() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        func plain(_ height: CGFloat, _ colour: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 400, height: height), format: format).image { context in
                colour.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 400, height: height))
            }
        }
        let page = plain(600, .white)
        let joined = BubblePainter.joined(page, before: plain(1000, .white), after: plain(100, .white))
        XCTAssertEqual(joined.above, 280)
        XCTAssertEqual(joined.image.size, CGSize(width: 400, height: 980))
        XCTAssertEqual(BubblePainter.joined(page, before: nil, after: nil).above, 0)

        // From 500 to 700: the last 100 points are on the next picture.
        let lettering = BubblePainter.Lettering(area: CGRect(x: 0.25, y: 1.25, width: 0.5, height: 0.5), paper: [0, 0, 0], text: "", points: 0.03)
        let next = lettering.moved(by: -1.5)
        XCTAssertTrue(next.isCarried)
        func middle(_ image: UIImage, _ y: Int) throws -> [Int] {
            let pixels = try XCTUnwrap(BubblePainter.Pixels(try XCTUnwrap(image.cgImage)))
            return pixels.colour(200, y)
        }
        let first = BubblePainter.draw([lettering], on: page), second = BubblePainter.draw([next], on: page)
        XCTAssertEqual(try middle(first, 595), [0, 0, 0])
        XCTAssertEqual(try middle(first, 480), [255, 255, 255])
        XCTAssertEqual(try middle(second, 5), [0, 0, 0])
        XCTAssertEqual(try middle(second, 120), [255, 255, 255])
    }

    @MainActor
    func testLanguageOfAPage() {
        XCTAssertEqual(PageTranslator.language(of: "私は明日学校に行きます。一緒に行きませんか")?.languageCode, "ja")
        XCTAssertNil(PageTranslator.language(of: "Ah!"))
        XCTAssertEqual(PageTranslator.sentence(" where are you?"), "Where are you?")
    }
}
