import SwiftSoup
import XCTest
@testable import Kotatsu

final class WorldSitesTests: XCTestCase {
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

    func testReManga() throws {
        let site = ReMangaRepository()
        let manga = try XCTUnwrap(site.parseManga(try json(#"{"dir":"x","main_name":"X","cover":{"mid":"/media/x.jpg"},"age_limit":{"id":2},"status":{"id":1},"description":"<p>A</p>"}"#)))
        XCTAssertEqual(manga.coverURL?.absoluteString, "https://api.remanga.org/media/x.jpg")
        XCTAssertEqual(manga.contentRating, .erotica)
        XCTAssertEqual(manga.description, "A")
        let chapters = ReMangaRepository.parseChapters([["id": 1, "chapter": "2.5", "is_paid": true], ["id": 2, "chapter": "1", "tome": 1]])
        XCTAssertEqual(chapters.map(\.id), ["2"])
        XCTAssertEqual(ReMangaRepository.parsePages(try json(#"{"pages":[[{"link":"https://i.example/1.jpg"},{"link":"https://i.example/2.jpg"}],{"link":"https://i.example/3.jpg"}]}"#)).map(\.lastPathComponent), ["1.jpg", "2.jpg", "3.jpg"])
    }

    func testKomiic() throws {
        let site = KomiicRepository()
        let manga = try XCTUnwrap(site.parseManga(try json(#"{"id":"12","title":"X","status":"END","imageUrl":"https://c.example/x.jpg","sexyLevel":4,"authors":[{"name":"A"}],"categories":[{"id":"1","name":"愛情"}]}"#)))
        XCTAssertEqual(manga.contentRating, .erotica)
        XCTAssertEqual(manga.status, "Completed")
        let list = try json(#"{"chaptersByComicId":[{"id":"9","serial":"11","type":"chapter"},{"id":"8","serial":"10.5","type":"chapter"},{"id":"7","serial":"1","type":"book"}]}"#)
        XCTAssertEqual(KomiicRepository.parseChapters(list, manga: "12").map(\.id), ["12/7", "12/8", "12/9"])
        XCTAssertEqual(site.parsePages(try json(#"{"imagesByChapterId":[{"kid":"ab"}]}"#)).map(\.absoluteString), ["https://komiic.com/api/image/ab"])
        XCTAssertEqual(site.titleIDs(for: try XCTUnwrap(URL(string: "https://komiic.com/comic/12/chapter/9"))), ["12"])
    }

    func testMediocreToons() throws {
        let site = MediocreToonsRepository()
        let item = try json(#"{"id":5,"nome":"X","imagem":"a.webp","descricao":"<p>D</p>","formato":{"id":8},"status":{"nome":"Hiato"},"capitulos":[{"id":2,"nome":"2","numero":"2"},{"id":1,"nome":"1.5","numero":1.5}]}"#)
        let manga = try XCTUnwrap(site.parseManga(item))
        XCTAssertEqual(manga.coverURL?.absoluteString, "https://storage.mediocretoons.com/obras/5/a.webp")
        XCTAssertEqual(manga.contentRating, .erotica)
        XCTAssertEqual(manga.status, "Hiatus")
        XCTAssertEqual(MediocreToonsRepository.parseChapters(item).map(\.id), ["1", "2"])
        XCTAssertEqual(MediocreToonsRepository.parsePages(try json(#"{"obra":{"id":5},"numero":"2","paginas":[{"src":"1.webp"}]}"#)).map(\.absoluteString),
                       ["https://storage.mediocretoons.com/obras/5/capitulos/2/1.webp"])
    }

    func testBaozimh() throws {
        let site = BaozimhRepository()
        XCTAssertEqual(site.parseList(try json(#"{"items":[{"comic_id":"x-y","name":"X","topic_img":"x.jpg","author":"A"}]}"#)).map(\.id), ["/comic/x-y"])
        let chapters = try site.parseChapters(SwiftSoup.parse("""
        <div id="chapter-items"><div class="comics-chapters"><a href="/user/page_direct?comic_id=x&chapter_slot=0"><span>第1話</span></a></div></div>
        <div id="chapters_other_list"><div class="comics-chapters"><a href="/user/page_direct?comic_id=x&chapter_slot=1"><span>第2話 名</span></a></div></div>
        """))
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "2"])
        let page = try SwiftSoup.parse(#"<button class="pure-button" on="tap:AMP.setState({x: 'https://i.example/1.jpg?t=5'})"></button><a id="next-chapter" href="/comic/chapter/x/0_0_2.html">下一頁</a>"#)
        XCTAssertEqual(try BaozimhRepository.parsePages(page).map(\.absoluteString), ["https://i.example/1.jpg"])
        XCTAssertNotNil(try BaozimhRepository.nextPart(page, part: 2))
        XCTAssertNil(try BaozimhRepository.nextPart(page, part: 3))
    }

    func testChaptersFromAFile() throws {
        let site = SelectorRepository(site: try XCTUnwrap(SelectorRepository.sites.first { $0.id == "NETTRUYENVIE" }))
        let text = #"{"data":[{"chapter_slug":"chuong-2","chapter_name":"Chapter 2","updated_at":"2026-01-02 03:04:05"},{"chapter_slug":"chuong-1","chapter_name":"Chapter 1"}]}"#
        let chapters = try XCTUnwrap(site.parseChapterFile(text, id: "/truyen-tranh/x"))
        XCTAssertEqual(chapters.map(\.id), ["/truyen-tranh/x/chuong-1", "/truyen-tranh/x/chuong-2"])
        XCTAssertNil(try site.parseChapterFile("<ul></ul>", id: "/x"))
    }
}
