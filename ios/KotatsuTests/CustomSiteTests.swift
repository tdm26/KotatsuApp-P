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
