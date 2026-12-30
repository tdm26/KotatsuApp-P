import UIKit
import XCTest
@testable import Kotatsu

@MainActor
final class FillWidthTests: XCTestCase {
    func testATapGoesDownThePageBeforeTurningIt() {
        // A page of 2000 points on a screen of 800.
        XCTAssertEqual(PageScroller.target(from: 0, forward: true, height: 800, content: 2000), 640)
        XCTAssertEqual(PageScroller.target(from: 640, forward: true, height: 800, content: 2000), 1200)
        XCTAssertNil(PageScroller.target(from: 1200, forward: true, height: 800, content: 2000))
        XCTAssertEqual(PageScroller.target(from: 1200, forward: false, height: 800, content: 2000), 560)
        XCTAssertEqual(PageScroller.target(from: 560, forward: false, height: 800, content: 2000), 0)
        XCTAssertNil(PageScroller.target(from: 0, forward: false, height: 800, content: 2000))
        XCTAssertNil(PageScroller.target(from: 0, forward: true, height: 800, content: 800))
    }

    func testTwoPagesMeetInTheMiddle() {
        let half = CGSize(width: 400, height: 300), page = CGSize(width: 100, height: 150)
        XCTAssertEqual(PageSide.right.frame(image: page, in: half), CGRect(x: 200, y: 0, width: 200, height: 300))
        XCTAssertEqual(PageSide.left.frame(image: page, in: half), CGRect(x: 0, y: 0, width: 200, height: 300))
        XCTAssertEqual(PageSide.middle.frame(image: page, in: half), CGRect(origin: .zero, size: half))
    }

    func testFillingTheWidthGoesBeforePairsFromTheScreenShape() {
        let wide = CGSize(width: 844, height: 390)
        XCTAssertTrue(PageSpreads.areShown(book: true, mode: .landscape, size: wide, fillsWidth: false))
        XCTAssertFalse(PageSpreads.areShown(book: true, mode: .landscape, size: wide, fillsWidth: true))
        XCTAssertTrue(PageSpreads.areShown(book: false, mode: .always, size: wide, fillsWidth: true))
        XCTAssertFalse(PageSpreads.areShown(book: false, mode: .off, size: wide, fillsWidth: false))
    }

    func testACategoryHasItsOwnReadingMode() throws {
        let settings = ReaderSettingsStore(defaults: try XCTUnwrap(UserDefaults(suiteName: "modes-\(UUID().uuidString)")))
        let manga = UUID(), webtoons = UUID()
        settings.defaultMode = .leftToRight
        settings.setMode(.rightToLeft, forCategory: manga)
        XCTAssertEqual(settings.mode(for: "a", categories: [webtoons, manga]), .rightToLeft)
        XCTAssertEqual(settings.mode(for: "a", tags: ["Manhwa"], categories: [manga]), .rightToLeft)
        XCTAssertEqual(settings.mode(for: "a", categories: [webtoons]), .leftToRight)
        settings.setMode(.vertical, for: "a")
        XCTAssertEqual(settings.mode(for: "a", categories: [manga]), .vertical)
        settings.setMode(nil, forCategory: manga)
        XCTAssertEqual(settings.mode(for: "b", categories: [manga]), .leftToRight)
    }

    func testATallPageStartsAtItsTopWithoutTheBars() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 200), format: format).image { _ in }
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        scrollView.maximumZoomScale = 4
        let imageView = UIImageView(image: image)
        imageView.frame = scrollView.bounds
        scrollView.addSubview(imageView)
        scrollView.contentSize = scrollView.bounds.size
        let coordinator = ZoomableImageView.Coordinator { _ in }
        scrollView.delegate = coordinator
        coordinator.imageView = imageView
        coordinator.fillsWidth = true
        coordinator.fillWidePage(in: scrollView)
        XCTAssertEqual(scrollView.zoomScale, 3, accuracy: 0.01)
        XCTAssertEqual(scrollView.contentOffset.x, 300, accuracy: 1)
        XCTAssertEqual(scrollView.contentOffset.y, 0, accuracy: 1)
        XCTAssertEqual(scrollView.contentInset.left, -300, accuracy: 1)
        // Turned upright, it's a whole page again.
        scrollView.frame = CGRect(x: 0, y: 0, width: 200, height: 300)
        coordinator.fillWidePage(in: scrollView)
        XCTAssertEqual(scrollView.zoomScale, 1, accuracy: 0.01)
        XCTAssertEqual(scrollView.contentInset.left, 0, accuracy: 1)
    }
}
