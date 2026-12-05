import Foundation
import XCTest
@testable import Kotatsu

final class AdaptiveLayoutTests: XCTestCase {
    let phonePortrait = CGSize(width: 393, height: 852)
    let phoneLandscape = CGSize(width: 852, height: 393)
    let foldableOpen = CGSize(width: 1000, height: 780)   // wide inner screen of a foldable
    let splitHalf = CGSize(width: 507, height: 1024)      // iPad Split View, half width
    let nearlySquare = CGSize(width: 700, height: 740)

    func testShapes() {
        XCTAssertEqual(AdaptiveLayout.shape(of: phonePortrait), .tall)
        XCTAssertEqual(AdaptiveLayout.shape(of: phoneLandscape), .wide)
        XCTAssertEqual(AdaptiveLayout.shape(of: foldableOpen), .wide)
        XCTAssertEqual(AdaptiveLayout.shape(of: splitHalf), .tall)
        XCTAssertEqual(AdaptiveLayout.shape(of: nearlySquare), .other)
        XCTAssertEqual(AdaptiveLayout.shape(of: CGSize(width: 500, height: 480)), .other)
        XCTAssertEqual(AdaptiveLayout.shape(of: .zero), .other)
    }

    func testWideOpensAsBook() {
        let ltr = AdaptiveLayout.resolve(chosen: .leftToRight, size: foldableOpen, enabled: true)
        XCTAssertEqual(ltr, .init(mode: .leftToRight, book: true))
        let rtl = AdaptiveLayout.resolve(chosen: .rightToLeft, size: phoneLandscape, enabled: true)
        XCTAssertEqual(rtl, .init(mode: .rightToLeft, book: true))
        let vertical = AdaptiveLayout.resolve(chosen: .vertical, size: foldableOpen, enabled: true)
        XCTAssertEqual(vertical, .init(mode: .leftToRight, book: true))
        let webtoon = AdaptiveLayout.resolve(chosen: .webtoon, size: foldableOpen, enabled: true)
        XCTAssertEqual(webtoon, .init(mode: .webtoon, book: false))
    }

    func testTallScrollsDown() {
        XCTAssertEqual(AdaptiveLayout.resolve(chosen: .leftToRight, size: phonePortrait, enabled: true).mode, .webtoon)
        XCTAssertEqual(AdaptiveLayout.resolve(chosen: .rightToLeft, size: splitHalf, enabled: true).mode, .webtoon)
        XCTAssertEqual(AdaptiveLayout.resolve(chosen: .vertical, size: phonePortrait, enabled: true).mode, .vertical)
    }

    func testOffKeepsChosenMode() {
        XCTAssertEqual(AdaptiveLayout.resolve(chosen: .leftToRight, size: phonePortrait, enabled: false), .init(mode: .leftToRight, book: false))
        XCTAssertEqual(AdaptiveLayout.resolve(chosen: .rightToLeft, size: nearlySquare, enabled: true), .init(mode: .rightToLeft, book: false))
    }
}

@MainActor
final class WebtoonStripStateTests: XCTestCase {
    func testWaitsForVisiblePagesToLoad() {
        let strip = WebtoonStripState()
        XCTAssertFalse(strip.isWaitingForPages)
        strip.setVisible(3, true)
        strip.setVisible(4, true)
        strip.setSettled(3, true)
        XCTAssertTrue(strip.isWaitingForPages)
        strip.setSettled(4, true)
        XCTAssertFalse(strip.isWaitingForPages)
        strip.setVisible(5, true)
        XCTAssertTrue(strip.isWaitingForPages)
        strip.setVisible(5, false)
        XCTAssertFalse(strip.isWaitingForPages)
        strip.reset()
        XCTAssertTrue(strip.visible.isEmpty && strip.settled.isEmpty)
    }
}
