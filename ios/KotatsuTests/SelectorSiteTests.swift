import SwiftSoup
import XCTest
@testable import Kotatsu

final class SelectorSiteTests: XCTestCase {
    private func page(_ html: String) throws -> Document { try SwiftSoup.parse(html, "https://example.org/") }

    func testVyManga() throws {
        let site = SelectorRepository(site: try XCTUnwrap(SelectorRepository.sites.first { $0.id == "VYMANGA" }))
        let list = try site.parseList(try page("""
        <div class="comic-item"><a href="https://mangavyvy.net/manga/one"><div class="comic-image"><img data-src="https://cdn.example/one.jpg"></div>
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
}

final class StartScreenTests: XCTestCase {
    func testEveryStartScreenIsATab() {
        XCTAssertNil(StartScreen.lastUsed.tab)
        XCTAssertTrue(StartScreen.allCases.filter { $0 != .lastUsed }.allSatisfy { $0.tab != nil })
    }
}
