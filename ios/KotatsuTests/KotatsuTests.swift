import Foundation
import XCTest
@testable import Kotatsu

final class FixtureURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let fixture = Self.fixture(for: url) else {
            client?.urlProtocol(self, didFailWithError: RepositoryError.invalidResponse)
            return
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: fixture)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func fixture(for url: URL) -> Data? {
        if url.path == "/manga/safe-manga-1/feed",
           url.query?.contains("contentRating") == true {
            return nil
        }

        let name: String
        switch url.path {
        case "/manga": name = "search"
        case "/manga/safe-manga-1": name = "manga"
        case "/manga/safe-manga-1/feed": name = "feed"
        case "/at-home/server/chapter-1": name = "at-home"
        default: return nil
        }
        return Bundle(for: FixtureURLProtocol.self).url(forResource: name, withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }
}

final class MangaDexRepositoryTests: XCTestCase {
    func testSearchFiltersUnsafeMangaAndKeepsStableIdentity() async throws {
        let repository = makeRepository()
        let manga = try await repository.searchManga(query: "fixture")

        XCTAssertEqual(manga.map(\.id), ["safe-manga-1"])
        XCTAssertEqual(manga.first?.title, "Fixture Reader")
        XCTAssertEqual(manga.first?.coverURL?.absoluteString, "https://uploads.mangadex.org/covers/safe-manga-1/cover.jpg.512.jpg")
    }

    func testContentModesSelectAdultOrAllRatings() async throws {
        let adult = try await makeRepository(policy: .adult).searchManga(query: "fixture")
        XCTAssertEqual(adult.map(\.id), ["adult-manga-1"])

        let all = try await makeRepository(policy: .all).searchManga(query: "fixture")
        XCTAssertEqual(all.map(\.id), ["safe-manga-1", "adult-manga-1"])
    }

    func testDetailsPreserveChapterIdentityAndOrder() async throws {
        let repository = makeRepository()
        let details = try await repository.mangaDetails(id: "safe-manga-1")

        XCTAssertEqual(details.manga.id, "safe-manga-1")
        XCTAssertEqual(details.chapters.map(\.id), ["chapter-1", "chapter-2"])
        XCTAssertEqual(details.chapters.map(\.chapterNumber), ["1", "2"])
    }

    func testPagesPreserveAtHomeOrder() async throws {
        let repository = makeRepository()
        let pages = try await repository.chapterPages(chapterID: "chapter-1")

        XCTAssertEqual(pages.map(\.index), [0, 1, 2])
        XCTAssertEqual(pages.map(\.url.absoluteString), [
            "https://uploads.example.test/at-home/data/fixture-hash/001.jpg",
            "https://uploads.example.test/at-home/data/fixture-hash/002.jpg",
            "https://uploads.example.test/at-home/data/fixture-hash/003.jpg"
        ])
    }

    private func makeRepository(policy: ContentPolicy = .safeOnly) -> MangaDexRepository {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        return MangaDexRepository(
            session: URLSession(configuration: configuration),
            baseURL: URL(string: "https://api.fixture.test")!,
            policy: policy
        )
    }
}

@MainActor
final class ContentSettingsTests: XCTestCase {
    func testContentModePersistsAndDefaultsToKidsFriendly() {
        let defaults = UserDefaults(suiteName: "content-settings-\(UUID().uuidString)")!
        let first = ContentSettingsStore(defaults: defaults, key: "mode")
        XCTAssertEqual(first.mode, .safe)

        first.mode = .all
        let reloaded = ContentSettingsStore(defaults: defaults, key: "mode")
        XCTAssertEqual(reloaded.mode, .all)
    }
}

@MainActor
final class ReadingFlowTests: XCTestCase {
    func testSearchDetailsReaderDataFlow() async {
        let provider = StubRepository()
        let progressStore = ReadingProgressStore(
            defaults: UserDefaults(suiteName: "reading-flow-\(UUID().uuidString)")!,
            key: "progress"
        )
        let search = SearchViewModel(repository: provider)
        await search.search()
        XCTAssertEqual(search.results.first?.id, "manga-1")

        let details = MangaDetailsViewModel(mangaID: "manga-1", repository: provider)
        await details.load()
        XCTAssertEqual(details.details?.chapters.map(\.id), ["chapter-1"])

        let reader = ReaderViewModel(
            manga: details.details!.manga,
            chapter: details.details!.chapters[0],
            repository: provider,
            progressStore: progressStore
        )
        await reader.load()
        XCTAssertEqual(reader.pages.map(\.index), [0, 1])
    }
}

@MainActor
final class ReadingProgressStoreTests: XCTestCase {
    func testStableMangaIDRestoresLatestChapterAndPage() {
        let defaults = UserDefaults(suiteName: "progress-\(UUID().uuidString)")!
        let store = ReadingProgressStore(defaults: defaults, key: "progress")
        let manga = Manga(id: "manga-1", title: "Stored Manga", description: "", coverURL: nil, contentRating: .safe)
        let chapter = Chapter(id: "chapter-7", title: "Chapter 7", chapterNumber: "7", volumeNumber: nil, publishedAt: nil)

        store.save(manga: manga, chapter: chapter, pageIndex: 4, pageCount: 9, now: Date(timeIntervalSince1970: 10))
        let reloaded = ReadingProgressStore(defaults: defaults, key: "progress")

        XCTAssertEqual(reloaded.progress(for: "manga-1")?.chapterID, "chapter-7")
        XCTAssertEqual(reloaded.progress(for: "manga-1")?.pageIndex, 4)
        XCTAssertNil(reloaded.progress(for: "missing"))
    }

    func testSavingAnotherChapterKeepsOneLatestEntryPerManga() {
        let defaults = UserDefaults(suiteName: "progress-\(UUID().uuidString)")!
        let store = ReadingProgressStore(defaults: defaults, key: "progress")
        let manga = Manga(id: "manga-1", title: "Stored Manga", description: "", coverURL: nil, contentRating: .safe)
        let first = Chapter(id: "chapter-1", title: "Chapter 1", chapterNumber: "1", volumeNumber: nil, publishedAt: nil)
        let second = Chapter(id: "chapter-2", title: "Chapter 2", chapterNumber: "2", volumeNumber: nil, publishedAt: nil)

        store.save(manga: manga, chapter: first, pageIndex: 1, pageCount: 3)
        store.save(manga: manga, chapter: second, pageIndex: 2, pageCount: 3)

        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.entries.first?.chapterID, "chapter-2")
    }
}

@MainActor
final class ReaderProgressTests: XCTestCase {
    func testReaderRestoresAndUpdatesPagePosition() async {
        let defaults = UserDefaults(suiteName: "reader-progress-\(UUID().uuidString)")!
        let store = ReadingProgressStore(defaults: defaults, key: "progress")
        let provider = StubRepository()
        let manga = Manga(id: "manga-1", title: "Flow Fixture", description: "", coverURL: nil, contentRating: .safe)
        let chapter = Chapter(id: "chapter-1", title: "Chapter 1", chapterNumber: "1", volumeNumber: nil, publishedAt: nil)

        let firstReader = ReaderViewModel(manga: manga, chapter: chapter, repository: provider, progressStore: store)
        await firstReader.load()
        firstReader.finishRestoringPosition()
        firstReader.recordPage(1)

        let reopenedReader = ReaderViewModel(manga: manga, chapter: chapter, repository: provider, progressStore: store)
        await reopenedReader.load()

        XCTAssertEqual(reopenedReader.restoredPageIndex, 1)
        XCTAssertEqual(store.progress(for: manga.id)?.chapterID, chapter.id)
        XCTAssertEqual(store.progress(for: manga.id)?.pageIndex, 1)
    }
}

private struct StubRepository: MangaRepository {
    let source = MangaSource(id: "fixture", name: "Fixture source", coverage: "Deterministic tests")

    func searchManga(query: String) async throws -> [Manga] {
        [Manga(id: "manga-1", title: "Flow Fixture", description: "", coverURL: nil, contentRating: .safe)]
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        MangaDetails(
            manga: Manga(id: id, title: "Flow Fixture", description: "", coverURL: nil, contentRating: .safe),
            chapters: [Chapter(id: "chapter-1", title: "Chapter 1", chapterNumber: "1", volumeNumber: nil, publishedAt: nil)]
        )
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        [
            Page(index: 0, url: URL(string: "https://example.test/1.jpg")!),
            Page(index: 1, url: URL(string: "https://example.test/2.jpg")!)
        ]
    }
}
