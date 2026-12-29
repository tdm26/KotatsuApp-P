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

    func testSitesWithTheirOwnThemeAreRead() throws {
        let base = "https://madara.example.test"
        let parser = AnyThemeParser(repository: madara)
        let list = try SwiftSoup.parse("""
        <a href="/manga/">All</a>
        <article><a href="\(base)/manga/hero/"><img src="/wp-content/uploads/hero.webp" alt="Cover"></a><a href="\(base)/manga/hero/" title="Hero Returns">x</a>
        <a href="\(base)/manga/hero/capitulo-9/">Capítulo 9</a></article>
        <article><a href="/manga/second/"><img src="/wp-content/uploads/second.webp"><h3>Second Life</h3></a></article>
        """, base)
        let manga = try parser.titles(list)
        XCTAssertEqual(manga.map(\.id), ["/manga/hero/", "/manga/second/"])
        XCTAssertEqual(manga.last?.title, "Second Life")
        XCTAssertEqual(try parser.titles(list, query: "second").map(\.id), ["/manga/second/"])

        let chapters = try parser.chapters(SwiftSoup.parse("""
        <a href="\(base)/manga/hero/capitulo-10-fim/">Capítulo 10 <span>hoje</span></a><a href="\(base)/manga/hero/capitulo-9-5/">9.5</a>
        <a href="\(base)/manga/hero/">Hero</a><a href="\(base)/manga/other/capitulo-1/">Other</a>
        """, base), path: "/manga/hero/")
        XCTAssertEqual(chapters.map(\.id), ["/manga/hero/capitulo-9-5/", "/manga/hero/capitulo-10-fim/"])
        XCTAssertEqual(chapters.map(\.chapterNumber), ["9.5", "10"])

        let pages = try madara.madaraPageURLs(SwiftSoup.parse("""
        <img src="/wp-content/uploads/2020/a.webp"><img src="/wp-content/uploads/2020/b.webp"><img src="/wp-content/uploads/2020/c.webp">
        <img src="/wp-content/uploads/WP-manga/data/m/c/00.webp"><img src="/wp-content/uploads/WP-manga/data/m/c/01.webp">
        """, base))
        XCTAssertEqual(pages.map(\.lastPathComponent), ["00.webp", "01.webp"])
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

        // MangaTv leaves a comma after the last picture and leaves out "https:".
        let loose = """
        <script>ts_reader.run({"sources":[{"source":"1","images":["//cdn.example.test/a.jpg","//cdn.example.test/b.jpg", ] }]});</script>
        """
        let looseURLs = try reader.mangaReaderPageURLs(SwiftSoup.parse(loose, "https://reader.example.test"))
        XCTAssertEqual(looseURLs.map(\.absoluteString), ["https://cdn.example.test/a.jpg", "https://cdn.example.test/b.jpg"])
    }

    func testMadaraGenres() throws {
        let menu = try SwiftSoup.parse(#"<header><ul class="second-menu"><li><a href="https://madara.example.test/manga-genre/%d9%85%d8%ba/">مغ</a></li></ul></header>"#)
        XCTAssertEqual(try madara.madaraTags(menu).map(\.key), ["مغ"])
        let form = try SwiftSoup.parse(#"""
        <div class="checkbox-group"><div class="checkbox"><input id="b" value="drama" name="genre[]" type="checkbox"/><label for="b"> Drama (12) </label></div>
        <div class="checkbox"><input id="a" value="sci-fi" name="genre[]" type="checkbox"/><label for="a">sci-fi 4,348</label></div></div>
        """#)
        XCTAssertEqual(try madara.madaraSearchTags(form), [FilterTag(key: "drama", title: "Drama"), FilterTag(key: "sci-fi", title: "Sci-Fi")])
    }

    func testFiltersLeaveOutGenresAndPickAType() {
        var filter = MangaFilter()
        let options = FilterOptions(allowsExcluding: true)
        filter.cycle("7", in: options)
        XCTAssertEqual(filter.tags, ["7"])
        filter.cycle("7", in: options)
        XCTAssertEqual(filter.excluded, ["7"])
        XCTAssertTrue(filter.tags.isEmpty)
        filter.kind = .manhwa

        let site = WordPressRepository(site: WordPressSite(id: "R", name: "R", language: "en", domain: "reader.example.test", engine: .mangareader))
        let url = site.mangaReaderListURL(query: "hero", order: .popular, page: 0, filter: filter).absoluteString.removingPercentEncoding ?? ""
        XCTAssertTrue(url.contains("/manga/?") && url.contains("title=hero") && url.contains("genre[]=-7") && url.contains("type=manhwa"), url)
        XCTAssertEqual(MangaDexRepository.filterItems(filter).map { $0.0 + "=" + $0.1 }, ["excludedTags[]=7", "originalLanguage[]=ko"])

        let search = SavedSearch(name: "S", sourceID: "R", query: "", order: .popular, filter: filter)
        XCTAssertEqual(search.filter, filter)
        filter.cycle("7", in: options)
        filter.kind = nil
        XCTAssertTrue(filter.isEmpty)
    }

    func testRelativeDates() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(WordPressDates.parse("3 days ago", pattern: nil, language: "en", now: now), now.addingTimeInterval(-3 * 86_400))
        XCTAssertNotNil(WordPressDates.parse("March 5, 2024", pattern: "MMMM d, yyyy", language: "en"))
    }

    func testRelativeDatesInOtherLanguages() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let samples: [(String, Calendar.Component, Int)] = [
            ("2 minggu yang lalu", .weekOfYear, 2), ("5 menit lalu", .minute, 5), ("3 saniye önce", .second, 3), ("1 Ay önce", .month, 1),
            ("há 4 dias", .day, 4), ("2 mês atrás", .month, 2), ("hace una semana", .weekOfYear, 1), ("il y a 3 ans", .year, 3),
            ("an hour ago", .hour, 1), ("منذ 3 أيام", .day, 3), ("منذ يومين", .day, 2), ("٥ ساعات ago", .hour, 5), ("3 วันที่แล้ว", .day, 3),
            ("4 giờ trước", .hour, 4), ("6 дней назад", .day, 6), ("2 недели назад", .weekOfYear, 2), ("3日前", .day, 3), ("2시간 전", .hour, 2),
            ("vor 2 Tagen", .day, 2), ("hier", .day, 1), ("kemarin", .day, 1), ("Bugün", .day, 0)
        ]
        for (text, unit, count) in samples {
            XCTAssertEqual(WordPressDates.parse(text, pattern: nil, language: "en", now: now), calendar.date(byAdding: unit, value: -count, to: now), text)
        }
        XCTAssertNil(WordPressDates.parse("New", pattern: nil, language: "en", now: now))
    }

    func testStatusInOtherLanguages() {
        for word in ["Completed", "Completo", "Tamamlandı", " Tamat ", "مكتمل", "จบแล้ว", "Terminé", "END"] {
            XCTAssertTrue(Manga(id: "m", title: "M", status: word).isFinished, word)
        }
        XCTAssertEqual(Manga(id: "m", title: "M", status: "Devam Ediyor").statusTitle, "Ongoing")
        XCTAssertEqual(Manga(id: "m", title: "M", status: "Season 2 soon").statusTitle, "Season 2 soon")
        XCTAssertFalse(Manga(id: "m", title: "M").isFinished)
    }

    func testWrittenDatesInOtherLanguages() {
        let calendar = Calendar(identifier: .gregorian)
        let samples: [(String, String?, String)] = [
            ("5 agosto 2024", "MMMM d, yyyy", "es"), ("Agustus 5, 2024", nil, "id"), ("August 5, 2024", "dd/MM/yyyy", "tr"), ("5 Ağustos 2024", nil, "tr"),
            ("5 de agosto de 2024", nil, "pt"), ("2024-08-05", nil, "ar"), ("สิงหาคม 5, 2024", nil, "th"), ("สิงหาคม 5, 2567", nil, "th"), ("05/08/2024", "dd/MM/yyyy", "pt")
        ]
        for (text, pattern, language) in samples {
            let parts = WordPressDates.parse(text, pattern: pattern, language: language).map { calendar.dateComponents([.year, .month, .day], from: $0) }
            XCTAssertEqual([parts?.year, parts?.month, parts?.day], [2024, 8, 5], text)
        }
    }

    func testGeneratedCatalogHasUniqueIDs() {
        let ids = GeneratedSites.all.map(\.id) + [MangaDexRepository.source.id, ManhuaTopRepository.source.id]
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertGreaterThan(GeneratedSites.all.count, 300)
    }
}

final class OtherEngineParserTests: XCTestCase {
    private let zeist = WordPressRepository(site: WordPressSite(id: "TEST_ZEIST", name: "Zeist", language: "en", domain: "zeist.example.test", engine: .zeistmanga), policy: .all)
    private let keyo = WordPressRepository(site: WordPressSite(id: "TEST_KEYO", name: "Keyo", language: "en", domain: "keyo.example.test", engine: .keyoapp), policy: .all)
    private let one = WordPressRepository(site: WordPressSite(id: "TEST_ONE", name: "One", language: "fr", domain: "one.example.test", engine: .onemanga), policy: .all)

    func testBloggerFeedEntries() {
        let json = """
        {"feed":{"entry":[{"title":{"$t":"Hero"},"published":{"$t":"2024-01-02T10:00:00.000-07:00"},
        "link":[{"rel":"replies","href":"x"},{"rel":"alternate","href":"https://zeist.example.test/2024/01/hero.html"}],
        "media$thumbnail":{"url":"https://blogger.googleusercontent.com/img/b/abc/s72-c/cover.jpg"}}]}}
        """
        let entries = WordPressRepository.parseZeistFeed(Data(json.utf8), baseURL: URL(string: "https://zeist.example.test")!)
        XCTAssertEqual(entries.first?.title, "Hero")
        XCTAssertEqual(entries.first?.href, "https://zeist.example.test/2024/01/hero.html")
        XCTAssertEqual(entries.first?.cover?.absoluteString, "https://blogger.googleusercontent.com/img/b/abc/w600/cover.jpg")
        XCTAssertNotNil(entries.first?.published)
    }

    func testZeistChapterLabelAndScriptImages() throws {
        let details = try SwiftSoup.parse("<div id=\"clwd\"><script>clwd.run('Hero Chapters');</script></div>")
        XCTAssertEqual(try WordPressRepository.zeistChapterLabel(details), "Hero Chapters")
        let page = try SwiftSoup.parse("<script>var chapterImage = [\"https://img.test/1.jpg\", \"https://img.test/2.jpg\"];</script>")
        XCTAssertEqual(try zeist.zeistPageURLs(page).map(\.lastPathComponent), ["1.jpg", "2.jpg"])
    }

    func testKeyoappListAndCDNPages() throws {
        let list = """
        <div class="grid"><div class="group"><a href="/series/hero/" title="Hero"><div class="bg-cover" style="background-image:url('https://keyo.example.test/c.webp')"></div></a><h3>Hero</h3></div></div>
        """
        let manga = try keyo.parseKeyoappList(SwiftSoup.parse(list, "https://keyo.example.test"))
        XCTAssertEqual(manga.first?.id, "/series/hero/")
        XCTAssertEqual(manga.first?.coverURL?.absoluteString, "https://keyo.example.test/c.webp")

        let page = """
        <script>let realUrl = `https://cdn.keyo.test/uploads/${uid}`;</script><div id="pages"><img uid="a1.webp"><img uid="a2.webp"></div>
        """
        let urls = try keyo.keyoappPageURLs(SwiftSoup.parse(page, "https://keyo.example.test"))
        XCTAssertEqual(urls.map(\.absoluteString), ["https://cdn.keyo.test/uploads/a1.webp", "https://cdn.keyo.test/uploads/a2.webp"])
    }

    func testOneMangaChapters() throws {
        let html = """
        <div id="All_chapters"><ul><li><a href="https://one.example.test/chapitre-2/">Chapitre 2</a></li><li><a href="https://one.example.test/chapitre-1/">Chapitre 1</a></li></ul></div>
        """
        let chapters = try one.parseOneMangaChapters(SwiftSoup.parse(html, "https://one.example.test"))
        XCTAssertEqual(chapters.map(\.id), ["/chapitre-1/", "/chapitre-2/"])
    }
}

final class MadThemeParserTests: XCTestCase {
    private let mad = WordPressRepository(site: WordPressSite(id: "TEST_MAD", name: "Mad", language: "en", domain: "mad.example.test", engine: .madtheme), policy: .all)
    private let cdn = WordPressRepository(site: WordPressSite(id: "TEST_MADCDN", name: "MadCDN", language: "en", domain: "cdn.example.test", engine: .madtheme, options: ["pagesCdn": "img.example.test"]), policy: .all)

    func testListAndChapters() throws {
        let list = """
        <div class="book-item"><div class="thumb"><a href="/hero-story" title="Hero Story"><img data-src="https://mad.example.test/c.jpg"></a></div>
        <div class="meta"><div class="title"><h3>Hero Story</h3></div></div></div>
        """
        let manga = try mad.parseMadthemeList(SwiftSoup.parse(list, "https://mad.example.test"))
        XCTAssertEqual(manga.first?.id, "/hero-story")
        XCTAssertEqual(manga.first?.title, "Hero Story")
        XCTAssertEqual(manga.first?.coverURL?.absoluteString, "https://mad.example.test/c.jpg")

        let chapters = """
        <ul id="chapter-list">
        <li><a href="/hero-story/chapter-2"><strong class="chapter-title">Chapter 2</strong><time class="chapter-update">Jan 3rd, 2024</time></a></li>
        <li><a href="/hero-story/chapter-1"><strong class="chapter-title">Chapter 1</strong><time class="chapter-update">5 days ago</time></a></li>
        </ul>
        """
        let parsed = try mad.parseMadthemeChapters(SwiftSoup.parse(chapters, "https://mad.example.test"))
        XCTAssertEqual(parsed.map(\.id), ["/hero-story/chapter-1", "/hero-story/chapter-2"])
        XCTAssertNotNil(parsed.last?.publishedAt)
        XCTAssertEqual(WordPressRepository.stripOrdinals("Jan 3rd, 2024"), "Jan 3, 2024")
    }

    func testScriptPagesAndCDN() throws {
        let html = "<script>var chapImages = '/res/manga/hero/1.jpg,/res/manga/hero/2.jpg'</script>"
        let local = try mad.madthemePageURLs(SwiftSoup.parse(html, "https://mad.example.test"))
        XCTAssertEqual(local.map(\.absoluteString), ["https://mad.example.test/res/manga/hero/1.jpg", "https://mad.example.test/res/manga/hero/2.jpg"])
        let remote = try cdn.madthemePageURLs(SwiftSoup.parse(html, "https://cdn.example.test"))
        XCTAssertEqual(remote.first?.absoluteString, "https://img.example.test/manga/hero/1.jpg")
    }
}
