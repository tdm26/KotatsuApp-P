import XCTest
@testable import Kotatsu

@MainActor
final class PageListsTests: XCTestCase {
    private let manga = Manga(id: "m", sourceID: "s", title: "M")

    func testAChapterIsAskedForOnce() async throws {
        let site = CountingSite(), lists = PageLists()
        XCTAssertNotNil(lists.prepare(manga, chapterID: "a", from: site))
        XCTAssertNil(lists.prepare(manga, chapterID: "a", from: site))
        let pages = try await lists.pages(manga, chapterID: "a", from: site)
        XCTAssertEqual(pages.count, 1)
        _ = try await lists.pages(manga, chapterID: "a", from: site)
        let asked = await site.asked
        XCTAssertEqual(asked, ["a"])
    }

    func testOldListsAreAskedForAgain() async throws {
        let site = CountingSite(), lists = PageLists()
        _ = try await lists.pages(manga, chapterID: "a", from: site)
        _ = try await lists.pages(manga, chapterID: "a", from: site, now: Date().addingTimeInterval(PageLists.lifetime + 1))
        let asked = await site.asked
        XCTAssertEqual(asked, ["a", "a"])
    }

    func testAFailedTryIsNotKept() async throws {
        let site = CountingSite(failures: 1), lists = PageLists()
        lists.prepare(manga, chapterID: "a", from: site)
        let pages = try await lists.pages(manga, chapterID: "a", from: site)
        XCTAssertEqual(pages.count, 1)
        let asked = await site.asked
        XCTAssertEqual(asked, ["a", "a"])
    }

    func testFilesOnThePhoneAreReadAgain() async throws {
        let site = CountingSite(), lists = PageLists()
        let own = Manga(id: "m", sourceID: LocalRepository.source.id, title: "M")
        _ = try await lists.pages(own, chapterID: "a", from: site)
        _ = try await lists.pages(own, chapterID: "a", from: site)
        let asked = await site.asked
        XCTAssertEqual(asked, ["a", "a"])
    }

    func testPicturesOnTheScreenGoFirst() {
        XCTAssertEqual(ImageLoader.nextInLine(["a", "b", "c"], wanted: ["c"]), 2)
        XCTAssertEqual(ImageLoader.nextInLine(["a", "b", "c"], wanted: ["x"]), 0)
    }
}

private actor CountingSite: MangaRepository {
    nonisolated let source = MangaSource(id: "s", name: "S", coverage: "Tests")
    private(set) var asked: [String] = []
    private var failures: Int

    init(failures: Int = 0) { self.failures = failures }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [] }
    func mangaDetails(id: String) async throws -> MangaDetails { throw RepositoryError.invalidResponse }
    func chapterPages(chapterID: String) async throws -> [Page] {
        asked.append(chapterID)
        if failures > 0 {
            failures -= 1
            throw RepositoryError.invalidResponse
        }
        return [Page(index: 0, url: URL(string: "https://example.test/1.jpg")!)]
    }
}
