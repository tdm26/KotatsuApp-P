import XCTest
@testable import Kotatsu

@MainActor
final class ReadNextTests: XCTestCase {
    private let moon = Manga(id: "1", sourceID: "site", title: "Moon")
    private let rook = Manga(id: "2", sourceID: "site", title: "Rook")
    private let day = Date(timeIntervalSince1970: 1_000)

    func testTitlesLeaveOnceRead() {
        let list = ReadNextList(filename: nil)
        list.add(moon, now: day)
        list.add(rook, now: day + 1)
        XCTAssertEqual(list.waiting { _ in nil }.map(\.title), ["Moon", "Rook"])
        // Read before it was added: it was added to be read again.
        XCTAssertEqual(list.waiting { _ in day - 5 }.map(\.title), ["Moon", "Rook"])
        XCTAssertEqual(list.waiting { $0 == moon.key ? day + 5 : nil }.map(\.title), ["Rook"])
    }

    func testRemovingSyncs() {
        let list = ReadNextList(filename: nil)
        list.add(moon, now: day)
        let old = list.all
        list.remove(moon.key, now: day + 1)
        list.merge(old)
        XCTAssertTrue(list.waiting { _ in nil }.isEmpty)
        list.add(moon, now: day + 2)
        XCTAssertEqual(list.waiting { _ in nil }.count, 1)
    }
}
