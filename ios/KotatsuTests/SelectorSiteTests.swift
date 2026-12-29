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

    func testAtsumaru() throws {
        let site = AtsumaruRepository()
        let manga = try XCTUnwrap(site.parseManga(["id": "a1", "title": "Moon", "image": "posters/a1.webp", "genres": [["id": "1", "name": "Drama"]]]))
        XCTAssertEqual(manga.coverURL?.absoluteString, "https://atsu.moe/static/posters/a1.webp")
        XCTAssertEqual(manga.tags, ["Drama"])
        let chapters = AtsumaruRepository.parseChapters([["id": "c2", "number": 10.5, "title": "Chapter 10.5"], ["id": "c1", "number": 1]], mangaID: "a1")
        XCTAssertEqual(chapters.map(\.id), ["a1/c1", "a1/c2"])
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "10.5"])
        XCTAssertEqual(site.titleIDs(for: try XCTUnwrap(URL(string: "https://atsu.moe/manga/a1"))), ["a1"])
    }

    func testMangaKatana() throws {
        let site = SelectorRepository(site: try XCTUnwrap(SelectorRepository.sites.first { $0.id == "MANGAKATANA" }))
        let title = try page("""
        <head><link rel="canonical" href="https://mangakatana.com/manga/moon.12"></head><h1 class="logo">Site</h1><h1 class="heading">Moon</h1>
        <div class="genres"><a>Drama</a></div><div class="value status">Ongoing</div>
        <table><tr><td><div class="chapter"><a href="https://mangakatana.com/manga/moon.12/c2">Chapter 2: Up</a></div></td><td><div class="update_time">Dec-29-2026</div></td></tr>
        <tr><td><div class="chapter"><a href="https://mangakatana.com/manga/moon.12/c1">Chapter 1</a></div></td><td><div class="update_time">Dec-15-2026</div></td></tr></table>
        """)
        let only = try XCTUnwrap(site.onlyResult(title))
        XCTAssertEqual(only.id, "/manga/moon.12")
        XCTAssertEqual(only.title, "Moon")
        XCTAssertEqual(only.status, "Ongoing")
        let chapters = try site.parseChapters(title)
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "2"])
        XCTAssertEqual(Calendar.current.dateComponents([.month, .day], from: try XCTUnwrap(chapters.last?.publishedAt)), DateComponents(month: 12, day: 29))
        let code = "var htnc=['x'];var ytaw=['https://i1.example/a/1.jpg','https://i1.example/a/2.jpg',];$('#p').attr('data-src', ytaw[i]);"
        XCTAssertEqual(SelectorRepository.mangaKatanaPages(code).map(\.lastPathComponent), ["1.jpg", "2.jpg"])
        XCTAssertTrue(SelectorRepository.mangaKatanaPages("var a=[];").isEmpty)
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
