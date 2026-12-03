import SwiftSoup
import XCTest
@testable import Kotatsu

final class CustomSiteTests: XCTestCase {
    func testAsuraListDetailsAndPages() throws {
        let repo = AsuraComicRepository(policy: .all)
        let list = """
        <div class="grid"><a href="series/solo-leveling-abc123"><img src="https://gg.asuracomic.net/cover.webp"><div class="block"><span class="block">Solo Leveling</span></div></a></div>
        """
        let manga = try repo.parseList(SwiftSoup.parse(list, "https://asuracomic.net/series"))
        XCTAssertEqual(manga.first?.id, "/series/solo-leveling-abc123")
        XCTAssertEqual(manga.first?.title, "Solo Leveling")

        let details = """
        <span class="text-xl font-bold">Solo Leveling</span><span class="font-medium text-sm">A hunter story.</span>
        <div class="scrollbar-thumb-themecolor">
        <div class="group"><h3>Chapter 2</h3><a href="solo-leveling-abc123/chapter/2">Chapter 2</a><h3>January 3rd 2025</h3></div>
        <div class="group"><h3>Chapter 1</h3><a href="solo-leveling-abc123/chapter/1">Chapter 1</a><h3>January 1st 2025</h3></div>
        </div>
        """
        let parsed = try repo.parseDetails(SwiftSoup.parse(details, "https://asuracomic.net/series/solo-leveling-abc123"), path: "/series/solo-leveling-abc123")
        XCTAssertEqual(parsed.manga.description, "A hunter story.")
        XCTAssertEqual(parsed.chapters.map(\.id), ["/series/solo-leveling-abc123/chapter/1", "/series/solo-leveling-abc123/chapter/2"])
        XCTAssertNotNil(parsed.chapters.first?.publishedAt)

        let chunk = #"{\"order\":2,\"url\":\"https://gg.asuracomic.net/p2.webp\"},{\"order\":1,\"url\":\"https://gg.asuracomic.net/p1.webp\"}"#
        let page = "<script>self.__next_f.push([1,\"\(chunk)\"])</script>"
        let urls = try AsuraComicRepository.pageURLs(SwiftSoup.parse(page))
        XCTAssertEqual(urls.map(\.lastPathComponent), ["p1.webp", "p2.webp"])
    }

    func testFlameBuildIDAndChapters() throws {
        let repo = FlameComicsRepository(policy: .all)
        XCTAssertEqual(FlameComicsRepository.buildID(fromHTML: "<script src=\"/_next/static/abc123XYZ/_buildManifest.js\"></script>"), "abc123XYZ")
        let series: [String: Any] = ["series_id": 7, "title": "Hero", "cover": "cover.png", "categories": "[\"Action\"]"]
        let chapter2: [String: Any] = ["chapter_id": 2, "chapter": "2.0", "token": "tok2", "release_date": 1700000000]
        let chapter1: [String: Any] = ["chapter_id": 1, "chapter": 1, "token": "tok1", "name": "Start"]
        let props: [String: Any] = ["series": series, "chapters": [chapter2, chapter1]]
        let root: [String: Any] = ["pageProps": props]
        let details = try repo.parseDetails(root)
        XCTAssertEqual(details.manga.id, "7")
        XCTAssertEqual(details.manga.tags, ["Action"])
        XCTAssertEqual(details.chapters.map(\.id), ["7?tok1", "7?tok2"])
        XCTAssertEqual(details.chapters.first?.title, "Chapter 1 - Start")
        let images: [String: Any] = ["1": ["name": "b.jpg"], "0": ["name": "a.jpg"]]
        let chapter: [String: Any] = ["images": images]
        let pageProps: [String: Any] = ["chapter": chapter]
        let pages: [String: Any] = ["pageProps": pageProps]
        let urls = repo.pageURLs(pages, seriesID: "7", token: "tok1")
        XCTAssertEqual(urls.count, 2)
        XCTAssertTrue(urls[0].absoluteString.contains("a.jpg"))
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
        <div id="chapters"><a href="/chapters/2-10002000/one-piece-chapter-2">Chapter 2</a><a href="/chapters/2-10001000/one-piece-chapter-1">Chapter 1</a></div>
        """
        let parsed = try repo.parseDetails(SwiftSoup.parse(details, "https://mangapill.com"), path: "/manga/2/one-piece")
        XCTAssertEqual(parsed.manga.status, "Publishing")
        XCTAssertEqual(parsed.chapters.map(\.title), ["Chapter 1", "Chapter 2"])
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
