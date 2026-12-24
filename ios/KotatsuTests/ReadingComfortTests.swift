import Foundation
import XCTest
@testable import Kotatsu

@MainActor
final class ReadingComfortTests: XCTestCase {
    private func chapter(_ id: String, _ number: String?, group: String? = nil, volume: String? = nil) -> Chapter {
        Chapter(id: id, title: "", chapterNumber: number, volumeNumber: volume, scanlator: group)
    }

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "comfort-\(UUID().uuidString)")! }

    // MARK: Next chapter

    func testNextChapterSkipsCopiesAndKeepsTheGroup() {
        let list = [chapter("1a", "1", group: "A"), chapter("1b", "1", group: "B"),
                    chapter("2b", "2", group: "B"), chapter("2a", "2", group: "A"), chapter("3b", "3", group: "B")]
        XCTAssertEqual(ChapterNavigator.next(after: list[0], in: list, skipDuplicates: true)?.id, "2a")
        XCTAssertEqual(ChapterNavigator.next(after: list[0], in: list, skipDuplicates: false)?.id, "1b")
        XCTAssertEqual(ChapterNavigator.next(after: list[3], in: list, skipDuplicates: true)?.id, "3b")
        XCTAssertNil(ChapterNavigator.next(after: list[4], in: list, skipDuplicates: true))
        XCTAssertEqual(ChapterNavigator.previous(before: list[3], in: list, skipDuplicates: true)?.id, "1a")
        XCTAssertNil(ChapterNavigator.previous(before: list[1], in: list, skipDuplicates: true))
    }

    func testChapterPartsWithoutGroupsAreNeverSkipped() {
        let parts = [chapter("p1", "5"), chapter("p2", "5"), chapter("6", "6")]
        XCTAssertEqual(ChapterNavigator.next(after: parts[0], in: parts, skipDuplicates: true)?.id, "p2")
        let sameGroup = [chapter("p1", "5", group: "A"), chapter("p2", "5", group: "A")]
        XCTAssertEqual(ChapterNavigator.next(after: sameGroup[0], in: sameGroup, skipDuplicates: true)?.id, "p2")
        let volumes = [chapter("v1", "1", group: "A", volume: "1"), chapter("v2", "1", group: "B", volume: "2")]
        XCTAssertEqual(ChapterNavigator.next(after: volumes[0], in: volumes, skipDuplicates: true)?.id, "v2")
    }

    // MARK: Missing chapters

    func testMissingChapters() {
        let list = ["1", "2", "2.5", "5", "7"].map { chapter($0, $0) }
        XCTAssertEqual(ChapterGaps.missing(in: list), [3...4, 6...6])
        XCTAssertEqual(ChapterGaps.message(for: list), "Chapters 3–4 and 6 are missing on this site.")
        XCTAssertEqual(ChapterGaps.message(for: ["1", "2", "4"].map { chapter($0, $0) }), "Chapter 3 is missing on this site.")
        XCTAssertNil(ChapterGaps.message(for: ["1", "2", "3"].map { chapter($0, $0) }))
        XCTAssertNil(ChapterGaps.message(for: [chapter("a", nil), chapter("b", "9")]))
    }

    func testChapterSearch() {
        XCTAssertTrue(ChapterFilter.matches(chapter("a", "12.5"), query: "12"))
        XCTAssertFalse(ChapterFilter.matches(chapter("a", "112"), query: "12"))
        XCTAssertTrue(ChapterFilter.matches(Chapter(id: "a", title: "The Duel", chapterNumber: "3"), query: "duel"))
        XCTAssertTrue(ChapterFilter.matches(chapter("a", "1"), query: " "))
    }

    // MARK: Library

    func testUnreadCountIgnoresCopies() {
        let library = LibraryStore(filename: nil)
        let manga = Manga(id: "m", title: "M")
        let list = [chapter("1a", "1", group: "A"), chapter("1b", "1", group: "B"), chapter("2a", "2", group: "A")]
        library.add(manga, chapters: list)
        XCTAssertEqual(library.entry(for: manga.key)?.unreadCount(read: []), 2)
        XCTAssertEqual(library.entry(for: manga.key)?.unreadCount(read: ["1b"]), 1)
        library.applyUpdate(mangaKey: manga.key, chapters: list + [chapter("3a", "3", group: "A")])
        XCTAssertEqual(library.entry(for: manga.key)?.unreadCount(read: ["1b"]), 2)
    }

    func testLibrarySavedByOlderBuildsStillLoads() throws {
        let json = """
        {"manga":{"id":"m","sourceID":"S","title":"M"},"categoryIDs":[],"addedAt":"2026-01-01T00:00:00Z","knownChapterIDs":["a","b"],"newChapterCount":0}
        """
        let entry = try JSONDecoder.kotatsu.decode(FavouriteEntry.self, from: Data(json.utf8))
        XCTAssertNil(entry.chapterKeys)
        XCTAssertEqual(entry.unreadCount(read: ["a"]), 1)
    }

    func testLibraryFilters() {
        XCTAssertTrue(LibraryFilter.unread.includes(unread: nil, newChapters: 0, started: false))
        XCTAssertFalse(LibraryFilter.unread.includes(unread: 0, newChapters: 0, started: true))
        XCTAssertTrue(LibraryFilter.caughtUp.includes(unread: 0, newChapters: 0, started: true))
        XCTAssertFalse(LibraryFilter.caughtUp.includes(unread: nil, newChapters: 0, started: true))
        XCTAssertFalse(LibraryFilter.notStarted.includes(unread: 3, newChapters: 0, started: true))
        XCTAssertFalse(LibraryFilter.newChapters.includes(unread: 3, newChapters: 0, started: true))
    }

    func testUpdateCheckCoversEverySiteAndCountsFailures() async {
        let library = LibraryStore(filename: nil)
        let sites = (0..<8).map { ComfortRepository(id: "site-\($0)", fails: $0 == 3) }
        let registry = SourceRegistry(repositories: sites, defaults: defaults())
        for site in sites {
            for title in ["x", "y"] {
                library.add(Manga(id: title, sourceID: site.source.id, title: title), chapters: [chapter("c1", "1")])
            }
        }
        let found = await library.checkForUpdates(using: registry)
        XCTAssertEqual(found.count, 14)
        XCTAssertTrue(found.allSatisfy { $0.newChapters == 2 })
        XCTAssertEqual(found.prefix(2).map(\.manga.key), ["site-0:x", "site-0:y"])
        XCTAssertEqual(library.updateProgress.done, 16)
        XCTAssertEqual(library.lastUpdateError, "2 title(s) could not be checked.")
        XCTAssertFalse(library.isCheckingUpdates)
    }

    func testUpdateCheckRefreshesTheCoverButKeepsTheTitle() {
        let library = LibraryStore(filename: nil)
        let old = Manga(id: "m", sourceID: "S", title: "My Title", coverURL: URL(string: "https://a.test/old.jpg"), tags: ["Action"])
        library.add(old, chapters: [chapter("c1", "1")])
        let new = Manga(id: "m", sourceID: "S", title: "Renamed", coverURL: URL(string: "https://a.test/new.jpg"), contentRating: .unknown, status: "Completed")
        library.applyUpdate(mangaKey: old.key, chapters: [chapter("c1", "1")], info: new)
        let saved = library.entry(for: old.key)?.manga
        XCTAssertEqual(saved?.title, "My Title")
        XCTAssertEqual(saved?.coverURL?.lastPathComponent, "new.jpg")
        XCTAssertEqual(saved?.tags, ["Action"])
        XCTAssertEqual(saved?.contentRating, .safe)
        XCTAssertEqual(saved?.isFinished, true)
        XCTAssertFalse(old.isFinished)
    }

    func testHistoryGroupsByDayAndSearches() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func item(_ title: String, _ hours: Double) -> ReadingProgress {
            ReadingProgress(manga: Manga(id: title, title: title), chapter: chapter("c", "1"), pageIndex: 0, pageCount: 2,
                            updatedAt: Date(timeIntervalSince1970: hours * 3600))
        }
        let days = HistoryDay.group([item("A", 1), item("B", 30), item("C", 25)], calendar: calendar)
        XCTAssertEqual(days.map { $0.items.map(\.mangaTitle) }, [["B", "C"], ["A"]])
        XCTAssertEqual(HistoryDay.group([item("Alpha", 1), item("Beta", 2)], matching: "alp", calendar: calendar).flatMap(\.items).count, 1)
    }

    // MARK: Sites

    func testNewSitesAreInTheCatalogOnce() {
        let ids = SourceCatalog.all().map(\.source.id)
        for id in ["WEBTOONS_EN", "WEBTOONS_ES", "WEBTOONS_ZH", "GUYACUBARI", "DANKE", "MAHOUSHOUJOBU", "MANHUAGOLD"] {
            XCTAssertEqual(ids.filter { $0 == id }.count, 1, id)
        }
    }

    func testUnratedSiteIsHiddenInKidsMode() async throws {
        let danke = GuyaRepository(site: GuyaRepository.otherSites[0], policy: .safeOnly)
        let hidden = try await danke.listManga(query: "", order: .alphabetical, page: 0)
        XCTAssertTrue(hidden.isEmpty)
    }

    // MARK: Notes

    func testNotesKeepTheNewestVersion() {
        let store = NotesStore(filename: nil)
        store.set("  first ", for: "a", now: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(store.text(for: "a"), "first")
        store.merge(["a": MangaNote(text: "old", updatedAt: Date(timeIntervalSince1970: 50)),
                     "b": MangaNote(text: "new", updatedAt: Date(timeIntervalSince1970: 50))])
        XCTAssertEqual(store.text(for: "a"), "first")
        XCTAssertEqual(store.text(for: "b"), "new")
        store.merge(["a": MangaNote(text: "", updatedAt: Date(timeIntervalSince1970: 200))])
        XCTAssertEqual(store.text(for: "a"), "")
    }

    // MARK: Reader

    func testContinueOpensTheNextChapterAfterAFinishedOne() async {
        let store = ReadingProgressStore(defaults: defaults(), key: "p")
        let repository = ComfortRepository(id: "s")
        let manga = Manga(id: "m", sourceID: "s", title: "M")
        store.save(manga: manga, chapter: chapter("c1", "1"), pageIndex: 7, pageCount: 8)

        let resumed = ReaderViewModel(manga: manga, chapter: chapter("c1", "1"), resume: true, repository: repository, progressStore: store)
        await resumed.load()
        XCTAssertEqual(resumed.chapter.id, "c2")
        XCTAssertEqual(resumed.restoredPageIndex, 0)

        let reopened = ReaderViewModel(manga: manga, chapter: chapter("c1", "1"), repository: repository, progressStore: store)
        await reopened.load()
        XCTAssertEqual(reopened.chapter.id, "c1")
        XCTAssertEqual(reopened.restoredPageIndex, 7)

        store.save(manga: manga, chapter: chapter("c1", "1"), pageIndex: 3, pageCount: 8)
        let halfway = ReaderViewModel(manga: manga, chapter: chapter("c1", "1"), resume: true, repository: repository, progressStore: store)
        await halfway.load()
        XCTAssertEqual(halfway.chapter.id, "c1")
    }

    func testNextChapterIsRequestedOnceAndReused() async {
        let counter = RequestCounter()
        let repository = ComfortRepository(id: "s", counter: counter)
        let settings = ReaderSettingsStore(defaults: defaults())
        let list = ["1", "2", "3"].map { (number: String) in chapter("c\(number)", number) }
        let reader = ReaderViewModel(manga: Manga(id: "m", sourceID: "s", title: "M"), chapter: list[0], chapters: list,
                                     repository: repository, progressStore: ReadingProgressStore(defaults: defaults(), key: "p"), settings: settings)
        await reader.load()
        reader.finishRestoringPosition()
        reader.recordPage(1)
        var count = await counter.count(for: "c2")
        XCTAssertEqual(count, 0, "Only loads ahead near the end")
        reader.recordPage(6)
        reader.recordPage(7)
        await reader.open(list[1])
        count = await counter.count(for: "c2")
        XCTAssertEqual(count, 1)
        XCTAssertEqual(reader.pages.count, 8)
    }

    func testShortLastPageStillFinishesTheChapter() {
        let strip = WebtoonStripState()
        strip.setVisible(1, true)
        strip.setVisible(2, true)
        strip.isEndVisible = true
        XCTAssertFalse(strip.hasReachedEnd(pageCount: 3), "Pages are still loading")
        strip.setSettled(1, true)
        strip.setSettled(2, true)
        XCTAssertTrue(strip.hasReachedEnd(pageCount: 3))
        strip.reset()
        XCTAssertFalse(strip.hasReachedEnd(pageCount: 3))
    }
}

private actor RequestCounter {
    private var counts: [String: Int] = [:]
    func add(_ id: String) { counts[id, default: 0] += 1 }
    func count(for id: String) -> Int { counts[id] ?? 0 }
}

private struct ComfortRepository: MangaRepository {
    let source: MangaSource
    var fails = false
    var counter: RequestCounter?

    init(id: String, fails: Bool = false, counter: RequestCounter? = nil) {
        source = MangaSource(id: id, name: id, coverage: "Tests")
        self.fails = fails
        self.counter = counter
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [] }

    func mangaDetails(id: String) async throws -> MangaDetails {
        if fails { throw RepositoryError.invalidResponse }
        return MangaDetails(
            manga: Manga(id: id, sourceID: source.id, title: id),
            chapters: ["1", "2", "3"].map { (number: String) in Chapter(id: "c\(number)", title: "", chapterNumber: number) }
        )
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        await counter?.add(chapterID)
        return (0..<8).map { Page(index: $0, url: URL(string: "https://example.test/\(chapterID)/\($0).jpg")!) }
    }
}
