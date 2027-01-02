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
        XCTAssertEqual(reader.pages.map(\.index), [0, 1, 2])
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

        XCTAssertEqual(reloaded.progress(for: manga.key)?.chapterID, "chapter-7")
        XCTAssertEqual(reloaded.progress(for: manga.key)?.pageIndex, 4)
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
        XCTAssertEqual(store.progress(for: manga.key)?.chapterID, chapter.id)
        XCTAssertEqual(store.progress(for: manga.key)?.pageIndex, 1)
    }
}

private struct StubRepository: MangaRepository {
    let source = MangaSource(id: "fixture", name: "Fixture source", coverage: "Deterministic tests")

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        page == 0 ? [Manga(id: "manga-1", title: "Flow Fixture", description: "", coverURL: nil, contentRating: .safe)] : []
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
            Page(index: 1, url: URL(string: "https://example.test/2.jpg")!),
            Page(index: 2, url: URL(string: "https://example.test/3.jpg")!)
        ]
    }
}

@MainActor
final class LibraryStoreTests: XCTestCase {
    func testAddCategoriesAndNewChapterCounting() {
        let library = LibraryStore(filename: nil)
        let manga = Manga(id: "m1", title: "Library Fixture")
        let first = Chapter(id: "c1", title: "One", chapterNumber: "1")
        let second = Chapter(id: "c2", title: "Two", chapterNumber: "2")

        library.add(manga, chapters: [first])
        XCTAssertTrue(library.isFavourite(manga))
        XCTAssertEqual(library.entries(in: library.categories[0].id).count, 1)

        library.applyUpdate(mangaKey: manga.key, chapters: [first, second])
        XCTAssertEqual(library.entry(for: manga.key)?.newChapterCount, 1)
        XCTAssertEqual(library.totalNewChapters, 1)

        library.markSeen(mangaKey: manga.key, chapters: [first, second])
        XCTAssertEqual(library.totalNewChapters, 0)

        let later = library.createCategory(title: "Later")
        library.setCategories([later.id], for: manga.key)
        XCTAssertEqual(library.entries(in: later.id).map(\.manga.id), ["m1"])
        library.deleteCategory(later.id)
        XCTAssertEqual(library.entry(for: manga.key)?.categoryIDs, [library.categories[0].id])

        library.remove(mangaKey: manga.key)
        XCTAssertFalse(library.isFavourite(manga))
    }

    func testSameIDFromDifferentSourcesStaysSeparate() {
        let library = LibraryStore(filename: nil)
        library.add(Manga(id: "same", sourceID: "a", title: "A"))
        library.add(Manga(id: "same", sourceID: "b", title: "B"))
        XCTAssertEqual(library.entries.count, 2)
    }
}

@MainActor
final class ReadingHistoryTests: XCTestCase {
    func testReachingLastPageMarksChapterRead() {
        let store = ReadingProgressStore(defaults: UserDefaults(suiteName: "read-\(UUID().uuidString)")!, key: "progress")
        let manga = Manga(id: "m1", title: "Read Fixture")
        let chapter = Chapter(id: "c1", title: "One")
        store.save(manga: manga, chapter: chapter, pageIndex: 3, pageCount: 10)
        XCTAssertFalse(store.isRead(chapterID: "c1", mangaKey: manga.key))
        store.save(manga: manga, chapter: chapter, pageIndex: 9, pageCount: 10)
        XCTAssertTrue(store.isRead(chapterID: "c1", mangaKey: manga.key))
    }

    func testIncognitoDoesNotSaveHistory() {
        let store = ReadingProgressStore(defaults: UserDefaults(suiteName: "incognito-\(UUID().uuidString)")!, key: "progress")
        store.incognito = true
        store.save(manga: Manga(id: "m1", title: "Hidden"), chapter: Chapter(id: "c1", title: "One"), pageIndex: 0, pageCount: 2)
        XCTAssertTrue(store.entries.isEmpty)
    }

    func testOlderHistoryWithoutSourceLoadsAsMangaDex() throws {
        let legacy = """
        [{"mangaID":"old","mangaTitle":"Old","chapterID":"c","chapterTitle":"C","pageIndex":1,"pageCount":5,"updatedAt":10}]
        """
        let decoded = try JSONDecoder().decode([ReadingProgress].self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.first?.sourceID, "mangadex")
        XCTAssertEqual(decoded.first?.mangaKey, "mangadex:old")
    }
}

@MainActor
final class ReaderNavigationTests: XCTestCase {
    func testNextAndPreviousChapterFollowReadingOrder() {
        let chapters = (1...3).map { Chapter(id: "c\($0)", title: "Chapter \($0)", chapterNumber: "\($0)") }
        let store = ReadingProgressStore(defaults: UserDefaults(suiteName: "nav-\(UUID().uuidString)")!, key: "progress")
        let reader = ReaderViewModel(
            manga: Manga(id: "m1", title: "Nav"),
            chapter: chapters[1],
            chapters: chapters,
            repository: StubRepository(),
            progressStore: store
        )
        XCTAssertEqual(reader.previousChapter?.id, "c1")
        XCTAssertEqual(reader.nextChapter?.id, "c3")
    }

    func testPagedSearchStopsWhenSourceRunsOut() async {
        let search = SearchViewModel(repository: StubRepository())
        await search.search()
        XCTAssertEqual(search.results.count, 1)
        await search.loadMore()
        XCTAssertFalse(search.canLoadMore)
    }
}

final class DownloadHelpersTests: XCTestCase {
    func testFileExtensionSniffsImageType() {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0, 0, 0])
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0])
        let webp = Data([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50])
        let url = URL(string: "https://example.test/page")!
        XCTAssertEqual(DownloadManager.fileExtension(for: jpeg, url: url), "jpg")
        XCTAssertEqual(DownloadManager.fileExtension(for: png, url: url), "png")
        XCTAssertEqual(DownloadManager.fileExtension(for: webp, url: url), "webp")
    }

    func testSafeNameRemovesPathCharacters() {
        XCTAssertEqual(AppPaths.safeName("a/b:c"), "a_b_c")
        XCTAssertFalse(AppPaths.safeName("../..").contains("/"))
    }
}

@MainActor
final class ReaderFeatureTests: XCTestCase {
    func testAutoScrollSpeedCurveMatchesAndroid() {
        XCTAssertEqual(AutoScrollMath.pointsPerSecond(0), 24, accuracy: 0.01)
        XCTAssertEqual(AutoScrollMath.pointsPerSecond(1), 1800, accuracy: 0.01)
        XCTAssertEqual(AutoScrollMath.pageSeconds(0), 45, accuracy: 0.01)
        XCTAssertEqual(AutoScrollMath.pageSeconds(1), 1.5, accuracy: 0.01)
        XCTAssertLessThan(AutoScrollMath.pageSeconds(0.6), AutoScrollMath.pageSeconds(0.3))
    }

    func testReaderSettingsPersistNewOptions() {
        let defaults = UserDefaults(suiteName: "reader-feature-tests-\(UUID().uuidString)")!
        let store = ReaderSettingsStore(defaults: defaults)
        XCTAssertFalse(store.colorFilter.isActive)
        store.autoScrollSpeed = 0.8
        store.showPageNumbers = false
        store.colorFilter.grayscale = true
        store.colorFilter.dimming = 0.3
        let reloaded = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.autoScrollSpeed, 0.8)
        XCTAssertFalse(reloaded.showPageNumbers)
        XCTAssertTrue(reloaded.colorFilter.grayscale)
        XCTAssertEqual(reloaded.colorFilter.dimming, 0.3)
        XCTAssertTrue(reloaded.colorFilter.isActive)
        XCTAssertTrue(ReaderMode.vertical.isPaged)
        XCTAssertFalse(ReaderMode.webtoon.isPaged)
    }

    func testBookmarksToggleAndPersist() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = JSONFileStore<[PageBookmark]>(filename: "bookmarks.json", directory: directory)
        let store = BookmarksStore(store: file)
        let manga = Manga(id: "m1", sourceID: "TEST", title: "Hero")
        let chapter = Chapter(id: "c1", title: "Chapter 1")
        XCTAssertTrue(store.toggle(manga: manga, chapter: chapter, pageIndex: 4, imageURL: URL(string: "https://img.test/5.jpg")))
        XCTAssertTrue(store.contains(mangaKey: manga.key, chapterID: "c1", pageIndex: 4))
        XCTAssertEqual(BookmarksStore(store: file).bookmarks(for: manga.key).first?.pageIndex, 4)
        XCTAssertFalse(store.toggle(manga: manga, chapter: chapter, pageIndex: 4, imageURL: nil))
        XCTAssertTrue(BookmarksStore(store: file).bookmarks(for: manga.key).isEmpty)
    }
}
