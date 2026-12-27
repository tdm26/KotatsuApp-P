import XCTest
@testable import Kotatsu

@MainActor
final class LookBackTests: XCTestCase {
    private let manga = Manga(id: "m", title: "M")
    private let chapters = (1...3).map { Chapter(id: "c\($0)", title: "", chapterNumber: "\($0)") }

    private func parts(chapter: Int, page: Int, of count: Int, failing: String? = nil) async throws -> [String] {
        let progress = ReadingProgress(manga: manga, chapter: chapters[chapter], pageIndex: page, pageCount: count, updatedAt: Date())
        let parts = try await LookBack.load(progress: progress, chapters: chapters) { chapter in
            if chapter.id == failing { throw RepositoryError.unavailable("No") }
            return (0..<count).map { Page(index: $0, url: URL(string: "https://a.test/\($0)")!) }
        }
        return parts.map { part in "\(part.chapter.id): \(part.pages.map { String($0.index) }.joined(separator: " "))" }
    }

    func testShowsOnlyPagesBeforeThePlace() async throws {
        let middle = try await parts(chapter: 1, page: 10, of: 20)
        XCTAssertEqual(middle, ["c2: 2 3 4 5 6 7 8 9"])
        let start = try await parts(chapter: 1, page: 2, of: 20)
        XCTAssertEqual(start, ["c1: 14 15 16 17 18 19", "c2: 0 1"])
        let finished = try await parts(chapter: 1, page: 9, of: 10)
        XCTAssertEqual(finished, ["c2: 2 3 4 5 6 7 8 9"])
        let first = try await parts(chapter: 0, page: 0, of: 20)
        XCTAssertEqual(first, [])
        let half = try await parts(chapter: 1, page: 2, of: 20, failing: "c1")
        XCTAssertEqual(half, ["c2: 0 1"])
    }

    func testIsOfferedAfterALongBreak() {
        let progress = ReadingProgress(manga: manga, chapter: chapters[0], pageIndex: 1, pageCount: 5, updatedAt: Date())
        XCTAssertFalse(LookBack.isOffered(progress))
        XCTAssertTrue(LookBack.isOffered(progress, now: Date().addingTimeInterval(15 * 86_400)))
    }

    func testTheSpreadsheetKeepsTitlesAsText() {
        let row = LibraryList.Row(manga: Manga(id: "1", title: "=Love, \"Again\""), site: "MangaDex", lastChapter: "Chapter 3", unread: 2,
                                  stars: 0, addedAt: Date(timeIntervalSince1970: 0))
        let lines = LibraryList.csv([row]).components(separatedBy: "\r\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[1].hasPrefix("\"'=Love, \"\"Again\"\"\",,MangaDex,"), lines[1])
        XCTAssertTrue(lines[1].contains(",Chapter 3,2,,1970-01-01,"), lines[1])
    }
}
