import Foundation
import XCTest
@testable import Kotatsu

final class ZipTests: XCTestCase {
    func testStoredRoundTrip() throws {
        var writer = ZipWriter()
        writer.add(name: "index", data: Data("[1,2,3]".utf8))
        writer.add(name: "folder/ü.txt", data: Data("hello".utf8))
        let zip = try ZipReader(data: writer.finish())
        XCTAssertEqual(zip.entries.map(\.name), ["index", "folder/ü.txt"])
        XCTAssertEqual(String(data: try zip.contents(of: zip.entry(named: "folder/ü.txt")!), encoding: .utf8), "hello")
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF43926)
    }

    func testReadsDeflatedEntries() throws {
        let zip = try ZipReader(data: Data(base64Encoded: BackupFixtures.androidBackup)!)
        XCTAssertNotNil(zip.entry(named: "favourites"))
        let index = try zip.contents(of: zip.entry(named: "index")!)
        XCTAssertTrue(String(data: index, encoding: .utf8)!.contains("org.koitharu.kotatsu"))
    }

    /// CBT files, with a long name written in the GNU way and in the POSIX way.
    func testReadsTar() throws {
        func zeros(_ count: Int) -> String { String(repeating: "A", count: count) }
        let gnu: [String] = ["Vm9sIDEv", zeros(125), "DAwMDA2NDQAMDAwMDAwMAAwMDAwMDAwADAwMDAwMDAwMDAwADAwMDAwMDAwMDAwADAwNjU2MwAgNQ", zeros(132), "B1c3RhciAg", zeros(331), "uLy4vQExvbmdMaW5r", zeros(116), "MDAwMDAwMAAwMDAwMDAwADAwMDAwMDAAMDAwMDAwMDAyMDMAMDAwMDAwMDAwMDAAMDA3NzUwACBM", zeros(133), "HVzdGFyIC", zeros(331), "FZvbCAxL2FhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYS5qcGc", zeros(509), "Vm9sIDEvYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYTAwMDA2NDQAMDAwMDAwMAAwMDAwMDAwADAwMDAwMDAwMDEyADAwMDAwMDAwMDAwADAzMDQxNwAgM", zeros(133), "B1c3RhciAg", zeros(330), "BwaWMgYWEuanBn", zeros(669), "C4vVm9sIDEvMDIuanBn", zeros(115), "wMDAwNjQ0ADAwMDAwMDAAMDAwMDAwMAAwMDAwMDAwMDAxMgAwMDAwMDAwMDAwMAAwMDc2MzcAID", zeros(134), "dXN0YXIgI", zeros(331), "cGljIDAyLmpwZw", zeros(800), "=="]
        let posix: [String] = ["Vm9sIDEv", zeros(125), "DAwMDA2NDQAMDAwMDAwMAAwMDAwMDAwADAwMDAwMDAwMDAwADAwMDAwMDAwMDAwADAwNjYyMwAgNQ", zeros(132), "B1c3RhcgAwM", zeros(330), "uLy4vQFBheEhlYWRlcg", zeros(114), "MDAwMDAwMAAwMDAwMDAwADAwMDAwMDAAMDAwMDAwMDAyMTQAMDAwMDAwMDAwMDAAMDEwMjEyACB4", zeros(133), "HVzdGFyADAw", zeros(329), "DE0MCBwYXRoPVZvbCAxL2FhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYS5qcGcK", zeros(496), "Vm9sIDEvYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYTAwMDA2NDQAMDAwMDAwMAAwMDAwMDAwADAwMDAwMDAwMDEyADAwMDAwMDAwMDAwADAzMDQ1NwAgM", zeros(133), "B1c3RhcgAwM", zeros(329), "BwaWMgYWEuanBn", zeros(669), "C4vVm9sIDEvMDIuanBn", zeros(115), "wMDAwNjQ0ADAwMDAwMDAAMDAwMDAwMAAwMDAwMDAwMDAxMgAwMDAwMDAwMDAwMAAwMDc2NzcAID", zeros(134), "dXN0YXIAMD", zeros(330), "cGljIDAyLmpwZw", zeros(800), "=="]
        for file in [gnu, posix] {
            let tar = try ZipReader(data: XCTUnwrap(Data(base64Encoded: file.joined())))
            XCTAssertEqual(tar.entries.map(\.name), ["Vol 1/" + String(repeating: "a", count: 120) + ".jpg", "Vol 1/02.jpg"])
            XCTAssertEqual(try tar.entries.map { String(data: try tar.contents(of: $0), encoding: .utf8) }, ["pic aa.jpg", "pic 02.jpg"])
        }
    }

    func testRejectsNonZip() {
        XCTAssertThrowsError(try ZipReader(data: Data("Rar!\u{1A}\u{07}".utf8) + Data(count: 100)))
        XCTAssertThrowsError(try ZipReader(data: Data("not a zip at all, sorry".utf8)))
    }
}

@MainActor
final class BackupTests: XCTestCase {
    func testAndroidUIDMatchesKotlin() {
        XCTAssertEqual(AndroidUID.generate(source: "MANGADEX", url: "a96676e5-8ae2-425e-b549-7f15dd34a6d8"), 1039699572406021132)
        XCTAssertEqual(AndroidUID.generate(source: "MANHUATOP", url: "/manga/solo-leveling/"), -8372703530915939465)
    }

    private func makeStores() -> (LibraryStore, ReadingProgressStore, BookmarksStore, SourceRegistry) {
        let suite = "backup-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (
            LibraryStore(filename: nil),
            ReadingProgressStore(defaults: defaults),
            BookmarksStore(store: JSONFileStore(filename: "bookmarks.json", directory: directory)),
            SourceRegistry(repositories: [BackupStubRepository()], defaults: defaults)
        )
    }

    func testRestoresAndroidBackup() async throws {
        let (library, progress, bookmarks, registry) = makeStores()
        registry.setEnabled(false, sourceID: "MANHUATOP")
        let zip = try ZipReader(data: Data(base64Encoded: BackupFixtures.androidBackup)!)
        let summary = try await BackupManager.shared.restore(zip: zip, library: library, progress: progress, bookmarks: bookmarks, registry: registry)

        XCTAssertTrue(summary.fromAndroid)
        XCTAssertEqual(summary.favourites, 1)
        XCTAssertEqual(summary.history, 1)
        XCTAssertEqual(summary.unmatched, 0)
        XCTAssertEqual(summary.sources, 1)
        XCTAssertTrue(registry.isEnabled("MANHUATOP"))

        let entry = try XCTUnwrap(library.entry(for: "MANHUATOP:/manga/solo-leveling/"))
        XCTAssertEqual(entry.manga.title, "Solo Leveling")
        XCTAssertEqual(entry.manga.status, "Completed")
        XCTAssertEqual(entry.manga.tags, ["Action"])
        let plan = try XCTUnwrap(library.categories.first { $0.title == "Plan to read" })
        XCTAssertEqual(entry.categoryIDs, [plan.id])

        let item = try XCTUnwrap(progress.progress(for: entry.id))
        XCTAssertEqual(item.chapterID, "/manga/solo-leveling/chapter-2/")
        XCTAssertEqual(item.pageIndex, 3)
        XCTAssertTrue(progress.isRead(chapterID: "/manga/solo-leveling/chapter-1/", mangaKey: entry.id))
        XCTAssertFalse(progress.isRead(chapterID: "/manga/solo-leveling/chapter-2/", mangaKey: entry.id))
    }

    func testAPlaceComesBackOnceTheSiteAnswers() async throws {
        let (library, progress, bookmarks, _) = makeStores()
        let noSites = SourceRegistry(repositories: [], defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let waiting = WaitingPlaces(filename: nil)
        let zip = try ZipReader(data: Data(base64Encoded: BackupFixtures.androidBackup)!)
        let summary = try await BackupManager.shared.restore(zip: zip, library: library, progress: progress, bookmarks: bookmarks, registry: noSites, waiting: waiting)
        let key = "MANHUATOP:/manga/solo-leveling/"
        XCTAssertEqual(summary.waiting, 1)
        XCTAssertEqual(summary.unmatched, 0)
        XCTAssertNil(progress.progress(for: key))

        let details = try await BackupStubRepository().mangaDetails(id: "/manga/solo-leveling/")
        waiting.settle(MangaDetails(manga: details.manga, chapters: []), key: key, progress: progress, bookmarks: bookmarks)
        XCTAssertNotNil(waiting.places[key], "An empty list says nothing")
        waiting.settle(details, key: key, progress: progress, bookmarks: bookmarks)
        XCTAssertEqual(progress.progress(for: key)?.chapterID, "/manga/solo-leveling/chapter-2/")
        XCTAssertEqual(progress.progress(for: key)?.pageIndex, 3)
        XCTAssertTrue(progress.isRead(chapterID: "/manga/solo-leveling/chapter-1/", mangaKey: key))
        XCTAssertTrue(waiting.places.isEmpty)
    }

    func testAWaitingPlaceMovesAlongToAnotherSite() {
        let (library, progress, _, _) = makeStores()
        let old = Manga(id: "/old", sourceID: "GONE", title: "Moon Ledger"), new = Manga(id: "/new", sourceID: "NEW", title: "Moon Ledger")
        library.add(old)
        var place = WaitingPlace(source: "GONE")
        place.take(AndroidBackup.History(mangaId: 1, createdAt: 1, updatedAt: 1_700_000_000_000, chapterId: 7, page: 9, scroll: 0,
                                         percent: 0.5, chapters: 4, manga: AndroidBackup.Manga(old)))
        XCTAssertEqual(place.read, 2)
        XCTAssertTrue(place.isChapterFinished)
        let waiting = WaitingPlaces(filename: nil)
        waiting.add([old.key: place])
        let chapters = (1...6).map { Chapter(id: "n\($0)", title: "", chapterNumber: "\($0)") }
        let moved = TitleMover.move(old, to: MangaDetails(manga: new, chapters: chapters), library: library, progress: progress,
                                    notes: NotesStore(filename: nil), looks: PersonalLooks(inMemory: true), waiting: waiting)
        XCTAssertEqual(moved?.id, "n2")
        XCTAssertEqual(progress.readChapters[new.key], ["n1", "n2"])
        XCTAssertTrue(waiting.places.isEmpty)
    }

    func testSitesWithOtherAddressesOnAndroid() {
        func id(_ source: String, _ url: String, _ number: Int64 = 1, _ page: String = "") -> String {
            AndroidAddresses.mangaID(source: source, url: url, androidID: number, publicURL: page)
        }
        XCTAssertEqual(id("HIVECOMIC", "/series/hero", 42), "42|hero")
        XCTAssertEqual(id("OMEGASCANS", "7", 1, "https://omegascans.org/series/hero"), "7|hero")
        XCTAssertEqual(id("REMANGA", "/manga/hero"), "hero")
        XCTAssertEqual(id("DANKE", "https://danke.moe/api/series/Hero"), "Hero")
        XCTAssertEqual(id("FMTEAM", "/api/comics/hero"), "/comics/hero")
        XCTAssertEqual(id("MANHUATOP", "/manga/hero/"), "/manga/hero/")
        // And back.
        for (source, mine) in [("HIVECOMIC", "42|hero"), ("OMEGASCANS", "7|hero"), ("REMANGA", "hero"), ("ASSORTEDSCANS", "hero"), ("DANKE", "Hero"),
                               ("FMTEAM", "/comics/hero"), ("MANHUATOP", "/manga/hero/")] {
            let page = URL(string: "https://danke.moe/series/hero")
            let android = AndroidAddresses.android(source: source, mangaID: mine)
            XCTAssertEqual(id(source, android.url, android.id, page?.absoluteString ?? ""), mine, source)
        }
    }

    func testChapterCodesOfOtherAddresses() {
        func has(_ source: String, _ chapter: String, _ code: Int64) -> Bool {
            AndroidAddresses.chapterCodes(source: source, chapterID: chapter, host: "danke.moe").contains(code)
        }
        XCTAssertTrue(has("REMANGA", "55", AndroidUID.generate(source: "REMANGA", number: 55)))
        XCTAssertTrue(has("WEBTOONS_EN", "/en/x/y/viewer?title_no=95&episode_no=3", AndroidUID.generate(source: "WEBTOONS_EN", url: "95-3")))
        XCTAssertTrue(has("FMTEAM", "/read/hero/it/ch/1", AndroidUID.generate(source: "FMTEAM", url: "/api/read/hero/it/ch/1")))
        XCTAssertTrue(has("DANKE", "Hero|12", AndroidUID.generate(source: "DANKE", url: "https://danke.moe/api/series/Hero/12")))
        XCTAssertTrue(has("BAOZIMH", "/c/1", AndroidUID.generate(source: "BAOZIMH", url: "https://danke.moe/c/1")))
    }

    func testChaptersReadFromAPercentage() {
        XCTAssertTrue(WaitingPlace.chaptersRead(percent: 0.55, of: 10) == (5, false))
        XCTAssertTrue(WaitingPlace.chaptersRead(percent: 1, of: 41) == (41, true))
        XCTAssertTrue(WaitingPlace.chaptersRead(percent: 0.02, of: 10) == (0, false))
        XCTAssertTrue(WaitingPlace.chaptersRead(percent: -1, of: 10) == (0, false))
        XCTAssertTrue(WaitingPlace.chaptersRead(percent: 0.5, of: nil) == (0, false))
    }

    func testAutomaticBackupsKeepTheNewest() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let backups = AutoBackup(defaults: UserDefaults(suiteName: UUID().uuidString)!, folder: folder)
        let today = Date()
        XCTAssertTrue(backups.isDue(now: today))
        for day in stride(from: 9.0, through: 0, by: -1) {
            try backups.save(Data("x".utf8), now: today.addingTimeInterval(-day * 86_400))
        }
        XCTAssertEqual(backups.files.count, AutoBackup.keptFiles)
        XCTAssertFalse(backups.isDue(now: today))
        XCTAssertTrue(backups.isDue(now: today.addingTimeInterval(86_400)))

        // Nothing to save: no new file, so old backups aren't pushed out.
        backups.files.forEach(backups.delete)
        let (library, progress, bookmarks, registry) = makeStores()
        backups.backUpIfDue(library: library, progress: progress, bookmarks: bookmarks, registry: registry)
        XCTAssertTrue(backups.files.isEmpty)
        library.add(Manga(id: "m", sourceID: "MANHUATOP", title: "M"))
        let first = backups.backUpIfDue(library: library, progress: progress, bookmarks: bookmarks, registry: registry)
        XCTAssertNil(backups.backUpIfDue(library: library, progress: progress, bookmarks: bookmarks, registry: registry), "One at a time")
        await first?.value
        XCTAssertEqual(backups.files.count, 1)
        XCTAssertNoThrow(try ZipReader(url: XCTUnwrap(backups.files.first).url))
    }

    func testTwoDevicesSyncThroughAFolder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func makeSync(_ name: String) throws -> FolderSync {
            let data = folder.appendingPathComponent("data-\(name)", isDirectory: true)
            try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
            let sync = FolderSync(defaults: UserDefaults(suiteName: UUID().uuidString)!, dataDirectory: data)
            sync.includeSettings = false
            sync.setFolder(folder)
            return sync
        }
        let phone = try makeSync("phone"), tablet = try makeSync("tablet"), mine = makeStores(), other = makeStores()
        func syncPhone() async { await phone.sync(library: mine.0, progress: mine.1, bookmarks: mine.2, registry: mine.3) }
        func syncTablet() async { await tablet.sync(library: other.0, progress: other.1, bookmarks: other.2, registry: other.3) }
        let one = Manga(id: "one", sourceID: "MANHUATOP", title: "One"), two = Manga(id: "two", sourceID: "MANHUATOP", title: "Two")

        mine.0.add(one)
        await syncPhone()
        await syncTablet()
        XCTAssertNil(phone.lastError)
        XCTAssertNotNil(other.0.entry(for: one.key))

        // Nothing new: the file stays as it is, so the other device doesn't read it again.
        await syncPhone()
        let file = folder.appendingPathComponent(phone.deviceFileName), old = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        func changed() throws -> Date? { try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date }
        await syncPhone()
        XCTAssertEqual(try changed(), old)

        // Added and removed while a sync is on its way: the one asked for after that takes both along.
        // Files keep whole seconds, and the removal has to come after the adding.
        try await Task.sleep(nanoseconds: 1_100_000_000)
        let first = Task { await syncPhone() }
        await Task.yield()
        mine.0.add(two)
        mine.0.remove(mangaKeys: [one.key])
        await syncPhone()
        await first.value
        XCTAssertNotEqual(try changed(), old)
        await syncTablet()
        XCTAssertNotNil(other.0.entry(for: two.key))
        XCTAssertNil(other.0.entry(for: one.key))
        XCTAssertNil(mine.0.entry(for: one.key))
    }

    func testANewDeviceTakesTheSettingsOfTheOthers() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = "kotatsu.theme.accent", stores = makeStores()
        func makeSync(_ name: String) throws -> (sync: FolderSync, defaults: UserDefaults) {
            let data = folder.appendingPathComponent("data-\(name)", isDirectory: true)
            try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
            let defaults = UserDefaults(suiteName: UUID().uuidString)!
            let sync = FolderSync(defaults: defaults, dataDirectory: data)
            sync.setFolder(folder)
            return (sync, defaults)
        }
        func run(_ sync: FolderSync) async { await sync.sync(library: stores.0, progress: stores.1, bookmarks: stores.2, registry: stores.3) }

        let old = try makeSync("old"), new = try makeSync("new")
        old.defaults.set("pink", forKey: key)
        await run(old.sync)
        new.defaults.set("blue", forKey: key)
        await run(new.sync)
        XCTAssertEqual(new.defaults.string(forKey: key), "pink", "A new device starts with the settings of the others")
        await run(old.sync)
        XCTAssertEqual(old.defaults.string(forKey: key), "pink")
        // From then on the newest change wins. The file keeps whole seconds.
        try await Task.sleep(nanoseconds: 1_100_000_000)
        new.defaults.set("green", forKey: key)
        await run(new.sync)
        await run(old.sync)
        XCTAssertEqual(old.defaults.string(forKey: key), "green")

        let waiting = folder.appendingPathComponent(".Kotatsu sync - A.bk.zip.icloud")
        XCTAssertEqual(FolderSync.realFile(waiting).lastPathComponent, "Kotatsu sync - A.bk.zip")
        XCTAssertEqual(FolderSync.realFile(folder).path, folder.path)
    }

    func testSyncLeavesOutAndRemovesWhatWasRemoved() async throws {
        let (library, progress, bookmarks, registry) = makeStores()
        let kept = Manga(id: "/manga/kept/", sourceID: "MANHUATOP", title: "Kept")
        let gone = Manga(id: "/manga/gone/", sourceID: "MANHUATOP", title: "Gone")
        let chapter = Chapter(id: "c1", title: "Chapter 1")
        for manga in [kept, gone] {
            library.add(manga)
            progress.save(manga: manga, chapter: chapter, pageIndex: 4, pageCount: 5)
            bookmarks.toggle(manga: manga, chapter: chapter, pageIndex: 1, imageURL: nil)
        }
        var removals = SyncRemovals()
        removals.finish(current: SyncRemovals.current(library: library, progress: progress, bookmarks: bookmarks))
        let remaining = removals.known.filter { !$0.contains("gone") }
        removals.update(current: remaining, now: Date().addingTimeInterval(60))

        // This device removed it: another device's file doesn't bring it back.
        let zip = try ZipReader(data: BackupManager.makeBackup(library: library, progress: progress, bookmarks: bookmarks, registry: registry, removals: removals))
        let (library2, progress2, bookmarks2, registry2) = makeStores()
        _ = try await BackupManager.shared.restore(zip: zip, library: library2, progress: progress2, bookmarks: bookmarks2, registry: registry2) { state in
            XCTAssertEqual(state.removed?.count, 4)
            removals.filter(&state)
        }
        XCTAssertEqual(library2.entries.map(\.id), [kept.key])
        XCTAssertEqual(progress2.entries.map(\.mangaKey), [kept.key])
        XCTAssertFalse(progress2.isRead(chapterID: "c1", mangaKey: gone.key))
        XCTAssertEqual(bookmarks2.bookmarks.map(\.manga.key), [kept.key])

        // Another device removed it: it goes away here too.
        removals.apply(library: library, progress: progress, bookmarks: bookmarks)
        XCTAssertEqual(SyncRemovals.current(library: library, progress: progress, bookmarks: bookmarks), remaining)
    }

    func testSyncKeepsUnreadMarksAndCategoryChanges() async throws {
        let (library, progress, bookmarks, registry) = makeStores()
        let (library2, progress2, bookmarks2, registry2) = makeStores()
        var removals = SyncRemovals(), removals2 = SyncRemovals()
        /// One sync of a device, as `FolderSync` does it, with what the other one wrote last.
        func sync(_ own: (LibraryStore, ReadingProgressStore, BookmarksStore, SourceRegistry), _ mine: inout SyncRemovals, from other: Data?) async throws -> Data {
            var state = mine
            state.update(current: SyncRemovals.current(library: own.0, progress: own.1, bookmarks: own.2))
            if let other {
                _ = try await BackupManager.shared.restore(zip: ZipReader(data: other), library: own.0, progress: own.1, bookmarks: own.2, registry: own.3) { incoming in
                    state.merge(removed: incoming.removed ?? [:], revived: incoming.revived ?? [:])
                    state.rename(own.0, like: incoming.categories)
                    state.filter(&incoming)
                }
            }
            state.apply(library: own.0, progress: own.1, bookmarks: own.2)
            state.finish(current: SyncRemovals.current(library: own.0, progress: own.1, bookmarks: own.2))
            mine = state
            return try BackupManager.makeBackup(library: own.0, progress: own.1, bookmarks: own.2, registry: own.3, removals: state)
        }
        let phone = (library, progress, bookmarks, registry), tablet = (library2, progress2, bookmarks2, registry2)
        let manga = Manga(id: "/manga/a/", sourceID: "MANHUATOP", title: "A")
        let later = library.createCategory(title: "Later"), dropped = library.createCategory(title: "Dropped")
        library.add(manga, to: [later.id, dropped.id])
        progress.setRead(true, chapterIDs: ["c1", "c2"], mangaKey: manga.key)
        var phoneFile = try await sync(phone, &removals, from: nil)
        var tabletFile = try await sync(tablet, &removals2, from: phoneFile)
        XCTAssertEqual(progress2.readChapters[manga.key], ["c1", "c2"])

        progress.setRead(false, chapterIDs: ["c2"], mangaKey: manga.key)
        library.assign(mangaKeys: [manga.key], to: later.id, exclusive: true)
        library.deleteCategory(dropped.id)
        library.renameCategory(later.id, to: "Weekend")
        phoneFile = try await sync(phone, &removals, from: tabletFile)
        XCTAssertEqual(progress.readChapters[manga.key], ["c1"], "The tablet's old file doesn't mark it as read again")
        XCTAssertEqual(library.categories.map(\.title), ["Reading", "Weekend"])
        XCTAssertEqual(library.entry(for: manga.key)?.categoryIDs, [later.id])

        tabletFile = try await sync(tablet, &removals2, from: phoneFile)
        XCTAssertEqual(progress2.readChapters[manga.key], ["c1"])
        XCTAssertEqual(library2.categories.map(\.title), ["Reading", "Weekend"])
        XCTAssertEqual(library2.entry(for: manga.key)?.categoryIDs, [later.id])

        // Read again on the tablet: that counts on the phone.
        progress2.setRead(true, chapterIDs: ["c2"], mangaKey: manga.key)
        tabletFile = try await sync(tablet, &removals2, from: phoneFile)
        XCTAssertEqual(progress2.readChapters[manga.key], ["c1", "c2"])
        _ = try await sync(phone, &removals, from: tabletFile)
        XCTAssertEqual(progress.readChapters[manga.key], ["c1", "c2"])
    }

    func testBackupRoundTripKeepsEverything() async throws {
        let (library, progress, bookmarks, registry) = makeStores()
        let manga = Manga(id: "/manga/solo-leveling/", sourceID: "MANHUATOP", title: "Solo Leveling", tags: ["Action"], status: "Ongoing")
        let chapter = Chapter(id: "/manga/solo-leveling/chapter-2/", title: "Chapter 2")
        let category = library.createCategory(title: "Favourites")
        library.add(manga, to: [category.id])
        progress.save(manga: manga, chapter: chapter, pageIndex: 1, pageCount: 5)
        bookmarks.toggle(manga: manga, chapter: chapter, pageIndex: 1, imageURL: nil)

        let data = try BackupManager.makeBackup(library: library, progress: progress, bookmarks: bookmarks, registry: registry)
        let zip = try ZipReader(data: data)
        for name in ["index", "categories", "favourites", "history", "bookmarks", "sources", IOSBackupState.entryName] {
            XCTAssertNotNil(zip.entry(named: name), name)
        }
        let history = AndroidBackup.decodeArray(AndroidBackup.History.self, from: try zip.contents(of: zip.entry(named: "history")!))
        XCTAssertEqual(history.first?.manga.id, -8372703530915939465)
        let favourites = AndroidBackup.decodeArray(AndroidBackup.Favourite.self, from: try zip.contents(of: zip.entry(named: "favourites")!))
        XCTAssertEqual(favourites.first?.manga.state, "ONGOING")
        let json = String(data: try zip.contents(of: zip.entry(named: "favourites")!), encoding: .utf8)!
        XCTAssertTrue(json.contains("\"manga_id\""))
        XCTAssertTrue(json.contains("\"public_url\""))

        let (library2, progress2, bookmarks2, registry2) = makeStores()
        let summary = try await BackupManager.shared.restore(zip: zip, library: library2, progress: progress2, bookmarks: bookmarks2, registry: registry2)
        XCTAssertFalse(summary.fromAndroid)
        XCTAssertEqual(summary.favourites, 1)
        XCTAssertEqual(library2.entry(for: manga.key)?.categoryIDs.count, 1)
        XCTAssertEqual(progress2.progress(for: manga.key)?.pageIndex, 1)
        XCTAssertEqual(bookmarks2.bookmarks.count, 1)

        // Restoring twice does not duplicate anything.
        let again = try await BackupManager.shared.restore(zip: zip, library: library2, progress: progress2, bookmarks: bookmarks2, registry: registry2)
        XCTAssertEqual(again.favourites, 0)
        XCTAssertEqual(again.bookmarks, 0)
        XCTAssertEqual(library2.entries.count, 1)
    }

    func testChapterURLCandidates() {
        let id = "https://example.com/manga/x/chapter-1/"
        XCTAssertTrue(BackupManager.candidateURLs(for: id).contains("/manga/x/chapter-1/"))
        XCTAssertTrue(BackupManager.candidateURLs(for: "/a/b/").contains("/a/b"))
    }
}

private struct BackupStubRepository: MangaRepository {
    let source = MangaSource(id: "MANHUATOP", name: "ManhuaTop stub", coverage: "Backup tests")

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [] }

    func mangaDetails(id: String) async throws -> MangaDetails {
        MangaDetails(
            manga: Manga(id: id, sourceID: "MANHUATOP", title: "Solo Leveling"),
            chapters: [
                Chapter(id: "/manga/solo-leveling/chapter-1/", title: "Chapter 1"),
                Chapter(id: "/manga/solo-leveling/chapter-2/", title: "Chapter 2"),
                Chapter(id: "/manga/solo-leveling/chapter-3/", title: "Chapter 3")
            ]
        )
    }

    func chapterPages(chapterID: String) async throws -> [Page] { [] }
}

enum BackupFixtures {
    /// A small Android backup made with deflate compression, like Android's ZipOutputStream,
    /// including one broken favourite that must be skipped.
    static let androidBackup = "UEsDBBQAAAAIADtng12O2OVFRwAAAFYAAAAFAAAAaW5kZXiLrlZKLCiIz0xRslJQyi9K18vOzyzJSCwqBTJKEkuKS5V0FMAqylKLijPz84DKDA2MjYGCyUWpiSWpKfGJJSAxcwMEqI0FAFBLAwQUAAAACAA7Z4NdW5A/A4UAAADkAAAACgAAAGNhdGVnb3JpZXOVzrEKwkAMBuBXOTJ3sIMU3LuKqOAgcsRLqEePO0gjUqTvbg4Exc1MyRcS/vMTAioPRWYfCTZu3TgIwmbkUQ3abvUpW05F1I8826qOGjWx9bBnpJgHMCtCLNW2/ak/HCupYBiNVO5cn9zKw8fsU7y+cWncb5Tujyjtd5Rdwuy0OLslWC4vUEsDBBQAAAAIADtng12R4vafDwEAAOsBAAAKAAAAZmF2b3VyaXRlc32QXU/CMBSG/8rSa2Cbc85xt/gRSBRNkCtCljJKN6k7S3uKIWT/3dNtUS+UXrXP+/Z8vOsz++C15Hm1Y1NvfBslV0kQxVGQhnEapdc38chjBUchQZ96U0LEgMb8IE70DJxBC7Lsco4EwiT4OSR29Ymf2aUeWKESJLMlKPCexFGoqpaMFKuV435Xxzckj9Ug+05v7FZVRT7YSsTGTH3nLi1HaCag5b9/NUfXhaYK6VWb/Sfd91wZ4baCo9CX6xaT96Yb0iAF4HyP88V8OXu4d5BbLEE7eldaCf06BqwuOutztpitsreXV4eRS0NwPaQU/o4kK7CC2rn6yBn/Bn9VazdtO6K4txoOoiYNtRXt5gtQSwMEFAAAAAgAO2eDXdX20W0jAQAAFgIAAAcAAABoaXN0b3J5fVDLTsMwEPyVyGeaR500TW8VD7USFKTCqaoik7pJwMSWvSlCVf6d3TSCHqA+eWfGs+PZHNmHaEqR1zs280ZTno7TkCc8zKIk41k8Sa48VlgpQO5yAaiJEGjN7gxIw99D6koYkPbkGPMwSjPO0zjlYcyn4wlJjCglkhyvrrBaKRxCv2ekLWQD/Uyr+3A4HdmlgFCDIkO21kp79/IgVd2UjJJa8mZB7xM4pEdqoAPiTfuq6iIfZBWAcbOA1FUrQBtf2/Lft1YAbcFU1Enj9p943wvlJLWgD9jBRd/CfzN9SAfYJunulqvlenF7Q6BoodKW0OuqLfXpO0632A+BD/PV4mX+/PhEMIjSIbgZWorOK5kXUOuGVO/yiwDxA/zl1m27bvsNUEsDBBQAAAAIADtng13FnL2JRwAAAFYAAAAHAAAAc291cmNlc4uuVirOLy1KTlWyUlDydfTzCHUM8Q9Q0lEACheVxGenVgIlDIDc0uLUlPjEEigvMSUFyM3Mg3JT8xKTclJTgLySotLU2lgAUEsBAhQDFAAAAAgAO2eDXY7Y5UVHAAAAVgAAAAUAAAAAAAAAAAAAAIABAAAAAGluZGV4UEsBAhQDFAAAAAgAO2eDXVuQPwOFAAAA5AAAAAoAAAAAAAAAAAAAAIABagAAAGNhdGVnb3JpZXNQSwECFAMUAAAACAA7Z4NdkeL2nw8BAADrAQAACgAAAAAAAAAAAAAAgAEXAQAAZmF2b3VyaXRlc1BLAQIUAxQAAAAIADtng13V9tFtIwEAABYCAAAHAAAAAAAAAAAAAACAAU4CAABoaXN0b3J5UEsBAhQDFAAAAAgAO2eDXcWcvYlHAAAAVgAAAAcAAAAAAAAAAAAAAIABlgMAAHNvdXJjZXNQSwUGAAAAAAUABQANAQAAAgQAAAAA"
}
