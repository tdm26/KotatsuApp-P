import Combine
import Foundation
import PDFKit
import SwiftSoup
import SwiftUI
import UIKit
import XCTest
@testable import Kotatsu

final class ChapterNumberTests: XCTestCase {
    func testNumbersComeAfterTheWordForChapterInAnyLanguage() {
        let labels = [
            "Group 2 Chapter 386": "386", "Vol.3 Ch.12.5": "12.5", "Tome 3 Chapitre 12": "12", "Volumen 2 Capítulo 7": "7",
            "Том 4 Глава 31": "31", "Tập 1 Chương 9": "9", "Cilt 2 Bölüm 14": "14", "第3卷 第12話": "12", "3권 12화": "12",
            "第１２話": "12", "الفصل ١٢": "12", "Chapter #8": "8", "Chapter 10-5": "10.5", "vol-3-chapter-12-5": "12.5", "Volume 3": "3", "24": "24"
        ]
        for (label, number) in labels { XCTAssertEqual(SiteClient.chapterNumber(label), number, label) }
        XCTAssertNil(SiteClient.chapterNumber("Prologue"))
    }
}

@MainActor
final class StripPlaceTests: XCTestCase {
    func testThePlaceBeforeTheTurnIsKnown() {
        let strip = WebtoonStripState()
        strip.setTop(0, .init(percent: 90, height: 600, width: 402))
        strip.setTop(1, .init(percent: 40, height: 600, width: 402))
        // Turned: the layout moves on by itself.
        strip.setTop(2, .init(percent: 10, height: 1300, width: 874))
        strip.setTop(3, .init(percent: 0, height: 1300, width: 874))
        XCTAssertEqual(strip.place(atWidth: 402), .init(page: 1, percent: 40))
        XCTAssertEqual(strip.place(atWidth: 874)?.page, 3)
        strip.reset()
        XCTAssertNil(strip.place(atWidth: 402))
    }
}

@MainActor
final class PinnedTitlesTests: XCTestCase {
    func testPinnedTitlesComeFirst() {
        let pins = PinnedTitles(filename: nil)
        let entries = ["a", "b", "c", "d"].map {
            FavouriteEntry(manga: Manga(id: $0, sourceID: "S", title: $0), categoryIDs: [], addedAt: Date(), knownChapterIDs: [], newChapterCount: 0)
        }
        func order() -> String { pins.onTop(entries).map(\.manga.id).joined() }
        XCTAssertEqual(order(), "abcd")
        pins.set(true, for: [entries[3].id, entries[1].id])
        XCTAssertEqual(order(), "bdac", "Both parts keep the order they were sorted in")
        pins.move(from: entries[1].id, to: entries[2].id)
        XCTAssertEqual(order(), "cdab")
        pins.merge([entries[3].id: MangaNote(text: "", updatedAt: Date(timeIntervalSinceNow: 60)), entries[0].id: MangaNote(text: "1", updatedAt: Date())])
        XCTAssertEqual(order(), "acbd", "Unpinned on another device")
    }
}

@MainActor
final class StatsSyncTests: XCTestCase {
    func testEachDeviceCountsForItself() {
        let phone = ReadingStatsStore(store: nil), tablet = ReadingStatsStore(store: nil)
        let manga = Manga(id: "m", sourceID: "S", title: "M")
        let now = Date()
        func read(_ store: ReadingStatsStore, _ pages: Int, on date: Date) {
            for page in 0..<pages { store.recordPage(manga: manga, now: date.addingTimeInterval(Double(page) * 10)) }
            store.endSession()
        }
        func sync() {
            tablet.merge(phone.export(device: "P"), device: "T", clearedDay: .some(phone.clearedDay))
            phone.merge(tablet.export(device: "T"), device: "P", clearedDay: .some(tablet.clearedDay))
        }
        let yesterday = now.addingTimeInterval(-86_400)
        read(phone, 3, on: yesterday)
        read(tablet, 5, on: yesterday)
        for _ in 0..<3 { sync() }
        XCTAssertEqual(phone.totals(since: nil), .init(seconds: 60, pages: 8, titles: 1))
        XCTAssertEqual(tablet.totals(since: nil), phone.totals(since: nil))
        read(tablet, 2, on: yesterday.addingTimeInterval(200))
        sync()
        XCTAssertEqual(phone.totals(since: nil).pages, 10)

        // A new install gets everything back from a backup, also when it comes in twice.
        let backup = phone.export(device: "P"), fresh = ReadingStatsStore(store: nil)
        fresh.merge(backup, device: "N")
        fresh.merge(backup, device: "N")
        XCTAssertEqual(fresh.totals(since: nil), phone.totals(since: nil))

        // Cleared on one device: it goes away on the other and doesn't come back.
        phone.clear(now: now)
        for _ in 0..<2 { sync() }
        XCTAssertTrue(phone.records.isEmpty)
        XCTAssertTrue(tablet.records.isEmpty)
        phone.merge(backup, device: "P")
        XCTAssertEqual(phone.totals(since: nil).pages, 10, "Restored by hand")
    }
}

final class TabChoiceTests: XCTestCase {
    func testOrderAndHiddenTabs() {
        XCTAssertEqual(TabChoice().order, [.library, .history, .explore, .downloads, .settings])
        var choice = TabChoice(rawValue: "explore,-history,explore,comics,library")
        XCTAssertEqual(choice.order, [.explore, .history, .library, .downloads, .settings], "Unknown ones are dropped, missing ones added")
        XCTAssertEqual(choice.shown(with: .library), [.explore, .library, .downloads, .settings])
        XCTAssertEqual(choice.shown(with: .history), [.explore, .history, .library, .downloads, .settings], "Opened by a shortcut")
        XCTAssertEqual(TabChoice(rawValue: choice.rawValue), choice)
        choice.setShown(false, .settings)
        choice.setShown(false, .explore)
        choice.setShown(false, .downloads)
        XCTAssertFalse(choice.canHide(.library))
        choice.setShown(false, .library)
        XCTAssertEqual(choice.shown(with: .settings), [.library, .settings])
        choice.setShown(true, .history)
        XCTAssertEqual(choice.shown(with: .settings), [.history, .library, .settings])
        XCTAssertEqual(TabChoice(rawValue: "-library,-history,-explore,-downloads,-settings").shown(with: .settings), [.library, .settings])
    }
}

final class ChapterChoiceTests: XCTestCase {
    func testPickingAStretch() {
        let list = ["5", "4", "3", "2", "1"]
        var choice = ChapterChoice("4")
        choice.extend(to: "2", in: list)
        XCTAssertEqual(choice.ids, ["4", "3", "2"])
        choice.toggle("3")
        XCTAssertEqual(choice.ids, ["4", "2"])
        choice.toggle("1")
        choice.extend(to: "5", in: list)
        XCTAssertTrue(choice.hasAll(list), "Upwards works too")
        choice.toggleAll(list)
        XCTAssertEqual(choice.ids, [])
        choice.extend(to: "3", in: list)
        XCTAssertEqual(choice.ids, ["3"], "Nothing picked before it")
        XCTAssertFalse(ChapterChoice().hasAll([]))
    }
}

@MainActor
final class ReaderToolsTests: XCTestCase {
    func testChoosingButtons() throws {
        XCTAssertEqual(ReaderTool.toggled(.share, in: [.bookmark]), [.bookmark, .share])
        XCTAssertEqual(ReaderTool.toggled(.bookmark, in: [.bookmark, .share]), [.share])
        let full: [ReaderTool] = [.bookmark, .share, .aloud]
        XCTAssertEqual(ReaderTool.toggled(.words, in: full), full, "No room for a fourth")
        XCTAssertEqual(ReaderTool.read(["share", "gone", "share", "aloud", "words", "note"]), [.share, .aloud, .words])

        let suite = "reader-tools-test"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(settings.barTools, [.bookmark])
        settings.barTools = []
        XCTAssertEqual(ReaderSettingsStore(defaults: defaults).barTools, [], "No buttons is a choice too")
    }
}

@MainActor
final class TimeToFinishTests: XCTestCase {
    func testRestOfATitle() {
        let stats = ReadingStatsStore(store: nil)
        let manga = Manga(id: "m", sourceID: "S", title: "M")
        let start = Date()
        // 61 pages, 12 seconds each but for the first.
        for page in 0...60 { stats.recordPage(manga: manga, now: start.addingTimeInterval(Double(page) * 12)) }
        let chapters = ["1", "2", "3", "3b", "4"].map { Chapter(id: $0, title: "", chapterNumber: $0 == "3b" ? "3" : $0) }
        func rest(page: Int, of count: Int = 20, read: Set<String>) -> String? {
            let place = ReadingProgress(manga: manga, chapter: chapters[1], pageIndex: page, pageCount: count, updatedAt: start)
            return stats.restText(chapters: chapters, read: read, place: place, now: start)
        }
        // 10 pages here and 2 chapters of 20, at about 11.8 seconds a page.
        XCTAssertEqual(rest(page: 9, read: ["1"]), "About 10 min to read the rest")
        XCTAssertEqual(rest(page: 19, read: ["1", "2", "3"]), "About 4 min to read the rest")
        XCTAssertNil(rest(page: 19, read: ["1", "2", "3b", "4"]))
        XCTAssertNil(rest(page: 0, of: 2, read: []), "A notice")
    }
}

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

    @MainActor
    func testPlaceInsideAWebtoonPageIsKept() async throws {
        let defaults = UserDefaults(suiteName: "offset-\(UUID().uuidString)")!
        let manga = Manga(id: "m", sourceID: "s", title: "M")
        let chapter = Chapter(id: "c", title: "", chapterNumber: "1")
        let store = ReadingProgressStore(defaults: defaults, key: "p")
        store.save(manga: manga, chapter: chapter, pageIndex: 2, pageCount: 8)
        store.setPageOffset(0.5, mangaKey: manga.key, chapterID: "c", pageIndex: 1)
        XCTAssertNil(store.progress(for: manga.key)?.pageOffset, "another page's place doesn't count")
        store.setPageOffset(0.4, mangaKey: manga.key, chapterID: "c", pageIndex: 2)
        XCTAssertEqual(ReadingProgressStore(defaults: defaults, key: "p").progress(for: manga.key)?.pageOffset, 0.4)

        // Opening the chapter gives the place back once, even though opening it saves the position again.
        let reader = ReaderViewModel(manga: manga, chapter: chapter, chapters: [chapter], repository: OffsetRepository(), progressStore: store, downloads: nil)
        await reader.load()
        reader.finishRestoringPosition()
        XCTAssertEqual(reader.restoredPageIndex, 2)
        reader.savePageOffset(nil, page: 2)
        XCTAssertEqual(store.progress(for: manga.key)?.pageOffset, 0.4, "closed before the page had loaded")
        XCTAssertNil(reader.takeRestoredOffset(for: 1))
        XCTAssertEqual(reader.takeRestoredOffset(for: 2), 0.4)
        XCTAssertNil(reader.takeRestoredOffset(for: 2))
    }

    @MainActor
    func testPagingBackOpensTheEndWithoutMarkingItRead() async throws {
        let store = ReadingProgressStore(defaults: defaults(), key: "p")
        let manga = Manga(id: "back", sourceID: "s", title: "M")
        let list = [chapter("c1", "1"), chapter("c2", "2")]
        let reader = ReaderViewModel(manga: manga, chapter: list[1], chapters: list, repository: OffsetRepository(), progressStore: store)
        await reader.load()
        reader.finishRestoringPosition()
        let before = try XCTUnwrap(reader.previousChapter)
        await reader.open(before, atEnd: true)
        XCTAssertEqual(reader.currentPage, 7)
        reader.recordPage(7)
        XCTAssertFalse(store.isRead(chapterID: "c1", mangaKey: manga.key))
        XCTAssertEqual(store.progress(for: manga.key)?.chapterID, "c2", "just looking keeps the place")
        reader.recordPage(6)
        XCTAssertEqual(store.progress(for: manga.key)?.chapterID, "c1")
        XCTAssertEqual(store.progress(for: manga.key)?.pageIndex, 6)
        reader.recordPage(7)
        XCTAssertTrue(store.isRead(chapterID: "c1", mangaKey: manga.key))
    }

    func testOnlyALongPullGoesBackAChapter() {
        let size = CGSize(width: 400, height: 800), long = CGSize(width: 400, height: 5000), wide = CGSize(width: 2000, height: 800)
        func far(_ edge: PullBack.Edge, _ x: CGFloat, _ y: CGFloat, _ content: CGSize, _ inset: UIEdgeInsets = .zero) -> Bool {
            PullBack.isFarEnough(edge, offset: CGPoint(x: x, y: y), size: size, content: content, inset: inset)
        }
        XCTAssertTrue(far(.top, 0, -80, long))
        XCTAssertFalse(far(.top, 0, -80, long, UIEdgeInsets(top: 50, left: 0, bottom: 0, right: 0)))
        XCTAssertTrue(far(.left, -75, 0, wide))
        XCTAssertFalse(far(.left, 1600, 0, wide))
        XCTAssertTrue(far(.right, 1680, 0, wide))
        XCTAssertFalse(far(.right, 1600, 0, wide))
        XCTAssertTrue(far(.bottom, 0, 4_280, long))
        XCTAssertFalse(far(.bottom, 0, 4_240, long))
        XCTAssertFalse(far(.bottom, 0, 30, CGSize(width: 400, height: 500)), "shorter than the screen")
    }

    func testPagesScrolledPastLetTheirPicturesGo() {
        let keeper = PageKeeper(limit: 100)
        var released: [Int] = []
        for page in 0..<4 { keeper.left(page, bytes: 40) { released.append(page) } }
        XCTAssertEqual(released, [0, 1], "the ones passed first")
        keeper.returned(2)
        keeper.left(4, bytes: 40) { released.append(4) }
        XCTAssertEqual(released, [0, 1], "a page on the screen again keeps its picture")
        keeper.left(5, bytes: 500) { released.append(5) }
        XCTAssertEqual(released, [0, 1, 3, 4, 5])
    }

    func testDescriptionsAreReadable() {
        func plain(_ text: String) -> String { String(DescriptionFormat.attributed(text).characters) }
        XCTAssertEqual(plain("# Story\nA **bold** tale.\n\n\n---\n**Links:**\n- [Official English](https://example.org/a)"),
                       "Story\nA bold tale.\n\nLinks:\n\u{2022} Official English")
        XCTAssertEqual(plain("<p>One &amp; two</p><p>Three<br>four</p>"), "One & two\nThree\nfour")
        XCTAssertEqual(plain("5 * 3 < 20, snake_case_name"), "5 * 3 < 20, snake_case_name")
        XCTAssertEqual(plain(""), "")
        let links = DescriptionFormat.attributed("[a](https://example.org/a) [b](tel:123)").runs.compactMap(\.link)
        XCTAssertEqual(links.map(\.absoluteString), ["https://example.org/a"])
    }

    func testWebtoonsOpenAsAStripUnlessChosenOtherwise() {
        let settings = ReaderSettingsStore(defaults: defaults())
        settings.defaultMode = .rightToLeft
        XCTAssertEqual(settings.mode(for: "a", tags: ["Action", "Long Strip"]), .webtoon)
        XCTAssertEqual(settings.mode(for: "a", tags: ["Action"]), .rightToLeft)
        settings.setMode(.leftToRight, for: "a")
        XCTAssertEqual(settings.mode(for: "a", tags: ["Manhwa"]), .leftToRight)
        settings.stripForWebtoons = false
        XCTAssertEqual(settings.mode(for: "b", tags: ["Manhwa"]), .rightToLeft)
    }

    func testRotationIsOnlyLockedWhileAReaderIsOpen() {
        let lock = RotationLock()
        lock.readerOpened(.landscape)
        XCTAssertEqual(lock.mask, .landscape)
        lock.readerOpened(.landscape)
        lock.readerClosed()
        XCTAssertEqual(lock.mask, .landscape, "Another site's reader took over")
        lock.change(to: .automatic)
        XCTAssertNil(lock.mask)
        lock.change(to: .portrait)
        lock.readerClosed()
        XCTAssertNil(lock.mask)
    }

    func testMissingChapters() {
        let list = ["1", "2", "2.5", "5", "7"].map { chapter($0, $0) }
        XCTAssertEqual(ChapterGaps.missing(in: list), [3...4, 6...6])
        XCTAssertEqual(ChapterGaps.message(for: list), "Chapters 3–4 and 6 are missing on this site.")
        // Locked ones aren't missing, and one that's free in another version isn't locked.
        XCTAssertEqual(ChapterGaps.message(for: list, locked: ["6", "1"]), "Chapters 3–4 are missing on this site.")
        XCTAssertEqual(ChapterGaps.lockedMessage(for: list, locked: ["41", "40", "6", "42.5", "1"]), "Chapters 6 and 40–42 are still locked on this site.")
        XCTAssertNil(ChapterGaps.lockedMessage(for: list, locked: ["1"]))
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

    func testASitesMistakesAreNotNewChapters() {
        let library = LibraryStore(filename: nil)
        let manga = Manga(id: "m", title: "M")
        let list = (1...4).map { chapter("c\($0)", "\($0)") }
        library.add(manga, chapters: list)
        // No list, half a list, then all of it again.
        XCTAssertEqual(library.applyUpdate(mangaKey: manga.key, chapters: []), 0)
        XCTAssertEqual(library.applyUpdate(mangaKey: manga.key, chapters: Array(list.prefix(2))), 0)
        XCTAssertEqual(library.applyUpdate(mangaKey: manga.key, chapters: list + [chapter("c5", "5")]), 1)
        // Every chapter named anew, and one more.
        let renamed = (1...6).map { chapter("new-\($0)", "\($0)") }
        XCTAssertEqual(library.entry(for: manga.key)?.newChapters(in: renamed).map(\.id), ["new-6"])
        XCTAssertEqual(library.applyUpdate(mangaKey: manga.key, chapters: renamed), 1)
        XCTAssertEqual(library.applyUpdate(mangaKey: manga.key, chapters: renamed), 0)
        let place = ReadingProgress(manga: manga, chapter: list[2], pageIndex: 0, pageCount: 2, updatedAt: Date())
        XCTAssertEqual(place.place(in: renamed)?.id, "new-3")
        XCTAssertEqual(place.place(in: list)?.id, "c3")
        XCTAssertFalse(DownloadManager.isPicture(Data("<html></html>".utf8)))
    }

    func testReadingANewChapterTakesItOffTheBadge() {
        let library = LibraryStore(filename: nil)
        let manga = Manga(id: "badge", title: "M")
        library.add(manga, chapters: [chapter("c1", "1")])
        library.applyUpdate(mangaKey: manga.key, chapters: (1...3).map { chapter("c\($0)", "\($0)") })
        library.trimNewChapters(read: [manga.key: ["c1"]])
        XCTAssertEqual(library.totalNewChapters, 2)
        library.trimNewChapters(read: [manga.key: ["c1", "c2"]])
        XCTAssertEqual(library.totalNewChapters, 1)
        library.trimNewChapters(read: [manga.key: ["c1", "c2", "c3"]])
        XCTAssertEqual(library.totalNewChapters, 0)
    }

    func testAChapterFromHistoryIsFoundUnderItsNewName() async throws {
        let store = ReadingProgressStore(defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)), key: "p")
        let manga = Manga(id: "renamed", title: "M")
        store.save(manga: manga, chapter: chapter("old-2", "2"), pageIndex: 1, pageCount: 3)
        let place = try XCTUnwrap(store.progress(for: manga.key))
        let site = RenamedRepository(manga: manga, chapters: [chapter("new-1", "1"), chapter("new-2", "2")])
        let reader = ReaderViewModel(manga: manga, chapter: place.chapter, resume: true, repository: site, progressStore: store)
        await reader.load()
        XCTAssertNil(reader.errorMessage)
        XCTAssertEqual(reader.chapter.id, "new-2")
        XCTAssertEqual(reader.restoredPageIndex, 1)
    }

    func testLibrarySavedByOlderBuildsStillLoads() throws {
        let json = """
        {"manga":{"id":"m","sourceID":"S","title":"M"},"categoryIDs":[],"addedAt":"2026-01-01T00:00:00Z","knownChapterIDs":["a","b"],"newChapterCount":0}
        """
        let entry = try JSONDecoder.kotatsu.decode(FavouriteEntry.self, from: Data(json.utf8))
        XCTAssertNil(entry.chapterKeys)
        XCTAssertEqual(entry.unreadCount(read: ["a"]), 1)
    }

    @MainActor
    func testRemovedTitlesCanBePutBack() {
        let library = LibraryStore(filename: nil)
        for id in ["a", "b", "c"] { library.add(Manga(id: id, sourceID: "S", title: id)) }
        let before = library.entries
        let center = UndoCenter()
        center.remove([before[0].id, before[2].id], from: library)
        XCTAssertEqual(library.entries.map(\.id), [before[1].id])
        XCTAssertEqual(center.current?.message, "Removed 2 titles")
        center.undo()
        XCTAssertEqual(library.entries, before)
        XCTAssertNil(center.current)

        let history = ReadingProgressStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        for (offset, id) in ["x", "y", "z"].enumerated() {
            history.save(manga: Manga(id: id, sourceID: "S", title: id), chapter: Chapter(id: "1", title: "Chapter 1"), pageIndex: 1, pageCount: 4,
                         now: Date(timeIntervalSince1970: Double(offset) * 60))
        }
        let places = history.entries
        center.remove(places[1], from: history)
        XCTAssertEqual(history.entries.count, 2)
        center.undo()
        XCTAssertEqual(history.entries.map(\.mangaKey), places.map(\.mangaKey))
    }

    @MainActor
    func testMarkedChaptersCanBeTurnedBack() {
        let library = LibraryStore(filename: nil)
        let manga = Manga(id: "a", sourceID: "S", title: "a")
        let chapters = (1...4).map { Chapter(id: "\($0)", title: "Chapter \($0)") }
        library.add(manga)
        library.setNewChapterCounts([manga.key: 2])
        let progress = ReadingProgressStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        progress.save(manga: manga, chapter: chapters[1], pageIndex: 3, pageCount: 9)
        progress.save(manga: manga, chapter: chapters[2], pageIndex: 1, pageCount: 9)
        progress.setRead(true, chapterIDs: ["1"], mangaKey: manga.key)
        XCTAssertEqual(progress.startedText(chapterID: "2", mangaKey: manga.key), "Page 4/9")
        XCTAssertEqual(progress.startedText(chapterID: "3", mangaKey: manga.key), "Page 2/9")
        XCTAssertNil(progress.startedText(chapterID: "1", mangaKey: manga.key))
        let center = UndoCenter()
        center.mark(true, [manga.key: ["4"]], in: progress, library: library)
        XCTAssertNil(center.current)
        XCTAssertTrue(progress.isRead(chapterID: "4", mangaKey: manga.key))
        progress.setRead(false, chapterIDs: ["4"], mangaKey: manga.key)

        center.mark(true, [manga.key: chapters.map(\.id)], in: progress, library: library) { library.markSeen(mangaKey: manga.key, chapters: chapters) }
        XCTAssertEqual(center.current?.message, "Marked 3 chapters as read")
        XCTAssertEqual(progress.readChapters[manga.key]?.count, 4)
        XCTAssertEqual(library.entries.first?.newChapterCount, 0)
        center.undo()
        XCTAssertEqual(progress.readChapters[manga.key], ["1"])
        XCTAssertEqual(progress.leftPlace(chapterID: "2", mangaKey: manga.key)?.pageIndex, 3)
        XCTAssertEqual(library.entries.first?.newChapterCount, 2)
    }

    @MainActor
    func testLibraryGroupedByAuthor() {
        let library = LibraryStore(filename: nil)
        for (id, author) in [("a", "ODA Eiichiro"), ("b", ""), ("c", "Oda Eiichiro"), ("d", "Abe Yaro")] {
            library.add(Manga(id: id, sourceID: "S", title: id, authors: author.isEmpty ? [] : [author]))
        }
        let groups = LibraryGrouping.author.groups(library.entries.sorted { $0.id < $1.id }, siteName: { $0 }, unread: { _ in nil }, started: { _ in false })
        XCTAssertEqual(groups.map(\.title), ["Abe Yaro", "ODA Eiichiro", "Author not known"])
        XCTAssertEqual(groups.map { $0.entries.map(\.manga.id) }, [["d"], ["a", "c"], ["b"]])
    }

    func testRulesForOneTitle() {
        let rules = TitleRules(filename: nil)
        rules["a"].download = .always
        rules["b"].download = .never
        rules["b"].isMuted = true
        XCTAssertTrue(rules["a"].downloads(usually: false))
        XCTAssertFalse(rules["b"].downloads(usually: true))
        XCTAssertTrue(rules["c"].downloads(usually: true))
        XCTAssertFalse(rules["c"].downloads(usually: false))
        rules.move(from: "b", to: "d")
        XCTAssertTrue(rules["d"].isMuted)
        XCTAssertEqual(rules["b"], TitleRule())
        rules["d"] = TitleRule()
        XCTAssertEqual(Array(rules.rules.keys), ["a"], "Usual rules aren't kept")
    }

    func testPhoneSearchLeavesOutAdultTitles() {
        func entry(_ id: String, _ rating: ContentRating) -> FavouriteEntry {
            FavouriteEntry(manga: Manga(id: id, sourceID: "S", title: id, contentRating: rating), categoryIDs: [], addedAt: Date(), knownChapterIDs: [], newChapterCount: 0)
        }
        let entries = [entry("a", .safe), entry("b", .pornographic), entry("c", .erotica), entry("d", .unknown)]
        let names = PhoneSearch.names(entries, isOn: true, isLocked: false) { "My " + $0.manga.title }
        XCTAssertEqual(Set(names.values), ["My a", "My d"])
        XCTAssertTrue(PhoneSearch.names(entries, isOn: true, isLocked: false, adultSites: ["S"]) { $0.id }.isEmpty)
        XCTAssertTrue(PhoneSearch.names(entries, isOn: false, isLocked: false) { $0.id }.isEmpty)
        XCTAssertTrue(PhoneSearch.names(entries, isOn: true, isLocked: true) { $0.id }.isEmpty)
    }

    func testBackgroundSavingKeepsTheNewest() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let savers = (places: BackgroundSaver(label: "test-places"), marks: BackgroundSaver(label: "test-marks"))
        let store = ReadingProgressStore(defaults: defaults, savers: savers)
        let manga = Manga(id: "m", sourceID: "S", title: "M")
        for page in 0..<50 {
            store.save(manga: manga, chapter: Chapter(id: "1", title: "Chapter 1"), pageIndex: page, pageCount: 50)
        }
        BackgroundSaver.flushAll()
        let reopened = ReadingProgressStore(defaults: defaults)
        XCTAssertEqual(reopened.progress(for: manga.key)?.pageIndex, 49)
        XCTAssertTrue(reopened.isRead(chapterID: "1", mangaKey: manga.key))
    }

    func testHistoryMovesFromTheSettingsToFiles() throws {
        let suite = UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let manga = Manga(id: "m", sourceID: "S", title: "M"), one = Chapter(id: "1", title: ""), two = Chapter(id: "2", title: "")
        let before = ReadingProgressStore(defaults: defaults, key: "p")
        before.save(manga: manga, chapter: one, pageIndex: 3, pageCount: 9)
        before.save(manga: manga, chapter: two, pageIndex: 4, pageCount: 5)
        before.setRead(false, chapterIDs: ["2"], mangaKey: manga.key)

        for _ in 0..<2 {
            let store = ReadingProgressStore(defaults: defaults, key: "p", folder: folder)
            XCTAssertEqual(store.entries, before.entries)
            XCTAssertEqual(store.readChapters, before.readChapters)
            XCTAssertEqual(store.leftPlaces, before.leftPlaces)
            XCTAssertEqual(store.unreadMarks, before.unreadMarks)
            XCTAssertNil(defaults.data(forKey: "p"))
            XCTAssertNil(defaults.data(forKey: "p.read"))
        }
        let store = ReadingProgressStore(defaults: defaults, key: "p", folder: folder)
        store.save(manga: manga, chapter: two, pageIndex: 4, pageCount: 5)
        XCTAssertTrue(ReadingProgressStore(defaults: defaults, key: "p", folder: folder).isRead(chapterID: "2", mangaKey: manga.key))

        // A damaged file is kept for later instead of being lost at the next page turn.
        let file = folder.appendingPathComponent("p.json")
        try Data("[{".utf8).write(to: file)
        XCTAssertTrue(ReadingProgressStore(defaults: defaults, key: "p", folder: folder).entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file.appendingPathExtension("damaged")), Data("[{".utf8))
        XCTAssertFalse(AppPaths.isLocked(folder))
    }

    func testTheLastChosenChapterWins() async {
        let manga = Manga(id: "m", sourceID: "s", title: "M"), list = ["a", "slow", "b"].map { Chapter(id: $0, title: "") }
        let store = ReadingProgressStore(defaults: UserDefaults(suiteName: UUID().uuidString)!, key: "p")
        let reader = ReaderViewModel(manga: manga, chapter: list[0], chapters: list, repository: SlowChapterRepository(), progressStore: store, downloads: nil)
        await reader.load()
        reader.finishRestoringPosition()
        let first = Task { await reader.open(list[1]) }
        await Task.yield()
        let isShown = await reader.open(list[2]), wasShown = await first.value
        XCTAssertTrue(isShown)
        XCTAssertFalse(wasShown)
        XCTAssertEqual(reader.chapter.id, "b")
        XCTAssertEqual(reader.pages.first?.url.lastPathComponent, "b.jpg")
        XCTAssertFalse(reader.isLoading)
        XCTAssertEqual(store.progress(for: manga.key)?.chapterID, "b")
    }

    func testLookingUpTitlesFollowsChanges() {
        let library = LibraryStore(filename: nil)
        let a = Manga(id: "a", sourceID: "S", title: "A"), b = Manga(id: "b", sourceID: "S", title: "B")
        library.add(a)
        library.add(b)
        XCTAssertEqual(library.entry(for: b.key)?.manga.title, "B")
        library.remove(mangaKey: a.key)
        XCTAssertNil(library.entry(for: a.key))
        XCTAssertEqual(library.entry(for: b.key)?.manga.title, "B")
        XCTAssertEqual(library.count(in: library.categories[0].id), 1)

        let counts = UnreadCounts()
        var entry = library.entries[0]
        XCTAssertNil(counts.count(entry, read: []))
        entry.knownChapterIDs = ["1", "2", "3"]
        entry.chapterKeys = nil
        XCTAssertEqual(counts.count(entry, read: ["1"]), 2)
        XCTAssertEqual(counts.count(entry, read: ["1", "2"]), 1)
    }

    func testEveningRunsPastMidnight() {
        XCTAssertTrue(EveningShade.isEvening(hour: 23, from: 21, to: 7))
        XCTAssertTrue(EveningShade.isEvening(hour: 6, from: 21, to: 7))
        XCTAssertFalse(EveningShade.isEvening(hour: 7, from: 21, to: 7))
        XCTAssertFalse(EveningShade.isEvening(hour: 20, from: 21, to: 7))
        XCTAssertTrue(EveningShade.isEvening(hour: 2, from: 1, to: 5))
        XCTAssertFalse(EveningShade.isEvening(hour: 5, from: 1, to: 5))
        XCTAssertTrue(EveningShade.isEvening(hour: 12, from: 8, to: 8))
    }

    func testLibraryGroups() {
        func entry(_ id: String, _ site: String, status: String? = nil) -> FavouriteEntry {
            FavouriteEntry(manga: Manga(id: id, sourceID: site, title: id, status: status), categoryIDs: [], addedAt: Date(), knownChapterIDs: [], newChapterCount: 0)
        }
        let entries = [entry("a", "Z"), entry("b", "A", status: "Completed"), entry("c", "Z"), entry("d", "A")]
        func names(_ grouping: LibraryGrouping) -> [String] {
            grouping.groups(entries, siteName: { "Site " + $0 }, unread: { $0.manga.id == "a" ? 0 : 3 }, started: { $0.manga.id != "d" })
                .map { $0.title + ": " + $0.entries.map(\.manga.id).joined(separator: ",") }
        }
        XCTAssertEqual(names(.none), [": a,b,c,d"])
        XCTAssertEqual(names(.site), ["Site A: b,d", "Site Z: a,c"])
        XCTAssertEqual(names(.reading), ["Reading: b,c", "Not started: d", "Caught up: a"])
        XCTAssertEqual(names(.series), ["Ongoing or not known: a,c,d", "Finished: b"])
    }

    func testATitleWithReadMarksGoesOnAfterThem() {
        let list = (1...5).map { chapter("c\($0)", "\($0)") }
        XCTAssertNil(ChapterNavigator.firstUnread(in: list, read: []))
        XCTAssertEqual(ChapterNavigator.firstUnread(in: list, read: ["c1", "c2", "c3"])?.id, "c4")
        XCTAssertEqual(ChapterNavigator.firstUnread(in: list, read: ["c1", "c3"])?.id, "c4", "After the last one, not the gap")
        XCTAssertEqual(ChapterNavigator.firstUnread(in: list, read: ["c1", "c3", "c4", "c5"])?.id, "c2")
        XCTAssertNil(ChapterNavigator.firstUnread(in: list, read: Set(list.map(\.id))))
        // The same chapter from two groups.
        let copies = [Chapter(id: "1a", title: "1", chapterNumber: "1", scanlator: "A"), Chapter(id: "1b", title: "1", chapterNumber: "1", scanlator: "B"),
                      Chapter(id: "2a", title: "2", chapterNumber: "2", scanlator: "A")]
        XCTAssertEqual(ChapterNavigator.firstUnread(in: copies, read: ["1a"])?.id, "2a")
    }

    func testCategoriesCanBeMerged() {
        let library = LibraryStore(filename: nil)
        let a = library.createCategory(title: "A"), b = library.createCategory(title: "B")
        for (title, ids) in [("x", Set([a.id])), ("y", Set([a.id, b.id])), ("z", Set([b.id]))] {
            library.add(Manga(id: title, sourceID: "s", title: title), to: ids)
        }
        library.mergeCategory(a.id, into: a.id)
        XCTAssertTrue(library.categories.contains(a), "A category can't go into itself")
        library.mergeCategory(a.id, into: b.id)
        XCTAssertFalse(library.categories.contains(a))
        XCTAssertEqual(library.entries.map(\.categoryIDs), [[b.id], [b.id], [b.id]])
    }

    func testGenresAreCountedAcrossSpellings() {
        let library = LibraryStore(filename: nil)
        for (title, tags) in [("x", ["Sci-Fi", "Action"]), ("y", ["Sci-Fi", "sci fi"]), ("z", ["Sci Fi", ""])] {
            library.add(Manga(id: title, sourceID: "s", title: title, tags: tags))
        }
        XCTAssertEqual(LibraryGenre.common(in: library.entries), [
            LibraryGenre(id: "action", name: "Action", count: 1), LibraryGenre(id: "scifi", name: "Sci-Fi", count: 3)
        ])
        XCTAssertEqual(LibraryGenre.common(in: library.entries, limit: 1).map(\.id), ["scifi"])
        XCTAssertEqual(library.entries.filter { LibraryGenre.has("scifi", $0) }.count, 3)
        XCTAssertEqual(library.entries.filter { LibraryGenre.has("action", $0) }.map(\.manga.id), ["x"])
    }

    func testCategoriesRememberTheirOrder() {
        let id = UUID()
        var sorts = CategorySorts()
        XCTAssertNil(sorts.sort(for: id))
        sorts.set(.title, for: id)
        sorts.set(.lastRead, for: nil)
        let saved = CategorySorts(rawValue: sorts.rawValue)
        XCTAssertEqual(saved?.sort(for: id), .title)
        XCTAssertEqual(saved?.sort(for: nil), .lastRead)
        XCTAssertNil(saved?.sort(for: UUID()))
        XCTAssertNil(CategorySorts(rawValue: "nonsense"))
    }

    func testTrackedTitlesInTheLibrarySearch() {
        let entry = FavouriteEntry(manga: Manga(id: "a", sourceID: "S", title: "A"), categoryIDs: [], addedAt: Date(), knownChapterIDs: [], newChapterCount: 0)
        func finds(_ query: String, _ trackers: [String]) -> Bool { entry.matches(query, siteName: "", note: "", trackers: trackers) }
        XCTAssertTrue(finds("tracked:no", []))
        XCTAssertFalse(finds("tracked:no", ["Kitsu"]))
        XCTAssertTrue(finds("tracked:yes", ["Kitsu"]))
        XCTAssertTrue(finds("tracked:anilist,kitsu", ["Kitsu"]))
        XCTAssertTrue(finds("-tracked:anilist", ["Kitsu"]))
        XCTAssertTrue(LibraryFilter.untracked.includes(unread: 1, newChapters: 0, started: true))
        XCTAssertFalse(LibraryFilter.untracked.includes(unread: 1, newChapters: 0, started: true, isTracked: true))
    }

    func testLibraryFilters() {
        XCTAssertTrue(LibraryFilter.unread.includes(unread: nil, newChapters: 0, started: false))
        XCTAssertFalse(LibraryFilter.unread.includes(unread: 0, newChapters: 0, started: true))
        XCTAssertFalse(LibraryFilter.bookmarked.includes(unread: 3, newChapters: 0, started: true))
        XCTAssertTrue(LibraryFilter.bookmarked.includes(unread: 0, newChapters: 0, started: true, hasBookmarks: true))
        XCTAssertTrue(LibraryFilter.caughtUp.includes(unread: 0, newChapters: 0, started: true))
        XCTAssertFalse(LibraryFilter.caughtUp.includes(unread: nil, newChapters: 0, started: true))
        XCTAssertFalse(LibraryFilter.notStarted.includes(unread: 3, newChapters: 0, started: true))
        XCTAssertFalse(LibraryFilter.newChapters.includes(unread: 3, newChapters: 0, started: true))
    }

    func testPageTurnsAreAnnouncedWhenTheReaderCloses() {
        let store = ReadingProgressStore(defaults: defaults(), key: "p")
        let manga = Manga(id: "m", sourceID: "s", title: "M")
        var announced = 0
        let listener = store.objectWillChange.sink { _ in announced += 1 }
        defer { listener.cancel() }
        store.save(manga: manga, chapter: chapter("c1", "1"), pageIndex: 0, pageCount: 8)
        XCTAssertGreaterThan(announced, 0)
        announced = 0
        for page in 1...5 { store.save(manga: manga, chapter: chapter("c1", "1"), pageIndex: page, pageCount: 8) }
        XCTAssertEqual(announced, 0)
        XCTAssertEqual(store.progress(for: manga.key)?.pageIndex, 5, "The place itself is always up to date")
        store.announceQuietChanges()
        XCTAssertEqual(announced, 1)
        store.announceQuietChanges()
        XCTAssertEqual(announced, 1)
        store.save(manga: manga, chapter: chapter("c1", "1"), pageIndex: 7, pageCount: 8)
        XCTAssertGreaterThan(announced, 1, "A finished chapter shows right away")
        XCTAssertTrue(store.isRead(chapterID: "c1", mangaKey: manga.key))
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
        XCTAssertEqual(library.lastUpdateError, "2 titles could not be checked.")
        XCTAssertFalse(library.isCheckingUpdates)
        XCTAssertEqual(library.updateProblems.map(\.id), ["site-3:x", "site-3:y"])
        XCTAssertFalse(library.updateProblems[0].reason.isEmpty)
        let groups = UpdateProblemsView.bySite(library.updateProblems + [UpdateProblem(manga: Manga(id: "z", sourceID: "a", title: "Z"), reason: "")])
        XCTAssertEqual(groups.map(\.sourceID), ["site-3", "a"])
    }

    func testPagesGetNewAddressesWhenTheOldOnesExpired() async {
        func pages(_ version: Int, count: Int = 3) -> [Page] { (0..<count).map { Page(index: $0, url: URL(string: "https://a.test/v\(version)/\($0).jpg")!) } }
        let renewal = PageRenewal(), old = pages(1)
        var asked = 0
        renewal.begin(old) { asked += 1; return pages(2) }
        let tooEarly = await renewal.renew(old[0], failed: old[0].url)
        XCTAssertNil(tooEarly, "Addresses that are new aren't the problem")
        XCTAssertEqual(asked, 0)

        let long = Date(timeIntervalSinceNow: -1000)
        renewal.begin(old, listedAt: long) { asked += 1; return pages(2) }
        async let first = renewal.renew(old[0], failed: old[0].url)
        async let second = renewal.renew(old[1], failed: old[1].url)
        let found = await [first?.url.path, second?.url.path]
        XCTAssertEqual(found, ["/v2/0.jpg", "/v2/1.jpg"])
        XCTAssertEqual(asked, 1, "Pages that fail together ask once")
        XCTAssertEqual(renewal.newest(old[2]).url.path, "/v2/2.jpg")
        let again = await renewal.renew(old[0], failed: pages(2)[0].url)
        XCTAssertNil(again)

        renewal.begin(old, listedAt: long) { pages(3, count: 4) }
        let other = await renewal.renew(old[0], failed: old[0].url)
        XCTAssertNil(other, "With another number of pages it's unclear which is which")
        renewal.begin(old, listedAt: long, fetch: nil)
        let local = await renewal.renew(old[0], failed: old[0].url)
        XCTAssertNil(local)
    }

    func testUpdateCheckWaitsForABusySite() async {
        for (refusals, problems, asked) in [(2, 0, 5), (100, 3, 3)] {
            let library = LibraryStore(filename: nil)
            let site = BusySite(refusals: refusals)
            let registry = SourceRegistry(repositories: [site], defaults: defaults())
            for title in ["x", "y", "z"] { library.add(Manga(id: title, sourceID: "busy", title: title), chapters: [chapter("c1", "1")]) }
            await library.checkForUpdates(using: registry)
            XCTAssertEqual(library.updateProblems.count, problems)
            let requests = await site.counter.requests
            XCTAssertEqual(requests, asked, "A site that keeps refusing isn't asked for every title")
        }
    }

    func testAnUnfinishedCheckGoesOnWithTheTitlesLeft() async {
        let library = LibraryStore(filename: nil)
        let site = ComfortRepository(id: "site")
        let registry = SourceRegistry(repositories: [site], defaults: defaults())
        for title in ["x", "y", "z"] { library.add(Manga(id: title, sourceID: "site", title: title), chapters: [chapter("c1", "1")]) }
        let start = Date()
        await library.checkForUpdates(using: registry, only: ["site:y"])
        let left = await library.checkForUpdates(using: registry, isAutomatic: true, since: start)
        XCTAssertEqual(Set(left.map(\.manga.id)), ["x", "z"])
        XCTAssertEqual(left.first?.chapters.map(\.id), ["c2", "c3"])
    }

    func testAFailedSearchDoesNotShowTheOneBefore() async {
        let viewModel = SearchViewModel(repository: FussySite())
        await viewModel.reload()
        XCTAssertEqual(viewModel.results.map(\.title), ["Popular"])
        viewModel.updateQuery("fails")
        await viewModel.search()
        XCTAssertTrue(viewModel.results.isEmpty)
        XCTAssertNotNil(viewModel.errorMessage)
        await viewModel.browse()
        XCTAssertEqual(viewModel.results.map(\.title), ["Popular"])
        XCTAssertNil(viewModel.errorMessage)
    }

    func testNewOnSitesListsEachSiteOnce() async {
        let title = Manga(id: "x", sourceID: "one", title: "X")
        let one = ComfortRepository(id: "one", titles: [title, title])
        let empty = ComfortRepository(id: "empty")
        let viewModel = NewOnSitesViewModel()
        await viewModel.load([one, empty])
        XCTAssertEqual(viewModel.sitesWithTitles.map(\.id), ["one"])
        XCTAssertEqual(viewModel.sitesWithTitles.first?.items.count, 1)
        XCTAssertEqual(viewModel.sitesWithout.map(\.id), ["empty"])
        await viewModel.load([one, empty], onlyMissing: true)
        XCTAssertEqual(viewModel.rows.count, 2)
        await viewModel.load([one])
        XCTAssertEqual(viewModel.rows.map(\.id), ["one"])
        XCTAssertFalse(viewModel.isLoading)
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

    func testHistoryFilters() {
        func item(_ title: String, site: String, page: Int) -> ReadingProgress {
            ReadingProgress(manga: Manga(id: title, sourceID: site, title: title), chapter: chapter("c", "1"), pageIndex: page, pageCount: 5, updatedAt: Date())
        }
        let list = [item("A", site: "X", page: 4), item("B", site: "X", page: 1), item("C", site: "Y", page: 1)]
        XCTAssertEqual(HistoryDay.filtered(list, sourceID: nil, onlyUnfinished: true).map(\.mangaTitle), ["B", "C"])
        XCTAssertEqual(HistoryDay.filtered(list, sourceID: "X", onlyUnfinished: false).map(\.mangaTitle), ["A", "B"])
    }

    func testComicFilesOpenAgain() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appendingPathComponent("1.png")
        try Data([1, 2, 3]).write(to: page)
        let manga = Manga(id: "m", sourceID: "S", title: "Original", description: "Cats & dogs", tags: ["Drama", "Comedy"], authors: ["A. Writer"])
        let item = ComicExport.Item(manga: manga, title: "What/If: <Two>?", chapter: Chapter(id: "c", title: "Rain", chapterNumber: "12.5", publishedAt: Date(timeIntervalSince1970: 1_700_000_000)), pages: [page, page])
        XCTAssertEqual(ComicExport.fileName(title: item.title, chapter: item.chapter), "What If Two - Chapter 012.5.cbz")
        let file = try ComicExport.write(item, to: folder)
        let second = try ComicExport.write(item, to: folder)
        XCTAssertNotEqual(file, second)
        let zip = try ZipReader(url: file)
        XCTAssertEqual(zip.entries.map(\.name), ["0001.png", "0002.png", "ComicInfo.xml"])
        XCTAssertEqual(try zip.contents(of: zip.entries[1]), Data([1, 2, 3]))
        let xml = String(decoding: try zip.contents(of: zip.entries[2]), as: UTF8.self)
        let read = LocalRepository.applyComicInfo(xml, to: Manga(id: "x", title: "x"))
        XCTAssertEqual(read.title, item.title)
        XCTAssertEqual(read.description, "Cats & dogs")
        XCTAssertEqual(read.tags, ["Drama", "Comedy"])
        let day = try XCTUnwrap(LocalRepository.comicInfoDate(xml))
        XCTAssertTrue(Calendar(identifier: .gregorian).isDate(day, inSameDayAs: Date(timeIntervalSince1970: 1_700_000_000)))
        XCTAssertNil(LocalRepository.comicInfoDate("<ComicInfo><Year>2020</Year></ComicInfo>"))
        XCTAssertNil(LocalRepository.comicInfoDirection([xml]))
    }

    /// A file made from a manga opens right to left again, here and in other apps.
    @MainActor
    func testComicFilesKeepTheirReadingDirection() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appendingPathComponent("p.png")
        try UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 30, height: 40)) }.write(to: page)
        for isRightToLeft in [true, false] {
            let item = ComicExport.Item(manga: Manga(id: "m", title: "Moon"), title: "Moon", chapter: Chapter(id: "1", title: "One"), pages: [page], isRightToLeft: isRightToLeft)
            XCTAssertEqual(LocalRepository.comicInfoDirection([ComicExport.comicInfo(item)]), isRightToLeft ? true : nil)
            XCTAssertEqual(try EpubComic(ZipReader(url: try ComicExport.write(item, as: .epub, to: folder))).isRightToLeft, isRightToLeft)
        }
        XCTAssertEqual(LocalRepository.comicInfoDirection(["<Manga>Yes</Manga>", "<Manga>No</Manga>"]), false)

        let suite = "comic-direction-test"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        ComicDirection.note(true, for: "LOCAL|a.cbz", defaults: defaults)
        XCTAssertEqual(settings.mode(for: "LOCAL|a.cbz"), .webtoon, "Only the direction of pages changes")
        settings.defaultMode = .leftToRight
        XCTAssertEqual(settings.mode(for: "LOCAL|a.cbz"), .rightToLeft)
        XCTAssertEqual(settings.mode(for: "LOCAL|b.cbz"), .leftToRight)
        settings.setMode(.vertical, for: "LOCAL|a.cbz")
        XCTAssertEqual(settings.mode(for: "LOCAL|a.cbz"), .vertical, "What was picked for the title goes first")
        ComicDirection.note(nil, for: "LOCAL|a.cbz", defaults: defaults)
        XCTAssertNil(ComicDirection.isRightToLeft("LOCAL|a.cbz", defaults: defaults))
    }

    func testMouseWheelTurnsPages() {
        XCTAssertEqual(WheelListener.direction(CGPoint(x: 0, y: -10), sinceLast: 1), true)
        XCTAssertEqual(WheelListener.direction(CGPoint(x: 0, y: 10), sinceLast: 1), false)
        XCTAssertNil(WheelListener.direction(CGPoint(x: 0, y: -10), sinceLast: 0.1), "One page for a quick turn of the wheel")
        XCTAssertNil(WheelListener.direction(CGPoint(x: 12, y: -10), sinceLast: 1))
        XCTAssertTrue(WheelListener.canScroll(forward: true, offset: 0, height: 100, content: 300))
        XCTAssertFalse(WheelListener.canScroll(forward: true, offset: 200, height: 100, content: 300))
        XCTAssertFalse(WheelListener.canScroll(forward: false, offset: 0, height: 100, content: 300))
        XCTAssertFalse(WheelListener.canScroll(forward: true, offset: 0, height: 100, content: 100))
    }

    func testChaptersAsPDFAndEPUB() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 90), format: format).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 90))
        }
        // The name says JPEG, as on sites that mislabel their pages.
        let pages = try ["1.jpg", "2.png"].map { name in
            let url = folder.appendingPathComponent(name)
            try picture.write(to: url)
            return url
        }
        let item = ComicExport.Item(manga: Manga(id: "m", title: "Two & Two", authors: ["A. Writer"]), title: "Two & Two",
                                    chapter: Chapter(id: "c", title: "Rain", chapterNumber: "3"), pages: pages)

        let pdf = try ComicExport.write(item, as: .pdf, to: folder)
        XCTAssertEqual(pdf.lastPathComponent, "Two & Two - Chapter 003.pdf")
        let document = try XCTUnwrap(PDFDocument(url: pdf))
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 60, height: 90))

        let zip = try ZipReader(url: try ComicExport.write(item, as: .epub, to: folder))
        XCTAssertEqual(zip.entries.first?.name, "mimetype")
        let book = try EpubComic(zip)
        XCTAssertEqual(book.images.map(\.name), ["OEBPS/images/0001.png", "OEBPS/images/0002.png"])
        XCTAssertEqual(book.authors, ["A. Writer"])
        XCTAssertTrue(book.title?.hasPrefix("Two & Two - ") == true)
    }

    func testSeveralChaptersInOneFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 30, height: 40)) }
        let page = folder.appendingPathComponent("p.png")
        try picture.write(to: page)
        let items = (1...3).map { number in
            ComicExport.Item(manga: Manga(id: "m", title: "Moon"), title: "Moon", chapter: Chapter(id: "\(number)", title: "", chapterNumber: "\(number)"),
                             pages: Array(repeating: page, count: number))
        }
        var steps: [Int] = []
        let cbz = try ComicExport.write(items, as: .cbz, to: folder) { steps.append($0) }
        XCTAssertEqual(steps, [1, 2, 3])
        XCTAssertEqual(cbz.lastPathComponent, "Moon - Chapters 001-003.cbz")
        let zip = try ZipReader(url: cbz)
        XCTAssertEqual(LocalRepository.chapterFolders(zip.entries.map(\.name)), ["0001 Chapter 1/", "0002 Chapter 2/", "0003 Chapter 3/"])
        XCTAssertEqual(try zip.contents(of: try XCTUnwrap(zip.entry(named: "0003 Chapter 3/0003.png"))), picture)

        let pdf = try ComicExport.write(items, as: .pdf, to: folder)
        XCTAssertEqual(PDFDocument(url: pdf)?.pageCount, 6)

        let book = try ZipReader(url: try ComicExport.write(items, as: .epub, to: folder))
        XCTAssertEqual(try EpubComic(book).images.count, 6)
        XCTAssertEqual(try EpubComic(book).contents.map { "\($0.title): \($0.start)" }, ["Chapter 1: 0", "Chapter 2: 1", "Chapter 3: 3"])
        let contents = String(decoding: try book.contents(of: try XCTUnwrap(book.entry(named: "OEBPS/nav.xhtml"))), as: UTF8.self)
        XCTAssertTrue(contents.contains(#"<a href="p0004.xhtml">Chapter 3</a>"#), contents)
    }

    func testHoldingScrollsFasterNearTheEdges() {
        XCTAssertEqual(AutoScroller.holdSpeed(at: 0), -2, accuracy: 0.001)
        XCTAssertEqual(AutoScroller.holdSpeed(at: 0.45), 0)
        XCTAssertEqual(AutoScroller.holdSpeed(at: 0.8), 1.25, accuracy: 0.001)
        XCTAssertEqual(AutoScroller.holdSpeed(at: 1.2), 2, accuracy: 0.001)
        XCTAssertEqual([1, 2, 0].map { counted($0, "title") }, ["1 title", "2 titles", "0 titles"])
    }

    func testPackingForATrip() {
        let titles = [TripPacker.Title(key: "a", chapters: ["1", "2", "3", "4"], secondsPerChapter: 600),
                      TripPacker.Title(key: "b", chapters: ["1"], secondsPerChapter: 300)]
        let hour = TripPacker.pick(titles, seconds: 1_800)
        XCTAssertEqual(hour.counts, ["a": 3, "b": 1])
        XCTAssertEqual(hour.seconds, 2_100)
        XCTAssertEqual(TripPacker.pick(titles, seconds: 90_000).counts, ["a": 4, "b": 1])
        XCTAssertEqual(TripPacker.pick([], seconds: 60).seconds, 0)
        XCTAssertEqual(TripPacker.secondsPerChapter(pace: nil, pages: 40), 300)
        XCTAssertEqual(TripPacker.secondsPerChapter(pace: 10, pages: 40), 400)

        let all = (1...5).map { Chapter(id: "\($0)", title: "", chapterNumber: "\($0)") }
        let manga = Manga(id: "m", title: "M")
        func ids(_ place: ReadingProgress?, read: Set<String>) -> [String] {
            TripPacker.chapters(of: all, from: place, skipDuplicates: true) { read.contains($0) }.map(\.id)
        }
        XCTAssertEqual(ids(nil, read: ["1", "2"]), ["3", "4", "5"])
        XCTAssertEqual(ids(ReadingProgress(manga: manga, chapter: all[2], pageIndex: 3, pageCount: 9, updatedAt: Date()), read: ["1"]), ["3", "4", "5"])
        XCTAssertEqual(ids(ReadingProgress(manga: manga, chapter: all[2], pageIndex: 8, pageCount: 9, updatedAt: Date()), read: ["3"]), ["4", "5"])
        XCTAssertEqual(ids(nil, read: ["1", "2", "3", "4", "5"]), [])
    }

    func testSitesThatMoveAreFollowed() throws {
        XCTAssertTrue(SiteMoves.isSameSite("truyenqqgo.com", "truyenqqko.com"))
        XCTAssertTrue(SiteMoves.isSameSite("mangasite.org", "www.mangasite.co.uk"))
        XCTAssertFalse(SiteMoves.isSameSite("mangasite.org", "bestcasino.com"))
        XCTAssertFalse(SiteMoves.isSameSite("mangakoma.org", "mangabuddy.com"))
        XCTAssertFalse(SiteMoves.canMeanMoved(.notConnectedToInternet))

        let suite = "SiteMoves-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        SiteMoves(defaults: defaults).record("Old.com", movedTo: "new.com")
        let moves = SiteMoves(defaults: defaults)
        var request = URLRequest(url: try XCTUnwrap(URL(string: "https://old.com/list?page=2")))
        request.setValue("https://old.com/", forHTTPHeaderField: "Referer")
        let sent = moves.applied(to: request)
        XCTAssertEqual(sent.url?.absoluteString, "https://new.com/list?page=2")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Referer"), "https://new.com/")
        let other = URLRequest(url: try XCTUnwrap(URL(string: "https://img.old.com/1.jpg")))
        XCTAssertEqual(moves.applied(to: other).url, other.url)
    }

    func testPinnedSitesComeFirst() {
        var pinned = PinnedSites(rawValue: "")
        XCTAssertEqual(pinned.sorted(["a", "b", "c"]) { $0 }, ["a", "b", "c"])
        pinned.toggle("c")
        pinned.toggle("b")
        pinned.toggle("gone")
        XCTAssertEqual(PinnedSites(rawValue: pinned.rawValue).sorted(["a", "b", "c"]) { $0 }, ["c", "b", "a"])
        pinned.toggle("c")
        XCTAssertEqual(pinned.sorted(["a", "b", "c"]) { $0 }, ["b", "a", "c"])
    }

    func testFinishedChaptersStartOver() {
        let manga = Manga(id: "m", title: "M")
        func place(_ page: Int) -> ReadingProgress {
            ReadingProgress(manga: manga, chapter: Chapter(id: "c", title: ""), pageIndex: page, pageCount: 10, updatedAt: Date())
        }
        XCTAssertEqual(ReaderViewModel.savedPlace(place(4), chapterID: "c", continues: false)?.pageIndex, 4)
        XCTAssertNil(ReaderViewModel.savedPlace(place(9), chapterID: "c", continues: false))
        XCTAssertEqual(ReaderViewModel.savedPlace(place(9), chapterID: "c", continues: true)?.pageIndex, 9)
        XCTAssertNil(ReaderViewModel.savedPlace(place(4), chapterID: "other", continues: true))
        XCTAssertNil(ReaderViewModel.savedPlace(nil, chapterID: "c", continues: true))
    }

    func testTapsScrollAWebtoon() {
        XCTAssertEqual(AutoScroller.tapScroll(at: 0.1), -0.8)
        XCTAssertEqual(AutoScroller.tapScroll(at: 0.9), 0.8)
        XCTAssertNil(AutoScroller.tapScroll(at: 0.5))
    }

    func testHiddenTitles() {
        let hidden = HiddenTitles(filename: nil)
        func manga(_ title: String, tags: [String] = []) -> Manga { Manga(id: title, sourceID: "S", title: title, tags: tags) }
        let list = [manga("Heart Song"), manga("The Art Club"), manga("Night Walk", tags: ["Slice of Life"]), manga("Moon Ledger")]
        XCTAssertEqual(hidden.visible(list, owned: [list[0].key]).count, 4)
        hidden.addWord("art")
        hidden.addWord("Art ")
        XCTAssertEqual(hidden.rules.words, ["art"])
        XCTAssertEqual(hidden.visible(list, owned: []).map(\.title), ["Heart Song", "Night Walk", "Moon Ledger"])
        hidden.addWord("slice-of-life")
        hidden.hide("MOON ledger")
        XCTAssertEqual(hidden.visible(list, owned: []).map(\.title), ["Heart Song"])
        hidden.setHidesLibrary(true)
        XCTAssertEqual(hidden.visible(list, owned: [list[0].key]), [])
        UndoCenter.shared.undo()
        XCTAssertEqual(hidden.visible(list, owned: []).map(\.title), ["Heart Song", "Moon Ledger"])
    }

    func testSavedSearches() {
        let saved = SavedSearches(filename: nil)
        let filter = MangaFilter(tags: ["b", "a"], status: .completed)
        let search = SavedSearch(name: "Mine", sourceID: "S", query: " hero ", order: .newest, filter: filter)
        XCTAssertEqual(search.filter, filter)
        saved.add(search)
        saved.add(SavedSearch(name: "Renamed", sourceID: "S", query: "Hero", order: .newest, filter: filter))
        XCTAssertEqual(saved.items.map(\.name), ["Renamed"])
        saved.merge([search, SavedSearch(name: "Other", sourceID: "T", query: "", order: .popular, filter: MangaFilter())])
        XCTAssertEqual(saved.items(for: "T").count, 1)
        XCTAssertEqual(saved.items.count, 2)
        let options = FilterOptions(tags: [FilterTag(key: "a", title: "Action"), FilterTag(key: "b", title: "Drama")])
        XCTAssertEqual(SavedSearch.suggestedName(query: "", order: .newest, filter: filter, options: options), "Action, Drama, Completed")
        XCTAssertEqual(SavedSearch.suggestedName(query: "", order: .newest, filter: MangaFilter(), options: nil), "Newest")
    }

    // MARK: Sites

    func testNewSitesAreInTheCatalogOnce() {
        let ids = SourceCatalog.all().map(\.source.id)
        for id in ["WEBTOONS_EN", "WEBTOONS_ES", "WEBTOONS_ZH", "GUYACUBARI", "DANKE", "MAHOUSHOUJOBU", "MANHUAGOLD", "HONEYMANGA"] {
            XCTAssertEqual(ids.filter { $0 == id }.count, 1, id)
        }
    }

    func testStatisticsPeriodsAndGoal() {
        let stats = ReadingStatsStore(store: nil)
        let old = Manga(id: "old", sourceID: "S", title: "Old"), new = Manga(id: "new", sourceID: "S", title: "New")
        let now = Date()
        let before = now.addingTimeInterval(-20 * 86_400)
        // A minute between pages counts as a minute of reading.
        for minute in 0...12 { stats.recordPage(manga: old, now: before.addingTimeInterval(Double(minute) * 60)) }
        stats.endSession()
        stats.recordPage(manga: new, now: now)
        XCTAssertEqual(stats.topTitles(since: StatsPeriod.week.start(now: now)).map(\.title), ["New"])
        XCTAssertEqual(stats.topTitles(since: StatsPeriod.month.start(now: now)).map(\.title), ["Old", "New"])
        XCTAssertEqual(stats.topTitles().count, 2)
        XCTAssertEqual(stats.topTitles(hiding: [stats.topTitles()[0].mangaKey]).count, 1, "titles in private categories stay out")
        XCTAssertNil(StatsPeriod.all.start())
        XCTAssertEqual(stats.daysReachingGoal(minutes: 5, days: 7, now: now), 0)
        XCTAssertGreaterThanOrEqual(stats.daysReachingGoal(minutes: 5, days: 30, now: now), 1)
    }

    func testHoneyManga() throws {
        func json(_ text: String) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }
        let title = try XCTUnwrap(HoneyMangaRepository().parseManga(try json(#"{"id":"x","title":"Назва","posterUrl":"p","adult":"18+","titleStatus":"Завершено","genresAndTags":["Драма"]}"#)))
        XCTAssertEqual(title.contentRating, .erotica)
        XCTAssertEqual(title.status, "Completed")
        let chapters = HoneyMangaRepository.parseChapters(try json(#"{"data":[{"chapterResourcesId":"r","chapterNum":1.5,"volume":2,"lastUpdated":"1970-01-02T00:00:00.123"}]}"#))
        XCTAssertEqual(chapters.first?.chapterNumber, "1.5")
        XCTAssertEqual(chapters.first?.publishedAt, Date(timeIntervalSince1970: 86_400))
        let pages = HoneyMangaRepository.parsePages(try json(#"{"resourceIds":{"10":"k","2":"c","0":"a"}}"#))
        XCTAssertEqual(pages.map(\.lastPathComponent), ["a", "c", "k"])
    }

    func testFoolSlidePages() throws {
        let site = FoolSlideRepository(site: FoolSlideRepository.sites[3])
        let list = try site.parseList(SwiftSoup.parse(#"<div class="list"><div class="group"><a href="https://www.menudo-fansub.com/slide/series/x/"><img src="/c.png"></a><div class="title"><a href="https://www.menudo-fansub.com/slide/series/x/">X</a></div></div></div>"#, "https://www.menudo-fansub.com/slide/directory/"))
        XCTAssertEqual(list.first?.id, "/slide/series/x/")
        XCTAssertEqual(list.first?.coverURL?.absoluteString, "https://www.menudo-fansub.com/c.png")
        let details = try site.parseDetails(SwiftSoup.parse(#"<div class="info"><b>Author</b>: A B <b>Artist</b>: C <b>Description</b>: Story</div><div class="list"><div class="element"><div class="title"><a href="/slide/read/x/es/0/2/">Capítulo 2</a></div><div class="meta_r">by G, 2026.01.02</div></div><div class="element"><div class="title"><a href="/slide/read/x/es/0/1/">Capítulo 1</a></div></div></div>"#), id: "/x/")
        XCTAssertEqual(details.chapters.map(\.chapterNumber), ["1", "2"])
        XCTAssertNotNil(details.chapters.last?.publishedAt)
        XCTAssertEqual(details.manga.description, "Story")
        XCTAssertEqual(details.manga.authors, ["A B"])
        XCTAssertEqual(FoolSlideRepository.pageURLs(#"<script>var pages = [{"id":1,"url":"https:\/\/a.b\/1.png"},{"url":"https://a.b/2.png"}]; var x = [];</script>"#).map(\.lastPathComponent), ["1.png", "2.png"])
    }

    func testFmReaderPages() throws {
        let site = FmReaderRepository(site: FmReaderRepository.sites[0])
        let list = try site.parseList(SwiftSoup.parse(#"<div class="thumb-item-flow"><div class="img-in-ratio" style="background-image: url('/c.jpg')"></div><div class="series-title"><a href="/title/1/">T</a></div></div>"#))
        XCTAssertEqual(list.first?.coverURL?.absoluteString, "https://weloma.art/c.jpg")
        let chapters = try site.parseChapters(SwiftSoup.parse(#"<ul class="list-chapters"><a href="/t/2"><li><div class="chapter-name">Chapter 2</div><div class="chapter-time">2 days ago</div></li></a><a href="/t/1"><li><div class="chapter-name">Chapter 1</div></li></a></ul>"#))
        XCTAssertEqual(chapters.map(\.id), ["/t/1", "/t/2"])
        XCTAssertNotNil(chapters.last?.publishedAt)
    }

    func testUnratedSiteIsHiddenInKidsMode() async throws {
        let danke = GuyaRepository(site: GuyaRepository.otherSites[0], policy: .safeOnly)
        let hidden = try await danke.listManga(query: "", order: .alphabetical, page: 0)
        XCTAssertTrue(hidden.isEmpty)
    }

    // MARK: Own names and covers

    func testOwnNameAndCoverOnlyChangeWhatIsShown() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let looks = PersonalLooks(inMemory: true, folder: folder)
        let manga = Manga(id: "m", sourceID: "S", title: "Long Site Name", tags: ["Action"])
        XCTAssertEqual(looks.apply(manga), manga)

        looks.setName(" Mine ", for: manga.key)
        XCTAssertEqual(looks.apply(manga).title, "Mine")
        XCTAssertEqual(looks.apply(manga).key, manga.key)
        XCTAssertEqual(looks.apply(manga).tags, ["Action"])

        let picture = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40)).image { $0.fill(CGRect(x: 0, y: 0, width: 30, height: 40)) }
        XCTAssertTrue(looks.setCover(picture, for: manga.key))
        let first = try XCTUnwrap(looks.apply(manga).coverURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(looks.setCover(picture, for: manga.key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path), "The old picture is removed")

        looks.move(from: manga.key, to: "T:n")
        XCTAssertEqual(looks.name(for: "T:n"), "Mine")
        XCTAssertNotNil(looks.coverURL(for: "T:n"))
        XCTAssertEqual(looks.apply(manga), manga)

        looks.setCover(nil, for: "T:n")
        XCTAssertNil(looks.coverURL(for: "T:n"))
    }

    func testOwnAuthorsAndGenres() {
        let looks = PersonalLooks(inMemory: true)
        let manga = Manga(id: "m", sourceID: "S", title: "Name", tags: ["Action"])
        XCTAssertEqual(PersonalLooks.list(" Drama, comedy,,drama "), ["Drama", "comedy"])
        looks.setDetails(["Oda"], .authors, for: manga.key)
        looks.setDetails(["Drama", "Comedy"], .genres, for: manga.key)
        XCTAssertEqual(looks.apply(manga).authors, ["Oda"])
        XCTAssertEqual(looks.described(manga).tags, ["Drama", "Comedy"])
        XCTAssertEqual(looks.apply(manga).title, "Name")
        XCTAssertEqual(looks.name(for: manga.key), "")

        let other = PersonalLooks(inMemory: true)
        other.mergeNames(looks.names)
        XCTAssertEqual(other.described(manga).authors, ["Oda"], "Backups and sync carry them")
        looks.move(from: manga.key, to: "T:n")
        XCTAssertEqual(looks.details(.genres, for: "T:n"), ["Drama", "Comedy"])
        XCTAssertEqual(looks.described(manga), manga)
    }

    func testCoverFromALongPageIsItsTop() {
        XCTAssertEqual(PersonalLooks.coverRect(for: CGSize(width: 800, height: 9000)), CGRect(x: 0, y: 0, width: 800, height: 1120))
        XCTAssertEqual(PersonalLooks.coverRect(for: CGSize(width: 800, height: 1200)).height, 1200)
    }

    // MARK: Moving titles

    func testMovingKeepsPlaceNoteAndCategories() {
        let library = LibraryStore(filename: nil), notes = NotesStore(filename: nil)
        let progress = ReadingProgressStore(defaults: defaults(), key: "p")
        let old = Manga(id: "m", sourceID: "OLD", title: "T"), new = Manga(id: "n", sourceID: "NEW", title: "T")
        library.add(old, chapters: [chapter("o1", "1"), chapter("o2", "2")])
        let categories = library.entry(for: old.key)?.categoryIDs
        notes.set("Good one", for: old.key)
        progress.save(manga: old, chapter: chapter("o2", "2"), pageIndex: 4, pageCount: 5)

        let target = MangaDetails(manga: new, chapters: [chapter("n1", "1"), chapter("n2", "2"), chapter("n3", "3")])
        let place = TitleMover.move(old, to: target, library: library, progress: progress, notes: notes, looks: PersonalLooks(inMemory: true))

        XCTAssertEqual(place?.id, "n2")
        XCTAssertNil(library.entry(for: old.key))
        XCTAssertEqual(library.entry(for: new.key)?.categoryIDs, categories)
        XCTAssertEqual(progress.progress(for: new.key)?.isChapterFinished, true)
        XCTAssertNil(progress.progress(for: old.key))
        XCTAssertTrue(progress.isRead(chapterID: "n1", mangaKey: new.key))
        XCTAssertFalse(progress.isRead(chapterID: "n3", mangaKey: new.key))
        XCTAssertEqual(notes.text(for: new.key), "Good one")
        XCTAssertEqual(notes.text(for: old.key), "")
    }

    func testMovingKeepsHowATitleIsRead() {
        let store = defaults(), settings = ReaderSettingsStore(defaults: store)
        settings.setMode(.webtoon, for: "OLD:m")
        settings.moveMode(from: "OLD:m", to: "NEW:n")
        XCTAssertNil(settings.perManga["OLD:m"])
        XCTAssertEqual(ReaderSettingsStore(defaults: store).perManga["NEW:n"], .webtoon)
        settings.setMode(.vertical, for: "OLD:m")
        settings.moveMode(from: "OLD:m", to: "NEW:n")
        XCTAssertEqual(settings.perManga["NEW:n"], .webtoon, "What was chosen there stays")
        PageTranslator.remember(true, for: "OLD:m", in: store)
        PageTranslator.move(from: "OLD:m", to: "NEW:n", in: store)
        XCTAssertTrue(PageTranslator.remembers("NEW:n", in: store))
        XCTAssertFalse(PageTranslator.remembers("OLD:m", in: store))
    }

    func testMovingKeepsReadMarksWithoutAPlace() {
        let library = LibraryStore(filename: nil), progress = ReadingProgressStore(defaults: defaults(), key: "p")
        let old = Manga(id: "m", sourceID: "OLD", title: "T"), new = Manga(id: "n", sourceID: "NEW", title: "T")
        let chapters = [chapter("o1", "1"), chapter("o2", "2"), chapter("o3", "3")]
        library.add(old, chapters: chapters)
        progress.setRead(true, chapterIDs: ["o1", "o3"], mangaKey: old.key)
        let target = MangaDetails(manga: new, chapters: [chapter("n1", "1"), chapter("n2", "2"), chapter("n3", "3")])
        XCTAssertNil(TitleMover.move(old, from: chapters, to: target, library: library, progress: progress,
                                     notes: NotesStore(filename: nil), looks: PersonalLooks(inMemory: true)))
        XCTAssertEqual(progress.readChapters[new.key], ["n1", "n3"])
    }

    func testMovingKeepsANewerPlaceOnTheOtherSite() {
        let library = LibraryStore(filename: nil), progress = ReadingProgressStore(defaults: defaults(), key: "p")
        let old = Manga(id: "m", sourceID: "OLD", title: "T"), new = Manga(id: "n", sourceID: "NEW", title: "T")
        library.add(old, chapters: [chapter("o1", "1"), chapter("o2", "2")])
        let now = Date()
        progress.save(manga: old, chapter: chapter("o2", "2"), pageIndex: 1, pageCount: 5, now: now.addingTimeInterval(-3_600))
        progress.save(manga: new, chapter: chapter("n3", "3"), pageIndex: 2, pageCount: 9, now: now)
        let target = MangaDetails(manga: new, chapters: [chapter("n1", "1"), chapter("n2", "2"), chapter("n3", "3")])
        let place = TitleMover.move(old, to: target, library: library, progress: progress, notes: NotesStore(filename: nil), looks: PersonalLooks(inMemory: true))
        XCTAssertEqual(place?.id, "n3")
        XCTAssertEqual(progress.progress(for: new.key)?.pageIndex, 2)
        XCTAssertNil(progress.progress(for: old.key))
        XCTAssertTrue(progress.isRead(chapterID: "n1", mangaKey: new.key))
    }

    func testCopyingToAnotherSiteKeepsTheOldEntry() {
        let library = LibraryStore(filename: nil), notes = NotesStore(filename: nil)
        let progress = ReadingProgressStore(defaults: defaults(), key: "p")
        let old = Manga(id: "m", sourceID: "OLD", title: "T"), new = Manga(id: "n", sourceID: "NEW", title: "T")
        library.add(old, chapters: [chapter("o1", "1"), chapter("o2", "2")])
        notes.set("Good one", for: old.key)
        progress.save(manga: old, chapter: chapter("o2", "2"), pageIndex: 4, pageCount: 5)

        let target = MangaDetails(manga: new, chapters: [chapter("n1", "1"), chapter("n2", "2"), chapter("n3", "3")])
        XCTAssertEqual(TitleMover.copy(old, to: target, library: library, progress: progress, notes: notes)?.id, "n2")
        XCTAssertEqual(library.entry(for: new.key)?.categoryIDs, library.entry(for: old.key)?.categoryIDs)
        XCTAssertEqual(progress.progress(for: old.key)?.chapterID, "o2")
        XCTAssertTrue(progress.isRead(chapterID: "n1", mangaKey: new.key))
        XCTAssertEqual(notes.text(for: old.key), "Good one")
        XCTAssertEqual(notes.text(for: new.key), "Good one")

        progress.save(manga: new, chapter: chapter("n3", "3"), pageIndex: 0, pageCount: 5)
        XCTAssertNil(TitleMover.copy(old, to: target, library: library, progress: progress, notes: notes))
        XCTAssertEqual(progress.progress(for: new.key)?.chapterID, "n3", "The place already there stays")
    }

    func testCurlingPagesFollowTheScreenOrder() {
        typealias Pages = CurlingPages<EmptyView>.Coordinator
        // Right to left: the next page is on the left.
        XCTAssertEqual(Pages.neighbor(of: 1, by: -1, in: [3, 2, 1, 0]), 2)
        XCTAssertNil(Pages.neighbor(of: 0, by: 1, in: [3, 2, 1, 0]))
        XCTAssertNil(Pages.neighbor(of: 9, by: 1, in: [0, 1]))
    }

    func testPanelsAreFoundInReadingOrder() {
        // Two panels on top, one across the page, and a tall one next to two small ones.
        let size = 200
        var pixels = [UInt8](repeating: 255, count: size * size)
        func frame(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
            for row in y..<(y + height) {
                for column in x..<(x + width) where row == y || row == y + height - 1 || column == x || column == x + width - 1 {
                    pixels[row * size + column] = 0
                }
            }
        }
        frame(10, 10, 85, 50); frame(105, 10, 85, 50)
        frame(10, 70, 180, 40)
        frame(10, 120, 85, 70); frame(105, 120, 85, 30); frame(105, 160, 85, 30)
        let page = PanelFinder.GrayPage(width: size, height: size, pixels: pixels)
        func corners(_ rightToLeft: Bool) -> [[Int]] {
            PanelFinder.panels(in: page, rightToLeft: rightToLeft).map { [Int(($0.minX * 200).rounded()), Int(($0.minY * 200).rounded())] }
        }
        XCTAssertEqual(corners(false), [[10, 10], [105, 10], [10, 70], [10, 120], [105, 120], [105, 160]])
        XCTAssertEqual(corners(true), [[105, 10], [10, 10], [10, 70], [105, 120], [105, 160], [10, 120]])
        let gray = PanelFinder.GrayPage(width: 100, height: 100, pixels: [UInt8](repeating: 128, count: 10_000))
        XCTAssertEqual(PanelFinder.panels(in: gray, rightToLeft: false), PanelFinder.wholePage)
    }

    func testPanelStepsAndZoomTarget() throws {
        XCTAssertEqual(PanelPlace(page: 2, panel: 0).step(forward: true, count: 3)?.panel, 1)
        XCTAssertNil(PanelPlace(page: 2, panel: 2).step(forward: true, count: 3))
        XCTAssertNil(PanelPlace(page: 2, panel: 0).step(forward: true, count: 1))
        // Turning back starts at the last panel, whatever number that is.
        XCTAssertEqual(PanelPlace.entering(1, forward: false).step(forward: false, count: 4)?.panel, 2)
        // A 100 x 200 page in the middle of a 300 x 200 screen.
        // A page of 100 by 200 on a view of 300 by 200 has empty bars of 100 at its sides.
        let page = CGSize(width: 100, height: 200), view = CGSize(width: 300, height: 200)
        XCTAssertEqual(ZoomableImageView.startOffset(image: page, view: view, scale: 2, fromRight: false), CGPoint(x: 150, y: 0))
        XCTAssertEqual(ZoomableImageView.startOffset(image: page, view: view, scale: 4, fromRight: false).x, 392, accuracy: 9)
        XCTAssertEqual(ZoomableImageView.startOffset(image: page, view: view, scale: 4, fromRight: true).x, 508, accuracy: 9)
        // A wide picture fills an upright screen from top to bottom, and starts at the side that is read first.
        let wide = CGSize(width: 200, height: 100), upright = CGSize(width: 100, height: 150)
        XCTAssertEqual(ZoomableImageView.fillScale(image: wide, view: upright), 3)
        XCTAssertEqual(ZoomableImageView.fillOffset(view: upright, scale: 3, fromRight: true), CGPoint(x: 200, y: 150))
        XCTAssertNil(ZoomableImageView.fillScale(image: page, view: upright))
        XCTAssertNil(ZoomableImageView.fillScale(image: wide, view: view))
        // A tall page fills the width of a wide screen, and its bars can't be scrolled to.
        XCTAssertEqual(ZoomableImageView.widthScale(image: page, view: view), 3)
        XCTAssertNil(ZoomableImageView.widthScale(image: page, view: upright))
        XCTAssertNil(ZoomableImageView.widthScale(image: CGSize(width: 300, height: 100), view: view))
        XCTAssertEqual(ZoomableImageView.sideBars(image: page, view: view, scale: 3), 300)
        XCTAssertEqual(ZoomableImageView.sideBars(image: page, view: view, scale: 1), 0)
        let target = try XCTUnwrap(ZoomableImageView.target(for: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), image: CGSize(width: 100, height: 200), view: CGSize(width: 300, height: 200)))
        XCTAssertEqual(target.minX, 99, accuracy: 0.01)
        XCTAssertEqual(target.width, 52, accuracy: 0.01)
        XCTAssertEqual(AdaptiveLayout.resolve(chosen: .rightToLeft, size: CGSize(width: 390, height: 844), enabled: true, keepsPages: true).mode, .rightToLeft)
    }

    func testOnlyForeignDescriptionsOfferTranslation() {
        let spanish = "Una joven bruja viaja por el mundo para encontrar a su hermano perdido y descubrir la verdad."
        let english = "A young witch travels the world to find her lost brother and discover the truth."
        XCTAssertEqual(DescriptionText.foreignLanguage(of: spanish, known: ["en-US"]), "es")
        XCTAssertNil(DescriptionText.foreignLanguage(of: english, known: ["en-US"]))
        XCTAssertNil(DescriptionText.foreignLanguage(of: spanish, known: ["en-US", "es-MX"]))
        XCTAssertNil(DescriptionText.foreignLanguage(of: "Hola", known: ["en-US"]))
    }

    func testMoveSearchPrefersTheMostCompleteCopy() {
        func copy(_ site: String, _ numbers: [String]) -> MoveTitlesViewModel.Candidate {
            .init(details: MangaDetails(manga: Manga(id: "m", sourceID: site, title: "T"), chapters: numbers.map { chapter($0, $0) }), siteName: site, score: 1)
        }
        XCTAssertEqual(MoveTitlesViewModel.ranked([copy("A", ["1", "2"]), copy("B", ["9"]), copy("C", ["9"])]).map(\.siteName), ["B", "C", "A"])

        let sites = ["A", "B", "C"].map { (id: String) in ComfortRepository(id: id) }
        let library = LibraryStore(filename: nil)
        library.add(Manga(id: "x", sourceID: "C", title: "X"))
        XCTAssertEqual(MoveTitlesViewModel.sitesToSearch(enabled: sites, library: library.entries, only: nil).map(\.source.id), ["C", "A", "B"])
        XCTAssertEqual(MoveTitlesViewModel.sitesToSearch(enabled: sites, library: library.entries, only: "B").map(\.source.id), ["B"])
    }

    func testReadingStreak() {
        let stats = ReadingStatsStore(store: nil)
        let manga = Manga(id: "m", title: "M")
        let today = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today)! }
        XCTAssertEqual(stats.streak(now: today), 0)
        for offset in [-4, -2, -1] { stats.recordPage(manga: manga, now: day(offset)) }
        XCTAssertEqual(stats.streak(now: today), 2)
        stats.recordPage(manga: manga, now: today)
        XCTAssertEqual(stats.streak(now: today), 3)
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

    func testContinueUsesTheSavedChapterList() async {
        let store = ReadingProgressStore(defaults: defaults(), key: "p")
        let manga = Manga(id: UUID().uuidString, sourceID: "s", title: "M", contentRating: .safe)
        let list = [chapter("c1", "1"), chapter("c2", "2")]
        await DetailsCache.shared.save(MangaDetails(manga: manga, chapters: list), key: manga.key)
        store.save(manga: manga, chapter: list[0], pageIndex: 7, pageCount: 8)
        // The site doesn't give its chapter list, only pages.
        let reader = ReaderViewModel(manga: manga, chapter: list[0], resume: true, repository: ComfortRepository(id: "s", fails: true), progressStore: store)
        await reader.load()
        XCTAssertEqual(reader.chapter.id, "c2")
        XCTAssertEqual(reader.pages.count, 8)
    }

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
        XCTAssertEqual(reopened.restoredPageIndex, 0, "A finished chapter that is picked again starts over")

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

    func testListRowDetails() {
        XCTAssertEqual(LibraryListRow.details(chapter: "Chapter 5", unread: 7, siteName: "Site"), "Chapter 5 · 7 left · Site")
        XCTAssertEqual(LibraryListRow.details(chapter: nil, unread: 0, siteName: "Site"), "Caught up · Site")
        XCTAssertEqual(LibraryListRow.details(chapter: nil, unread: nil, siteName: "Site"), "Site")
    }

    // MARK: Same chapter on another site

    func testFindsTheSameChapterElsewhere() async {
        let site = ComfortRepository(id: "other", titles: [Manga(id: "x", sourceID: "other", title: "Moon Ledger: Side Story"),
                                                          Manga(id: "y", sourceID: "other", title: "Moon Ledger")])
        let manga = Manga(id: "m", sourceID: "s", title: "Moon Ledger")
        let match = await ChapterElsewhereViewModel.find(manga: manga, chapter: chapter("old", "2"), on: site)
        XCTAssertEqual(match?.details.manga.id, "y")
        XCTAssertEqual(match?.chapter.id, "c2")
        let missing = await ChapterElsewhereViewModel.find(manga: manga, chapter: chapter("old", "9"), on: site)
        XCTAssertNil(missing)
        let other = await ChapterElsewhereViewModel.find(manga: Manga(id: "z", title: "Paper Swords"), chapter: chapter("old", "2"), on: site)
        XCTAssertNil(other)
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
    var titles: [Manga] = []

    init(id: String, fails: Bool = false, counter: RequestCounter? = nil, titles: [Manga] = []) {
        source = MangaSource(id: id, name: id, coverage: "Tests")
        self.fails = fails
        self.counter = counter
        self.titles = titles
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { titles }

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

private struct OffsetRepository: MangaRepository {
    let source = MangaSource(id: "s", name: "S", coverage: "Tests")
    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [] }
    func mangaDetails(id: String) async throws -> MangaDetails { throw RepositoryError.invalidResponse }
    func chapterPages(chapterID: String) async throws -> [Page] {
        (0..<8).map { Page(index: $0, url: URL(string: "https://example.test/\($0).jpg")!) }
    }
}

final class YearReviewTests: XCTestCase {
    private func record(_ key: String, _ day: String, _ seconds: Double, tags: [String] = []) -> ReadingStatRecord {
        ReadingStatRecord(mangaKey: key, mangaTitle: key.uppercased(), sourceID: "s", tags: tags, day: day, seconds: seconds, pages: 10)
    }

    func testYearIsSummedUp() {
        let records = [
            record("a", "2025-12-31", 900), record("a", "2026-02-28", 600, tags: ["Action"]), record("b", "2026-03-01", 1200, tags: ["action", "Drama"]),
            record("c", "2026-03-02", 6000, tags: ["Secret"]), record("a", "2026-05-01", 60)
        ]
        XCTAssertEqual(YearReview.years(in: records), [2026, 2025])
        let review = YearReview.make(year: 2026, records: records) { $0.mangaKey == "c" }
        XCTAssertEqual(review.seconds, 7860)
        XCTAssertEqual(review.pages, 40)
        XCTAssertEqual(review.titles, 3)
        XCTAssertEqual(review.days, 4)
        XCTAssertEqual(review.longestStreak, 3, "February ends on the 28th")
        XCTAssertEqual(review.busiestMonth, 3)
        XCTAssertEqual(review.topTitles, ["B", "A"], "Adult titles are counted but not named")
        XCTAssertEqual(review.topGenres, ["Action", "Drama"])
        XCTAssertNil(YearReview.make(year: 2024, records: records).busiestMonth)
    }
}

@MainActor
final class ReadingPaceTests: XCTestCase {
    func testTimeLeftFollowsYourPace() {
        let stats = ReadingStatsStore(store: nil)
        let slow = Manga(id: "slow", sourceID: "s", title: "Slow"), other = Manga(id: "other", sourceID: "s", title: "Other")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(stats.timeLeftText(pages: 20, mangaKey: slow.key, now: start), "Nothing read yet")
        for page in 0..<41 { stats.recordPage(manga: slow, now: start.addingTimeInterval(Double(page) * 15)) }
        XCTAssertEqual(stats.timeLeftText(pages: 20, mangaKey: slow.key, now: start), "5 min left")
        XCTAssertEqual(stats.timeLeftText(pages: 20, mangaKey: other.key, now: start), "5 min left", "A new title goes by the others")
        XCTAssertNil(stats.timeLeftText(pages: 1, mangaKey: slow.key, now: start))
        XCTAssertNil(stats.timeLeftText(pages: 0, mangaKey: slow.key, now: start))
    }
}

@MainActor
final class PrivateReadingTests: XCTestCase {
    func testAPrivateTitleKeepsNoPlace() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = ReadingProgressStore(defaults: defaults, key: "p")
        let secret = Manga(id: "1", sourceID: "s", title: "Secret"), other = Manga(id: "2", sourceID: "s", title: "Other")
        let chapter = Chapter(id: "c", title: "1", chapterNumber: "1")
        store.setPrivate(true, mangaKey: secret.key)
        for manga in [secret, other] { store.save(manga: manga, chapter: chapter, pageIndex: 4, pageCount: 5) }
        XCTAssertNil(store.progress(for: secret.key))
        XCTAssertFalse(store.isRead(chapterID: "c", mangaKey: secret.key))
        XCTAssertNotNil(store.progress(for: other.key))
        XCTAssertTrue(ReadingProgressStore(defaults: defaults, key: "p").isPrivate(secret.key), "Kept after a restart")
        store.setPrivate(true, sourceID: "s")
        XCTAssertTrue(ReadingProgressStore(defaults: defaults, key: "p").isPrivate(other.key), "The whole site")
        XCTAssertFalse(store.isPrivate(Manga(id: "3", sourceID: "s2", title: "Elsewhere").key))
        store.setPrivate(false, sourceID: "s")
        store.setPrivate(false, mangaKey: secret.key)
        store.save(manga: secret, chapter: chapter, pageIndex: 1, pageCount: 5)
        XCTAssertEqual(store.progress(for: secret.key)?.pageIndex, 1)
    }

    func testSizeOfTheTapEdges() throws {
        let zones = TapZones.sides
        XCTAssertEqual(zones.action(at: CGPoint(x: 0.3, y: 0.5)), .previous)
        XCTAssertEqual(zones.action(at: CGPoint(x: 0.3, y: 0.5), edge: 0.2), .menu)
        XCTAssertEqual(zones.action(at: CGPoint(x: 0.6, y: 0.5)), .menu)
        XCTAssertEqual(zones.action(at: CGPoint(x: 0.6, y: 0.5), edge: 0.45), .next)
        XCTAssertEqual(zones.action(at: CGPoint(x: 1, y: 1), rightToLeft: true, edge: 0.2), .previous)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let settings = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(settings.tapEdge, TapZones.evenEdge)
        settings.tapEdge = 0.2
        XCTAssertEqual(ReaderSettingsStore(defaults: defaults).tapEdge, 0.2)
    }

    func testSidePageBarPositions() {
        XCTAssertEqual(SidePageBar.page(at: 0, height: 200, pageCount: 11), 0)
        XCTAssertEqual(SidePageBar.page(at: 100, height: 200, pageCount: 11), 5)
        XCTAssertEqual(SidePageBar.page(at: 500, height: 200, pageCount: 11), 10)
        XCTAssertEqual(SidePageBar.page(at: -20, height: 200, pageCount: 11), 0)
        XCTAssertEqual(SidePageBar.page(at: 10, height: 0, pageCount: 11), 0)
    }

    func testZonesForPagingDown() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let settings = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(settings.tapZones(for: .vertical), .sides)
        settings.verticalTapZones = .topBottom
        XCTAssertEqual(settings.tapZones(for: .leftToRight), .sides)
        XCTAssertEqual(ReaderSettingsStore(defaults: defaults).tapZones(for: .vertical), .topBottom)
        settings.verticalTapZones = nil
        XCTAssertEqual(ReaderSettingsStore(defaults: defaults).tapZones(for: .vertical), .sides)
    }
}

@MainActor
final class CoverBackdropTests: XCTestCase {
    func testTheCoversColourShows() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 300)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try UIGraphicsImageRenderer(bounds: bounds, format: format).pngData { context in
            UIColor.red.setFill()
            context.fill(bounds)
        }.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: CoverBackdrop(url: file))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(nanoseconds: 2_000_000_000)

        // One pixel from near the top of the screen.
        let spot = CGRect(x: 0, y: 0, width: 1, height: 1)
        let picture = UIGraphicsImageRenderer(bounds: spot, format: format).image { _ in
            window.drawHierarchy(in: window.bounds.offsetBy(dx: -100, dy: -40), afterScreenUpdates: true)
        }
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(try XCTUnwrap(picture.cgImage), in: spot)
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let pixel = (0..<4).map { bytes[$0] }
        XCTAssertGreaterThan(Int(pixel[0]) - Int(pixel[1]), 30, "Red shows through: \(pixel)")
    }
}

@MainActor
final class ReadingReminderTests: XCTestCase {
    func testRemindsForAWeekUnlessTodayIsDone() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        // 2027-01-15 08:00 UTC
        let morning = Date(timeIntervalSince1970: 1_800_000_000)
        let evening = 20 * 60 + 30
        let all = ReadingReminder.dates(minuteOfDay: evening, doneToday: false, now: morning, calendar: calendar)
        XCTAssertEqual(all.count, 7)
        XCTAssertEqual(all.first, morning.addingTimeInterval(12.5 * 3600))
        XCTAssertEqual(ReadingReminder.dates(minuteOfDay: evening, doneToday: true, now: morning, calendar: calendar), Array(all.dropFirst()))
        XCTAssertEqual(ReadingReminder.dates(minuteOfDay: 60, doneToday: false, now: morning, calendar: calendar).count, 6, "One o'clock has passed today")
        XCTAssertFalse(ReadingReminder.isDone(seconds: 300, pages: 9, goal: 10))
        XCTAssertTrue(ReadingReminder.isDone(seconds: 600, pages: 9, goal: 10))
        XCTAssertTrue(ReadingReminder.isDone(seconds: 0, pages: 1, goal: 0))
    }

    func testTodaysReadingForTheWidget() {
        let stats = ReadingStatsStore(store: nil)
        let manga = Manga(id: "1", sourceID: "s", title: "One")
        let now = Date()
        XCTAssertFalse(WidgetBridge.reading(stats, goal: 20, now: now).readToday)
        stats.recordPage(manga: manga, now: now.addingTimeInterval(-86_400))
        stats.recordPage(manga: manga, now: now)
        let reading = WidgetBridge.reading(stats, goal: 20, now: now)
        XCTAssertEqual(reading.streak, 2)
        XCTAssertTrue(reading.readToday)
        XCTAssertEqual(reading.goal, 20)
    }
}

/// A site that gave its chapters new ids.
private struct RenamedRepository: MangaRepository {
    let source = MangaSource(id: "renamed", name: "Renamed", coverage: "Tests")
    let manga: Manga
    let chapters: [Chapter]

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [manga] }
    func mangaDetails(id: String) async throws -> MangaDetails { MangaDetails(manga: manga, chapters: chapters) }
    func chapterPages(chapterID: String) async throws -> [Page] {
        guard chapters.contains(where: { $0.id == chapterID }) else { throw RepositoryError.invalidResponse }
        return (0..<3).map { Page(index: $0, url: URL(string: "https://a.test/\($0)")!) }
    }
}

/// Lists its titles, but can't search for "fails".
private struct FussySite: MangaRepository {
    let source = MangaSource(id: "s", name: "S", coverage: "Tests")
    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        if query == "fails" { throw RepositoryError.requestFailed("No answer") }
        return [Manga(id: "p", sourceID: "s", title: "Popular")]
    }
    func mangaDetails(id: String) async throws -> MangaDetails { throw RepositoryError.invalidResponse }
    func chapterPages(chapterID: String) async throws -> [Page] { [] }
}

private struct SlowChapterRepository: MangaRepository {
    let source = MangaSource(id: "s", name: "S", coverage: "Tests")
    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [] }
    func mangaDetails(id: String) async throws -> MangaDetails { throw RepositoryError.invalidResponse }
    func chapterPages(chapterID: String) async throws -> [Page] {
        if chapterID == "slow" { try await Task.sleep(nanoseconds: 400_000_000) }
        return (0..<3).map { Page(index: $0, url: URL(string: "https://example.test/\($0)/\(chapterID).jpg")!) }
    }
}

/// Says it gets too many requests a few times, then answers.
private struct BusySite: MangaRepository {
    actor Counter {
        var refusals: Int
        private(set) var requests = 0
        init(refusals: Int) { self.refusals = refusals }
        func refuses() -> Bool {
            requests += 1
            refusals -= 1
            return refusals >= 0
        }
    }

    let source = MangaSource(id: "busy", name: "Busy", coverage: "Tests")
    let counter: Counter
    init(refusals: Int) { counter = Counter(refusals: refusals) }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [] }
    func mangaDetails(id: String) async throws -> MangaDetails {
        if await counter.refuses() { throw RepositoryError.busy(message: "Too many", wait: 0.05) }
        return MangaDetails(manga: Manga(id: id, sourceID: "busy", title: id), chapters: [Chapter(id: "c1", title: "", chapterNumber: "1")])
    }
    func chapterPages(chapterID: String) async throws -> [Page] { [] }
}
