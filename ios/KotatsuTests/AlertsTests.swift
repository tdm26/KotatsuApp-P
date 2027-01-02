import Foundation
import XCTest
import SwiftUI
@testable import Kotatsu

@MainActor
final class ChapterAlertsTests: XCTestCase {
    func testNotificationTextAndDueTime() {
        XCTAssertEqual(ChapterAlerts.notificationText(title: "Solo Leveling", newChapters: 1), "1 new chapter of Solo Leveling")
        XCTAssertEqual(ChapterAlerts.notificationText(title: "Solo Leveling", newChapters: 3), "3 new chapters of Solo Leveling")

        let defaults = UserDefaults(suiteName: "alerts-\(UUID().uuidString)")!
        let alerts = ChapterAlerts(defaults: defaults)
        XCTAssertFalse(alerts.isEnabled)
        XCTAssertEqual(alerts.intervalHours, 6)
        XCTAssertTrue(alerts.isDue())
        defaults.set(Date().timeIntervalSince1970, forKey: "kotatsu.chapter-alerts.last-run")
        XCTAssertFalse(alerts.isDue())
        XCTAssertTrue(alerts.isDue(now: Date().addingTimeInterval(7 * 3600)))
    }

    func testApplyUpdateReturnsNewChapterCount() {
        let library = LibraryStore(filename: nil)
        let manga = Manga(id: "m1", title: "Alerts Fixture")
        library.add(manga, chapters: [Chapter(id: "c1", title: "1")])
        XCTAssertEqual(library.applyUpdate(mangaKey: manga.key, chapters: [Chapter(id: "c1", title: "1"), Chapter(id: "c2", title: "2"), Chapter(id: "c3", title: "3")]), 2)
        XCTAssertEqual(library.applyUpdate(mangaKey: manga.key, chapters: [Chapter(id: "c1", title: "1"), Chapter(id: "c2", title: "2"), Chapter(id: "c3", title: "3")]), 0)
        XCTAssertEqual(library.totalNewChapters, 2)
    }
}

@MainActor
final class AppLockTests: XCTestCase {
    func testLocksOnlyAfterGraceTime() {
        let now = Date()
        XCTAssertFalse(AppLock.shouldLock(backgroundedAt: nil, now: now, graceSeconds: 0))
        XCTAssertTrue(AppLock.shouldLock(backgroundedAt: now, now: now, graceSeconds: 0))
        XCTAssertFalse(AppLock.shouldLock(backgroundedAt: now.addingTimeInterval(-10), now: now, graceSeconds: 30))
        XCTAssertTrue(AppLock.shouldLock(backgroundedAt: now.addingTimeInterval(-31), now: now, graceSeconds: 30))
        XCTAssertEqual(AppLockSection.label(300), "After 5 minutes")

        let defaults = UserDefaults(suiteName: "lock-\(UUID().uuidString)")!
        let lock = AppLock(defaults: defaults)
        XCTAssertFalse(lock.isLocked)
        lock.didEnterBackground(now: now)
        lock.willEnterForeground(now: now.addingTimeInterval(100))
        XCTAssertFalse(lock.isLocked, "the lock is off, so nothing locks")
    }

    /// iOS goes from background to inactive to active, never straight to active.
    func testLocksAgainAfterTheAppWasLeft() {
        let now = Date()
        let lock = AppLock(defaults: UserDefaults(suiteName: "lock-\(UUID().uuidString)")!)
        lock.isEnabled = true
        lock.graceSeconds = 30
        lock.sceneChanged(to: .inactive, now: now)
        lock.sceneChanged(to: .background, now: now)
        lock.sceneChanged(to: .inactive, now: now.addingTimeInterval(10))
        lock.sceneChanged(to: .active, now: now.addingTimeInterval(10))
        XCTAssertFalse(lock.isLocked, "back within the time that was chosen")
        lock.sceneChanged(to: .inactive, now: now.addingTimeInterval(100))
        lock.sceneChanged(to: .active, now: now.addingTimeInterval(200))
        XCTAssertFalse(lock.isLocked, "only a glance at the notifications")
        lock.sceneChanged(to: .background, now: now.addingTimeInterval(300))
        lock.sceneChanged(to: .inactive, now: now.addingTimeInterval(340))
        XCTAssertTrue(lock.isLocked, "locked before anything can be seen")
        XCTAssertTrue(AppLock.shouldLock(backgroundedAt: now, now: now.addingTimeInterval(-5), graceSeconds: 30), "the clock was set back")
    }

    func testTheLockCoversEverythingElse() throws {
        let lock = AppLock(defaults: UserDefaults(suiteName: "lock-\(UUID().uuidString)")!)
        lock.isEnabled = true
        let cover = LockCover()
        cover.show(true, lock: lock)
        cover.show(true, lock: lock)
        let window = try XCTUnwrap(cover.windows.first)
        XCTAssertEqual(cover.windows.count, UIApplication.shared.connectedScenes.count)
        XCTAssertFalse(window.isHidden)
        XCTAssertGreaterThan(window.windowLevel, .alert)
        cover.show(false, lock: lock)
        XCTAssertTrue(window.isHidden)
        XCTAssertTrue(cover.windows.isEmpty)
    }
}

@MainActor
final class AlternativesTests: XCTestCase {
    func testTitleSimilarity() {
        XCTAssertEqual(AlternativesViewModel.similarity("Solo Leveling", "solo leveling"), 1)
        func result(_ site: String, _ score: Double, _ chapters: [String]?) -> AlternativesViewModel.Result {
            let list = chapters?.map { Chapter(id: $0, title: "", chapterNumber: $0) }
            return .init(manga: Manga(id: site, sourceID: site, title: "T"), sourceName: site, score: score, chapters: list.map(AlternativesViewModel.ChapterSummary.init))
        }
        let ranked = [result("a", 1, nil), result("b", 1, ["1", "2"]), result("c", 1, ["1", "10.5"]), result("d", 0.9, ["99"])].sorted(by: AlternativesViewModel.isBetter)
        XCTAssertEqual(ranked.map(\.sourceName), ["c", "b", "a", "d"])
        XCTAssertEqual(ranked[1].chapters?.text, "Up to chapter 2")
        XCTAssertEqual(AlternativesViewModel.similarity("Solo Leveling!", "Solo-Leveling"), 1)
        XCTAssertGreaterThanOrEqual(AlternativesViewModel.similarity("Solo Leveling", "Solo Leveling: Ragnarok"), 0.5)
        XCTAssertLessThan(AlternativesViewModel.similarity("Solo Leveling", "The Beginning After the End"), 0.5)
        XCTAssertEqual(AlternativesViewModel.similarity("Pokémon", "Pokemon"), 1)
    }

    func testMatchingChapterByNumber() {
        let old = Chapter(id: "a", title: "Chapter 12", chapterNumber: "12")
        let list = [Chapter(id: "x1", title: "Chapter 11"), Chapter(id: "x2", title: "Chapter 12"), Chapter(id: "x3", title: "Chapter 12.5")]
        XCTAssertEqual(AlternativesViewModel.matchingChapter(for: old, in: list)?.id, "x2")
    }

    func testReplaceKeepsCategories() {
        let library = LibraryStore(filename: nil)
        let category = library.createCategory(title: "Reading now")
        let old = Manga(id: "old", sourceID: "A", title: "T")
        library.add(old, to: [category.id])
        let new = Manga(id: "new", sourceID: "B", title: "T")
        library.replace(oldKey: old.key, with: new, chapters: [Chapter(id: "c", title: "1")])
        XCTAssertNil(library.entry(for: old.key))
        XCTAssertEqual(library.entry(for: new.key)?.categoryIDs, [category.id])
        XCTAssertEqual(library.entry(for: new.key)?.knownChapterIDs, ["c"])
    }
}

@MainActor
final class ReadingStatsTests: XCTestCase {
    func testRecordsTimeWithBreaksCapped() {
        let stats = ReadingStatsStore(store: nil)
        let manga = Manga(id: "m", sourceID: "S", title: "Stats Fixture", tags: ["Action", "Fantasy"])
        let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!
        stats.recordPage(manga: manga, now: start)
        stats.recordPage(manga: manga, now: start.addingTimeInterval(30))
        stats.recordPage(manga: manga, now: start.addingTimeInterval(30 + 3600)) // a long break counts as 2 minutes at most
        XCTAssertEqual(stats.records.count, 1)
        XCTAssertEqual(stats.records[0].pages, 3)
        XCTAssertEqual(stats.records[0].seconds, 30 + ReadingStatsStore.maxGap, accuracy: 0.001)
        stats.endSession()
        stats.recordPage(manga: manga, now: start.addingTimeInterval(7200))
        XCTAssertEqual(stats.totals(since: nil, now: start).seconds, 30 + ReadingStatsStore.maxGap, accuracy: 0.001)
        XCTAssertEqual(stats.topTitles().first?.title, "Stats Fixture")
        XCTAssertEqual(Set(stats.topTags(library: []).map(\.tag)), ["Action", "Fantasy"])
        XCTAssertEqual(stats.lastDays(7).count, 7)
    }

    func testDurationText() {
        XCTAssertEqual(ReadingStatsStore.durationText(0), "0 min")
        XCTAssertEqual(ReadingStatsStore.durationText(20), "<1 min")
        XCTAssertEqual(ReadingStatsStore.durationText(600), "10 min")
        XCTAssertEqual(ReadingStatsStore.durationText(3600 * 2 + 300), "2 h 5 min")
    }

    func testSuggestionsInterleaveSites() {
        func item(_ id: String, _ site: String) -> SuggestionsViewModel.Suggestion {
            .init(manga: Manga(id: id, sourceID: site, title: id), reason: "Action", sourceName: site)
        }
        let mixed = SuggestionsViewModel.interleave([item("a1", "A"), item("a2", "A"), item("b1", "B")])
        XCTAssertEqual(mixed.map(\.manga.id), ["a1", "b1", "a2"])
    }
}

@MainActor
final class AniListTests: XCTestCase {
    func testSignInURLsAndParsing() {
        let url = AniListBackend().authorizeURL(verifier: "x")!.absoluteString
        XCTAssertTrue(url.contains("client_id=9887"))
        XCTAssertTrue(url.contains("response_type=code"))
        XCTAssertEqual(Tracker.code(from: URL(string: "kotatsu://anilist-auth?code=abc123")!), "abc123")
        XCTAssertNil(Tracker.code(from: URL(string: "kotatsu://anilist-auth?error=denied")!))

        let media = AniListBackend.parseMedia([
            "id": 105398, "chapters": 201, "siteUrl": "https://anilist.co/manga/105398",
            "title": ["userPreferred": "Na Honjaman Level Up", "native": "나 혼자만 레벨업"] as [String: Any],
            "coverImage": ["medium": "https://example.test/c.jpg"] as [String: Any]
        ])
        XCTAssertEqual(media?.id, 105398)
        XCTAssertEqual(media?.chapters, 201)
        XCTAssertEqual(media?.nativeTitle, "나 혼자만 레벨업")
    }

    func testChapterProgress() {
        XCTAssertEqual(Tracker.chapterProgress(Chapter(id: "1", title: "Chapter 12.5")), 12)
        XCTAssertEqual(Tracker.chapterProgress(Chapter(id: "1", title: "x", chapterNumber: "7")), 7)
        XCTAssertNil(Tracker.chapterProgress(Chapter(id: "1", title: "Prologue")))
    }
}

final class LocalArchiveTests: XCTestCase {
    func testChapterFoldersAndPageOrder() {
        let names = ["ComicInfo.xml", "Vol 1/Chapter 2/01.jpg", "Vol 1/Chapter 10/01.jpg", "Vol 1/Chapter 2/10.jpg", "Vol 1/Chapter 2/2.jpg", "__MACOSX/._x.jpg"]
        XCTAssertEqual(LocalRepository.chapterFolders(names), ["Vol 1/Chapter 2/", "Vol 1/Chapter 10/"])
        XCTAssertEqual(LocalRepository.chapterFolders(["a.png", "b.png"]), [""])
        let entries = names.map { ZipEntry(name: $0, method: 0, compressedSize: 0, uncompressedSize: 0, localHeaderOffset: 0) }
        XCTAssertEqual(LocalRepository.pages(in: entries, folder: "Vol 1/Chapter 2/").map(\.name), ["Vol 1/Chapter 2/01.jpg", "Vol 1/Chapter 2/2.jpg", "Vol 1/Chapter 2/10.jpg"])
    }

    func testComicInfo() {
        let xml = "<ComicInfo><Series>Tom &amp; Jerry</Series><Summary>Cat and mouse.</Summary><Writer>A, B</Writer><Genre>Comedy, Kids</Genre></ComicInfo>"
        let manga = LocalRepository.applyComicInfo(xml, to: LocalRepository.makeManga(fileName: "tj.cbz"))
        XCTAssertEqual(manga.title, "Tom & Jerry")
        XCTAssertEqual(manga.authors, ["A", "B"])
        XCTAssertEqual(manga.tags, ["Comedy", "Kids"])
        XCTAssertEqual(manga.id, "tj.cbz")
        let issue = "<ComicInfo><Series>Saga</Series><Number>12</Number></ComicInfo>", file = LocalRepository.makeManga(fileName: "s.cbz")
        XCTAssertEqual(LocalRepository.applyComicInfo(issue, to: file, isOneIssue: true).title, "Saga 12")
        XCTAssertEqual(LocalRepository.applyComicInfo(issue, to: file).title, "Saga")
    }
}

final class WidgetAndThemeTests: XCTestCase {
    func testWidgetSnapshot() {
        let manga = Manga(id: "m", sourceID: "S", title: "Widget Fixture")
        let progress = (0..<6).map { index in
            ReadingProgress(manga: Manga(id: "m\(index)", sourceID: "S", title: "T\(index)"), chapter: Chapter(id: "c", title: "Chapter 1"), pageIndex: 1, pageCount: 4, updatedAt: Date())
        }
        let snapshot = WidgetBridge.snapshot(progress: progress, newChapters: 3)
        XCTAssertEqual(snapshot.recent.count, 4)
        XCTAssertEqual(snapshot.recent[0].progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(snapshot.newChapters, 3)
        XCTAssertEqual(manga.title, "Widget Fixture")
    }

    func testWidgetListsNewChaptersFirst() {
        let now = Date(), day = 86_400.0
        func entry(_ id: String, new: Int, last: Double) -> FavouriteEntry {
            var entry = FavouriteEntry(manga: Manga(id: id, sourceID: "S", title: id), categoryIDs: [], addedAt: now, knownChapterIDs: ["c"], newChapterCount: new)
            // Weekly, the last one `last` days ago.
            entry.releaseDates = (0..<6).map { now.addingTimeInterval(-(last + Double($0) * 7) * day) }
            return entry
        }
        let titles = WidgetBridge.titles(in: [entry("later", new: 0, last: 1), entry("older", new: 1, last: 4), entry("soon", new: 0, last: 5), entry("fresh", new: 3, last: 1),
                                              entry("weekAway", new: 0, last: 0)], now: now)
        XCTAssertEqual(titles.map(\.title).prefix(4), ["fresh", "older", "soon", "later"])
        XCTAssertEqual(titles[0].newChapters, 3)
        XCTAssertNil(titles[0].expected)
        XCTAssertNotNil(titles[2].expected)
        XCTAssertEqual(AppRoute(url: URL(string: "kotatsu://updates")!), .updates)
    }

    func testThemes() {
        XCTAssertNil(ThemeMode.system.colorScheme)
        XCTAssertEqual(ThemeMode.dark.colorScheme, .dark)
        XCTAssertEqual(AccentTheme.allCases.count, 13)
    }
}


@MainActor
final class MALKitsuTests: XCTestCase {
    func testMALParsingAndStatus() {
        let url = MALBackend().authorizeURL(verifier: "abc")!.absoluteString
        XCTAssertTrue(url.contains("code_challenge=abc"))
        XCTAssertTrue(url.contains("redirect_uri=kotatsu://mal-auth") || url.contains("redirect_uri=kotatsu:%2F%2Fmal-auth"))
        let media = MALBackend.parseNode(["id": 2, "title": "Berserk", "num_chapters": 0, "main_picture": ["medium": "https://cdn.myanimelist.net/b.jpg"] as [String: Any]])
        XCTAssertEqual(media?.id, 2)
        XCTAssertNil(media?.chapters, "0 means unknown on MAL")
        XCTAssertEqual(MALBackend.malStatus(.planning), "plan_to_read")
        XCTAssertEqual(MALBackend.trackStatus("on_hold"), .paused)
    }

    func testKitsuParsingAndStatus() {
        let media = KitsuBackend.parseManga(["id": "38", "attributes": ["canonicalTitle": "Berserk", "slug": "berserk", "chapterCount": 380,
                                                                        "posterImage": ["small": "https://media.kitsu.app/p.jpg"] as [String: Any]] as [String: Any]])
        XCTAssertEqual(media?.id, 38)
        XCTAssertEqual(media?.siteURL?.absoluteString, "https://kitsu.app/manga/berserk")
        XCTAssertEqual(KitsuBackend.kitsuStatus(.planning), "planned")
        XCTAssertEqual(KitsuBackend.trackStatus("current"), .current)
    }

    func testMangaUpdatesParsingAndLists() {
        let media = MangaUpdatesBackend.parseResult(["hit_title": "Only I Level Up", "record": [
            "series_id": 48_211_363_411, "title": "Solo Leveling &amp; More", "type": "Manhwa", "url": "https://www.mangaupdates.com/series/x",
            "image": ["url": ["thumb": "https://cdn.mangaupdates.com/t.jpg"] as [String: Any]] as [String: Any]] as [String: Any]])
        XCTAssertEqual(media?.id, 48_211_363_411)
        XCTAssertEqual(media?.title, "Solo Leveling & More")
        XCTAssertEqual(media?.otherTitles, ["Only I Level Up"])
        XCTAssertEqual(MangaUpdatesBackend.parseEntry(["list_id": 4, "status": ["chapter": 12] as [String: Any]]), .init(list: 4, chapter: 12))
        for status in TrackStatus.allCases where status != .repeating {
            XCTAssertEqual(MangaUpdatesBackend.trackStatus(list: MangaUpdatesBackend.list(for: status)), status)
        }
        XCTAssertNil(MangaUpdatesBackend.trackStatus(list: 101), "A list people made themselves")
    }

    func testPastedTrackerLinks() throws {
        func find(_ text: String, _ website: String = "anilist.co") throws -> String? {
            try TrackReference.find(in: text, website: website, name: "AniList")
        }
        XCTAssertEqual(try find(" https://anilist.co/manga/30002/Berserk/ "), "30002")
        XCTAssertEqual(try find("anilist.co/manga/30002"), "30002")
        XCTAssertEqual(try find("ID: 30002"), "30002")
        XCTAssertEqual(try find("https://www.mangaupdates.com/series/7g9jtbq/one-piece?x=1", "mangaupdates.com"), "7g9jtbq")
        XCTAssertEqual(try find("https://kitsu.io/manga/berserk", "kitsu.app"), "berserk")
        for words in ["Berserk", "Dr. Stone", "id:zero", "", "Re:Zero", "20th", "Mr.Osomatsu"] { XCTAssertNil(try find(words), words) }
        XCTAssertThrowsError(try find("https://myanimelist.net/manga/2"))
        XCTAssertThrowsError(try find("https://anilist.co/anime/1"))
        XCTAssertEqual(MangaUpdatesBackend.seriesID("55099564912"), 55_099_564_912)
        XCTAssertEqual(MangaUpdatesBackend.seriesID("pb8uwds"), Int("pb8uwds", radix: 36))
        XCTAssertNil(MangaUpdatesBackend.seriesID("one-piece"))
    }

    func testListsFromTrackers() throws {
        func json(_ text: String) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }
        let anilist = AniListBackend.parseList(try json("""
        {"MediaListCollection": {"lists": [
          {"entries": [{"id": 7, "status": "CURRENT", "progress": 12, "media": {"id": 1, "title": {"userPreferred": "A", "english": "The A"}}}]},
          {"entries": [{"id": 7, "status": "CURRENT", "progress": 12, "media": {"id": 1}}]}]}}
        """))
        XCTAssertEqual(anilist.map(\.progress), [12], "Once, also when it's in two lists")
        XCTAssertEqual(anilist.first.map { ImportListViewModel.names(of: $0.media) }, ["A", "The A"])
        let mal = MALBackend.parseList(try json(#"{"data": [{"node": {"id": 2, "title": "B"}, "list_status": {"status": "on_hold", "num_chapters_read": 3}}]}"#))
        XCTAssertEqual(mal.first?.status, .paused)
        XCTAssertEqual(mal.first?.progress, 3)
        let kitsu = KitsuBackend.parseList(try json("""
        {"data": [{"id": "9", "attributes": {"status": "completed", "progress": 5}, "relationships": {"manga": {"data": {"type": "manga", "id": "3"}}}}],
         "included": [{"id": "3", "type": "manga", "attributes": {"canonicalTitle": "C"}}]}
        """))
        XCTAssertEqual(kitsu.first?.entryID, 9)
        XCTAssertEqual(kitsu.first?.media.title, "C")

        let owned = FavouriteEntry(manga: Manga(id: "x", sourceID: "S", title: "A!"), categoryIDs: [], addedAt: Date(), knownChapterIDs: [], newChapterCount: 0, lastCheckedAt: nil)
        XCTAssertEqual(ImportListViewModel.missing(anilist + mal + kitsu, linked: [3], library: [owned]).map(\.media.title), ["B"])
    }

    func testAddingFromAListKeepsThePlace() {
        let library = LibraryStore(filename: nil)
        let progress = ReadingProgressStore(defaults: UserDefaults(suiteName: "import-\(UUID().uuidString)")!, key: "p")
        let manga = Manga(id: "m", sourceID: "S", title: "T")
        let chapters = ["1", "2", "2.5", "3"].map { Chapter(id: $0, title: "", chapterNumber: $0) }
        ImportListViewModel.add(MangaDetails(manga: manga, chapters: chapters), read: 2, library: library, progress: progress)
        XCTAssertTrue(library.isFavourite(manga))
        XCTAssertEqual(progress.progress(for: manga.key)?.chapterID, "2.5")
        XCTAssertEqual(progress.progress(for: manga.key)?.isChapterFinished, true)
        XCTAssertFalse(progress.isRead(chapterID: "3", mangaKey: manga.key))
    }

    func testBulkLinkingMatchesOtherNamesButNotNovels() {
        func media(_ id: Int, _ title: String, _ others: [String] = [], novel: Bool = false) -> TrackMedia {
            TrackMedia(id: id, title: title, nativeTitle: nil, coverURL: nil, siteURL: nil, chapters: nil, otherTitles: others, isNovel: novel)
        }
        let results = [
            media(1, "Solo Leveling", novel: true),
            media(2, "Solo Leveling: Ragnarok"),
            media(3, "Na Honjaman Level Up", ["Solo Leveling", "Only I Level Up"])
        ]
        XCTAssertEqual(LinkLibraryViewModel.bestMatch(for: "Solo Leveling", in: results)?.id, 3)
        XCTAssertNil(LinkLibraryViewModel.bestMatch(for: "Solo", in: results), "Only a sure match")

        let parsed = MALBackend.parseNode(["id": 5, "title": "Kimetsu no Yaiba", "media_type": "light_novel",
                                           "alternative_titles": ["en": "Demon Slayer", "synonyms": ["Blade of Demon Destruction"]] as [String: Any]])
        XCTAssertEqual(parsed?.otherTitles, ["Demon Slayer", "Blade of Demon Destruction"])
        XCTAssertEqual(parsed?.isNovel, true)
    }

    func testFinishedChaptersWaitAndLinksMove() async {
        let file = "tracking-test-\(UUID().uuidString).json"
        let link = TrackLink(mediaID: 1, entryID: 2, title: "T", coverURL: nil, siteURL: nil, status: .current, progress: 5, totalChapters: nil)
        JSONFileStore<[String: TrackLink]>(filename: file).save(["old": link])
        let tracker = Tracker(backend: OfflineBackend(), linksFile: file)
        XCTAssertEqual(tracker.links["old"]?.progress, 5)

        // Signed out, for example because the sign-in expired.
        await tracker.chapterFinished(mangaKey: "old", chapter: Chapter(id: "a", title: "Chapter 5"))
        XCTAssertTrue(tracker.pending.isEmpty, "Already counted")
        await tracker.chapterFinished(mangaKey: "old", chapter: Chapter(id: "b", title: "Chapter 7"))
        await tracker.chapterFinished(mangaKey: "old", chapter: Chapter(id: "c", title: "Chapter 6"))
        XCTAssertEqual(tracker.pending, ["old": 7])

        tracker.move(from: "old", to: "new")
        XCTAssertEqual(tracker.pending, ["new": 7])
        XCTAssertNil(tracker.links["old"])
        XCTAssertEqual(tracker.links["new"], link)
        tracker.unlink(mangaKey: "new")
        XCTAssertTrue(tracker.pending.isEmpty)
    }

    func testAFinishedChapterNeverLowersTheService() async {
        let file = "tracking-test-\(UUID().uuidString).json"
        let link = TrackLink(mediaID: 1, entryID: 2, title: "T", coverURL: nil, siteURL: nil, status: .current, progress: 5, totalChapters: nil)
        JSONFileStore<[String: TrackLink]>(filename: file).save(["m": link])
        let backend = ListBackend(entry: TrackSavedEntry(id: 2, progress: 20, status: .paused))
        // The Keychain isn't there on every test machine.
        let tracker = Tracker(backend: backend, linksFile: file, readKey: { $0 == "list-test.token" ? "t" : nil }, writeKey: { _, _ in })
        XCTAssertTrue(tracker.isSignedIn)

        await tracker.chapterFinished(mangaKey: "m", chapter: Chapter(id: "a", title: "Chapter 7"))
        var saves = await backend.saves
        XCTAssertEqual(saves, [], "Further on already")
        XCTAssertEqual(tracker.links["m"]?.progress, 20)
        XCTAssertEqual(tracker.links["m"]?.status, .paused)
        XCTAssertTrue(tracker.pending.isEmpty)

        await tracker.chapterFinished(mangaKey: "m", chapter: Chapter(id: "b", title: "Chapter 21"))
        saves = await backend.saves
        XCTAssertEqual(saves, [21])
        XCTAssertEqual(tracker.links["m"]?.status, .current)
    }

    func testScores() async throws {
        let file = "tracking-test-\(UUID().uuidString).json"
        // Links saved by older builds have no score.
        let link = TrackLink(mediaID: 1, entryID: 2, title: "T", coverURL: nil, siteURL: nil, status: .current, progress: 5, totalChapters: nil)
        JSONFileStore<[String: TrackLink]>(filename: file).save(["m": link])
        let backend = ListBackend(entry: TrackSavedEntry(id: 2, progress: 5, status: .current, score: 8.7))
        let tracker = Tracker(backend: backend, linksFile: file, readKey: { $0 == "list-test.token" ? "t" : nil }, writeKey: { _, _ in })
        XCTAssertNil(tracker.links["m"]?.score)
        await tracker.refresh(mangaKey: "m")
        XCTAssertEqual(tracker.links["m"]?.score, 8.7)
        let isSaved = await tracker.setScore(9, mangaKey: "m")
        XCTAssertTrue(isSaved)
        XCTAssertEqual(tracker.links["m"]?.score, 9)
        let sent = await backend.sentScores
        XCTAssertEqual(sent, [9])
        await tracker.update(mangaKey: "m", progress: 6)
        XCTAssertEqual(tracker.links["m"]?.score, 9, "progress leaves the score alone")

        let listed: [String: Any] = ["Media": ["mediaListEntry": ["id": 9, "status": "PAUSED", "progress": 12, "score": 85] as [String: Any]]]
        XCTAssertEqual(AniListBackend.parseCurrent(listed)?.score, 8.5)
        let kitsu = KitsuBackend.parseEntry(["data": [["id": "4", "attributes": ["progress": 3, "status": "current", "ratingTwenty": 17] as [String: Any]] as [String: Any]]])
        XCTAssertEqual(kitsu?.score, 8.5)
        XCTAssertEqual(Tracker.scoreText(8.5), 8.5.formatted())
        XCTAssertEqual(Tracker.scoreText(10), "10")
    }

    func testCurrentEntryOnAniList() {
        let listed: [String: Any] = ["Media": ["mediaListEntry": ["id": 9, "status": "PAUSED", "progress": 12] as [String: Any]]]
        XCTAssertEqual(AniListBackend.parseCurrent(listed)?.progress, 12)
        XCTAssertEqual(AniListBackend.parseCurrent(listed)?.status, .paused)
        XCTAssertNil(AniListBackend.parseCurrent(["Media": ["mediaListEntry": NSNull()]]))
    }

    func testPrivateEntries() async throws {
        let backend = ListBackend(entry: nil)
        let tracker = Tracker(backend: backend, linksFile: nil, readKey: { $0 == "list-test.token" ? "t" : nil }, writeKey: { _, _ in })
        let media = TrackMedia(id: 1, title: "T", nativeTitle: nil, coverURL: nil, siteURL: nil, chapters: nil)
        await tracker.link(mangaKey: "m", media: media, readChapters: 3, privately: true)
        var log = await backend.log
        XCTAssertEqual(log, ["private true", "save", "save"], "hidden before anything else is sent")
        XCTAssertEqual(tracker.links["m"]?.isPrivate, true)
        await tracker.update(mangaKey: "m", progress: 4)
        XCTAssertEqual(tracker.links["m"]?.isPrivate, true, "progress leaves it alone")
        await tracker.setPrivate(false, mangaKey: "m")
        XCTAssertEqual(tracker.links["m"]?.isPrivate, false)
        log = await backend.log
        XCTAssertEqual(log.last, "private false")

        let listed: [String: Any] = ["Media": ["mediaListEntry": ["id": 9, "progress": 1, "private": true] as [String: Any]]]
        XCTAssertEqual(AniListBackend.parseCurrent(listed)?.isPrivate, true)
        let kitsu: [String: Any] = ["data": ["id": "7", "attributes": ["progress": 1, "private": true] as [String: Any]] as [String: Any]]
        XCTAssertEqual(KitsuBackend.parseEntry(kitsu)?.isPrivate, true)
    }

    func testStatusAfterAFinishedChapter() {
        XCTAssertEqual(Tracker.status(after: 3, from: .planning, total: nil), .current)
        XCTAssertEqual(Tracker.status(after: 3, from: .paused, total: 0), .current)
        XCTAssertNil(Tracker.status(after: 3, from: .repeating, total: 10))
        XCTAssertNil(Tracker.status(after: 3, from: .dropped, total: 10))
        XCTAssertEqual(Tracker.status(after: 10, from: .current, total: 10), .completed)
    }

    func testAChapterLeftHalfwayKeepsItsPage() throws {
        let suite = "left-places-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ReadingProgressStore(defaults: defaults)
        let manga = Manga(id: "m", sourceID: "S", title: "M")
        let chapters = ["1", "2", "3"].map { Chapter(id: $0, title: "Chapter \($0)", chapterNumber: $0) }
        func left(_ id: String, in store: ReadingProgressStore) -> Int? { store.leftPlace(chapterID: id, mangaKey: manga.key)?.pageIndex }

        store.save(manga: manga, chapter: chapters[0], pageIndex: 4, pageCount: 9)
        store.setPageOffset(0.5, mangaKey: manga.key, chapterID: "1", pageIndex: 4)
        XCTAssertNil(left("1", in: store), "That's where the title is now")
        store.save(manga: manga, chapter: chapters[1], pageIndex: 0, pageCount: 9)
        XCTAssertEqual(left("1", in: store), 4)
        XCTAssertEqual(store.leftPlace(chapterID: "1", mangaKey: manga.key)?.pageOffset, 0.5)
        store.save(manga: manga, chapter: chapters[2], pageIndex: 3, pageCount: 9)
        XCTAssertNil(left("2", in: store), "Only looked at its first page")
        XCTAssertEqual(left("1", in: ReadingProgressStore(defaults: defaults)), 4, "Still there after a restart")

        store.save(manga: manga, chapter: chapters[0], pageIndex: 8, pageCount: 9)
        XCTAssertNil(left("1", in: store), "Finished")
        XCTAssertEqual(left("3", in: store), 3)
        store.setRead(true, chapterIDs: ["3"], mangaKey: manga.key)
        store.setRead(false, chapterIDs: ["3"], mangaKey: manga.key)
        XCTAssertNil(left("3", in: store))
        store.save(manga: manga, chapter: chapters[1], pageIndex: 2, pageCount: 9)
        store.save(manga: manga, chapter: chapters[2], pageIndex: 0, pageCount: 9)
        store.remove(mangaKey: manga.key)
        XCTAssertTrue(store.leftPlaces.isEmpty)
    }

    func testPlacesLeftHalfwaySync() throws {
        let suite = "left-sync-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let here = ReadingProgressStore(defaults: defaults, key: "here"), there = ReadingProgressStore(defaults: defaults, key: "there")
        let manga = Manga(id: "m", sourceID: "S", title: "M")
        let chapters = ["1", "2", "3"].map { Chapter(id: $0, title: "Chapter \($0)", chapterNumber: $0) }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func left(_ id: String, in store: ReadingProgressStore) -> Int? { store.leftPlace(chapterID: id, mangaKey: manga.key)?.pageIndex }
        func send(_ from: ReadingProgressStore, to other: ReadingProgressStore) {
            other.mergeBackup(progress: from.entries, readChapters: from.readChapters, unread: from.unreadMarks, left: from.leftPlaces)
        }

        here.save(manga: manga, chapter: chapters[0], pageIndex: 4, pageCount: 9, now: start)
        here.save(manga: manga, chapter: chapters[1], pageIndex: 5, pageCount: 9, now: start.addingTimeInterval(10))
        there.save(manga: manga, chapter: chapters[2], pageIndex: 2, pageCount: 9, now: start.addingTimeInterval(20))
        send(here, to: there)
        XCTAssertEqual(left("1", in: there), 4)
        XCTAssertEqual(left("2", in: there), 5, "The other device's own place, which is older than this one")
        XCTAssertNil(left("3", in: there), "That's where the title is now")
        send(there, to: here)
        XCTAssertEqual(left("2", in: here), 5, "Its place moved on to chapter 3")
        XCTAssertEqual(here.progress(for: manga.key)?.chapterID, "3")

        // Finished, or marked as unread, on one device: it doesn't come back from the other.
        there.save(manga: manga, chapter: chapters[0], pageIndex: 8, pageCount: 9, now: start.addingTimeInterval(30))
        there.setRead(true, chapterIDs: ["2"], mangaKey: manga.key)
        there.setRead(false, chapterIDs: ["2"], mangaKey: manga.key)
        send(here, to: there)
        XCTAssertNil(left("1", in: there))
        XCTAssertNil(left("2", in: there))
        send(there, to: here)
        XCTAssertNil(left("1", in: here))
        XCTAssertNil(left("2", in: here))
        XCTAssertEqual(left("3", in: here), 2)

        there.remove(mangaKey: manga.key)
        there.mergeBackup(progress: [], readChapters: [:], unread: [:], left: here.leftPlaces)
        XCTAssertTrue(there.leftPlaces.isEmpty, "Not without its title")
    }

    func testReadMarksFromAService() throws {
        let suite = "AlertsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ReadingProgressStore(defaults: defaults)
        let manga = Manga(id: "m", sourceID: "S", title: "M")
        let chapters = ["1", "2", "2.5", "3", "4"].map { Chapter(id: $0, title: "Chapter \($0)", chapterNumber: $0) }
        store.save(manga: manga, chapter: chapters[0], pageIndex: 2, pageCount: 9)
        store.markRead(upTo: 2, of: manga, chapters: chapters)
        XCTAssertEqual(store.readChapters[manga.key], ["1", "2", "2.5"])
        XCTAssertEqual(store.progress(for: manga.key)?.chapterID, "2.5")
        // A place further on stays.
        store.save(manga: manga, chapter: chapters[4], pageIndex: 1, pageCount: 9)
        store.markRead(upTo: 3, of: manga, chapters: chapters)
        XCTAssertEqual(store.readChapters[manga.key], ["1", "2", "2.5", "3"])
        XCTAssertEqual(store.progress(for: manga.key)?.chapterID, "4")
    }

    func testOnlyLostConnectionsCountAsTemporary() {
        XCTAssertTrue(TrackerError.isTemporary(URLError(.timedOut)))
        XCTAssertTrue(TrackerError.isTemporary(TrackerError.refused("Kitsu", 503, "")))
        XCTAssertFalse(TrackerError.isTemporary(TrackerError.refused("Kitsu", 404, "Not found")))
        XCTAssertFalse(TrackerError.isTemporary(TrackerUnauthorized()))
        XCTAssertEqual(TrackerError.refused("Kitsu", 422, "Too high").errorDescription, "Kitsu: Too high")
    }

    func testFormEncodingKeepsPlus() {
        XCTAssertEqual(String(data: TrackerHTTP.form([("password", "a+b c&d")]), encoding: .utf8), "password=a%2Bb%20c%26d")
        XCTAssertEqual(Tracker.makeVerifier().count, 96)
    }
}

final class ReaderExtrasTests: XCTestCase {
    func testTapZones() {
        XCTAssertEqual(TapZones.sides.action(at: CGPoint(x: 0.1, y: 0.5)), .previous)
        XCTAssertEqual(TapZones.sides.action(at: CGPoint(x: 0.9, y: 0.1)), .next)
        XCTAssertEqual(TapZones.sides.action(at: CGPoint(x: 0.5, y: 0.5)), .menu)
        XCTAssertEqual(TapZones.sides.action(at: CGPoint(x: 0.1, y: 0.5), rightToLeft: true), .next)
        XCTAssertEqual(TapZones.topBottom.action(at: CGPoint(x: 0.5, y: 0.95)), .next)
        XCTAssertEqual(TapZones.lShaped.action(at: CGPoint(x: 1.0, y: 1.0)), .next)
    }

    func testSharpenKeepsSize() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30))
        let image = renderer.image { context in
            UIColor.gray.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
            UIColor.black.setFill(); context.fill(CGRect(x: 5, y: 5, width: 10, height: 10))
        }
        let sharpened = PageSharpener.sharpen(image, amount: 0.75)
        XCTAssertEqual(sharpened.size, image.size)
        XCTAssertTrue(PageSharpener.sharpen(image, amount: 0) === image)
    }
}

final class SmartDownloadsTests: XCTestCase {
    func testAutoDownloadRules() {
        XCTAssertFalse(SmartDownloads.shouldAutoDownload(enabled: false, wifiOnly: false, onWiFi: true))
        XCTAssertTrue(SmartDownloads.shouldAutoDownload(enabled: true, wifiOnly: true, onWiFi: true))
        XCTAssertFalse(SmartDownloads.shouldAutoDownload(enabled: true, wifiOnly: true, onWiFi: false))
        XCTAssertTrue(SmartDownloads.shouldAutoDownload(enabled: true, wifiOnly: false, onWiFi: false))
    }
}

final class SpreadTests: XCTestCase {
    func testSpreads() {
        XCTAssertEqual(PageSpreads.make(count: 0), [])
        XCTAssertEqual(PageSpreads.make(count: 1), [[0]])
        XCTAssertEqual(PageSpreads.make(count: 6), [[0], [1, 2], [3, 4], [5]])
        XCTAssertEqual(PageSpreads.make(count: 4, coverAlone: false), [[0, 1], [2, 3]])
        XCTAssertEqual(PageSpreads.spread(containing: 4, in: PageSpreads.make(count: 6)), [3, 4])
        XCTAssertEqual(PageSpreads.make(count: 8, wide: [2, 5]), [[0], [1], [2], [3, 4], [5], [6, 7]])
        XCTAssertTrue(DoublePageMode.landscape.isActive(size: CGSize(width: 1180, height: 820)))
        XCTAssertFalse(DoublePageMode.landscape.isActive(size: CGSize(width: 390, height: 844)))
        XCTAssertFalse(DoublePageMode.off.isActive(size: CGSize(width: 1180, height: 820)))
    }
}

final class FolderSyncTests: XCTestCase {
    func testOtherDeviceFiles() {
        XCTAssertTrue(FolderSync.isOtherDeviceFile("Kotatsu sync - ABCD1234.bk.zip", mine: "Kotatsu sync - 11112222.bk.zip"))
        XCTAssertFalse(FolderSync.isOtherDeviceFile("Kotatsu sync - 11112222.bk.zip", mine: "Kotatsu sync - 11112222.bk.zip"))
        XCTAssertFalse(FolderSync.isOtherDeviceFile("notes.txt", mine: "Kotatsu sync - 11112222.bk.zip"))
    }

    private func day(_ number: Double) -> Date { Date(timeIntervalSince1970: number * 86_400) }

    func testRemovedTitlesStayRemoved() {
        var phone = SyncRemovals()
        phone.finish(current: ["library|a", "library|b", "history|a"])
        phone.update(current: ["library|b"], now: day(10))
        XCTAssertTrue(phone.isRemoved(.library, "a", date: day(1)))
        XCTAssertTrue(phone.isRemoved(.history, "a", date: day(9)))
        XCTAssertFalse(phone.isRemoved(.history, "a", date: day(11)), "Read again on another device later")
        XCTAssertFalse(phone.isRemoved(.library, "b", date: day(1)))

        // The other device learns about it, and adding the title again anywhere wins.
        var tablet = SyncRemovals()
        tablet.merge(removed: phone.removed, revived: phone.revived)
        XCTAssertTrue(tablet.isRemoved(.library, "a", date: day(1)))
        phone.update(current: ["library|a", "library|b"], now: day(12))
        tablet.merge(removed: phone.removed, revived: phone.revived)
        XCTAssertFalse(tablet.isRemoved(.library, "a", date: day(1)), "Back with its old date, like after moving there and back")
    }

    func testALostLibraryDoesNotEmptyOtherDevices() {
        var removals = SyncRemovals()
        removals.finish(current: ["library|a", "library|b", "library|c", "history|a"])
        removals.update(current: [], now: day(10))
        XCTAssertFalse(removals.isRemoved(.library, "a"))
        XCTAssertTrue(removals.isRemoved(.history, "a"), "Clearing the history is a normal thing to do")
    }

    @MainActor
    func testWaitingDownloadsAreKept() {
        let folder = FileManager.default.temporaryDirectory
        let file = JSONFileStore<[SmartDownloads.Waiting]>(filename: UUID().uuidString + ".json", directory: folder)
        defer { try? FileManager.default.removeItem(at: file.url) }
        file.save([.init(manga: Manga(id: "m", sourceID: "S", title: "M"), chapters: [Chapter(id: "c", title: "C")])])
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        XCTAssertEqual(SmartDownloads(defaults: defaults, waitingFile: file).waiting.first?.chapters.map(\.id), ["c"])
    }
}

/// A tracking service whose list was changed somewhere else.
private actor ListBackend: TrackerBackend {
    nonisolated let id = "list-test"
    nonisolated let name = "List"
    nonisolated let signIn = TrackerSignIn.password
    private(set) var entry: TrackSavedEntry?
    private(set) var saves: [Int?] = []
    private(set) var sentScores: [Double] = []
    nonisolated var scores: [Double] { [9, 10] }
    nonisolated var canHide: Bool { true }
    private(set) var log: [String] = []

    func setPrivate(_ isPrivate: Bool, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws { log.append("private \(isPrivate)") }

    func setScore(_ score: Double, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws { sentScores.append(score) }

    init(entry: TrackSavedEntry?) { self.entry = entry }

    func userName(token: String, session: URLSession) async throws -> String { "me" }
    func passwordSignIn(user: String, password: String, session: URLSession) async throws -> TrackTokens { TrackTokens(access: "t", refresh: nil) }
    func search(_ query: String, token: String, session: URLSession) async throws -> [TrackMedia] { [] }
    func current(mediaID: Int, token: String, session: URLSession) async throws -> TrackSavedEntry? { entry }
    func save(mediaID: Int, entryID: Int?, progress: Int?, status: TrackStatus?, token: String, session: URLSession) async throws -> TrackSavedEntry {
        saves.append(progress)
        log.append("save")
        let saved = TrackSavedEntry(id: 2, progress: progress ?? entry?.progress ?? 0, status: status ?? entry?.status)
        entry = saved
        return saved
    }
}

/// A tracking service that never answers.
private struct OfflineBackend: TrackerBackend {
    let id = "offline-test"
    let name = "Offline"
    let signIn = TrackerSignIn.password
    func userName(token: String, session: URLSession) async throws -> String { throw URLError(.notConnectedToInternet) }
    func search(_ query: String, token: String, session: URLSession) async throws -> [TrackMedia] { throw URLError(.notConnectedToInternet) }
    func current(mediaID: Int, token: String, session: URLSession) async throws -> TrackSavedEntry? { throw URLError(.notConnectedToInternet) }
    func save(mediaID: Int, entryID: Int?, progress: Int?, status: TrackStatus?, token: String, session: URLSession) async throws -> TrackSavedEntry {
        throw URLError(.notConnectedToInternet)
    }
}
