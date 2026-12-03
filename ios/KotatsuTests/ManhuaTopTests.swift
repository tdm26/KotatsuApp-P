import XCTest
@testable import Kotatsu

/// Fixtures copied from the structure of manhuatop.org pages (December 2026).
final class ManhuaTopParserTests: XCTestCase {
    private let base = URL(string: "https://manhuatop.org")!

    func testListSkipsSidebarCardsAndReadsCovers() throws {
        let html = """
        <ul>
          <li class="manga-card manga-card-popular" data-card-variant="popular"><a class="cover-link" aria-label="Side" href="/manhua/side/"><img src="https://cache.manhuatop.org/side.jpg"></a><h3><a href="/manhua/side/">Side</a></h3></li>
          <li class="manga-card manga-card-main" data-manga-id="70217" data-card-variant="main"><a class="cover-link" aria-label="Martial Peak" href="/manhua/martial-peak-series/"><div class="manga-cover"><img alt="Martial Peak cover" src="https://cache.manhuatop.org/images/2019/11/Martial-Peak.webp"></div></a>
            <div class="manga-card-body"><div class="card-title-row"><h3><a href="/manhua/martial-peak-series/">Martial Peak</a></h3></div>
            <p class="chapter-line"><a href="/manhua/martial-peak-series/chapter-3862/">Chapter 3862</a></p></div></li>
          <li class="manga-card manga-card-main" data-card-variant="main"><a class="cover-link" aria-label="Solo" href="/manhua/solo-leveling/"><img srcset="https://cache.manhuatop.org/192/a.jpg 192w, https://cache.manhuatop.org/480/a.jpg 480w"></a><h3><a href="/manhua/solo-leveling/">Solo Leveling</a></h3></li>
        </ul>
        """
        let manga = try ManhuaTopRepository.parseList(html: html, baseURL: base)
        XCTAssertEqual(manga.map(\.id), ["/manhua/martial-peak-series/", "/manhua/solo-leveling/"])
        XCTAssertEqual(manga.map(\.title), ["Martial Peak", "Solo Leveling"])
        XCTAssertEqual(manga[0].coverURL?.absoluteString, "https://cache.manhuatop.org/images/2019/11/Martial-Peak.webp")
        XCTAssertEqual(manga[1].coverURL?.absoluteString, "https://cache.manhuatop.org/480/a.jpg")
        XCTAssertEqual(manga[0].sourceID, "TOPMANHUA")
    }

    func testDetailsReadMetadataAndChapters() throws {
        let html = """
        <html><head><meta property="og:image" content="https://cache.manhuatop.org/images/2021/04/post_74997_image.jpg"><meta property="og:description" content="Short"></head>
        <body><h1 id="manga-title">Solo Leveling</h1><div class="rich-content synopsis">10 years ago, the Gate opened.</div>
        <dl class="metadata-list"><div><dt>Author</dt><dd><a href="/manhua-author/chugong/">Chugong</a></dd></div>
        <div><dt>Genre</dt><dd class="genre-chips"><a href="/manhua-genre/fantasy/">Fantasy</a><a href="/manhua-genre/action/">Action</a></dd></div>
        <div class="metadata-type-release"><div><dt>Release</dt><dd><a href="/manhua-release/2018/">2018</a><a href="/manhua-release/updating/">Updating</a></dd></div></div></dl>
        <div class="chapter-grid">
          <article class="chapter-item" data-chapter-id="2"><a href="/manhua/solo-leveling/chapter-2/"><strong>Chapter 2</strong><time datetime="2021-06-30T16:37:04Z">x</time></a></article>
          <article class="chapter-item" data-chapter-id="1"><a href="/manhua/solo-leveling/chapter-1/"><strong>Chapter 1</strong><time datetime="2021-06-29T16:37:04Z">x</time></a></article>
        </div></body></html>
        """
        let manga = try ManhuaTopRepository.parseDetails(html: html, path: "/manhua/solo-leveling/", baseURL: base)
        XCTAssertEqual(manga.title, "Solo Leveling")
        XCTAssertEqual(manga.description, "10 years ago, the Gate opened.")
        XCTAssertEqual(manga.tags, ["Fantasy", "Action"])
        XCTAssertEqual(manga.authors, ["Chugong"])
        XCTAssertEqual(manga.status, "Updating")
        XCTAssertEqual(manga.contentRating, .safe)

        let chapters = try ManhuaTopRepository.parseChapterList(html: html)
        XCTAssertEqual(chapters.map(\.id), ["/manhua/solo-leveling/chapter-1/", "/manhua/solo-leveling/chapter-2/"])
        XCTAssertEqual(chapters.first?.chapterNumber, "1")
        XCTAssertNotNil(chapters.first?.publishedAt)
    }

    func testReaderPagesAreDeduplicatedInOrder() throws {
        let html = """
        <div class="reader-content">
          <figure class="reader-image"><img src="https://s1.manhuatop.org/m/chapter_1/ch_1_1.jpg"></figure>
          <figure class="reader-image"><img src="https://s1.manhuatop.org/m/chapter_1/ch_1_2.jpg"></figure>
          <figure class="reader-image"><img src="https://s1.manhuatop.org/m/chapter_1/ch_1_1.jpg"></figure>
        </div>
        """
        let pages = try ManhuaTopRepository.parsePages(html: html, baseURL: base)
        XCTAssertEqual(pages.map(\.url.lastPathComponent), ["ch_1_1.jpg", "ch_1_2.jpg"])
        XCTAssertEqual(pages.map(\.index), [0, 1])
    }

    func testAdultGenresAreRated() {
        XCTAssertEqual(ManhuaTopRepository.rating(for: ["Action", "Mature"]), .erotica)
        XCTAssertEqual(ManhuaTopRepository.rating(for: ["Ecchi"]), .suggestive)
        XCTAssertEqual(ManhuaTopRepository.chapterNumber("Chapter 12.5"), "12.5")
    }
}
