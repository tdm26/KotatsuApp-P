import XCTest
@testable import Kotatsu

private struct FakeSite: MangaRepository {
    let id: String
    var chapters: [Chapter] = []
    var fails = false

    var source: MangaSource { MangaSource(id: id, name: "Site \(id)", language: "en", coverage: "") }
    var sortOrders: [MangaSortOrder] { [.popular] }
    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [] }
    func mangaDetails(id: String) async throws -> MangaDetails {
        if fails { throw RepositoryError.unavailable("Down") }
        return MangaDetails(manga: Manga(id: id, sourceID: source.id, title: "T"), chapters: chapters)
    }
    func chapterPages(chapterID: String) async throws -> [Page] {
        [Page(index: 0, url: URL(string: "https://\(id.lowercased()).example/\(chapterID)")!)]
    }
}

@MainActor
final class ChapterFillsTests: XCTestCase {
    private func chapter(_ id: String, _ number: String?) -> Chapter { Chapter(id: id, title: "", chapterNumber: number) }

    func testMissingChapters() {
        let own = [chapter("1", "1"), chapter("3", "3.1"), chapter("3b", "3.2"), chapter("5", "5")]
        let other = [chapter("a", "1"), chapter("b", "2"), chapter("b2", "2"), chapter("c", "3"), chapter("e", "5.1"), chapter("f", "5.5"), chapter("g", nil), chapter("h", "6")]
        XCTAssertEqual(ChapterFills.missing(from: own, in: other).map(\.id), ["b", "f", "h"])
        XCTAssertTrue(ChapterFills.missing(from: [chapter("x", nil)], in: other).isEmpty, "Without numbers there's no telling")
    }

    func testChaptersFromAnotherSiteOpenThere() async throws {
        let other = FakeSite(id: "B", chapters: [chapter("b1", "1"), chapter("b2", "2"), chapter("b4", "4")])
        let fills = ChapterFills(filename: nil)
        let base = FakeSite(id: "A", chapters: [chapter("a1", "1"), chapter("a3", "3")])
        let site = FilledRepository(base: base, sites: [base, other], fills: fills)
        let plain = try await site.mangaDetails(id: "m")
        XCTAssertEqual(plain.chapters.map(\.id), ["a1", "a3"])

        fills.set(.init(manga: Manga(id: "n", sourceID: "B", title: "T"), chapters: []), for: "A:m")
        let filled = try await site.mangaDetails(id: "m")
        XCTAssertEqual(filled.chapters.map(\.chapterNumber), ["1", "2", "3", "4"])
        XCTAssertEqual(filled.chapters[1].scanlator, "Site B")
        let added = try await site.chapterPages(chapterID: filled.chapters[1].id)
        XCTAssertEqual(added.first?.url.absoluteString, "https://b.example/b2")
        let own = try await site.chapterPages(chapterID: "a1")
        XCTAssertEqual(own.first?.url.host, "a.example")

        // The other site being down doesn't take its chapters away.
        let down = FilledRepository(base: base, sites: [base, FakeSite(id: "B", fails: true)], fills: fills)
        let kept = try await down.mangaDetails(id: "m")
        XCTAssertEqual(kept.chapters.map(\.id), filled.chapters.map(\.id))
    }

    func testHiddenGroupsAreLeftOut() async throws {
        func chapter(_ id: String, _ number: String, _ group: String?) -> Chapter { Chapter(id: id, title: "", chapterNumber: number, scanlator: group) }
        let groups = HiddenGroups(filename: nil)
        let base = FakeSite(id: "A", chapters: [chapter("1a", "1", "Good"), chapter("1b", "1", "Bad"), chapter("2", "2", "Bad"), chapter("3", "3", nil)])
        let site = FilledRepository(base: base, sites: [base], fills: ChapterFills(filename: nil), groups: groups)
        groups.set(["Bad"], known: ["Bad", "Good"], for: "A:m")
        let left = try await site.mangaDetails(id: "m").chapters
        XCTAssertEqual(left.map(\.id), ["1a", "3"])
        XCTAssertEqual(groups.groups(for: "A:m", chapters: left), ["Bad", "Good"], "a hidden group can be brought back")
        // A list never ends up empty.
        XCTAssertEqual(groups.visible([chapter("9", "9", "Bad")], of: "A:m").count, 1)
        groups.set([], known: ["Bad", "Good"], for: "A:m")
        let all = try await site.mangaDetails(id: "m").chapters
        XCTAssertEqual(all.count, 4)
    }

    func testFillsMoveWithTheTitle() {
        let fills = ChapterFills(filename: nil)
        fills.set(.init(manga: Manga(id: "n", sourceID: "B", title: "T"), chapters: []), for: "A:m")
        fills.move(from: "A:m", to: "C:x")
        XCTAssertNil(fills.fill(for: "A:m"))
        XCTAssertEqual(fills.fill(for: "C:x")?.manga.key, "B:n")
        fills.move(from: "C:x", to: "B:n")
        XCTAssertNil(fills.fill(for: "B:n"), "It doesn't need itself")
    }

    func testLongChapterIDsKeepTheirOwnFolder() {
        let long = "/series/" + String(repeating: "long-name-", count: 14)
        XCTAssertNotEqual(DownloadManager.folderName(for: long + "1"), DownloadManager.folderName(for: long + "2"))
        XCTAssertLessThanOrEqual(DownloadManager.folderName(for: long).count, 120)
        XCTAssertEqual(DownloadManager.folderName(for: "/a/1"), AppPaths.safeName("/a/1"))
    }

    func testRatings() {
        let ratings = PersonalRatings(filename: nil)
        ratings.set(4, for: "A:m")
        ratings.move(from: "A:m", to: "B:n")
        XCTAssertEqual(ratings.stars(for: "A:m"), 0)
        XCTAssertEqual(ratings.stars(for: "B:n"), 4)
        ratings.merge(["B:n": MangaNote(text: "2", updatedAt: Date(timeIntervalSinceNow: 60)), "C:o": MangaNote(text: "9", updatedAt: Date())])
        XCTAssertEqual(ratings.stars(for: "B:n"), 2)
        XCTAssertEqual(ratings.stars(for: "C:o"), PersonalRatings.most)
    }
}
