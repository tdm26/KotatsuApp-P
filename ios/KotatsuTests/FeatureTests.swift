import Foundation
import PDFKit
import UIKit
import XCTest
@testable import Kotatsu

final class FeatureTests: XCTestCase {
    // MARK: Library sorting

    private func entry(_ title: String, source: String = "A", added: TimeInterval, new: Int = 0) -> FavouriteEntry {
        FavouriteEntry(manga: Manga(id: title, sourceID: source, title: title), categoryIDs: [], addedAt: Date(timeIntervalSince1970: added),
                       knownChapterIDs: [], newChapterCount: new, lastCheckedAt: nil)
    }

    func testLibrarySortOrders() {
        let list = [entry("Beta", source: "B", added: 1, new: 2), entry("alpha", source: "C", added: 3), entry("Gamma", source: "A", added: 2, new: 5)]
        XCTAssertEqual(LibrarySort.recentlyAdded.apply(list).map(\.manga.title), ["alpha", "Gamma", "Beta"])
        XCTAssertEqual(LibrarySort.oldestAdded.apply(list).map(\.manga.title), ["Beta", "Gamma", "alpha"])
        XCTAssertEqual(LibrarySort.title.apply(list).map(\.manga.title), ["alpha", "Beta", "Gamma"])
        XCTAssertEqual(LibrarySort.newChapters.apply(list).map(\.manga.title), ["Gamma", "Beta", "alpha"])
        XCTAssertEqual(LibrarySort.rating.apply(list, stars: { $0 == list[0].id ? 3 : 0 }).first?.id, list[0].id)
        let left = [list[0].id: 7, list[1].id: 0, list[2].id: 2]
        XCTAssertEqual(LibrarySort.fewestLeft.apply(list, left: { left[$0.id] }).map(\.id), [list[2].id, list[0].id, list[1].id])
        var dated = list
        dated[1].releaseDates = [Date(timeIntervalSince1970: 50)]
        dated[2].releaseDates = [Date(timeIntervalSince1970: 90), Date(timeIntervalSince1970: 10)]
        XCTAssertEqual(LibrarySort.newestChapter.apply(dated).map(\.id), [list[2].id, list[1].id, list[0].id])
        XCTAssertEqual(LibrarySort.source.apply(list).map(\.manga.title), ["Gamma", "Beta", "alpha"])
        let lastRead: (String) -> Date? = { key in key == list[0].id ? Date(timeIntervalSince1970: 100) : nil }
        XCTAssertEqual(LibrarySort.lastRead.apply(list, lastRead: lastRead).first?.manga.title, "Beta")
    }

    @MainActor
    func testLibraryBulkActions() {
        let store = LibraryStore(filename: nil)
        let first = Manga(id: "1", sourceID: "A", title: "One"), second = Manga(id: "2", sourceID: "A", title: "Two")
        store.add(first)
        store.add(second)
        let other = store.createCategory(title: "Later")
        store.assign(mangaKeys: [first.key], to: other.id, exclusive: false)
        XCTAssertEqual(store.entry(for: first.key)?.categoryIDs.count, 2)
        store.assign(mangaKeys: [first.key, second.key], to: other.id, exclusive: true)
        XCTAssertEqual(store.entries(in: other.id).count, 2)
        XCTAssertEqual(store.entry(for: second.key)?.categoryIDs, [other.id])
        store.remove(mangaKeys: [first.key])
        XCTAssertEqual(store.entries.map(\.manga.title), ["Two"])
    }

    // MARK: Border cropping

    /// A white page with a black block from (x0, y0) to (x1, y1) inclusive.
    private func page(width: Int, height: Int, block: (Int, Int, Int, Int), background: UInt8 = 255) -> [UInt8] {
        var pixels = [UInt8](repeating: background, count: width * height * 4)
        for y in block.1...block.3 {
            for x in block.0...block.2 {
                let i = (y * width + x) * 4
                pixels[i] = 255 - background; pixels[i + 1] = 255 - background; pixels[i + 2] = 255 - background
            }
        }
        return pixels
    }

    func testCropsAllSides() {
        let pixels = page(width: 20, height: 30, block: (5, 6, 14, 24))
        let box = BorderCropper.contentBox(pixels: pixels, width: 20, height: 30, trim: .allSides)
        XCTAssertEqual(box, BorderCropper.Box(minX: 4, minY: 5, maxX: 15, maxY: 25))
    }

    func testTrimsOnlyTopAndBottomForWebtoons() {
        let pixels = page(width: 20, height: 30, block: (5, 6, 14, 24), background: 0)
        let box = BorderCropper.contentBox(pixels: pixels, width: 20, height: 30, trim: .topAndBottom)
        XCTAssertEqual(box, BorderCropper.Box(minX: 0, minY: 5, maxX: 19, maxY: 25))
    }

    func testLeavesFullPagesAndMostlyBlankPagesAlone() {
        // Gray margins aren't trimmed: only near-white or near-black counts as a border.
        XCTAssertNil(BorderCropper.contentBox(pixels: page(width: 10, height: 10, block: (2, 2, 7, 7), background: 128), width: 10, height: 10, trim: .allSides))
        // A tiny mark on a blank page: never cut more than 40% from a side.
        let box = BorderCropper.contentBox(pixels: page(width: 20, height: 20, block: (10, 10, 10, 10)), width: 20, height: 20, trim: .allSides)
        XCTAssertEqual(box?.minY, 7)
        XCTAssertEqual(box?.maxY, 12)
        XCTAssertNil(BorderCropper.contentBox(pixels: page(width: 10, height: 10, block: (2, 2, 7, 7)), width: 10, height: 10, trim: .none))
    }

    // MARK: Volume buttons and PDFs

    func testVolumeRestorePointStaysInRange() {
        XCTAssertEqual(VolumeButtonCatcher.Coordinator.middle(0), 0.1)
        XCTAssertEqual(VolumeButtonCatcher.Coordinator.middle(1), 0.9)
        XCTAssertEqual(VolumeButtonCatcher.Coordinator.middle(0.5), 0.5)
    }

    func testPDFSupport() {
        XCTAssertTrue(LocalRepository.isPDF("Book.PDF"))
        XCTAssertFalse(LocalRepository.isPDF("Book.cbz"))
        XCTAssertTrue(LocalRepository.fileExtensions.isSuperset(of: ["cbz", "zip", "pdf"]))
        XCTAssertEqual(LocalRepository.pdfRenderSize(for: CGSize(width: 612, height: 792), width: 1600), CGSize(width: 1600, height: 2071))
    }

    // MARK: Tachiyomi / Mihon backups

    private func varint(_ value: UInt64) -> [UInt8] {
        var v = value, out: [UInt8] = []
        repeat {
            var byte = UInt8(v & 0x7f)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }
    private func field(_ number: Int, _ value: UInt64) -> [UInt8] { varint(UInt64(number << 3)) + varint(value) }
    private func field(_ number: Int, _ bytes: [UInt8]) -> [UInt8] { varint(UInt64(number << 3 | 2)) + varint(UInt64(bytes.count)) + bytes }
    private func field(_ number: Int, _ text: String) -> [UInt8] { field(number, Array(text.utf8)) }
    private func float(_ number: Int, _ value: Float) -> [UInt8] {
        let bits = value.bitPattern
        return varint(UInt64(number << 3 | 5)) + (0..<4).map { UInt8((bits >> (8 * $0)) & 0xff) }
    }

    private var sampleBackup: [UInt8] {
        let chapter1 = field(1, "/chapter/1") + field(2, "Chapter 1") + field(4, 1) + float(9, 1)
        let chapter2 = field(1, "/chapter/2") + field(2, "Chapter 2") + field(6, 7) + float(9, 2)
        let history = field(1, "/chapter/2") + field(2, 1_700_000_000_000)
        let manga = field(1, 123) + field(2, "/manga/abc") + field(3, "Some Title") + field(7, "Action") + field(7, "Drama")
            + field(8, 1) + field(13, 1_600_000_000_000) + field(16, chapter1) + field(16, chapter2) + field(17, 2) + field(104, history)
        let category = field(1, "Reading") + field(2, 2)
        let source = field(1, "Asura Scans") + field(2, 123)
        return field(1, manga) + field(2, category) + field(101, source)
    }

    func testParsesTachiyomiBackup() throws {
        let backup = try TachiyomiBackup.parse(Data(sampleBackup))
        XCTAssertEqual(backup.sources[123], "Asura Scans")
        XCTAssertEqual(backup.categories, [TachiyomiBackup.Category(name: "Reading", order: 2)])
        let manga = try XCTUnwrap(backup.manga.first)
        XCTAssertEqual(manga.title, "Some Title")
        XCTAssertEqual(manga.url, "/manga/abc")
        XCTAssertEqual(manga.genres, ["Action", "Drama"])
        XCTAssertEqual(manga.categories, [2])
        XCTAssertTrue(manga.favorite)
        XCTAssertEqual(manga.chapters.map(\.read), [true, false])
        XCTAssertEqual(manga.chapters[1].lastPageRead, 7)
        XCTAssertEqual(manga.chapters[1].chapterNumber, 2)
        XCTAssertEqual(manga.history.first?.lastRead, 1_700_000_000_000)
    }

    func testNotesAndTrackingComeAlong() throws {
        // Step by step: long sums of these take the compiler too long.
        var aniList = field(1, 2) + field(3, 30002) + field(5, "Some Title")
        aniList += float(6, 12.5)
        aniList += field(7, 40) + field(9, 3) + field(12, 1)
        let updates = field(1, 7) + field(100, 55_099_564_912)
        let unknown = field(1, 4) + field(3, 9)
        var bytes = field(3, "Some Title") + field(110, "Lent to Kim")
        for entry in [aniList, updates, unknown] { bytes += field(18, entry) }
        let item = try TachiyomiBackup.parseManga(bytes)
        XCTAssertEqual(item.notes, "Lent to Kim")
        let links = TachiyomiBackup.links(item.tracking)
        XCTAssertEqual(links.keys.sorted(), ["anilist", "mangaupdates"])
        XCTAssertEqual(links["anilist"]?.mediaID, 30002)
        XCTAssertEqual(links["anilist"]?.progress, 12)
        XCTAssertEqual(links["anilist"]?.status, .paused)
        XCTAssertEqual(links["anilist"]?.isPrivate, true)
        XCTAssertEqual(links["mangaupdates"]?.mediaID, 55_099_564_912)
        XCTAssertEqual(links["mangaupdates"]?.status, .current)
    }

    func testTitlesThatDontGoByTheirPath() {
        func ids(_ url: String, _ site: MangaRepository) -> [String] { TachiyomiBackup.candidateIDs(url: url, repository: site) }
        let hive = IkenRepository(site: IkenRepository.sites[0])
        XCTAssertEqual(ids("hero-land#42", hive), ["42|hero-land"])
        XCTAssertEqual(ids("/series/hero-land#7", HeanCmsRepository()), ["7|hero-land"])
        XCTAssertEqual(ids("/series/01J76XY/Hero", WeebCentralRepository()), ["01J76XY"])
        XCTAssertEqual(ids("/en/action/hero/list?title_no=95", WebtoonsRepository()), ["95"])
        XCTAssertEqual(ids("/read/manga/Hero", GuyaRepository()), ["Hero"])
        // A link only has the name.
        XCTAssertEqual(hive.titleIDs(for: URL(string: "https://hivetoons.org/series/hero-land")!), ["/series/hero-land"])
    }

    @MainActor
    func testEveryServiceOfABackupIsOneOfOurs() {
        let links = TachiyomiBackup.links([1, 2, 3, 7].map { TachiyomiBackup.TrackingItem(service: $0, mediaID: 5) })
        XCTAssertEqual(links.keys.sorted(), Tracker.all.map(\.id).sorted())
    }

    @MainActor
    func testTitlesLeftOutOfABackupCanBeAddedFromAnotherSite() throws {
        let suite = "left-out-test"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let progress = ReadingProgressStore(defaults: defaults)
        let library = LibraryStore(filename: nil)
        let list = LeftOutTitles(filename: nil)
        let moon = LeftOutTitle(id: "1 /moon", title: "Moon Ledger", site: "Old Site", read: 2, categories: ["Shelf"])
        list.set([moon, moon, LeftOutTitle(id: "1 /sun", title: "Sun", site: "Old Site")], library: [])
        XCTAssertEqual(list.titles.map(\.title), ["Moon Ledger", "Sun"])
        let manga = Manga(id: "m", sourceID: "S", title: "Moon Ledger")
        let chapters = (1...3).map { Chapter(id: "\($0)", title: "", chapterNumber: "\($0)") }
        LeftOutTitles.add(moon, as: MangaDetails(manga: manga, chapters: chapters), library: library, progress: progress)
        let shelf = try XCTUnwrap(library.categories.first { $0.title == "Shelf" })
        XCTAssertEqual(library.entry(for: manga.key)?.categoryIDs, [shelf.id])
        XCTAssertEqual(progress.readChapters[manga.key], ["1", "2"])
        list.set(list.titles, library: library.entries)
        XCTAssertEqual(list.titles.map(\.title), ["Sun"])
    }

    func testEachTitleKeepsHowItsChaptersAreListed() throws {
        let suite = "chapter-listing-test"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func saved(_ key: String) -> ChapterListing { ChapterListing.saved(for: key, defaults: defaults) }
        XCTAssertEqual(saved("a"), ChapterListing())
        ChapterListing(newestFirst: false, filter: .unread).save(for: "a", defaults: defaults)
        XCTAssertEqual(saved("a"), ChapterListing(newestFirst: false, filter: .unread))
        XCTAssertTrue(saved("b").newestFirst)
        ChapterListing.useForAll(newestFirst: false, defaults: defaults)
        XCTAssertEqual(saved("a").filter, .unread)
        XCTAssertFalse(saved("b").newestFirst)
        ChapterListing(newestFirst: true).save(for: "b", defaults: defaults)
        ChapterListing.move(from: "b", to: "c", defaults: defaults)
        XCTAssertTrue(saved("c").newestFirst)
        XCTAssertFalse(saved("b").newestFirst)
    }

    func testAnUpdateOrARestartIsNoCrash() {
        let left: [String: Any] = ["build": "1", "booted": 1000.0]
        XCTAssertTrue(CrashReporter.endedUnexpectedly(left, build: "1", bootedAt: 1010))
        XCTAssertFalse(CrashReporter.endedUnexpectedly(left, build: "2", bootedAt: 1010))
        XCTAssertFalse(CrashReporter.endedUnexpectedly(left, build: "1", bootedAt: 90_000))
        XCTAssertFalse(CrashReporter.endedUnexpectedly(nil, build: "1", bootedAt: 1000))
        XCTAssertGreaterThan(CrashReporter.bootedAt, 1_600_000_000)
    }

    func testReadsAPastedList() {
        let list = PastedTitles.parse("""
        1. Moon Ledger - ch. 41
        - [x] Paper Comets (Chapter 12.5)
        20th Century Boys
        moon ledger

        https://example.com/only-a-link
        Lantern Harbor https://example.com/lantern
        Kaiju No. 8
        Search 7
        Glass Orchard ch8
        """)
        XCTAssertEqual(list.map(\.title), ["Moon Ledger", "Paper Comets", "20th Century Boys", "Lantern Harbor", "Kaiju No. 8", "Search 7", "Glass Orchard"])
        XCTAssertEqual(list.map(\.read), [41, 12, 0, 0, 0, 0, 8])
    }

    func testReadsASpreadsheetOfTitles() {
        let own = LibraryList.csv([
            LibraryList.Row(manga: Manga(id: "a", sourceID: "S", title: "-One, \"Two\""), site: "Site", lastChapter: "Vol. 2 Chapter 41: The Storm", unread: 3, stars: 0, addedAt: Date()),
            LibraryList.Row(manga: Manga(id: "b", sourceID: "S", title: "Sun"), site: "Site", lastChapter: "", unread: nil, stars: 5, addedAt: Date())
        ])
        let back = PastedTitles.parse(own)
        XCTAssertEqual(back.map(\.title), ["-One, \"Two\"", "Sun"])
        XCTAssertEqual(back.map(\.read), [41, 0])
        let other = PastedTitles.parse("Status;Name;Progress\nReading;Moon;12 / 80\n")
        XCTAssertEqual(other.map(\.title), ["Moon"])
        XCTAssertEqual(other.map(\.read), [12])
        // A comma in a title doesn't make a table.
        XCTAssertEqual(PastedTitles.parse("Oh, Moon\nSun").map(\.title), ["Oh, Moon", "Sun"])
        XCTAssertEqual(PastedTitles.text(from: Data([0xFF, 0xFE, 0x41, 0x00])), "A")
    }

    func testAPlaceWithoutAPageCount() {
        XCTAssertEqual(ReadingProgress.pageText(5, of: 0), "Page 6")
        XCTAssertEqual(ReadingProgress.pageText(5, of: 20), "Page 6/20")
    }

    func testGunzipsStoredBlock() throws {
        let body = Array("hello tachiyomi".utf8)
        let n = UInt16(body.count)
        var gzip: [UInt8] = [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3]
        gzip += [0x01, UInt8(n & 0xff), UInt8(n >> 8), UInt8(~n & 0xff), UInt8(~n >> 8)] + body
        gzip += [0, 0, 0, 0] + [UInt8(body.count), 0, 0, 0]
        XCTAssertTrue(TachiyomiBackup.isGzip(Data(gzip)))
        XCTAssertEqual(try TachiyomiBackup.gunzip(Data(gzip)), Data(body))
    }

    func testRejectsOtherFiles() {
        XCTAssertThrowsError(try TachiyomiBackup.parse(Data(field(5, "nothing"))))
        // A damaged file can claim any length.
        XCTAssertThrowsError(try TachiyomiBackup.parse(Data(varint(10) + varint(.max))))
        XCTAssertThrowsError(try TachiyomiBackup.parse(Data(varint(10) + varint(UInt64(Int.max)))))
    }

    func testMatchesSourcesAndChapters() {
        let sources = [MangaSource(id: "ASURASCANS", name: "AsuraScans", language: "en", coverage: ""),
                       MangaDexRepository.source]
        XCTAssertEqual(TachiyomiBackup.sourceID(forName: "Asura Scans", among: sources), "ASURASCANS")
        XCTAssertEqual(TachiyomiBackup.sourceID(forName: "MangaDex", among: sources), MangaDexRepository.source.id)
        XCTAssertNil(TachiyomiBackup.sourceID(forName: "Unknown Site", among: sources))
        XCTAssertEqual(TachiyomiBackup.candidateIDs(url: "/manga/1234-uuid", sourceID: MangaDexRepository.source.id), ["1234-uuid"])
        XCTAssertEqual(TachiyomiBackup.candidateIDs(url: "/series/x/", sourceID: "ASURASCANS"), ["/series/x/", "/series/x"])
        XCTAssertEqual(TachiyomiBackup.sourceID(forName: "Webtoons.com", url: "/fr/action/x/list?title_no=5", among: [WebtoonsRepository().source,
            MangaSource(id: "WEBTOONS_FR", name: "Webtoons French", language: "fr", coverage: "")]), "WEBTOONS_FR")

        let chapters = [Chapter(id: "/chapter/1/", title: "1", chapterNumber: "1"), Chapter(id: "/c/two", title: "2", chapterNumber: "2")]
        XCTAssertEqual(TachiyomiBackup.matchChapter(TachiyomiBackup.ChapterItem(url: "/chapter/1"), in: chapters)?.id, "/chapter/1/")
        XCTAssertEqual(TachiyomiBackup.matchChapter(TachiyomiBackup.ChapterItem(url: "/other", chapterNumber: 2), in: chapters)?.id, "/c/two")
        XCTAssertNil(TachiyomiBackup.matchChapter(TachiyomiBackup.ChapterItem(url: "/other"), in: chapters))
    }

    // MARK: Second batch

    func testDuplicateTitleKeys() {
        XCTAssertEqual(LibraryStore.titleKey("The Beginning After the End!"), LibraryStore.titleKey("beginning after the end"))
        XCTAssertEqual(LibraryStore.titleKey("Solo Leveling (Manhwa)"), "solo leveling")
        XCTAssertNotEqual(LibraryStore.titleKey("Solo Leveling"), LibraryStore.titleKey("Solo Leveling: Ragnarok"))
        XCTAssertEqual(LibraryStore.titleKey("The"), "the")
    }

    @MainActor
    func testFindsDuplicatesOnOtherSites() {
        let store = LibraryStore(filename: nil)
        store.add(Manga(id: "/a", sourceID: "SITE1", title: "Omniscient Reader's Viewpoint"))
        let other = Manga(id: "/b", sourceID: "SITE2", title: "Omniscient Reader’s Viewpoint")
        XCTAssertEqual(store.duplicates(of: other).count, 1)
        XCTAssertTrue(store.duplicates(of: Manga(id: "/c", sourceID: "SITE2", title: "Something Else")).isEmpty)
    }

    @MainActor
    func testUpdatesFeedRecordsAndFilters() {
        let feed = UpdatesFeed(filename: nil)
        let manga = Manga(id: "/m", sourceID: "S1", title: "M")
        let chapters = [Chapter(id: "c1", title: "1"), Chapter(id: "c2", title: "2")]
        feed.record([(manga, chapters)], now: Date(timeIntervalSince1970: 1_000_000))
        feed.record([(manga, chapters)])
        XCTAssertEqual(feed.items.map(\.chapter.id), ["c2", "c1"])
        let other = Manga(id: "/n", sourceID: "S2", title: "N")
        feed.record([(other, [Chapter(id: "x", title: "x")])], now: Date(timeIntervalSince1970: 2_000_000))
        XCTAssertEqual(UpdatesFeed.filtered(feed.items, sourceID: "S1", hideRead: false) { _ in false }.count, 2)
        XCTAssertEqual(UpdatesFeed.filtered(feed.items, sourceID: nil, hideRead: true) { $0.chapter.id == "c1" }.count, 2)
        XCTAssertEqual(UpdatesFeed.filtered(feed.items, sourceID: nil, titles: [feed.items[0].manga.key], hideRead: false) { _ in false }.map(\.manga.key).first, feed.items[0].manga.key)
        XCTAssertTrue(UpdatesFeed.filtered(feed.items, sourceID: nil, titles: [], hideRead: false) { _ in false }.isEmpty)
        let groups = UpdatesFeed.byTitle(feed.items)
        XCTAssertEqual(groups.map(\.items.count), [1, 2])
        XCTAssertEqual(groups[1].next { _ in false }?.chapter.id, "c1")
        XCTAssertEqual(groups[1].next { $0.chapter.id == "c1" }?.chapter.id, "c2")
        XCTAssertEqual(groups[1].next { _ in true }?.chapter.id, "c1")
        XCTAssertEqual(UpdatesFeed.byDay(feed.items).count, 2)
    }

    func testSmartDownloadRules() {
        XCTAssertTrue(SmartDownloads.shouldAutoDownload(enabled: true, wifiOnly: true, onWiFi: true, chargingOnly: true, charging: true))
        XCTAssertFalse(SmartDownloads.shouldAutoDownload(enabled: true, wifiOnly: false, onWiFi: false, chargingOnly: true, charging: false))
        XCTAssertFalse(SmartDownloads.shouldAutoDownload(enabled: true, wifiOnly: true, onWiFi: false))
        XCTAssertTrue(SmartDownloads.hasRoom(usedBytes: 10_000_000_000, limitMB: 0))
        XCTAssertTrue(SmartDownloads.hasRoom(usedBytes: 400_000_000, limitMB: 500))
        XCTAssertFalse(SmartDownloads.hasRoom(usedBytes: 500_000_000, limitMB: 500))
    }

    func testTapZonesMirrorForLeftHandedUse() {
        let zones = TapZones.sides
        XCTAssertEqual(zones.mirrored.cells, [.next, .menu, .previous, .next, .menu, .previous, .next, .menu, .previous])
        XCTAssertEqual(zones.mirrored.mirrored, zones)
    }

    func testReadingOrderOfRecognizedText() {
        func line(_ text: String, _ x: Double, _ y: Double) -> SpeechBubbles.Line {
            .init(text: text, box: CGRect(x: x, y: y, width: 0.3, height: 0.05))
        }
        // Two bubbles side by side, with a word split over two lines, and one below them.
        let lines = [line("below", 0.1, 0.8), line("LEFT ONE", 0.1, 0.1), line("RIGHT FAN-", 0.6, 0.11), line("GOES ON", 0.1, 0.16), line("TASTIC", 0.6, 0.17)]
        let whole = PanelFinder.wholePage
        XCTAssertEqual(SpeechBubbles.make(lines, panels: whole, rightToLeft: false).map(\.text), ["LEFT ONE GOES ON", "RIGHT FANTASTIC", "below"])
        XCTAssertEqual(SpeechBubbles.make(lines, panels: whole, rightToLeft: true).map(\.text), ["RIGHT FANTASTIC", "LEFT ONE GOES ON", "below"])
        // The panel decides first.
        let halves = [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
        XCTAssertEqual(SpeechBubbles.make(lines, panels: halves, rightToLeft: false).map(\.panel), [0, 0, 1])
        XCTAssertEqual(SpeechBubbles.spoken("RUN, IT'S HIM!"), "run, it's him!")
        XCTAssertEqual(SpeechBubbles.spoken("Run, Anna"), "Run, Anna")
    }

    func testLongStripsAreReadInParts() {
        XCTAssertEqual(PageTextRecognizer.tiles(width: 100, height: 200), [0..<200])
        let tiles = PageTextRecognizer.tiles(width: 100, height: 400)
        XCTAssertEqual(tiles, [0..<175, 125..<325, 275..<400])
        XCTAssertEqual(PageTextRecognizer.owner(of: 149, width: 100, height: 400), tiles[0])
        XCTAssertEqual(PageTextRecognizer.owner(of: 151, width: 100, height: 400), tiles[1])
        XCTAssertEqual(PageTextRecognizer.owner(of: 399, width: 100, height: 400), tiles[2])
    }

    func testAccessibilityTextForCovers() {
        XCTAssertEqual(MangaGridCell.accessibilityText(title: "One Piece", badge: 2, progress: 0.5), "One Piece, 2 new chapters, 50 percent through the chapter")
        XCTAssertEqual(MangaGridCell.accessibilityText(title: "One Piece", badge: 0, progress: nil), "One Piece")
        XCTAssertGreaterThan(GridLayout.minimumWidth(for: .accessibility3), GridLayout.minimumWidth(for: .large))
    }

    func testAdultRecommendationsAreLeftOut() throws {
        let json = try JSONSerialization.jsonObject(with: Data(#"{"data":{"Media":{"recommendations":{"nodes":[{"rating":4,"mediaRecommendation":{"title":{"romaji":"One"},"isAdult":true}},{"rating":3,"mediaRecommendation":{"title":{"romaji":"Two"},"isAdult":false}}]}}}}"#.utf8))
        XCTAssertEqual(RecommendationEngine.parse(json, seed: "A").map(\.title), ["Two"])
        XCTAssertEqual(RecommendationEngine.parse(json, seed: "A", allowsAdult: true).map(\.title), ["One", "Two"])
    }

    func testRecommendationsParseAndMerge() throws {
        let json = try JSONSerialization.jsonObject(with: Data(#"{"data":{"Media":{"recommendations":{"nodes":[{"rating":40,"mediaRecommendation":{"title":{"romaji":"Ore dake","english":"Solo Leveling"},"coverImage":{"large":"https://x/y.jpg"},"genres":["Action"]}},{"rating":5,"mediaRecommendation":{"title":{"romaji":"Tower of God","english":null},"coverImage":{"large":null},"genres":[]}}]}}}}"#.utf8))
        let first = RecommendationEngine.parse(json, seed: "A")
        XCTAssertEqual(first.map(\.title), ["Solo Leveling", "Tower of God"])
        XCTAssertEqual(first[0].coverURL?.absoluteString, "https://x/y.jpg")
        let second = [Recommendation(title: "Tower of God", coverURL: nil, genres: [], becauseOf: ["B"], score: 5)]
        let merged = RecommendationEngine.merge([first, second], excluding: [LibraryStore.titleKey("Solo Leveling")])
        XCTAssertEqual(merged.map(\.title), ["Tower of God"])
        XCTAssertEqual(merged[0].becauseOf, ["A", "B"])
        XCTAssertEqual(merged[0].score, 20)
        XCTAssertEqual(RecommendationsViewModel.seeds(progress: [], library: [entry("X", added: 1), entry("x!", added: 2)]), ["x!"])
    }
}

final class EpubComicTests: XCTestCase {
    private func book(_ pages: [(name: String, html: String)], images: [String]) throws -> ZipReader {
        var zip = ZipWriter()
        zip.add(name: "META-INF/container.xml", data: Data(#"<?xml version="1.0"?><container><rootfiles><rootfile full-path="OEBPS/book.opf"/></rootfiles></container>"#.utf8))
        let items = pages.map { "<item id=\"\($0.name)\" href=\"text/\($0.name).xhtml\"/>" }.joined()
        let spine = pages.map { "<itemref idref=\"\($0.name)\"/>" }.joined()
        zip.add(name: "OEBPS/book.opf", data: Data("<package><metadata><dc:title>Moon &amp; Sun</dc:title><dc:creator>A. Writer</dc:creator></metadata><manifest>\(items)</manifest><spine>\(spine)</spine></package>".utf8))
        for page in pages { zip.add(name: "OEBPS/text/\(page.name).xhtml", data: Data("<html><body>\(page.html)</body></html>".utf8)) }
        for image in images { zip.add(name: image, data: Data([1])) }
        return try ZipReader(data: zip.finish())
    }

    func testPagesFollowTheBook() throws {
        let reader = try book([("p1", #"<img src="../images/z.jpg"/>"#), ("p2", ##"<svg><image xlink:href="../images/a%20b.png"/></svg>"##)],
                              images: ["OEBPS/images/a b.png", "OEBPS/images/unused.jpg", "OEBPS/images/z.jpg"])
        let comic = try EpubComic(reader)
        XCTAssertEqual(comic.images.map(\.name), ["OEBPS/images/z.jpg", "OEBPS/images/a b.png"])
        XCTAssertEqual(comic.title, "Moon & Sun")
        XCTAssertEqual(comic.authors, ["A. Writer"])
    }

    func testTheTableOfContentsBecomesChapters() {
        func parts(_ entries: [(String, Int)], pages: Int = 12) -> [String] {
            ComicContents.chapters(of: "a.pdf", pageCount: pages, entries: entries.map { ComicContents.Entry(title: $0.0, start: $0.1) })
                .map { "\($0.id) \($0.title) \($0.chapterNumber ?? "-")" }
        }
        XCTAssertEqual(parts([("Chapter 1", 1), ("Same page", 1), ("Chapter 2", 5), ("Gone", 40)]),
                       ["a.pdf|pages 0-5 Chapter 1 1", "a.pdf|pages 5-12 Chapter 2 2"])
        XCTAssertEqual(parts([("Volume 1 cover", 0), ("Chapter 1", 3)]), ["a.pdf|pages 0-3 Volume 1 cover -", "a.pdf|pages 3-12 Chapter 1 -"])
        XCTAssertEqual(parts([("Start", 0)]), ["a.pdf| All pages (12) -"])
        XCTAssertEqual(parts((0..<12).map { ("Page \($0 + 1)", $0) }), ["a.pdf| All pages (12) -"])
        XCTAssertEqual(ComicContents.pages("pages 5-12", of: 12), 5..<12)
        XCTAssertEqual(ComicContents.pages("pages 5-12", of: 8), 5..<8)
        XCTAssertEqual(ComicContents.pages("pages 9-12", of: 8), 0..<8)
        XCTAssertEqual(ComicContents.pages("", of: 8), 0..<8)
    }

    func testChaptersOfAPDFOpenTheirOwnPages() async throws {
        let bounds = CGRect(x: 0, y: 0, width: 60, height: 90)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in for _ in 0..<8 { context.beginPage() } }
        let document = try XCTUnwrap(PDFDocument(data: data))
        let book = PDFOutline(), title = PDFOutline()
        title.label = "The book"
        for (index, start) in [0, 5].enumerated() {
            let entry = PDFOutline()
            entry.label = "Chapter \(index + 1)"
            entry.destination = PDFDestination(page: try XCTUnwrap(document.page(at: start)), at: CGPoint(x: 0, y: 90))
            title.insertChild(entry, at: index)
        }
        book.insertChild(title, at: 0)
        document.outlineRoot = book
        let name = "Outline test \(UUID().uuidString).pdf"
        XCTAssertTrue(document.write(to: LocalRepository.directory.appendingPathComponent(name)))
        defer { LocalRepository.delete(fileName: name) }
        let chapters = try await LocalRepository().mangaDetails(id: name).chapters
        XCTAssertEqual(chapters.map(\.title), ["Chapter 1", "Chapter 2"])
        let pages = try await LocalRepository().chapterPages(chapterID: try XCTUnwrap(chapters.last).id)
        XCTAssertEqual(pages.map(\.index), [0, 1, 2])
        XCTAssertEqual(pages.first?.url.lastPathComponent, "0005.jpg")
    }

    func testOlderBooksListTheirChaptersInAnotherFile() throws {
        var zip = ZipWriter()
        func add(_ name: String, _ text: String) { zip.add(name: name, data: Data(text.utf8)) }
        add("META-INF/container.xml", #"<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>"#)
        add("book.opf", #"<package><metadata/><manifest><item id="n" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item id="a" href="a.xhtml"/><item id="b" href="b.xhtml"/></manifest><spine><itemref idref="a"/><itemref idref="b"/></spine></package>"#)
        add("toc.ncx", ##"<ncx><navMap><navPoint><navLabel><text>One</text></navLabel><content src="a.xhtml"/></navPoint><navPoint><navLabel><text>Two</text></navLabel><content src="b.xhtml#top"/></navPoint></navMap></ncx>"##)
        for page in ["a", "b"] {
            add("\(page).xhtml", "<html><body><img src=\"\(page).jpg\"/></body></html>")
            add("\(page).jpg", "1")
        }
        XCTAssertEqual(try EpubComic(ZipReader(data: zip.finish())).contents, [.init(title: "One", start: 0), .init(title: "Two", start: 1)])
    }

    func testTextBooksAreRefused() throws {
        let text = String(repeating: "word ", count: 400)
        XCTAssertThrowsError(try EpubComic(book([("p1", #"<img src="../images/z.jpg"/>"# + text)], images: ["OEBPS/images/z.jpg"])))
    }
}
