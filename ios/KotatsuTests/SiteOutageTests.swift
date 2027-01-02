import Foundation
import XCTest
@testable import Kotatsu

@MainActor
final class SiteOutageTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "outage-\(UUID().uuidString)")! }

    private func entry(_ id: String, site: String) -> FavouriteEntry {
        let library = LibraryStore(filename: nil)
        let manga = Manga(id: id, sourceID: site, title: "The \(id) Hero", tags: ["Fantasy"], authors: ["Kim"])
        library.add(manga)
        return library.entry(for: manga.key)!
    }

    func testASiteCountsAsClosedAfterSeveralChecksOverSeveralDays() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let day = 86_400.0
        let store = SiteOutages(defaults: defaults())
        for _ in 0..<5 { store.record(answered: ["ok"], silent: ["gone"], now: start) }
        XCTAssertFalse(store.seemsClosed("gone", now: start), "Quick retries on one day aren't enough")
        XCTAssertTrue(store.seemsClosed("gone", now: start + 4 * day))
        XCTAssertFalse(store.seemsClosed("ok", now: start + 4 * day))

        store.record(answered: ["ok", "gone"], silent: [], now: start + 5 * day)
        XCTAssertFalse(store.seemsClosed("gone", now: start + 9 * day), "It answered again")
    }

    func testASiteThatFailedTheCheckOfEverySiteNeedsOnlyOneFailureHere() {
        let store = SiteOutages(defaults: defaults())
        XCTAssertFalse(store.seemsClosed("gone", knownDown: ["gone"]), "It may still work on this device")
        store.record(answered: ["ok"], silent: ["gone"])
        XCTAssertTrue(store.seemsClosed("gone", knownDown: ["gone"]))
        XCTAssertFalse(store.seemsClosed("gone"))
    }

    func testBeingOfflineDoesNotCount() {
        let store = SiteOutages(defaults: defaults())
        for _ in 0..<5 { store.record(answered: [], silent: ["a", "b"], now: .distantPast) }
        XCTAssertTrue(store.outages.isEmpty)
    }

    func testNoticesAndHiding() {
        let saved = defaults()
        let store = SiteOutages(defaults: saved)
        let start = Date(timeIntervalSince1970: 0)
        for _ in 0..<3 { store.record(answered: ["ok"], silent: ["gone"], now: start) }
        let entries = [entry("1", site: "gone"), entry("2", site: "gone"), entry("3", site: "ok"), entry("4", site: "removed")]
        XCTAssertEqual(store.notices(for: entries, knownSites: ["gone", "ok"]), [
            .init(sourceID: "gone", titles: 2, isMissing: false), .init(sourceID: "removed", titles: 1, isMissing: true)
        ])
        store.hide("gone", isMissing: false)
        store.hide("removed", isMissing: true)
        XCTAssertTrue(SiteOutages(defaults: saved).notices(for: entries, knownSites: ["gone", "ok"]).isEmpty)
    }

    func testLibrarySearchLooksBeyondTheTitle() {
        let item = entry("Lazy", site: "s")
        for query in ["lazy", "kim", "fantasy hero", "asura", "volume 3"] {
            XCTAssertTrue(item.matches(query, siteName: "Asura Scans", note: "Bought volume 3"), query)
        }
        XCTAssertFalse(item.matches("lazy romance", siteName: "Asura Scans", note: ""))
    }
}
