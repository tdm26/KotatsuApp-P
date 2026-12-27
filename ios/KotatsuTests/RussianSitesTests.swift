import SwiftSoup
import XCTest
@testable import Kotatsu

final class RussianSitesTests: XCTestCase {
    private func json(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testMangaLib() throws {
        let site = LibSocialRepository(site: LibSocialRepository.sites[0])
        let manga = try XCTUnwrap(site.parseManga(try json(#"{"slug_url":"7965--x","rus_name":"","name":"X","cover":{"default":"https://c.example/x.jpg"},"ageRestriction":{"id":4},"status":{"id":2},"genres":[{"id":1,"name":"Драма"}]}"#)))
        XCTAssertEqual(manga.title, "X")
        XCTAssertEqual(manga.contentRating, .erotica)
        XCTAssertEqual(manga.status, "Completed")
        XCTAssertEqual(site.titleIDs(for: try XCTUnwrap(URL(string: "https://mangalib.org/ru/manga/7965--x?section=info"))), ["7965--x"])

        let chapters = LibSocialRepository.parseChapters(try json(#"{"data":[{"number":"1.5","volume":"2","name":"","branches":[{"branch_id":7,"teams":[{"name":"T"}],"created_at":"1970-01-02T00:00:00.000000Z"},{"branch_id":8,"teams":[],"restricted_view":{"is_open":false}}]}]}"#), manga: "7965--x")
        XCTAssertEqual(chapters.map(\.id), ["/api/manga/7965--x/chapter?number=1.5&volume=2&branch_id=7"])
        XCTAssertEqual(chapters.first?.scanlator, "T")
        XCTAssertEqual(chapters.first?.publishedAt, Date(timeIntervalSince1970: 86_400))

        let servers = try json(#"{"data":{"imageServers":[{"id":"main","url":"https://other.example","site_ids":[2]},{"id":"main","url":"https://img.example","site_ids":[1]}]}}"#)
        let server = try XCTUnwrap(site.imageServer(servers))
        XCTAssertEqual(LibSocialRepository.parsePages(try json(#"{"data":{"pages":[{"url":"//manga/x/1.png"}]}}"#), server: server).map(\.absoluteString), ["https://img.example/manga/x/1.png"])
        XCTAssertEqual(site.parseTags(try json(#"{"data":[{"id":3,"name":"A","site_ids":[1]},{"id":4,"name":"B","site_ids":[3]}]}"#), prefix: "g").map(\.key), ["g3"])
    }

    func testReadManga() throws {
        let site = GroupleRepository(site: GroupleRepository.sites[0])
        let list = try site.parseList(SwiftSoup.parse("""
        <div class="tiles row"><div class="tile"><div class="img"><a href="/berserk"><img class="lazy" data-original="https://c.example/b_p.jpg"></a></div><div class="desc"><h3><a href="/berserk">Берсерк</a></h3></div></div>
        <div class="tile"><div class="desc"><i class="fa fa-user"></i><h3><a href="/list/person/x">Автор</a></h3></div></div></div>
        """))
        XCTAssertEqual(list.map(\.id), ["/berserk"])
        XCTAssertEqual(list.first?.coverURL?.lastPathComponent, "b.jpg")

        let chapters = try site.parseChapters(SwiftSoup.parse("""
        <div id="chapters-list"><table><tr data-num="105" data-vol="2"><td><a class="chapter-link" href="/berserk/vol2/10.5">Берсерк 2 - 10.5</a></td><td class="date">02.01.24</td></tr>
        <tr data-num="10" data-vol="1"><td><a class="chapter-link" href="/berserk/vol1/1">Берсерк 1 - 1</a></td></tr></table></div>
        """), mangaTitle: "Берсерк")
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "10.5"])
        XCTAssertEqual(chapters.map(\.title), ["1 - 1", "2 - 10.5"])
        XCTAssertNotNil(chapters.last?.publishedAt)

        let pages = site.pageURLs("""
        <script>rm_h.readerInit(chapterInfo, [['https://s.example/','',"auto/1.jpg?t=5",800,1200],['','',"/auto/2.jpg",800,1200]], false, [{"path":"https://t.example/"}]);
        </script>
        """)
        XCTAssertEqual(pages.map(\.absoluteString), ["https://s.example/auto/1.jpg?t=5", "https://a.zazaza.me/auto/2.jpg"])
        XCTAssertEqual(GroupleRepository.visitor(in: "window.user_hash = 'abc';"), "abc")
    }

    func testChaptersFromAFile() throws {
        let site = SelectorRepository(site: try XCTUnwrap(SelectorRepository.sites.first { $0.id == "NETTRUYENVIE" }))
        let text = #"{"data":[{"chapter_slug":"chuong-2","chapter_name":"Chapter 2","updated_at":"2026-01-02 03:04:05"},{"chapter_slug":"chuong-1","chapter_name":"Chapter 1"}]}"#
        let chapters = try XCTUnwrap(site.parseChapterFile(text, id: "/truyen-tranh/x"))
        XCTAssertEqual(chapters.map(\.id), ["/truyen-tranh/x/chuong-1", "/truyen-tranh/x/chuong-2"])
        XCTAssertNil(try site.parseChapterFile("<ul></ul>", id: "/x"))
    }
}
