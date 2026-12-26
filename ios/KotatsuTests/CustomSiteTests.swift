import SwiftSoup
import XCTest
@testable import Kotatsu

final class CustomSiteTests: XCTestCase {
    func testAsuraListDetailsAndPages() throws {
        let repo = AsuraComicRepository(policy: .all)
        let list = """
        <div class="series-card" data-series-id="6112"><a href="/comics/unrivaled-spear-demon-ce13e3a9" class="block"><img alt="Unrivaled Spear Demon" src="https://cdn.asurascans.com/asura-images/covers/usd-400.webp"></a>
        <div class="p-3"><a href="/comics/unrivaled-spear-demon-ce13e3a9"><h3>Unrivaled Spear Demon</h3></a></div></div>
        """
        let manga = try repo.parseList(SwiftSoup.parse(list, "https://asurascans.com/browse/comics"))
        XCTAssertEqual(manga.first?.id, "/comics/unrivaled-spear-demon-ce13e3a9")
        XCTAssertEqual(manga.first?.title, "Unrivaled Spear Demon")

        let details = """
        <h1> Solo Max-Level Newbie </h1><div id="description-text">Jinhyuk, a gaming streamer.</div>
        <a data-continue-link href="https://asurascans.com/comics/solo-ce13e3a9/chapter/0#resume"><span>First Chapter</span></a>
        <div class="divide-y">
        <a href="/comics/solo-ce13e3a9/chapter/2"><div><span class="font-medium">Chapter <!-- -->2</span><span class="block truncate">The Tower</span></div><div><span class="text-sm">2 weeks ago</span></div></a>
        <a href="/comics/solo-ce13e3a9/chapter/1"><div><span class="font-medium">Chapter <!-- -->1</span></div><div><span class="text-sm">November 15, 2023</span></div></a>
        </div>
        """
        let parsed = try repo.parseDetails(SwiftSoup.parse(details, "https://asurascans.com/comics/solo-ce13e3a9"), path: "/comics/solo-ce13e3a9")
        XCTAssertEqual(parsed.manga.title, "Solo Max-Level Newbie")
        XCTAssertEqual(parsed.manga.description, "Jinhyuk, a gaming streamer.")
        XCTAssertEqual(parsed.chapters.map(\.id), ["/comics/solo-ce13e3a9/chapter/1", "/comics/solo-ce13e3a9/chapter/2"])
        XCTAssertEqual(parsed.chapters.last?.title, "Chapter 2 - The Tower")
        XCTAssertNotNil(parsed.chapters.first?.publishedAt)
        XCTAssertNotNil(parsed.chapters.last?.publishedAt)

        let props = #"{"pages":[1,[[0,{"url":[0,"https://cdn.asurascans.com/asura-images/chapters/solo/1/001.webp?v=1"],"width":[0,1080]}],[0,{"url":[0,"https://cdn.asurascans.com/asura-images/chapters/solo/1/002.webp?v=1"]}]]]}"#
        let escaped = props.replacingOccurrences(of: "\"", with: "&quot;")
        let page = "<astro-island component-url=\"/_astro/ChapterReader.js\" props=\"\(escaped)\"></astro-island>"
        let urls = try AsuraComicRepository.pageURLs(SwiftSoup.parse(page))
        XCTAssertEqual(urls.map(\.lastPathComponent), ["001.webp", "002.webp"])
    }

    func testFlameNextDataAndChapters() throws {
        let repo = FlameComicsRepository(policy: .all)
        let html = #"<script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"series":[{"series_id":165,"title":"Hero"}]}},"page":"/browse"}</script>"#
        let browse = try XCTUnwrap(FlameComicsRepository.pageProps(html: html))
        XCTAssertEqual((browse["series"] as? [[String: Any]])?.compactMap(repo.parseSeries).first?.id, "165")
        XCTAssertEqual(FlameComicsRepository.trimNumber("23.00"), "23")
        XCTAssertEqual(FlameComicsRepository.trimNumber("23.50"), "23.5")

        let series: [String: Any] = ["series_id": 7, "title": "Hero", "cover": "thumbnail.webp", "categories": ["Action"], "author": ["Writer"]]
        let chapter2: [String: Any] = ["chapter_id": 2, "chapter": "2.00", "token": "tok2", "title": "Second", "release_date": 1700000000]
        let chapter1: [String: Any] = ["chapter_id": 1, "chapter": "1.00", "token": "tok1"]
        let props: [String: Any] = ["series": series, "chapters": [chapter2, chapter1]]
        let details = try repo.parseDetails(props)
        XCTAssertEqual(details.manga.id, "7")
        XCTAssertEqual(details.manga.tags, ["Action"])
        XCTAssertEqual(details.manga.authors, ["Writer"])
        XCTAssertEqual(details.manga.coverURL?.absoluteString, "https://cdn.flamecomics.xyz/uploads/images/series/7/thumbnail.webp")
        XCTAssertEqual(details.chapters.map(\.id), ["7/tok1", "7/tok2"])
        XCTAssertEqual(details.chapters.last?.title, "Chapter 2 - Second")

        let images: [String: Any] = ["1": ["name": "b.jpg"], "0": ["name": "a.jpg"]]
        let chapter: [String: Any] = ["images": images]
        let pageProps: [String: Any] = ["chapter": chapter]
        let urls = repo.pageURLs(pageProps, seriesID: "7", token: "tok1")
        XCTAssertEqual(urls.map(\.absoluteString), ["https://cdn.flamecomics.xyz/uploads/images/series/7/tok1/a.jpg", "https://cdn.flamecomics.xyz/uploads/images/series/7/tok1/b.jpg"])
    }

    func testMangaPillListAndDetails() throws {
        let repo = MangaPillRepository(policy: .all)
        let list = """
        <div><a class="relative block" href="/manga/2/one-piece"><img data-src="https://cdn.mangapill.com/c.jpg"></a><div class="mt-3 font-black leading-tight line-clamp-2">One Piece</div></div>
        """
        let manga = try repo.parseList(SwiftSoup.parse(list, "https://mangapill.com"))
        XCTAssertEqual(manga.first?.id, "/manga/2/one-piece")
        XCTAssertEqual(manga.first?.title, "One Piece")
        let details = """
        <h1>One Piece</h1><div><label class="text-secondary">Status</label><div>publishing</div></div>
        <div id="chapters"><a href="/chapters/2-10002000/one-piece-chapter-2">Group 2 Chapter 2</a><a href="/chapters/2-10001000/one-piece-chapter-1">Chapter 1</a></div>
        """
        let parsed = try repo.parseDetails(SwiftSoup.parse(details, "https://mangapill.com"), path: "/manga/2/one-piece")
        XCTAssertEqual(parsed.manga.status, "Publishing")
        XCTAssertEqual(parsed.chapters.map(\.chapterNumber), ["1", "2"])
    }

    func testWeebCentralParsing() throws {
        let repo = WeebCentralRepository(policy: .all)
        let list = """
        <article><section><a href="https://weebcentral.com/series/01J76XY/Hero"><picture><img src="https://temp.compsci88.com/cover/01J76XY.webp" alt="Hero cover"></picture></a></section></article>
        """
        let manga = try repo.parseList(SwiftSoup.parse(list, "https://weebcentral.com"))
        XCTAssertEqual(manga.first?.id, "01J76XY")
        XCTAssertEqual(manga.first?.title, "Hero")
        let chapters = """
        <div x-data><a href="https://weebcentral.com/chapters/CH2"><span class="flex"><span>Chapter 2</span></span><time datetime="2024-05-01T10:00:00.000Z"></time></a></div>
        <div x-data><a href="https://weebcentral.com/chapters/CH1"><span class="flex"><span>Chapter 1</span></span></a></div>
        """
        let parsed = try repo.parseChapters(SwiftSoup.parse(chapters, "https://weebcentral.com"))
        XCTAssertEqual(parsed.map(\.id), ["CH1", "CH2"])
        XCTAssertNotNil(parsed.last?.publishedAt)
    }

    func testMangaGekoAndMangaBox() throws {
        let geko = MangaGekoRepository(policy: .all)
        let chapters = """
        <div id="chapters"><ul class="chapter-list">
        <li><a href="/reader/en/hero-chapter-2-eng-li/"><strong class="chapter-title">Chapter 2</strong><time class="chapter-update" datetime="Jan. 5, 2024, 3:12 p.m."></time></a></li>
        <li><a href="/reader/en/hero-chapter-1-eng-li/"><strong class="chapter-title">Chapter 1</strong></a></li>
        </ul></div>
        """
        let parsed = try geko.parseChapters(SwiftSoup.parse(chapters, "https://www.mgeko.cc"))
        XCTAssertEqual(parsed.map(\.title), ["Chapter 1", "Chapter 2"])
        XCTAssertNotNil(parsed.last?.publishedAt)
        let reader = "<center><img src=\"data:image/gif;base64,x\"><img src=\"https://img.mgeko.cc/1.jpg\"><img src=\"https://www.mgeko.cc/credits-mgeko.png\"></center>"
        XCTAssertEqual(try MangaGekoRepository.pageURLs(SwiftSoup.parse(reader)).map(\.lastPathComponent), ["1.jpg"])

        let box = MangaBoxRepository(site: MangaBoxRepository.sites[0], policy: .all)
        let list = "<div class=\"list-comic-item-wrap\"><a href=\"https://www.mangakakalot.gg/manga/hero\"><img src=\"https://img.test/c.jpg\"></a><h3><a>Hero</a></h3></div>"
        XCTAssertEqual(try box.parseList(SwiftSoup.parse(list, "https://www.mangakakalot.gg")).first?.id, "/manga/hero")
        XCTAssertEqual(MangaBoxRepository.searchSlug("One Piece!"), "one_piece")
        XCTAssertNotNil(MangaBoxRepository.parseDate("Jan-05-2024 10:00"))
    }

    func testMangaBoxChapterListAndScriptPages() throws {
        let json: [String: Any] = ["success": true, "data": ["chapters": [
            ["chapter_name": "Chapter 2.5", "chapter_slug": "chapter-2-5", "chapter_num": 2.5, "updated_at": "2026-12-24 10:00:00"],
            ["chapter_name": "Chapter 1", "chapter_slug": "chapter-1", "chapter_num": 1, "updated_at": "2026-12-23T10:00:00.000000Z"]
        ]]]
        let chapters = MangaBoxRepository.parseChapters(json, mangaPath: "/manga/hero")
        XCTAssertEqual(chapters.map(\.id), ["/manga/hero/chapter-1", "/manga/hero/chapter-2-5"])
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "2.5"])
        XCTAssertFalse(chapters.contains { $0.publishedAt == nil })

        let script = #"<script>var cdns = ["https:\/\/img.test\/"]; var chapterImages = ["hero\/1.webp","hero\/2.webp"];</script>"#
        XCTAssertEqual(try MangaBoxRepository.pageURLs(SwiftSoup.parse(script)).map(\.absoluteString),
                       ["https://img.test/hero/1.webp", "https://img.test/hero/2.webp"])
    }

    func testMangaDexIsToldTheAppNotABrowser() {
        for host in ["api.mangadex.org", "uploads.mangadex.org", "node.mangadex.network"] {
            XCTAssertEqual(SourceHTTP.userAgent(for: URL(string: "https://\(host)/x")), SourceHTTP.appUserAgent)
        }
        XCTAssertEqual(SourceHTTP.userAgent(for: URL(string: "https://notmangadex.org/x")), SourceHTTP.userAgent)
    }

    func testSiteMarkedDownIsKeptButFlagged() throws {
        let json = #"{"id":"T_DOWN","name":"T","language":"en","domain":"t.example.test","engine":"madara","options":{"down":"2026-12-24"}}"#
        let site = try JSONDecoder().decode(WordPressSite.self, from: Data(json.utf8))
        XCTAssertTrue(WordPressRepository(site: site, policy: .all).source.isDown)
        XCTAssertFalse(MangaDexRepository.source.isDown)
    }
}

final class FilterTests: XCTestCase {
    func testMadaraAndMangaReaderTags() throws {
        let madara = WordPressRepository(site: WordPressSite(id: "T_MADARA", name: "M", language: "en", domain: "m.example.test", engine: .madara), policy: .all)
        let menu = """
        <div class="genres_wrap"><ul class="list-unstyled"><li><a href="https://m.example.test/manga-genre/action/">Action <span class="count">(5)</span></a></li>
        <li><a href="https://m.example.test/manga-genre/slice-of-life/">Slice of Life</a></li><li><a href="https://m.example.test/other/">Other</a></li></ul></div>
        """
        let tags = try madara.madaraTags(SwiftSoup.parse(menu, "https://m.example.test"))
        XCTAssertEqual(tags.map(\.key), ["action", "slice-of-life"])
        XCTAssertEqual(tags.first?.title, "Action")
        XCTAssertEqual(WordPressRepository.madaraStatus(.completed), "end")

        let reader = WordPressRepository(site: WordPressSite(id: "T_READER", name: "R", language: "en", domain: "r.example.test", engine: .mangareader), policy: .all)
        let genrez = "<ul class=\"genrez\"><li><input type=\"checkbox\" value=\"12\"><label>Action</label></li><li><input value=\"13\"><label>Drama</label></li></ul>"
        XCTAssertEqual(try reader.mangaReaderTags(SwiftSoup.parse(genrez)).map(\.title), ["Action", "Drama"])
    }

    func testMangaDexTagsAndFlameStatus() {
        let json = #"{"data":[{"id":"b","attributes":{"name":{"en":"Romance"}}},{"id":"a","attributes":{"name":{"en":"Action"}}}]}"#
        XCTAssertEqual(MangaDexRepository.parseTags(Data(json.utf8)).map(\.key), ["a", "b"])
        XCTAssertTrue(FlameComicsRepository.matches(status: "Ongoing", filter: .ongoing))
        XCTAssertTrue(FlameComicsRepository.matches(status: "Dropped", filter: .cancelled))
        XCTAssertFalse(FlameComicsRepository.matches(status: "Completed", filter: .ongoing))
        var filter = MangaFilter()
        XCTAssertTrue(filter.isEmpty)
        filter.tags = ["a"]
        filter.status = .ongoing
        XCTAssertEqual(filter.count, 2)
    }
}

final class MangaTownTests: XCTestCase {
    func testListDetailsAndPaths() throws {
        let repository = MangaTownRepository()
        let list = try SwiftSoup.parse("""
        <ul class="manga_pic_list"><li><a class="manga_cover" href="/manga/tales_of_demons_and_gods_1/" title="Tales of Demons and Gods"><img src="http://fmcdn.mangahere.com/store/manga/18607/ocover.jpg?token=x"></a></li></ul>
        """, "https://www.mangatown.com/")
        let manga = try repository.parseList(list)
        XCTAssertEqual(manga.first?.id, "/manga/tales_of_demons_and_gods_1/")
        XCTAssertEqual(manga.first?.coverURL?.scheme, "https")

        let details = try repository.parseDetails(SwiftSoup.parse("""
        <h1 class="title-top">Tales of Demons and Gods</h1>
        <div class="detail_info"><img src="//fmcdn.mangahere.com/c.jpg"><ul>
        <li><b>Genre(s):</b><a href="/directory/0-action-0-0-0-0/">Action</a>,<a href="/directory/0-fantasy-0-0-0-0/">Fantasy</a></li>
        <li><b>Status(s):</b>Ongoing <a href="/x">Tales 540</a> will coming soon</li></ul><span id="show">A story.</span></div>
        <ul class="chapter_list">
        <li><a href="/manga/tales_of_demons_and_gods_1/c539.5/" name="539.5">Tales of Demons and Gods 539.5</a><span class="time">Nov 28,2026</span></li>
        <li><a href="/manga/tales_of_demons_and_gods_1/c539/" name="539">Tales of Demons and Gods 539</a><span class="time">Nov 21,2026</span></li>
        </ul>
        """, "https://www.mangatown.com/"), path: "/manga/tales_of_demons_and_gods_1/")
        XCTAssertEqual(details.manga.title, "Tales of Demons and Gods")
        XCTAssertEqual(details.manga.tags, ["Action", "Fantasy"])
        XCTAssertEqual(details.manga.status, "Ongoing")
        XCTAssertEqual(details.chapters.map(\.chapterNumber), ["539", "539.5"])
        XCTAssertNotNil(details.chapters.first?.publishedAt)

        XCTAssertEqual(MangaTownRepository.tagKey("/directory/0-action-0-0-0-0/"), "action")
        XCTAssertEqual(MangaTownRepository.listPath(query: "", order: .popular, page: 0, filter: MangaFilter(tags: ["action"], status: .completed)),
                       "/directory/0-action-0-completed-0-0/1.htm")
        XCTAssertTrue(MangaTownRepository.listPath(query: "solo leveling", order: .popular, page: 1, filter: MangaFilter()).hasPrefix("/search?name=solo%20leveling&page=2"))
    }
}

final class WebtoonsTests: XCTestCase {
    func testListEpisodesAndPages() throws {
        let repository = WebtoonsRepository()
        let list = try repository.parseList(SwiftSoup.parse("""
        <ul class="webtoon_list"><li><a href="https://www.webtoons.com/en/supernatural/superfish/list?title_no=7777"><img src="https://webtoon-phinf.pstatic.net/a.jpg?type=q90"><div class="info_text"><strong class="title">Superfish</strong></div></a></li></ul>
        """, "https://www.webtoons.com/"))
        XCTAssertEqual(list.first?.id, "7777")
        XCTAssertEqual(list.first?.title, "Superfish")

        let json: [String: Any] = ["result": ["episodeList": [
            ["episodeNo": 2, "episodeTitle": "Episode 2", "viewerLink": "/en/x/episode-2/viewer?title_no=7777&episode_no=2", "exposureDateMillis": 1764032401000] as [String: Any],
            ["episodeNo": 1, "episodeTitle": "Episode 1", "viewerLink": "/en/x/episode-1/viewer?title_no=7777&episode_no=1", "exposureDateMillis": 1764032401000] as [String: Any]
        ]] as [String: Any]]
        let chapters = WebtoonsRepository.parseEpisodes(json)
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "2"])
        XCTAssertNotNil(chapters.first?.publishedAt)

        let pages = try WebtoonsRepository.pageURLs(SwiftSoup.parse("""
        <div id="_imageList"><img data-url="https://webtoon-phinf.pstatic.net/1.jpg"><img data-url="https://webtoon-phinf.pstatic.net/2.jpg"></div>
        """))
        XCTAssertEqual(pages.count, 2)
    }
}

final class DemonicScansTests: XCTestCase {
    func testListDetailsAndSpacedImageURLs() throws {
        let repository = DemonicScansRepository()
        let list = try repository.parseAdvanced(SwiftSoup.parse("""
        <div id="advanced-content"><div class="advanced-element"><a href="/manga/Martial-Peak" title="Martial Peak"><img src="https://readermc.org/images/thumbnails/Martial Peak.webp"><h1>Martial Peak<br><div>views</div></h1></a></div></div>
        """, "https://demonicscans.org/"))
        XCTAssertEqual(list.first?.id, "/manga/Martial-Peak")
        XCTAssertEqual(list.first?.title, "Martial Peak")
        XCTAssertEqual(list.first?.coverURL?.absoluteString, "https://readermc.org/images/thumbnails/Martial%20Peak.webp")

        let details = try repository.parseDetails(SwiftSoup.parse("""
        <div id="manga-info-container"><h1 class="big-fat-titles">Martial Peak</h1><div id="manga-page"><img src="https://readermc.org/images/thumbnails/Martial Peak.webp"></div>
        <div class="genres-list"><li>Action</li><li>Fantasy</li></div>
        <div id="manga-info-stats"><div><li>Author</li><li>Momo</li></div><div><li>Status</li><li>Ongoing</li></div></div></div>
        <div id="chapters-list"><a href="/chaptered.php?manga=1&amp;chapter=2" class="chplinks">Chapter 2 <span>2025-12-22</span></a><a href="/chaptered.php?manga=1&amp;chapter=1" class="chplinks">Chapter 1 <span>2025-12-01</span></a></div>
        """, "https://demonicscans.org/"), path: "/manga/Martial-Peak")
        XCTAssertEqual(details.manga.status, "Ongoing")
        XCTAssertEqual(details.manga.tags, ["Action", "Fantasy"])
        XCTAssertEqual(details.chapters.map(\.id), ["/chaptered.php?manga=1&chapter=1", "/chaptered.php?manga=1&chapter=2"])
        XCTAssertEqual(details.chapters.first?.chapterNumber, "1")
        XCTAssertNotNil(DemonicScansRepository.url("https://cdn.demoniclibs.com/Martial Peak/3862./1.jpg", host: "demonicscans.org"))
    }
}
