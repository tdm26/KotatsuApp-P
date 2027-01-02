import XCTest
@testable import Kotatsu

final class ScriptedSiteTests: XCTestCase {
    func testJSONInsideAScript() {
        let code = #"var a = 1; var pages = [{"t":"a ] \" }"},{"t":"é"}]; var b = [2];"#
        XCTAssertEqual((SelectorRepository.json(after: "var pages = ", in: code) as? [[String: String]])?.map { $0["t"] }, ["a ] \" }", "é"])
        XCTAssertNil(SelectorRepository.json(after: "missing", in: code))
        XCTAssertNil(SelectorRepository.json(after: "var pages = ", in: "var pages = [1, 2"))
    }

    func testMangaMana() throws {
        let urls = try SelectorRepository.mangaManaPages(#"var pages = [{"image":"01.jpg","version":3}]; var next_chapter = 1"#, hosts: #"var cdn = "cdn2";"#,
                                                         address: "https://www.manga-mana.com/m/hero/12", domain: "www.manga-mana.com")
        XCTAssertEqual(urls.map(\.absoluteString), ["https://cdn2.manga-mana.com/uploads/manga/hero/chapters_fr/12/01.jpg?3"])
        let found = SelectorRepository.mangaManaResults([["slug": "hero", "name": "Hero", "caution": 2]], client: SiteClient(domain: "www.manga-mana.com", name: "MangaMana"))
        XCTAssertEqual(found.map(\.id), ["/m/hero"])
        XCTAssertEqual(found.first?.contentRating, .pornographic)
    }
}
