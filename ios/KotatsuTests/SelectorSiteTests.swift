import SwiftSoup
import XCTest
@testable import Kotatsu

final class SelectorSiteTests: XCTestCase {
    private func page(_ html: String) throws -> Document { try SwiftSoup.parse(html, "https://example.org/") }

    func testVyManga() throws {
        let site = SelectorRepository(site: try XCTUnwrap(SelectorRepository.sites.first { $0.id == "VYMANGA" }))
        let list = try site.parseList(try page("""
        <div class="comic-item"><a href="https://vymanga.net/manga/one"><div class="comic-image"><img data-src="https://cdn.example/one.jpg"></div>
        <div class="comic-title">One</div></a></div>
        """))
        XCTAssertEqual(list.map(\.title), ["One"])
        XCTAssertEqual(list.map(\.id), ["/manga/one"])
        XCTAssertEqual(list[0].coverURL?.lastPathComponent, "one.jpg")

        let chapters = try site.parseChapters(try page("""
        <div class="list"><div class="list-group"><a href="https://reader.example/rds/2"><span>Chapter 2.5</span><p>2 days ago</p></a>
        <a href="/rds/1"><span>Chapter 1</span><p>Jan 05, 2024</p></a></div></div>
        """))
        XCTAssertEqual(chapters.map(\.id), ["/rds/1", "https://reader.example/rds/2"])
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "2.5"])
        XCTAssertTrue(chapters.allSatisfy { $0.publishedAt != nil })
    }

    func testComicNumbersFollowTheHash() {
        XCTAssertEqual(SelectorRepository.number("Batman 2016 #12"), "12")
        XCTAssertEqual(SelectorRepository.number("Chapter 7"), "7")
    }

    func testBatCave() throws {
        let site = BatCaveRepository()
        let details = try site.parseDetails(try page("""
        <h1>Saga</h1><ul><li>Publisher: Image</li><li>Release type: Ongoing</li></ul>
        <script>window.__DATA__ = {"news_id":7,"chapters":[{"id":12,"posi":2,"title":"Saga #2","date":"02.03.2024"},{"id":11,"posi":1,"title":"Saga #1"}]};
        other();</script>
        """), id: "/7-saga.html")
        XCTAssertEqual(details.manga.authors, ["Image"])
        XCTAssertEqual(details.manga.status, "Ongoing")
        XCTAssertEqual(details.chapters.map(\.id), ["/reader/7/11", "/reader/7/12"])
        XCTAssertEqual(details.chapters.map(\.chapterNumber), ["1", "2"])
    }
}

final class StartScreenTests: XCTestCase {
    func testEveryStartScreenIsATab() {
        XCTAssertNil(StartScreen.lastUsed.tab)
        XCTAssertTrue(StartScreen.allCases.filter { $0 != .lastUsed }.allSatisfy { $0.tab != nil })
    }
}
