import Foundation
import SwiftSoup
import XCTest
@testable import Kotatsu

final class NewFeaturesTests: XCTestCase {
    // MARK: Updatable sources

    private func site(_ id: String, domain: String = "a.com") -> WordPressSite {
        WordPressSite(id: id, name: id, language: "en", domain: domain, engine: .madara)
    }

    func testSiteListSkipsUnknownEngines() {
        let json = """
        [{"id":"A","name":"A","language":"en","domain":"a.com","engine":"madara"},
         {"id":"B","name":"B","language":"en","domain":"b.com","engine":"some-future-engine"}]
        """
        let sites = SiteListUpdater.decodeSites(Data(json.utf8))
        XCTAssertEqual(sites?.map(\.id), ["A"])
        XCTAssertNil(SiteListUpdater.decodeSites(Data("not json".utf8)))
        XCTAssertEqual(SiteListUpdater.version(of: Data(json.utf8)), 0)
        XCTAssertEqual(SiteListUpdater.version(of: Data(#"[{"listVersion":7},{"id":"A"}]"#.utf8)), 7)
        XCTAssertGreaterThan(GeneratedSites.bundledVersion, 0)
        XCTAssertEqual(SiteListUpdater.workingIDs(in: Data(#"[{"listVersion":7,"working":["A","mangadex"]},{"id":"A"}]"#.utf8)), ["A", "mangadex"])
        XCTAssertGreaterThan(GeneratedSites.workingIDs.count, 50)
        // The mark must belong to a site the app has, or it helps nobody.
        XCTAssertTrue(GeneratedSites.workingIDs.isSubset(of: SourceCatalog.all().map(\.source.id)))
        let ids = SourceCatalog.all().map(\.source.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testSiteListMustLookComplete() {
        let ten = (0..<10).map { site("S\($0)") }
        XCTAssertTrue(SiteListUpdater.isAcceptable(ten, bundledCount: 12))
        XCTAssertFalse(SiteListUpdater.isAcceptable(Array(ten.prefix(3)), bundledCount: 12))
        XCTAssertFalse(SiteListUpdater.isAcceptable(ten + [site("S1")], bundledCount: 12))
    }

    func testSiteListSummary() {
        let old = [site("A"), site("B"), site("C")]
        let new = [site("A"), site("B", domain: "new-b.com"), site("D")]
        XCTAssertEqual(SiteListUpdater.summary(old: old, new: new), "Site list updated: 1 new site, 1 site fixed, 1 site retired.")
        XCTAssertEqual(SiteListUpdater.summary(old: old, new: old), "The site list is up to date.")
    }

    // MARK: Site health

    func testHealthClassification() {
        XCTAssertEqual(SourceHealthChecker.classify(seconds: 1, itemCount: 20, error: nil).0, .working)
        XCTAssertEqual(SourceHealthChecker.classify(seconds: 9, itemCount: 20, error: nil).0, .slow)
        XCTAssertEqual(SourceHealthChecker.classify(seconds: 1, itemCount: 0, error: nil).0, .broken)
        XCTAssertEqual(SourceHealthChecker.classify(seconds: 1, itemCount: 0, error: RepositoryError.decodingFailed).0, .broken)
        let check = RepositoryError.verificationRequired(source: "X", url: URL(string: "https://x.com")!)
        XCTAssertEqual(SourceHealthChecker.classify(seconds: 1, itemCount: 0, error: check).0, .needsVerification)
    }

    private struct AnsweringSite: MangaRepository {
        let source: MangaSource
        /// Nil for a site that takes forever.
        var answers: Bool?

        func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
            guard let answers else {
                try await Task.sleep(nanoseconds: 20_000_000_000)
                return []
            }
            guard answers else { throw RepositoryError.decodingFailed }
            return [Manga(id: "1", sourceID: source.id, title: "One")]
        }
        func mangaDetails(id: String) async throws -> MangaDetails { throw RepositoryError.decodingFailed }
        func chapterPages(chapterID: String) async throws -> [Page] { [] }
    }

    @MainActor
    func testStoppingASiteCheckOrBeingOfflineMarksNoSite() async throws {
        func sites(_ answers: [Bool?]) -> [MangaRepository] {
            answers.enumerated().map { AnsweringSite(source: MangaSource(id: "S\($0.offset)", name: "", coverage: ""), answers: $0.element) }
        }
        let checker = SourceHealthChecker(filename: nil)
        await checker.check(sites([true, false, false]))
        XCTAssertEqual(checker.results.mapValues(\.status), ["S0": .working, "S1": .broken, "S2": .broken])

        await checker.check(sites([false, false, false]))
        XCTAssertTrue(checker.wasOffline)
        XCTAssertEqual(checker.results["S0"]?.status, .working)

        let slow = sites([nil, nil])
        let check = Task { await checker.check(slow) }
        try await Task.sleep(nanoseconds: 300_000_000)
        check.cancel()
        await check.value
        XCTAssertEqual(checker.results["S0"]?.status, .working)
        XCTAssertFalse(checker.isChecking)
    }

    func testASilentSiteDoesNotHoldUpALongList() async {
        let site = AnsweringSite(source: MangaSource(id: "S", name: "", coverage: ""), answers: nil)
        let silent = SilentSites()
        let title = Manga(id: "", sourceID: "", title: "One")
        for _ in 0..<2 {
            XCTAssertFalse(silent.isSilent("S"))
            let found = await MoveTitlesViewModel.candidates(for: title, on: [site], silent: silent, timeout: 0.2)
            XCTAssertTrue(found.isEmpty)
        }
        XCTAssertTrue(silent.isSilent("S"))
        silent.note("S", answered: true)
        XCTAssertFalse(silent.isSilent("S"))
    }

    // MARK: Global search

    func testTitleNormalizing() {
        XCTAssertEqual(GlobalSearchViewModel.normalize("Solo Leveling!"), "sololeveling")
        XCTAssertEqual(GlobalSearchViewModel.normalize("Pokémon: Adventures"), "pokemonadventures")
        XCTAssertEqual(GlobalSearchViewModel.closeness("Solo Leveling", query: "solo leveling"), 3)
        XCTAssertEqual(GlobalSearchViewModel.closeness("Solo Leveling: Ragnarok", query: "solo leveling"), 2)
        XCTAssertEqual(GlobalSearchViewModel.closeness("Unrelated", query: "solo"), 0)
        XCTAssertEqual(GlobalSearchViewModel.closeness("Attack on Titan", query: "attack titan"), 1)
        XCTAssertEqual(GlobalSearchViewModel.closeness("Attack on Titan", query: "attack giant"), 0)
    }

    func testBestMatchesGroupTitlesAcrossSites() {
        let fast = MangaSource(id: "FAST", name: "Fast", coverage: "")
        let slow = MangaSource(id: "SLOW", name: "Slow", coverage: "")
        let results = [
            GlobalSearchViewModel.SourceResult(source: slow, items: [Manga(id: "1", sourceID: "SLOW", title: "Solo Leveling")], seconds: 5),
            GlobalSearchViewModel.SourceResult(source: fast, items: [
                Manga(id: "9", sourceID: "FAST", title: "solo leveling"),
                Manga(id: "8", sourceID: "FAST", title: "Another Solo Story")
            ], seconds: 1)
        ]
        let matches = GlobalSearchViewModel.groupMatches(results, query: "Solo Leveling", health: [:])
        XCTAssertEqual(matches.first?.hits.count, 2)
        XCTAssertEqual(matches.first?.best?.source.id, "FAST")

        let broken = SiteHealthResult(sourceID: "FAST", status: .broken, seconds: 1, message: nil, checkedAt: Date())
        let withHealth = GlobalSearchViewModel.groupMatches(results, query: "Solo Leveling", health: ["FAST": broken])
        XCTAssertEqual(withHealth.first?.best?.source.id, "SLOW")
    }

    func testSearchPutsClosestTitlesFirst() {
        let items = [
            Manga(id: "1", sourceID: "A", title: "Kingdom"),
            Manga(id: "2", sourceID: "A", title: "King Coin"),
            Manga(id: "3", sourceID: "A", title: "The King Coin Saga")
        ]
        let sorted = GlobalSearchViewModel.closestFirst(items, query: "king coin")
        XCTAssertEqual(sorted.map(\.id), ["2", "3", "1"])
    }

    func testSlowSiteIsSkippedAfterTimeout() async {
        let start = Date()
        do {
            _ = try await GlobalSearchViewModel.withTimeout(0.2) { () async throws -> Int in
                try await Task.sleep(nanoseconds: 5_000_000_000)
                return 1
            }
            XCTFail("Expected a timeout")
        } catch {
            XCTAssertTrue(error is GlobalSearchViewModel.SiteTimeout)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        let fast = try? await GlobalSearchViewModel.withTimeout(5) { () async throws -> Int in 7 }
        XCTAssertEqual(fast, 7)
    }

    // MARK: Settings sync

    func testSettingsSyncRoundTrip() throws {
        let suite = "kotatsu.tests.settings-sync"
        let mine = try XCTUnwrap(UserDefaults(suiteName: suite))
        mine.removePersistentDomain(forName: suite)
        defer { mine.removePersistentDomain(forName: suite) }

        mine.set("rightToLeft", forKey: "kotatsu.reader.mode.v1")
        mine.set("secret", forKey: "kotatsu.sync.folder-bookmark")
        let snapshot = SettingsSync.snapshot(mine)
        XCTAssertEqual(snapshot["kotatsu.reader.mode.v1"] as? String, "rightToLeft")
        XCTAssertNil(snapshot["kotatsu.sync.folder-bookmark"])

        let date = Date(timeIntervalSince1970: 1_000_000)
        let data = try XCTUnwrap(SettingsSync.encode(values: ["kotatsu.theme.accent": "pink"], changedAt: date))
        let decoded = try XCTUnwrap(SettingsSync.decode(data))
        XCTAssertEqual(decoded.changedAt, date)
        SettingsSync.apply(decoded.values, to: mine, changedAt: decoded.changedAt)
        XCTAssertEqual(mine.string(forKey: "kotatsu.theme.accent"), "pink")
        XCTAssertNil(mine.string(forKey: "kotatsu.reader.mode.v1"))
        XCTAssertEqual(mine.string(forKey: "kotatsu.sync.folder-bookmark"), "secret")
        XCTAssertEqual(SettingsSync.localChangeDate(mine), date)
    }

    // MARK: Shortcuts

    @MainActor
    func testNewChapterShortcutText() {
        let store = LibraryStore(filename: nil)
        for (id, title) in [("2", "Beta"), ("1", "alpha"), ("3", "Secret")] { store.add(Manga(id: id, sourceID: "s", title: title)) }
        let hidden = Set(store.entries.filter { $0.manga.title == "Secret" }.map(\.id))
        XCTAssertEqual(LibraryTitle.all(in: store, hidden: hidden, isLocked: false).map(\.name), ["alpha", "Beta"])
        XCTAssertTrue(LibraryTitle.all(in: store, hidden: hidden, isLocked: true).isEmpty)
        XCTAssertEqual(CheckForNewChaptersIntent.summary([], total: 0), "No new chapters.")
        XCTAssertEqual(CheckForNewChaptersIntent.summary([], total: 4), "No new chapters since the last check. You have 4 unread.")
        XCTAssertEqual(CheckForNewChaptersIntent.summary([2, 1], total: 3), "3 new chapters in 2 titles.")
        XCTAssertEqual(CheckForNewChaptersIntent.summary([1], total: 1), "1 new chapter in 1 title.")
    }
}

final class LongChapterListTests: XCTestCase {
    /// Prints how long a very long chapter list takes, to tell a slow app from a slow site.
    func testFourThousandChaptersAreRead() throws {
        let rows = (1...4000).map {
            #"<div x-data="{}"><a href="/chapters/ID\#($0)"><span class="flex"><span>Chapter \#($0)</span></span><time datetime="2026-12-01T10:00:00.000Z"></time></a></div>"#
        }.joined()
        let start = Date()
        let document = try SwiftSoup.parse("<html><body>\(rows)</body></html>", "https://weebcentral.com/series/A")
        let parsed = Date()
        let chapters = try WeebCentralRepository(policy: .all).parseChapters(document)
        print("LONG LIST: html \(parsed.timeIntervalSince(start)) s, chapters \(Date().timeIntervalSince(parsed)) s")
        XCTAssertEqual(chapters.count, 4000)
        XCTAssertNotNil(chapters.first?.publishedAt)
    }
}

@MainActor
final class AppUpdatesTests: XCTestCase {
    private func answer(ipa: String, mac: String) -> Data {
        Data(#"""
        {"body":"Latest iPhone build from x (abc1234), build 84. Install.\n\nWhat's new:\n- One thing\n- Another","assets":[{"name":"Kotatsu.ipa","updated_at":"\#(ipa)"},{"name":"Kotatsu-Mac.zip","updated_at":"\#(mac)"}]}
        """#.utf8)
    }

    func testReleaseIsRead() {
        let data = answer(ipa: "2026-12-25T00:24:20Z", mac: "2026-12-24T23:45:00Z")
        XCTAssertEqual(AppUpdates.parse(data, file: "Kotatsu.ipa"), AppUpdates.Release(build: 84, notes: ["One thing", "Another"]))
        XCTAssertNil(AppUpdates.parse(data, file: "Kotatsu-Mac.zip"), "The Mac file is still the old one")
        XCTAssertNil(AppUpdates.parse(data, file: "Kotatsu-Duo.ipa"), "There is no iPhone Duo file yet")
        XCTAssertEqual(AppUpdates.parse(answer(ipa: "2026-12-25T00:24:20Z", mac: "2026-12-25T00:34:54Z"), file: "Kotatsu-Mac.zip")?.build, 84)
    }

    func testOnlyNewerBuildsAreAnnouncedUntilHidden() throws {
        let suite = "app-updates-test"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(AppUpdates.Release(build: 84, notes: [])), forKey: "kotatsu.app-updates.latest")
        XCTAssertNil(AppUpdates(defaults: defaults, installedBuild: 84).announced)
        XCTAssertNil(AppUpdates(defaults: defaults, installedBuild: 2).announced, "Built in Xcode")
        let updates = AppUpdates(defaults: defaults, installedBuild: 80)
        XCTAssertEqual(updates.announced?.build, 84)
        updates.hide()
        XCTAssertNil(updates.announced)
        XCTAssertEqual(updates.newer?.build, 84, "Settings still offer it")
    }
}

final class SettingsSearchTests: XCTestCase {
    func testSettingsAreFoundByNameOnTheirPage() {
        XCTAssertEqual(SettingsPage.search("wi-fi").map(\.page), [.reader, .downloads])
        XCTAssertEqual(SettingsPage.search("crop").map(\.part), [.display])
        XCTAssertEqual(SettingsPage.search("volume buttons turn").map(\.part), [.taps])
        XCTAssertEqual(ReaderPart.allCases.filter { $0.matches(["webtoon", "gaps"]) }, [.webtoons])
        XCTAssertEqual(ReaderPart.allCases.filter { $0.matches([]) }, ReaderPart.allCases)
        let names = SettingsPage.reader.settings + ReaderPart.allCases.flatMap(\.settings)
        XCTAssertEqual(names.count, Set(names).count)
        XCTAssertEqual(SettingsPage.search("Dark").map(\.page), [.appearance, .reader])
        XCTAssertEqual(SettingsPage.search("restore tachi").map(\.page), [.sync])
        XCTAssertTrue(SettingsPage.search("  ").isEmpty)
        XCTAssertTrue(SettingsPage.search("zzz").isEmpty)
        XCTAssertTrue(SettingsPage.allCases.allSatisfy { !$0.settings.isEmpty })
    }
}
