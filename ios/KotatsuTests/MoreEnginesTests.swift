import Foundation
import SwiftSoup
import XCTest
@testable import Kotatsu

/// A Madara site with "load more" switched off (HTTP 400) and a single page of search results.
private final class NoLoadMoreURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let status = request.httpMethod == "POST" ? 400 : url.path.contains("/page/") ? 404 : 200
        let body = #"<div class="row c-tabs-item__content"><a href="https://m.example.test/manga/hero/"></a><div class="tab-summary"><h3>Hero</h3></div></div>"#
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((status == 200 ? body : "0").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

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
        XCTAssertEqual(IkenRepository.lockedNumbers(chapters), ["3"])
        XCTAssertEqual(ChapterGaps.lockedMessage(for: parsed, locked: ["3"]), "Chapter 3 is still locked on this site.")
        XCTAssertEqual(parsed[0].chapterNumber, "1")
        XCTAssertEqual(parsed[0].title, "Chapter 1")
        XCTAssertEqual(parsed[1].title, "Rescue")
        XCTAssertNotNil(parsed[1].publishedAt)

        let html = #"<main><section><img src="https://storage.hivetoon.com/x/1.webp" data-reader-page-image="true"><img src="https://storage.hivetoon.com/x/2.webp" data-reader-page-image="true"><img src="/logo.png"></section></main>"#
        XCTAssertEqual(try IkenRepository.pageURLs(html: html, baseURL: repo.client.baseURL).count, 2)
    }

    func testEzManhwaListAndChapters() throws {
        let repo = EzManhwaRepository(site: EzManhwaRepository.sites[0], policy: .all)
        let list = try JSONSerialization.jsonObject(with: Data(#"{"data":[{"slug":"hero","title":"Hero","cover":"https://media.test/a.webp","type":"MANHWA","status":"HIATUS","genres":[{"name":"Action"}],"author":" Kim ","artist":"Kim"},{"slug":"book","title":"Book","type":"NOVEL"}],"current":1,"totalPages":1}"#.utf8))
        let manga = repo.parseList(list)
        XCTAssertEqual(manga.map(\.id), ["/series/hero"])
        XCTAssertEqual(manga.first?.authors, ["Kim"])
        XCTAssertEqual(manga.first?.status, "Hiatus")

        let chapters = try JSONSerialization.jsonObject(with: Data(#"{"data":[{"slug":"chapter-3","number":3,"requiresPurchase":true},{"slug":"chapter-2","number":2.5,"title":"Rescue","createdAt":"2026-12-01T10:00:00.000Z"},{"slug":"chapter-1","number":1,"createdAt":"2026-11-01T10:00:00Z"}]}"#.utf8))
        let parsed = EzManhwaRepository.parseChapters(chapters, slug: "hero")
        XCTAssertEqual(parsed.map(\.id), ["/series/hero/chapter-2", "/series/hero/chapter-1"])
        XCTAssertEqual(parsed.map(\.title), ["Rescue", "Chapter 1"])
        XCTAssertFalse(parsed.contains { $0.publishedAt == nil })

        // Ids saved before the sites moved to this platform.
        XCTAssertEqual(EzManhwaRepository.slug("/series/hero/"), "hero")
        XCTAssertEqual(EzManhwaRepository.slug("12|hero"), "hero")
    }

    func testMadaraListFallsBackToTheSearchPage() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NoLoadMoreURLProtocol.self]
        let site = WordPressSite(id: "T_MADARA", name: "M", language: "en", domain: "m.example.test", engine: .madara)
        let repo = WordPressRepository(site: site, session: URLSession(configuration: configuration), policy: .all)
        let first = try await repo.listManga(query: "", order: .popular, page: 0)
        XCTAssertEqual(first.map(\.title), ["Hero"])
        let past = try await repo.listManga(query: "", order: .popular, page: 1)
        XCTAssertTrue(past.isEmpty)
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

    func testTeamXListDetailsAndStatus() throws {
        let repo = TeamXRepository(policy: .all)
        let list = #"<div class="bsx"><a href="https://olympustaff.com/series/fast-break" title="fast break"><div class="limit"><span class="status">متروك</span><img src="https://cdn.olympustaff.com/images/manga/thumbnail_b7.png"></div><div class="bigor"><div class="tt float-right"> fast break </div></div></a></div>"#
        let manga = try XCTUnwrap(repo.parseList(SwiftSoup.parse(list, "https://olympustaff.com/")).first)
        XCTAssertEqual(manga.id, "/series/fast-break")
        XCTAssertEqual(manga.title, "fast break")
        XCTAssertEqual(manga.status, "Cancelled")
        XCTAssertEqual(manga.coverURL?.absoluteString, "https://cdn.olympustaff.com/images/manga/b7.png")

        let details = """
        <h1> fast break </h1><img class="shadow-sm" src="https://cdn.olympustaff.com/images/manga/b7.png">
        <div class="full-list-info"><small>النوع:</small> <small>مانها صيني</small></div>
        <div class="full-list-info"><small>الحالة:</small> <small>مستمرة</small></div>
        <div class="review-author-info"><a>شونين</a><a>رياضي</a></div><div class="review-content">قصة</div>
        <div id="chapter-contact">
        <div class="chapter-card" data-date="1660680000" data-number="15"><a href="https://olympustaff.com/series/fast-break/15" class="chapter-link"><div class="chapter-number">الفصل 15</div></a></div>
        <div class="chapter-card" data-date="1660000000" data-number="14"><a href="https://olympustaff.com/series/fast-break/14" class="chapter-link"><div class="chapter-number">الفصل 14</div></a></div>
        </div>
        """
        let parsed = try repo.parseDetails(SwiftSoup.parse(details, "https://olympustaff.com/series/fast-break"), path: "/series/fast-break")
        XCTAssertEqual(parsed.details.manga.status, "Ongoing")
        XCTAssertEqual(parsed.details.manga.tags, ["شونين", "رياضي", "مانها صيني"])
        XCTAssertEqual(parsed.details.chapters.map(\.chapterNumber), ["14", "15"])
        XCTAssertEqual(parsed.details.chapters[1].publishedAt, Date(timeIntervalSince1970: 1660680000))
        XCTAssertFalse(parsed.hasMoreChapterPages)
    }

    func testInMangaListChaptersAndPages() throws {
        let repo = InMangaRepository(policy: .all)
        let list = #"<a href="/ver/manga/One-Piece/dfc7ecb5-e9b3-4aa5-a61b-a498993cd935" class="manga-result"><h4 class="m0 list-group-item"> One Piece</h4><img data-src="https://cdn1.intomanga.com/i/m/dfc7/t/o/dfc7.jpg" src="../content/img/loading-gear.gif"><span class="label label-success">En emisi&#243;n</span></a>"#
        let manga = try XCTUnwrap(repo.parseList(SwiftSoup.parseBodyFragment(list, "https://inmanga.com/")).first)
        XCTAssertEqual(manga.id, "/ver/manga/One-Piece/dfc7ecb5-e9b3-4aa5-a61b-a498993cd935")
        XCTAssertEqual(manga.title, "One Piece")
        XCTAssertEqual(manga.status, "Ongoing")
        XCTAssertEqual(manga.coverURL?.host, "cdn1.intomanga.com")
        XCTAssertEqual(InMangaRepository.mangaIdentification(manga.id), "dfc7ecb5-e9b3-4aa5-a61b-a498993cd935")

        let form = Dictionary(uniqueKeysWithValues: InMangaRepository.form(query: "", order: .updated, page: 2, filter: MangaFilter(status: .completed)))
        XCTAssertEqual(form["filter[skip]"], "20")
        XCTAssertEqual(form["filter[sortby]"], "3")
        XCTAssertEqual(form["filter[broadcastStatus]"], "2")

        let inner = #"{"success":true,"result":[{"Identification":"BBB","Number":1200,"FriendlyChapterNumber":"1200","RegistrationDate":"2026-11-28T21:22:09.0808756"},{"Identification":"AAA","Number":1,"FriendlyChapterNumber":"01","RegistrationDate":"2016-08-01T21:38:10.0459418"}]}"#
        let chapters = InMangaRepository.chapters(from: ["data": inner], mangaID: "M")
        XCTAssertEqual(chapters.map(\.id), ["M|AAA", "M|BBB"])
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "1200"])
        XCTAssertEqual(chapters[0].title, "Capítulo 01")
        XCTAssertNotNil(chapters[1].publishedAt)

        let pages = #"<img id="e720d0bf" data-pagenumber="1" class="ImageContainer" src="/content/img/loading-gear.gif"><img id="64e05fa5" data-pagenumber="2" class="ImageContainer">"#
        let urls = try InMangaRepository.pageURLs(SwiftSoup.parseBodyFragment(pages, "https://inmanga.com/"), mangaID: "DFC7", chapterID: "8D23")
        XCTAssertEqual(urls.map(\.absoluteString), [
            "https://cdn1.intomanga.com/i/m/dfc7/c/8d23/o/e720d0bf.jpg",
            "https://cdn1.intomanga.com/i/m/dfc7/c/8d23/o/64e05fa5.jpg",
        ])
    }
}
