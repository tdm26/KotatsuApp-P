import SwiftSoup
import XCTest
@testable import Kotatsu

final class MmrcmsTests: XCTestCase {
    private func page(_ html: String) throws -> Document { try SwiftSoup.parse(html, "https://example.org/") }

    func testMmrcmsListAndChapters() throws {
        let site = MmrcmsRepository(site: MmrcmsRepository.sites[0])
        let list = try site.parseList(try page("""
        <div class="media"><a href="https://readcomicsonline.ru/comic/batman-2016"><img src="/uploads/manga/batman-2016/cover/cover_250x350.jpg"></a>
        <div class="media-body"><h5 class="media-heading"><a href="/comic/batman-2016">Batman (2016-)</a></h5></div></div>
        <div class="manga-item"><h3><a href="/comic/saga">Saga</a></h3></div>
        """))
        XCTAssertEqual(list.map(\.title), ["Batman (2016-)", "Saga"])
        XCTAssertEqual(list.map(\.id), ["/comic/batman-2016", "/comic/saga"])
        XCTAssertEqual(list[1].coverURL?.path, "/uploads/manga/saga/cover/cover_250x350.jpg")

        let details = try site.parseDetails(try page("""
        <h2 class="widget-title">Batman (2016-)</h2><dl class="dl-horizontal"><dt>Status</dt><dd>Ongoing</dd>
        <dt>Author(s)</dt><dd>Tom King</dd><dt>Categories</dt><dd><a>DC Comics</a></dd></dl><div class="well"><p>Gotham.</p></div>
        <ul class="chapters"><li><h5><a href="/comic/batman-2016/2">Batman (2016-) #2</a></h5><div class="date-chapter-title-rtl">03 Jan. 2020</div></li>
        <li><h5><a href="/comic/batman-2016/1">Batman (2016-) #1</a></h5></li></ul>
        """), id: "/comic/batman-2016")
        XCTAssertEqual(details.manga.status, "Ongoing")
        XCTAssertEqual(details.manga.authors, ["Tom King"])
        XCTAssertEqual(details.manga.tags, ["DC Comics"])
        XCTAssertEqual(details.chapters.map(\.chapterNumber), ["1", "2"])
        XCTAssertNotNil(details.chapters[1].publishedAt)
    }

    func testMmrcmsSearchBoxAnswer() {
        let site = MmrcmsRepository(site: MmrcmsRepository.sites[2])
        let answer: [String: Any] = ["suggestions": [["value": "One Piece", "data": "one_piece"], ["value": ""]]]
        XCTAssertEqual(site.suggestions(answer, like: "/bleach").map(\.id), ["/one_piece"])
        XCTAssertEqual(site.suggestions(answer, like: "/manga/bleach").map(\.id), ["/manga/one_piece"])
        XCTAssertTrue(site.suggestions([], like: "/bleach").isEmpty)
    }
}
