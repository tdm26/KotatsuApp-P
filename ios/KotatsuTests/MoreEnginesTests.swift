import Foundation
import SwiftSoup
import XCTest
@testable import Kotatsu

/// Fixtures are trimmed copies of what the live sites returned in December 2026.
final class MoreEnginesTests: XCTestCase {
    func testIkenListChaptersAndPages() throws {
        let repo = IkenRepository(site: IkenRepository.sites[0], policy: .all)
        let list = try JSONSerialization.jsonObject(with: Data(#"{"posts":[{"id":12,"slug":"eleceed","postTitle":"Eleceed","featuredImage":"https://storage.hivetoon.com/a.jpg","seriesType":"MANHWA","seriesStatus":"ONGOING","hot":false,"genres":[{"id":5,"name":"Action"}]}],"totalCount":1}"#.utf8))
        let manga = try XCTUnwrap(repo.parseList(list).first)
        XCTAssertEqual(manga.id, "12|eleceed")
        XCTAssertEqual(manga.title, "Eleceed")
        XCTAssertEqual(manga.status, "Ongoing")
        XCTAssertEqual(manga.tags, ["Action"])
        XCTAssertEqual(manga.webURL?.absoluteString, "https://hivetoons.org/series/eleceed")

        let chapters = try JSONSerialization.jsonObject(with: Data(#"{"post":{"chapters":[{"id":3,"slug":"chapter-3","number":3,"title":"","price":50,"isPermanentlyLocked":false,"createdAt":"2026-12-01T15:36:38.537Z","mangaPost":{"slug":"eleceed"}},{"id":2,"slug":"chapter-2","number":2,"title":"Rescue","price":0,"isPermanentlyLocked":false,"createdAt":"2026-11-01T15:36:38.537Z","mangaPost":{"slug":"eleceed"}},{"id":1,"slug":"chapter-1","number":1.0,"title":"","price":0,"isPermanentlyLocked":false,"createdAt":"2026-10-01T15:36:38Z","mangaPost":{"slug":"eleceed"}}]}}"#.utf8))
        let parsed = repo.parseChapters(chapters, slug: "eleceed")
        XCTAssertEqual(parsed.map(\.id), ["/series/eleceed/chapter-1", "/series/eleceed/chapter-2"])
        XCTAssertEqual(parsed[0].chapterNumber, "1")
        XCTAssertEqual(parsed[0].title, "Chapter 1")
        XCTAssertEqual(parsed[1].title, "Rescue")
        XCTAssertNotNil(parsed[1].publishedAt)

        let html = #"<main><section><img src="https://storage.hivetoon.com/x/1.webp" data-reader-page-image="true"><img src="https://storage.hivetoon.com/x/2.webp" data-reader-page-image="true"><img src="/logo.png"></section></main>"#
        XCTAssertEqual(try IkenRepository.pageURLs(html: html, baseURL: repo.client.baseURL).count, 2)
    }

    func testHeanCmsChaptersSkipPaidAndPages() throws {
        let repo = HeanCmsRepository(policy: .all)
        let list = try JSONSerialization.jsonObject(with: Data(#"{"data":[{"id":7,"title":"Some Series","series_slug":"some-series","thumbnail":"https://media.omegascans.org/c.webp","status":"Ongoing","description":"<p>Hello</p>"}]}"#.utf8))
        let manga = try XCTUnwrap(repo.parseList(list).first)
        XCTAssertEqual(manga.id, "7|some-series")
        XCTAssertEqual(manga.description, "Hello")
        XCTAssertEqual(manga.contentRating, .pornographic)

        let chapters = try JSONSerialization.jsonObject(with: Data(#"{"data":[{"id":2,"chapter_name":"Chapter 2","chapter_slug":"chapter-2","price":30,"created_at":"2026-11-25T03:00:00.045+00:00","series":{"series_slug":"some-series"}},{"id":1,"chapter_name":"Chapter 1","chapter_slug":"chapter-1","price":0,"created_at":"2026-11-20T03:00:00.045+00:00","series":{"series_slug":"some-series"}}]}"#.utf8))
        XCTAssertEqual(repo.parseChapters(chapters).map(\.id), ["/series/some-series/chapter-1"])

        let document = try SwiftSoup.parse(#"<div class="flex"><img src="https://media.omegascans.org/file/x/uploads/series/s/01.jpg"><img alt="logo" src="/logo.png"></div>"#)
        XCTAssertEqual(try HeanCmsRepository.pageURLs(document).count, 1)
    }

    func testLilianaChapterID() {
        XCTAssertEqual(LilianaRepository.chapterID(html: "<script>const CHAPTER_ID = 11542;</script>"), "11542")
        XCTAssertEqual(LilianaRepository.chapterID(html: "<script>const CHAPTER_ID = '77';</script>"), "77")
        XCTAssertNil(LilianaRepository.chapterID(html: "<p>nothing</p>"))
        XCTAssertEqual(LilianaRepository.status("OnGoing"), "Ongoing")
    }

    func testLilianaDetails() throws {
        let repo = LilianaRepository(site: LilianaRepository.sites[0], policy: .all)
        let html = """
        <h1>Magic Emperor</h1><div id="syn-target">Because he had the heritage</div>
        <div class="a1"><figure><img src="/uploads/covers/x.jpg"></figure></div>
        <div class="y6x11p"><i class="fas fa-rss"></i><span class="dt"> OnGoing </span></div>
        <ul><li class="chapter"><a href="https://manhuaplus.org/manga/x/chapter-2">Chapter 2</a><time datetime="1795915124"></time></li>
        <li class="chapter"><a href="https://manhuaplus.org/manga/x/chapter-1">Chapter 1</a></li></ul>
        """
        let details = try repo.parseDetails(SwiftSoup.parse(html, "https://manhuaplus.org/manga/x"), path: "/manga/x")
        XCTAssertEqual(details.manga.title, "Magic Emperor")
        XCTAssertEqual(details.manga.status, "Ongoing")
        XCTAssertEqual(details.chapters.map(\.id), ["/manga/x/chapter-1", "/manga/x/chapter-2"])
        XCTAssertNotNil(details.chapters[1].publishedAt)
    }

    func testGuyaChaptersAndPages() {
        let series: [String: Any] = ["chapters": [
            "10": ["title": "Ten", "volume": "2", "folder": "0010_x", "groups": ["1": ["01.jpg", "02.png"]]],
            "2": ["title": "Two", "volume": "1", "folder": "0002_y", "groups": ["1": ["01.jpg"]]]
        ]]
        let chapters = GuyaRepository.parseChapters(series, slug: "Kaguya")
        XCTAssertEqual(chapters.map(\.chapterNumber), ["2", "10"])
        let urls = GuyaRepository.pageURLs(series, slug: "Kaguya", key: "10", baseURL: URL(string: "https://guya.cubari.moe")!)
        XCTAssertEqual(urls.map(\.absoluteString), [
            "https://guya.cubari.moe/media/manga/Kaguya/chapters/0010_x/1/01.jpg",
            "https://guya.cubari.moe/media/manga/Kaguya/chapters/0010_x/1/02.png"
        ])
    }

    func testDynastyPagesAndStatus() {
        let html = #"<script>var pages = [{"image":"/system/releases/000/030/990/001.webp","name":"001"},{"image":"/system/releases/000/030/990/002.webp","name":"002"}];</script>"#
        let urls = DynastyScansRepository.pageURLs(html: html, baseURL: URL(string: "https://dynasty-scans.com")!)
        XCTAssertEqual(urls.first?.absoluteString, "https://dynasty-scans.com/system/releases/000/030/990/001.webp")
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(DynastyScansRepository.status("— Ongoing"), "Ongoing")
        XCTAssertEqual(DynastyScansRepository.status("— Completed and Licensed"), "Completed")
    }

    func testMangaDNADetails() throws {
        let repo = MangaDNARepository(policy: .all)
        let html = """
        <h1>Secret Class</h1><div class="summary_image"><img src="https://mangadna.com/thumbnails/secret-class-cover.jpg"></div>
        <div class="dsct">Dae Ho, who became an orphan</div>
        <div class="post-content_item"><div class="summary-heading">Status</div><div class="summary-content">Ongoing</div></div>
        <div class="genres-content"><a href="/manga-genre/comedy">Comedy</a></div>
        <div class="panel-manga-chapter"><ul>
        <li class="a-h"><a href="/manga/secret-class/chapter-2">Chapter 2</a><span class="chapter-time">26 Nov 26</span></li>
        <li class="a-h"><a href="/manga/secret-class/chapter-1">Chapter 1</a></li></ul></div>
        """
        let details = try repo.parseDetails(SwiftSoup.parse(html, "https://mangadna.com/manga/secret-class"), path: "/manga/secret-class")
        XCTAssertEqual(details.manga.title, "Secret Class")
        XCTAssertEqual(details.manga.status, "Ongoing")
        XCTAssertEqual(details.manga.tags, ["Comedy"])
        XCTAssertEqual(details.chapters.map(\.id), ["/manga/secret-class/chapter-1", "/manga/secret-class/chapter-2"])
    }

    func testXoxoComicsListChaptersAndPages() throws {
        let repo = XoxoComicsRepository()
        let list = #"<div class="items"><article class="item"><figure><a href="https://xoxocomic.com/comic/invincible"><img class="lazy" data-original="https://xoxocomic.com/images/series/5061.jpg" alt="Invincible (2003) cover image"></a><figcaption><h3><a href="https://xoxocomic.com/comic/invincible">Invincible (2003)</a></h3></figcaption></figure></article></div>"#
        let manga = try XCTUnwrap(repo.parseList(SwiftSoup.parse(list, "https://xoxocomic.com/")).first)
        XCTAssertEqual(manga.id, "/comic/invincible")
        XCTAssertEqual(manga.title, "Invincible (2003)")
        XCTAssertEqual(manga.coverURL?.absoluteString, "https://xoxocomic.com/images/series/5061.jpg")

        let details = #"<h1>Invincible (2003) Comic</h1><li class="status"><p class="col-xs-8">Completed</p></li><div id="nt_listchapter"><nav><ul><li class="row heading"><div>Issue</div></li><li class="row"><div class="col-xs-9 chapter"><a href="https://xoxocomic.com/comic/invincible/issue-2"> Issue #2</a></div><div class="col-xs-3 text-center">12/22/2020</div></li><li class="row"><div class="col-xs-9 chapter"><a href="https://xoxocomic.com/comic/invincible/issue-1"> Issue #1</a></div><div class="col-xs-3 text-center">12/21/2020</div></li></ul></nav></div>"#
        let document = try SwiftSoup.parse(details, "https://xoxocomic.com/comic/invincible")
        XCTAssertEqual(try repo.parseDetails(document, path: "/comic/invincible").title, "Invincible (2003)")
        let chapters = try repo.parseChapters(document)
        XCTAssertEqual(chapters.map(\.id), ["/comic/invincible/issue-2", "/comic/invincible/issue-1"])
        XCTAssertNotNil(chapters[0].publishedAt)

        let pages = try SwiftSoup.parse(#"<img data-original="https://xoxocomic.com/comic/invincible/issue-120/47097/1.jpg"><img data-original="[https://xoxocomic.com/x/2.jpg]">"#)
        XCTAssertEqual(try XoxoComicsRepository.pageURLs(pages).map(\.absoluteString), ["https://xoxocomic.com/comic/invincible/issue-120/47097/1.jpg", "https://xoxocomic.com/x/2.jpg"])
    }

    func testPizzaReaderComicAndChapters() throws {
        let repo = PizzaReaderRepository(site: PizzaReaderRepository.sites[3], policy: .all)
        let comic: [String: Any] = [
            "title": "Area no Kishi", "url": "/comics/area-no-kishi", "thumbnail": "https://lupiteam.net/storage/a.jpg",
            "description": "Kakeru", "status": "Concluso", "adult": 0, "author": "Hiroaki Igano",
            "genres": [["slug": "sport", "name": "Sport"]],
            "chapters": [
                ["full_title": "Ch.2", "chapter": 2, "url": "https://lupiteam.net/read/area-no-kishi/it/vol/1/ch/2", "published_on": "2022-01-27T10:00:00.000000Z"],
                ["full_title": "Ch.1", "chapter": 1, "url": "/read/area-no-kishi/it/vol/1/ch/1"]
            ]
        ]
        let manga = try XCTUnwrap(repo.parseComic(comic))
        XCTAssertEqual(manga.id, "/comics/area-no-kishi")
        XCTAssertEqual(manga.status, "Completed")
        XCTAssertEqual(manga.contentRating, .safe)
        let chapters = PizzaReaderRepository.parseChapters(comic, baseURL: repo.client.baseURL)
        XCTAssertEqual(chapters.map(\.id), ["/read/area-no-kishi/it/vol/1/ch/1", "/read/area-no-kishi/it/vol/1/ch/2"])
        XCTAssertEqual(chapters[1].chapterNumber, "2")
        XCTAssertEqual(PizzaReaderRepository.status("In corso (settimanale)"), "Ongoing")
        XCTAssertEqual(PizzaReaderRepository.status("In corso (in pausa)"), "On hiatus")
    }

    func testMangaWorldListAndDetails() throws {
        let repo = MangaWorldRepository(policy: .all)
        let list = #"<div class="archive-grid"><article class="card archive-card"><a class="card-cover" href="https://www.mangaworld.me/manga/1708/one-piece" title="One Piece"><img src="https://cdn.mangaworld.me/mangas/x.jpg"></a><div class="card-body"><div class="card-tags"><a class="status is-ongoing" href="/archive?status=ongoing">In corso</a></div><h3 class="card-title"><a href="https://www.mangaworld.me/manga/1708/one-piece">One Piece</a></h3></div></article></div>"#
        let manga = try XCTUnwrap(repo.parseList(SwiftSoup.parse(list, "https://www.mangaworld.me/")).first)
        XCTAssertEqual(manga.id, "/manga/1708/one-piece")
        XCTAssertEqual(manga.title, "One Piece")
        XCTAssertEqual(manga.status, "Ongoing")

        let details = """
        <header><div class="dd-genres"><a href="/archive?genre=adulti">Adulti</a></div></header>
        <main><h1>One Piece</h1><img src="https://cdn.mangaworld.me/mangas/x.jpg"><div class="manga-plot">Monkey D. Rufy</div>
        <a href="/archive?genre=azione">Azione</a>
        <div class="ch-list"><div class="ch-row"><a class="ch" href="https://www.mangaworld.me/manga/1708/one-piece/read/b"><span class="ch-name">Capitolo 1201</span><span class="ch-date">03 Dicembre 2026</span></a></div>
        <div class="ch-row"><a class="ch" href="https://www.mangaworld.me/manga/1708/one-piece/read/a"><span class="ch-name">Capitolo 1</span></a></div></div></main>
        """
        let parsed = try repo.parseDetails(SwiftSoup.parse(details, "https://www.mangaworld.me/manga/1708/one-piece"), path: "/manga/1708/one-piece")
        XCTAssertEqual(parsed.manga.tags, ["Azione"])
        XCTAssertEqual(parsed.chapters.map(\.chapterNumber), ["1", "1201"])
        XCTAssertNotNil(parsed.chapters[1].publishedAt)
    }
}
