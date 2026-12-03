import SwiftSoup
import XCTest
@testable import Kotatsu

/// Fixtures follow the HTML of the WordPress Madara and MangaReader themes used by the Android parsers.
final class WordPressParserTests: XCTestCase {
    private let madara = WordPressRepository(site: WordPressSite(id: "TEST_MADARA", name: "Madara Test", language: "en", domain: "madara.example.test", engine: .madara), policy: .all)
    private let reader = WordPressRepository(site: WordPressSite(id: "TEST_READER", name: "Reader Test", language: "en", domain: "reader.example.test", engine: .mangareader), policy: .all)

    func testMadaraListUsesRelativePaths() throws {
        let html = """
        <div class="page-item-detail manga"><div class="item-thumb"><a href="https://madara.example.test/manga/hero-returns/" title="Hero Returns"><img data-src="https://madara.example.test/wp-content/uploads/hero.jpg" src="data:image/gif;base64,AAA"></a></div>
        <div class="item-summary"><div class="post-title font-title"><h3 class="h5"><a href="https://madara.example.test/manga/hero-returns/">Hero Returns</a></h3></div></div></div>
        <div class="page-item-detail manga"><a href="/manga/second/"><img src="/wp-content/uploads/second.jpg"></a><div class="item-summary"><h3><a href="/manga/second/">Second</a></h3></div></div>
        """
        let manga = try madara.parseMadaraList(SwiftSoup.parse(html, "https://madara.example.test"))
        XCTAssertEqual(manga.map(\.id), ["/manga/hero-returns/", "/manga/second/"])
        XCTAssertEqual(manga.map(\.title), ["Hero Returns", "Second"])
        XCTAssertEqual(manga[0].coverURL?.absoluteString, "https://madara.example.test/wp-content/uploads/hero.jpg")
        XCTAssertEqual(manga[1].coverURL?.absoluteString, "https://madara.example.test/wp-content/uploads/second.jpg")
    }

    func testMadaraAjaxFormMatchesAndroid() {
        let form = Dictionary(uniqueKeysWithValues: madara.madaraAjaxForm(query: "", order: .popular, page: 2))
        XCTAssertEqual(form["action"], "madara_load_more")
        XCTAssertEqual(form["page"], "2")
        XCTAssertEqual(form["vars[meta_key]"], "_wp_manga_views")
        XCTAssertEqual(form["template"], "madara-core/content/content-search")
    }

    func testMadaraChaptersAreOldestFirstWithStyle() throws {
        let html = """
        <ul class="main version-chap"><li class="wp-manga-chapter"><a href="https://madara.example.test/manga/hero/chapter-2/">Chapter 2 </a><span class="chapter-release-date"><i>March 5, 2024</i></span></li>
        <li class="wp-manga-chapter"><a href="https://madara.example.test/manga/hero/chapter-1/">Chapter 1</a><span class="chapter-release-date"><a class="c-new-tag" title="2 days ago">new</a></span></li></ul>
        """
        let chapters = try madara.parseMadaraChapters(SwiftSoup.parse(html, "https://madara.example.test"))
        XCTAssertEqual(chapters.map(\.id), ["/manga/hero/chapter-1/?style=list", "/manga/hero/chapter-2/?style=list"])
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "2"])
        XCTAssertNotNil(chapters[0].publishedAt)
        XCTAssertNotNil(chapters[1].publishedAt)
    }

    func testMadaraReaderImages() throws {
        let html = """
        <div class="main-col-inner"><div class="reading-content">
        <div class="page-break no-gaps"><img id="image-0" data-src=" https://cdn.example.test/1.jpg " class="wp-manga-chapter-img"></div>
        <div class="page-break no-gaps"><img id="image-1" src="https://cdn.example.test/2.jpg" class="wp-manga-chapter-img"></div>
        </div></div>
        """
        let urls = try madara.madaraPageURLs(SwiftSoup.parse(html, "https://madara.example.test"))
        XCTAssertEqual(urls.map(\.absoluteString), ["https://cdn.example.test/1.jpg", "https://cdn.example.test/2.jpg"])
    }

    func testMadaraChapterProtectorDecrypts() throws {
        // Made with OpenSSL 3: openssl enc -aes-256-cbc -md md5 -S 0102030405060708 -pass pass:nonce123 (no Salted__ header with -S)
        let script = """
        var wpmangaprotectornonce='nonce123';var chapter_data='{"ct":"ln6dA3ISe/YhCHlTSdCN/IP+9eyS8aEwdMpJpcPt+46i1IH/pQ7Mz4R97RN8f9836YRuELTRkH5wtGTCcduTWgbR33wOnm6VrJO0OdXhXgo=","iv":"x","s":"0102030405060708"}';
        """
        let html = "<script id=\"chapter-protector-data\">\(script)</script>"
        let urls = try madara.madaraPageURLs(SwiftSoup.parse(html, "https://madara.example.test"))
        XCTAssertEqual(urls.map(\.absoluteString), ["https://img.example.test/1.jpg", "https://img.example.test/2.jpg"])
    }

    func testMangaReaderListChaptersAndScriptPages() throws {
        let list = """
        <div class="postbody"><div class="listupd"><div class="bs"><div class="bsx"><a href="https://reader.example.test/manga/tower/" title="Tower"><div class="limit"><img src="https://reader.example.test/c.jpg" class="ts-post-image"></div><div class="tt"> Tower of God </div></a></div></div></div></div>
        """
        let manga = try reader.parseMangaReaderList(SwiftSoup.parse(list, "https://reader.example.test"))
        XCTAssertEqual(manga.first?.id, "/manga/tower/")
        XCTAssertEqual(manga.first?.title, "Tower of God")

        let details = """
        <h1 class="entry-title">Tower of God</h1><div class="entry-content">A tower.</div><div class="wd-full"><span class="mgen"><a>Action</a></span></div>
        <div class="tsinfo"><div class="imptdt">Status <i>Ongoing</i></div></div>
        <div id="chapterlist"><ul><li><a href="https://reader.example.test/tower-chapter-2/"><span class="chapternum">Chapter 2</span><span class="chapterdate">January 2, 2024</span></a></li>
        <li><a href="https://reader.example.test/tower-chapter-1/"><span class="chapternum">Chapter 1</span><span class="chapterdate">January 1, 2024</span></a></li></ul></div>
        """
        let document = try SwiftSoup.parse(details, "https://reader.example.test")
        let info = try reader.parseMangaReaderDetails(document, path: "/manga/tower/")
        XCTAssertEqual(info.title, "Tower of God")
        XCTAssertEqual(info.status, "Ongoing")
        XCTAssertEqual(info.tags, ["Action"])
        let chapters = try reader.parseMangaReaderChapters(document)
        XCTAssertEqual(chapters.map(\.id), ["/tower-chapter-1/", "/tower-chapter-2/"])
        XCTAssertNotNil(chapters[0].publishedAt)

        let page = """
        <div class="wrapper"><script>ts_reader.run({"post_id":1,"sources":[{"source":"Server 1","images":["https:\\/\\/cdn.example.test\\/a.jpg","https:\\/\\/cdn.example.test\\/b.jpg"]}]});</script></div>
        """
        let urls = try reader.mangaReaderPageURLs(SwiftSoup.parse(page, "https://reader.example.test"))
        XCTAssertEqual(urls.map(\.lastPathComponent), ["a.jpg", "b.jpg"])
    }

    func testRelativeDates() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(WordPressDates.parse("3 days ago", pattern: nil, language: "en", now: now), now.addingTimeInterval(-3 * 86_400))
        XCTAssertNotNil(WordPressDates.parse("March 5, 2024", pattern: "MMMM d, yyyy", language: "en"))
    }

    func testGeneratedCatalogHasUniqueIDs() {
        let ids = GeneratedSites.all.map(\.id) + [MangaDexRepository.source.id, ManhuaTopRepository.source.id]
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertGreaterThan(GeneratedSites.all.count, 300)
    }
}
