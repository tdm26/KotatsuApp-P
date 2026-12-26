import XCTest
@testable import Kotatsu

final class MangAdventureTests: XCTestCase {
    func testMangAdventure() {
        let site = MangAdventureRepository(site: MangAdventureRepository.sites[0])
        let list = site.parseList([["slug": "a", "title": "A", "cover": "/media/a.jpg", "url": "/reader/a/", "chapters": 3], ["slug": "b", "title": "B", "chapters": NSNull()]])
        XCTAssertEqual(list.map(\.id), ["a"])
        XCTAssertEqual(list.first?.coverURL?.absoluteString, "https://arc-relight.com/media/a.jpg")
        let chapters = MangAdventureRepository.parseChapters([
            ["id": 3, "number": 1.5, "volume": 2, "title": "C", "published": "1700000000"], ["id": 2, "number": 4, "volume": 1, "title": "B", "groups": ["G"]]
        ])
        XCTAssertEqual(chapters.map(\.id), ["2", "3"])
        XCTAssertEqual(chapters.map(\.chapterNumber), ["4", "1.5"])
        XCTAssertEqual(chapters.last?.publishedAt, Date(timeIntervalSince1970: 1_700_000_000))
    }
}
