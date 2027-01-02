import Foundation
import XCTest
@testable import Kotatsu

@MainActor
final class ReleaseForecastTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Noon on a day counted from a fixed start.
    private func day(_ number: Double) -> Date { Date(timeIntervalSince1970: 1_767_225_600 + (number + 0.5) * 86_400) }

    private func forecast(_ days: [Double], now: Double) -> ReleaseForecast? {
        ReleaseForecast.make(from: days.map(day), now: day(now), calendar: calendar)
    }

    func testWeeklySeries() throws {
        let result = try XCTUnwrap(forecast([0, 7, 14, 21, 28], now: 30))
        XCTAssertEqual(result.interval, 7)
        XCTAssertEqual(result.expected, calendar.startOfDay(for: day(35)))
        XCTAssertEqual(result.intervalText, "Usually weekly")
        XCTAssertEqual(result.dayText(now: day(35), calendar: calendar), "Today")
        XCTAssertEqual(result.dayText(now: day(34), calendar: calendar), "Tomorrow")
        XCTAssertEqual(result.dayText(now: day(37), calendar: calendar), "Any day now")
    }

    func testOneSkippedWeekAndDoubleReleasesDoNotMatter() {
        XCTAssertEqual(forecast([0, 7, 7, 21, 28, 35], now: 36)?.interval, 7)
    }

    func testNoGuessWithoutAPattern() {
        XCTAssertNil(forecast([0, 7, 14], now: 15), "Too few releases")
        XCTAssertNil(forecast([0, 1, 20, 23, 60], now: 61), "Too irregular")
        XCTAssertNil(forecast([0, 7, 14, 21, 28], now: 60), "On a break")
        XCTAssertNil(forecast([0, 90, 180, 270, 360], now: 361), "Too rare to guess a day")
    }

    func testFinishedTitlesAreLeftOut() {
        let library = LibraryStore(filename: nil)
        let now = Date()
        let chapters = (0..<6).map { (index: Int) in
            Chapter(id: "\(index)", title: "", chapterNumber: "\(index)", publishedAt: now.addingTimeInterval(Double(index - 6) * 7 * 86_400))
        }
        let ongoing = Manga(id: "a", title: "A", status: "ongoing"), finished = Manga(id: "b", title: "B", status: "completed")
        library.add(ongoing, chapters: chapters)
        library.add(finished, chapters: chapters)
        XCTAssertEqual(library.entry(for: ongoing.key)?.forecast()?.interval, 7)
        XCTAssertNil(library.entry(for: finished.key)?.forecast())
    }

    func testOnlyTitlesExpectedLaterCanWait() {
        let library = LibraryStore(filename: nil)
        let now = Date()
        func weekly(_ id: String, lastDaysAgo: Double) -> Manga {
            let manga = Manga(id: id, title: id, status: "ongoing")
            library.add(manga, chapters: (0..<6).map { (index: Int) in
                Chapter(id: "\(index)", title: "", chapterNumber: "\(index)", publishedAt: now.addingTimeInterval((Double(index - 5) * 7 - lastDaysAgo) * 86_400))
            })
            return manga
        }
        let early = weekly("early", lastDaysAgo: 1), due = weekly("due", lastDaysAgo: 7)
        let unknown = Manga(id: "unknown", title: "unknown")
        library.add(unknown)
        XCTAssertEqual(library.entry(for: early.key)?.canWait(now: now), true)
        XCTAssertEqual(library.entry(for: early.key)?.canWait(now: now.addingTimeInterval(3.1 * 86_400)), false, "Not checked for three days")
        XCTAssertEqual(library.entry(for: due.key)?.canWait(now: now), false)
        XCTAssertEqual(library.entry(for: unknown.key)?.canWait(now: now), false)
    }

    func testKeysFollowTheReadingDirection() {
        XCTAssertEqual(ReaderKeyAction.right.movement(in: .leftToRight), .page(forward: true))
        XCTAssertEqual(ReaderKeyAction.right.movement(in: .rightToLeft), .page(forward: false))
        XCTAssertEqual(ReaderKeyAction.left.movement(in: .rightToLeft), .page(forward: true))
        XCTAssertEqual(ReaderKeyAction.space.movement(in: .vertical), .page(forward: true))
        XCTAssertEqual(ReaderKeyAction.down.movement(in: .webtoon), .scroll(0.35))
        XCTAssertNil(ReaderKeyAction.close.movement(in: .webtoon))
    }
}
