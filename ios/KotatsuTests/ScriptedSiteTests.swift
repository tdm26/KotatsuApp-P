import SwiftSoup
import XCTest
@testable import Kotatsu

final class ScriptedSiteTests: XCTestCase {
    private func page(_ html: String, _ address: String = "https://example.org/") throws -> Document { try SwiftSoup.parse(html, address) }
    private func site(_ id: String) throws -> SelectorRepository {
        SelectorRepository(site: try XCTUnwrap(SelectorRepository.sites.first { $0.id == id }))
    }

    func testJSONInsideAScript() {
        let code = #"var a = 1; var pages = [{"t":"a ] \" }"},{"t":"é"}]; var b = [2];"#
        XCTAssertEqual((SelectorRepository.json(after: "var pages = ", in: code) as? [[String: String]])?.map { $0["t"] }, ["a ] \" }", "é"])
        XCTAssertNil(SelectorRepository.json(after: "missing", in: code))
        XCTAssertNil(SelectorRepository.json(after: "var pages = ", in: "var pages = [1, 2"))
    }

    func testAnimeBootstrap() throws {
        let list = try site("NEUMANGA").parseList(try page("""
        <div class="col-6"><div class="product__item"><a href="https://neumanga.xyz/manga/x"><div class="product__item__pic" data-setbg="/covers/x.jpg"></div></a>
        <div class="product__item__text"><h5>Hero X</h5></div></div></div>
        """))
        XCTAssertEqual(list.map(\.title), ["Hero X"])
        XCTAssertEqual(list.first?.coverURL?.absoluteString, "https://neumanga.xyz/covers/x.jpg")
        let script = try page(#"<script>var pages = [{"page_image":"https:\/\/i.example\/1.jpg"},{"page_image":"https:\/\/i.example\/2.jpg"}];</script>"#)
        XCTAssertEqual(try SelectorRepository.animeBootstrapPages(script).map(\.lastPathComponent), ["1.jpg", "2.jpg"])
        let images = try page(#"<div class="read-img"><img src="x.gif" onerror="this.onerror=null;this.src=`https://i.example/3.jpg`;"></div>"#)
        XCTAssertEqual(try SelectorRepository.animeBootstrapPages(images).map(\.absoluteString), ["https://i.example/3.jpg"])
    }

    func testSinmhKeepsTheSitesOrder() throws {
        let chapters = try site("YKMH").parseChapters(try page(#"<ul id="chapter-list-1"><li><a href="/a/1.html">第1话</a></li><li><a href="/a/2.html">第2话</a></li></ul>"#))
        XCTAssertEqual(chapters.map(\.id), ["/a/1.html", "/a/2.html"])
        let urls = SelectorRepository.sinmhPages(#"var chapterImages = ["1.jpg","\/b\/2.jpg","http:\/\/c.example\/3.jpg"];var chapterPath = "images/x/";var y"#,
                                                 settings: #"{"domain":["http://img.example"]}"#)
        XCTAssertEqual(urls.map(\.absoluteString), ["https://img.example/images/x/1.jpg", "https://img.example/b/2.jpg", "https://c.example/3.jpg"])
    }

    func testLikeMangaToken() throws {
        let list = Data(#"["manga\/x\/1.jpg","manga\/x\/2.jpg"]"#.utf8).base64EncodedString()
        let token = "a." + Data(#"{"data":"\#(list)"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "") + ".b"
        let document = try page(#"<div class="reading"><input id="next_img_token" value="\#(token)"><div class="reading-detail"><img src="https://cdn.example/manga/x/1.jpg"></div></div>"#)
        XCTAssertEqual(try SelectorRepository.likeMangaPages(document).map(\.absoluteString), ["https://cdn.example/manga/x/1.jpg", "https://cdn.example/manga/x/2.jpg"])
    }

    func testMangaMana() throws {
        let urls = try SelectorRepository.mangaManaPages(#"var pages = [{"image":"01.jpg","version":3}]; var next_chapter = 1"#, hosts: #"var cdn = "cdn2";"#,
                                                         address: "https://www.manga-mana.com/m/hero/12", domain: "www.manga-mana.com")
        XCTAssertEqual(urls.map(\.absoluteString), ["https://cdn2.manga-mana.com/uploads/manga/hero/chapters_fr/12/01.jpg?3"])
        let found = SelectorRepository.mangaManaResults([["slug": "hero", "name": "Hero", "caution": 2]], client: SiteClient(domain: "www.manga-mana.com", name: "MangaMana"))
        XCTAssertEqual(found.map(\.id), ["/m/hero"])
        XCTAssertEqual(found.first?.contentRating, .pornographic)
    }

    func testHangTruyen() {
        let chapters = SelectorRepository.hangTruyenChapters(["slug": "truyen/x", "chapters": [
            ["slug": "chap-2", "name": "Chapter 2", "index": 2], ["slug": "chap-1", "name": "Chapter 1", "index": 1, "releasedAt": "2025-01-02T03:04:05.000Z"]
        ]])
        XCTAssertEqual(chapters.map(\.id), ["/truyen/x/chap-1", "/truyen/x/chap-2"])
        XCTAssertNotNil(chapters.first?.publishedAt)
        XCTAssertEqual(SelectorRepository.hangTruyenPages(["images": [["path": "https://i.example/2.jpg", "index": 1], ["path": "https://i.example/1.jpg", "index": 0]]]).map(\.lastPathComponent), ["1.jpg", "2.jpg"])
    }
}
