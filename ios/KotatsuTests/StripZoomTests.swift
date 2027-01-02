import XCTest
@testable import Kotatsu

final class StripZoomTests: XCTestCase {
    func testWhatIsUnderTheFingersStaysThere() {
        let place = StripZoom.Place().zoomed(to: 2, around: 100, width: 400)
        // 100 points from the middle was drawn at 100, and is drawn at 200 - 100 now.
        XCTAssertEqual(place, .init(scale: 2, x: -100))
        XCTAssertEqual(place.zoomed(to: 1, around: 100, width: 400), .init(scale: 1, x: 0))
    }

    func testTheStripNeverLeavesTheScreen() {
        XCTAssertEqual(StripZoom.Place(scale: 2, x: 900).kept(in: 400).x, 200)
        XCTAssertEqual(StripZoom.Place(scale: 1, x: 50).kept(in: 400).x, 0)
        XCTAssertEqual(StripZoom.Place().zoomed(to: 9, around: 0, width: 400).scale, StripZoom.largest)
    }

    func testTheEndsOfTheStripCanBeSeen() {
        // At twice the size, a quarter of the screen is hidden at the top and at the bottom.
        XCTAssertEqual(StripZoom.shift(scale: 2, height: 800, above: 0, below: 5000), 400)
        XCTAssertEqual(StripZoom.shift(scale: 2, height: 800, above: 150, below: 5000), 100)
        XCTAssertEqual(StripZoom.shift(scale: 2, height: 800, above: 3000, below: 3000), 0)
        XCTAssertEqual(StripZoom.shift(scale: 2, height: 800, above: 5000, below: 0), -400)
        XCTAssertEqual(StripZoom.shift(scale: 1, height: 800, above: 0, below: 0), 0)
    }
}
