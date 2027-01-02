import XCTest
@testable import Kotatsu

/// Has one title, at "/manga/one/".
private struct LinkedSite: MangaRepository {
    let source = MangaSource(id: "linked", name: "Linked", coverage: "", domain: "www.linked.example")

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [] }
    func mangaDetails(id: String) async throws -> MangaDetails {
        let chapters = id == "/manga/one/" ? [Chapter(id: "1", title: "Chapter 1")] : []
        return MangaDetails(manga: Manga(id: id, sourceID: source.id, title: "One"), chapters: chapters)
    }
    func chapterPages(chapterID: String) async throws -> [Page] { [] }
}

final class TitleLinkTests: XCTestCase {
    func testOnlyAddressesAreLinks() {
        XCTAssertEqual(TitleLink.url(in: " https://site.example/manga/one ")?.path, "/manga/one")
        XCTAssertEqual(TitleLink.url(in: "site.example/manga/one")?.host, "site.example")
        for title in ["One Piece", "Dr.Stone", "Re:Zero", "AC/DC", "https://site.example/", "kotatsu://x.y/z", ""] {
            XCTAssertNil(TitleLink.url(in: title), title)
        }
    }

    func testFindsTheTitleAboveAChapter() async throws {
        let link = try XCTUnwrap(URL(string: "https://linked.example/manga/one/chapter-3/"))
        let found = try await TitleLink.find(link, in: [LinkedSite()])
        XCTAssertEqual(found.id, "/manga/one/")
        // A title you have is opened, also when its address is written a little differently.
        let own = Manga(id: "/manga/one", sourceID: "linked", title: "Mine")
        let known = try await TitleLink.find(try XCTUnwrap(URL(string: "https://linked.example/manga/one/")), in: [LinkedSite()], known: [own])
        XCTAssertEqual(known.title, "Mine")
    }

    func testUnknownSiteIsNamed() async throws {
        do {
            _ = try await TitleLink.find(try XCTUnwrap(URL(string: "https://www.other.example/manga/one")), in: [LinkedSite()])
            XCTFail("There is no such site")
        } catch {
            XCTAssertEqual(error as? TitleLink.Problem, .unknownSite("other.example"))
        }
    }

    func testSitesWithNumbersInTheirAddresses() throws {
        let dex = try XCTUnwrap(URL(string: "https://mangadex.org/title/a1b2/some-name"))
        XCTAssertEqual(MangaDexRepository().titleIDs(for: dex), ["a1b2"])
        let webtoon = try XCTUnwrap(URL(string: "https://www.webtoons.com/en/fantasy/tower-of-god/list?title_no=95"))
        let editions = SourceCatalog.all().filter { $0 is WebtoonsRepository && !$0.titleIDs(for: webtoon).isEmpty }
        XCTAssertEqual(editions.map(\.source.id), ["WEBTOONS_EN"])
        XCTAssertEqual(editions.first?.titleIDs(for: webtoon), ["95"])
    }

    func testShortcutAddress() {
        XCTAssertEqual(URL(string: "kotatsu://open?url=https%3A%2F%2Fsite.example%2Fmanga%2Fone").flatMap(AppRoute.init(url:)),
                       URL(string: "https://site.example/manga/one").map(AppRoute.link))
    }

    @MainActor
    func testLibrarySearchTerms() throws {
        XCTAssertEqual(LibrarySearch.terms(in: #"solo -romance genre:"slice of life" author: -"#),
                       [.init(text: "solo"), .init(text: "romance", isExcluded: true), .init(text: "slice of life", field: .genre)])
        let manga = Manga(id: "1", sourceID: "s", title: "Action Hero", tags: ["Comedy"], authors: ["Kim"])
        let store = LibraryStore(filename: nil)
        store.add(manga)
        let library = try XCTUnwrap(store.entry(for: manga.key))
        XCTAssertTrue(library.matches("action -drama site:asura", siteName: "Asura", note: ""))
        XCTAssertFalse(library.matches("genre:action", siteName: "Asura", note: ""))
        XCTAssertFalse(library.matches("action -comedy", siteName: "Asura", note: ""))
        XCTAssertTrue(library.matches("genre:drama,comedy", siteName: "Asura", note: ""), "either")
        XCTAssertFalse(library.matches("-genre:drama,comedy", siteName: "Asura", note: ""))
    }

    @MainActor
    func testLibrarySearchByNumbersAndStatus() throws {
        let store = LibraryStore(filename: nil)
        let manga = Manga(id: "1", sourceID: "s", title: "Action Hero", status: "Publishing")
        store.add(manga)
        let entry = try XCTUnwrap(store.entry(for: manga.key))
        func finds(_ query: String, unread: Int? = 12) -> Bool {
            entry.matches(query, siteName: "", note: "", numbers: .init(unread: unread, chapters: 40, stars: 4))
        }
        for query in ["unread:>10", "unread:12", "chapters:<=40 stars:>=4", "-unread:<5", "status:ongoing", "unread:>", "hero stars:4"] { XCTAssertTrue(finds(query), query) }
        for query in ["unread:>12", "stars:5", "-unread:>3", "status:completed", "villain stars:4"] { XCTAssertFalse(finds(query), query) }
        XCTAssertFalse(finds("unread:>0", unread: nil), "not known yet")
    }

    func testSavedViews() throws {
        var views = SavedViews()
        views.save(SavedView(name: "  "))
        views.save(SavedView(name: "Long ones", query: "chapters:>100", show: LibraryFilter.unread.rawValue))
        views.save(SavedView(name: "long ones ", query: "chapters:>200"))
        XCTAssertEqual(views.list.map(\.query), ["chapters:>200"])
        let copy = try XCTUnwrap(SavedViews(rawValue: views.rawValue))
        XCTAssertEqual(copy, views)
        XCTAssertTrue(copy.list[0].isSame(as: SavedView(name: "", query: "chapters:>200")))
        XCTAssertFalse(copy.list[0].isSame(as: SavedView(name: "")))
        views.remove(copy.list[0].id)
        XCTAssertTrue(views.list.isEmpty)
    }
}

@MainActor
final class TitleTopicTests: XCTestCase {
    func testAGenreIsFoundHoweverTheSiteWritesIt() {
        let tags = [FilterTag(key: "12", title: "Sci fi"), FilterTag(key: "slice-of-life", title: "Daily life"), FilterTag(key: "3", title: "Drama")]
        XCTAssertEqual(TitleTopic.tag(named: "Sci-Fi", in: tags)?.key, "12")
        XCTAssertEqual(TitleTopic.tag(named: "Slice of Life", in: tags)?.title, "Daily life")
        XCTAssertNil(TitleTopic.tag(named: "Horror", in: tags))
        XCTAssertNil(TitleTopic.tag(named: "!", in: tags))
        XCTAssertEqual(TitleTopic.search("author", "Oda \"E\" Eiichiro"), "author:\"Oda E Eiichiro\"")
    }

    func testDuplicatesAreGroupedByName() throws {
        let library = LibraryStore(filename: nil)
        for (id, site, title) in [("1", "a", "The Tower!"), ("2", "b", "Tower"), ("3", "a", "Other")] {
            library.add(Manga(id: id, sourceID: site, title: title))
        }
        XCTAssertEqual(library.duplicateGroups().map { $0.map(\.manga.id) }, [["1", "2"]])
        // Linked to the same entry of a tracking service, under another name.
        let linked = library.duplicateGroups { $0.hasSuffix("1") || $0.hasSuffix("3") ? ["anilist:5"] : [] }
        XCTAssertEqual(linked.map { $0.map(\.manga.id) }, [["1", "2", "3"]])
    }

    func testNamesOfDroppedFiles() {
        XCTAssertEqual(ComicDrop.fileName("Unknown.cbz", suggested: "Volume 1"), "Volume 1.cbz")
        XCTAssertEqual(ComicDrop.fileName("x.cbz", suggested: "Volume 1.CBZ"), "Volume 1.CBZ")
        XCTAssertEqual(ComicDrop.fileName("x.cbz", suggested: nil), "x.cbz")
    }
}
