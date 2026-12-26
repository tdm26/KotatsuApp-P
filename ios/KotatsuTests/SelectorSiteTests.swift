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

final class MangaParkTests: XCTestCase {
    func testMangaParkFindsPagesInTheRightScript() {
        let scripts = ["var x = 1", #"{"9001":1,"a":"https://m.example/cover.jpg","b":"comic-77","c":"https://s.example/1.webp","d":"https://s.example/2.jpeg?x=1","e":"https://s.example/about"}"#]
        let found = MangaParkRepository.images(in: scripts, chapterID: "/title/77-en-story/9001-chapter-3")
        XCTAssertEqual(found.map(\.lastPathComponent), ["1.webp", "2.jpeg"])
        XCTAssertTrue(MangaParkRepository.images(in: scripts, chapterID: "/title/77-en-story/5-chapter-1").isEmpty)
    }

    func testMangaParkList() throws {
        let html = """
        <div class="grid gap-5"><div class="flex border-b"><a href="/title/77-en-story"><img src="https://m.example/c.jpg"></a><h3><a href="/title/77-en-story">Story</a></h3></div></div>
        """
        let list = try MangaParkRepository(policy: .all).parseList(try SwiftSoup.parse(html, "https://mangapark.net/"))
        XCTAssertEqual(list.map(\.id), ["/title/77-en-story"])
        XCTAssertEqual(list.first?.title, "Story")
    }

    func testMangaKawaiiBuildsPageAddresses() {
        let html = #"var chapter_slug = "12"; var oeuvre_slug = "story"; var chapter_server = "cdn1"; [{"page_image":"01.jpg"},{"page_image":"02.jpg"}]"#
        XCTAssertEqual(MangaKawaiiRepository(language: "fr").images(in: html).map(\.absoluteString),
                       ["https://cdn1.mangakawaii.io/uploads/manga/story/chapters_fr/12/01.jpg", "https://cdn1.mangakawaii.io/uploads/manga/story/chapters_fr/12/02.jpg"])
    }
}
