import SwiftSoup
import XCTest
@testable import Kotatsu

final class SmallFamiliesTests: XCTestCase {
    func testNineManga() throws {
        let site = NineMangaRepository(site: NineMangaRepository.sites[0])
        let list = try site.parseList(SwiftSoup.parse(#"<ul class="direlist"><li><dl><dt><a href="https://www.ninemanga.com/manga/X.html"><img src="https://a.b/c.jpg"></a></dt><dd><a class="bookname" href="/manga/X.html">X</a><p>Story</p></dd></dl></li></ul>"#))
        XCTAssertEqual(list.map(\.id), ["/manga/X.html"])
        let details = try site.parseDetails(SwiftSoup.parse(#"<div class="manga"><div class="bookintro"><h1 itemprop="name">Room 7 Manga</h1><li itemprop="genre"><a>Drama</a></li><li><a class="red">Completed</a></li><p itemprop="description"><b>Summary:</b> Story</p></div><div class="chapterbox"><ul class="sub_vol_ul"><li><a class="chapter_list_a" href="/chapter/X/2.html">Room 7 12</a><span>Jan 5, 2024</span></li><li><a class="chapter_list_a" href="/chapter/X/1.html">Room 7 11</a></li></ul></div></div>"#), id: "/manga/X.html")
        XCTAssertEqual(details.manga.title, "Room 7")
        XCTAssertEqual(details.manga.description, "Story")
        XCTAssertEqual(details.manga.status, "Completed")
        XCTAssertEqual(details.chapters.map(\.chapterNumber), ["11", "12"])
        XCTAssertNotNil(details.chapters.last?.publishedAt)
    }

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

    func testFuzzyDoodle() throws {
        let site = FuzzyDoodleRepository(site: FuzzyDoodleRepository.sites[1])
        let chapters = try site.parseChapters(SwiftSoup.parse(#"<div id="chapters-list"><a href="https://lelscanfr.com/manga/x/12-5"><div class="gap-2">Chapitre 12.5</div><div class="gap-3"><span>il y a 2 jours</span></div></a></div>"#))
        XCTAssertEqual(chapters.first?.chapterNumber, "12.5")
        XCTAssertEqual(chapters.first?.id, "/manga/x/12-5")
        XCTAssertNotNil(chapters.first?.publishedAt)
    }
}
