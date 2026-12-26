import XCTest
@testable import Kotatsu

private struct SwitchableRepository: MangaRepository {
    let source = MangaSource(id: "switchable", name: "Switchable", coverage: "Tests")
    let answer: @Sendable () throws -> [Chapter]

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [] }
    func mangaDetails(id: String) async throws -> MangaDetails {
        MangaDetails(manga: Manga(id: id, sourceID: source.id, title: "Saved", contentRating: .safe), chapters: try answer())
    }
    func chapterPages(chapterID: String) async throws -> [Page] { [] }
}

@MainActor
final class DetailsCacheTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testPageOpensFromTheSavedCopyWhenTheSiteFails() async {
        let cache = DetailsCache(directory: directory)
        let chapter = Chapter(id: "c1", title: "Chapter 1", chapterNumber: "1")
        let online = MangaDetailsViewModel(mangaID: "m", repository: SwitchableRepository { [chapter] }, cache: cache)
        await online.load()
        XCTAssertNil(online.savedCopyDate)
        XCTAssertEqual(online.refreshCount, 1)

        let offline = MangaDetailsViewModel(mangaID: "m", repository: SwitchableRepository { throw RepositoryError.requestFailed("down") }, cache: cache)
        await offline.load()
        XCTAssertEqual(offline.details?.chapters, [chapter])
        XCTAssertNotNil(offline.savedCopyDate)
        XCTAssertEqual(offline.errorMessage, "down")
        XCTAssertEqual(offline.refreshCount, 0)

        let empty = MangaDetailsViewModel(mangaID: "m", repository: SwitchableRepository { [] }, cache: cache)
        await empty.load()
        XCTAssertEqual(empty.details?.chapters, [chapter], "An empty answer doesn't replace saved chapters")
    }

    func testContentSettingAndLimitApply() async {
        let cache = DetailsCache(directory: directory, limit: 2)
        for number in 1...4 {
            let manga = Manga(id: "m\(number)", sourceID: "s", title: "T", contentRating: .erotica)
            await cache.save(MangaDetails(manga: manga, chapters: [Chapter(id: "c", title: "C")]), key: manga.key)
        }
        let hidden = await cache.load(key: "s:m4", policy: .safeOnly)
        XCTAssertNil(hidden)
        let shown = await cache.load(key: "s:m4", policy: .all)
        XCTAssertNotNil(shown)
        await cache.prune()
        let left = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(left?.count, 2)
    }

    func testMembersOnlyChapterCanBeOpenedOnTheSite() {
        let url = URL(string: "https://example.test/c1/")!
        let error: Error = RepositoryError.signInRequired(message: "Members only", url: url)
        XCTAssertTrue(error.needsSignIn)
        XCTAssertEqual(error.verificationURL, url)
        XCTAssertFalse((RepositoryError.verificationRequired(source: "S", url: url) as Error).needsSignIn)
    }
}
