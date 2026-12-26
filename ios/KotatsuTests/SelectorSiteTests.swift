import SwiftSoup
import XCTest
@testable import Kotatsu

final class SelectorSiteTests: XCTestCase {
    private func page(_ html: String) throws -> Document { try SwiftSoup.parse(html, "https://example.org/") }

    func testComicHubFree() throws {
        let site = SelectorRepository(site: try XCTUnwrap(SelectorRepository.sites.first { $0.id == "MYCOMICLIST" }))
        let list = try site.parseList(try page("""
        <div class="cartoon-box"><a href="/comic/saga"><img data-src="https://cdn.example/saga.jpg"></a>
        <div class="detail"><h3><a href="https://comichubfree.com/comic/saga">Saga</a></h3></div></div>
        """))
        XCTAssertEqual(list.map(\.title), ["Saga"])
        XCTAssertEqual(list.map(\.id), ["/comic/saga"])
        XCTAssertEqual(list[0].coverURL?.lastPathComponent, "saga.jpg")

        let chapters = try site.parseChapters(try page("""
        <div class="episode-list"><table><tr><td><a href="/saga/issue-2">Saga #2</a></td></tr><tr><td><a href="/saga/issue-1">Saga #1</a></td></tr></table></div>
        """))
        XCTAssertEqual(chapters.map(\.id), ["/saga/issue-1", "/saga/issue-2"])
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "2"])
    }

    func testTitlesBesideTheLink() throws {
        let site = SelectorRepository(site: try XCTUnwrap(SelectorRepository.sites.first { $0.id == "TRUYENQQ" }))
        let list = try site.parseList(try page("""
        <div id="main_homepage"><ul><li><a href="https://truyenqqgo.com/truyen-tranh/naruto-1"><img src="https://cdn.example/n.jpg">9.1</a><div class="book_name">Naruto</div></li></ul></div>
        """))
        XCTAssertEqual(list.map(\.title), ["Naruto"])
        XCTAssertEqual(list.map(\.id), ["/truyen-tranh/naruto-1"])
        XCTAssertEqual(site.source.language, "vi")
        XCTAssertEqual(SelectorRepository.status("En cours"), "Ongoing")
        XCTAssertEqual(SelectorRepository.status("Hoàn Thành"), "Completed")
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
