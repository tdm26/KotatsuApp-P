import SwiftSoup
import XCTest
@testable import Kotatsu

final class EuropeanReadersTests: XCTestCase {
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

    func testScanListSearchAndChapters() throws {
        let site = ScanRepository(site: ScanRepository.sites[1])
        let list = #"<div class="series"><a class="link-series" href="/manga/one"><h3>One</h3></a><img data-src="https://a.b/1.jpg"></div>"#
        XCTAssertEqual(try site.parseList(try page(list)).map(\.title), ["One"])
        let answer = String(decoding: try JSONSerialization.data(withJSONObject: list, options: .fragmentsAllowed), as: UTF8.self)
        XCTAssertEqual(ScanRepository.html(in: answer), list)

        let chapters = try site.parseChapters(try page("""
        <div class="chapters-list"><div class="col-chapter"><a href="/manga/one/12"><h5>Chapitre 12<div>01-31-2024</div></h5></a></div>
        <div class="col-chapter"><a href="/manga/one/11"><h5>Chapitre 11<div>01-24-2024</div></h5></a></div></div>
        """))
        XCTAssertEqual(chapters.map(\.id), ["/manga/one/11", "/manga/one/12"])
        XCTAssertEqual(chapters.map(\.chapterNumber), ["11", "12"])
        XCTAssertNotNil(chapters[0].publishedAt)
    }
}
