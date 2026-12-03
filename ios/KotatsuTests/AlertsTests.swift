import Foundation
import XCTest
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
}
