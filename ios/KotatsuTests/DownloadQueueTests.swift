import Foundation
import XCTest
@testable import Kotatsu

@MainActor
final class DownloadQueueTests: XCTestCase {
    private var root: URL!
    private let manga = Manga(id: "m", sourceID: "s", title: "M")
    private let first = Chapter(id: "c1", title: "", chapterNumber: "1")

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func manager(_ server: PageServer) -> DownloadManager {
        let registry = SourceRegistry(repositories: [FourPageRepository()], defaults: UserDefaults(suiteName: "queue-\(UUID().uuidString)")!)
        return DownloadManager(registry: registry, root: root, fetchPage: { try await server.data(for: $0) })
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Timed out: \(what)")
    }

    func testRetryOnlyFetchesTheMissingPages() async throws {
        let server = PageServer(brokenPage: 2)
        let downloads = manager(server)
        downloads.enqueue(manga: manga, chapters: [first])
        try await waitUntil("the chapter fails") { downloads.queue.first?.isFailed == true }
        XCTAssertFalse(downloads.isDownloaded(mangaKey: manga.key, chapterID: "c1"))

        await server.repair()
        downloads.retryFailed()
        try await waitUntil("the chapter finishes") { downloads.queue.isEmpty }
        XCTAssertEqual(downloads.localPages(mangaKey: manga.key, chapterID: "c1")?.count, 4)
        let counts = await server.requests
        XCTAssertEqual(counts[0], 1, "Pages saved by the first try are kept")
        XCTAssertEqual(counts[1], 1)
        XCTAssertEqual(counts[3], 1)
    }

    func testPausedQueueSurvivesARestart() async throws {
        let server = PageServer()
        let downloads = manager(server)
        downloads.pause()
        downloads.enqueue(manga: manga, chapters: [first])
        XCTAssertEqual(downloads.queue.count, 1)

        let reopened = manager(server)
        XCTAssertTrue(reopened.isPaused)
        XCTAssertEqual(reopened.queue.map(\.chapter.id), ["c1"])
        reopened.resumeAfterInterruption()
        try await Task.sleep(nanoseconds: 200_000_000)
        let whilePaused = await server.requests
        XCTAssertTrue(whilePaused.isEmpty)

        reopened.resume()
        try await waitUntil("the chapter finishes") { reopened.queue.isEmpty }
        XCTAssertTrue(reopened.isDownloaded(mangaKey: manga.key, chapterID: "c1"))
        XCTAssertTrue(manager(server).queue.isEmpty)
    }

    func testCancellingRemovesSavedPages() async throws {
        let server = PageServer(brokenPage: 2)
        let downloads = manager(server)
        downloads.enqueue(manga: manga, chapters: [first])
        try await waitUntil("the chapter fails") { downloads.queue.first?.isFailed == true }
        let folder = root.appendingPathComponent("s/m/c1")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        downloads.cancel(try XCTUnwrap(downloads.queue.first).id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testChaptersAheadSkipsReadOnesAndCopies() {
        let list = [first, Chapter(id: "c2a", title: "", chapterNumber: "2", scanlator: "A"),
                    Chapter(id: "c2b", title: "", chapterNumber: "2", scanlator: "B"),
                    Chapter(id: "c3", title: "", chapterNumber: "3"), Chapter(id: "c4", title: "", chapterNumber: "4")]
        func ahead(_ count: Int, read: Set<String> = []) -> [String] {
            SmartDownloads.chaptersAhead(of: first, in: list, count: count, skipDuplicates: true) { read.contains($0) }.map(\.id)
        }
        XCTAssertEqual(ahead(0), [])
        XCTAssertEqual(ahead(2), ["c2a", "c3"])
        XCTAssertEqual(ahead(2, read: ["c3"]), ["c2a", "c4"])
        XCTAssertEqual(ahead(10), ["c2a", "c3", "c4"])
    }

    func testDownloadSorting() {
        func item(_ title: String, bytes: Int, day: Double) -> DownloadedManga {
            let manga = Manga(id: title, title: title)
            return DownloadedManga(manga: manga, chapters: [
                DownloadedChapter(manga: manga, chapter: first, pageFiles: [], downloadedAt: Date(timeIntervalSince1970: day), byteCount: bytes)
            ])
        }
        let items = [item("A", bytes: 5, day: 1), item("B", bytes: 9, day: 2), item("C", bytes: 1, day: 3)]
        XCTAssertEqual(DownloadSort.title.sorted(items).map(\.manga.title), ["A", "B", "C"])
        XCTAssertEqual(DownloadSort.size.sorted(items).map(\.manga.title), ["B", "A", "C"])
        XCTAssertEqual(DownloadSort.newest.sorted(items).map(\.manga.title), ["C", "B", "A"])
    }

    func testRecentSearches() {
        let defaults = UserDefaults(suiteName: "recent-\(UUID().uuidString)")!
        let recent = RecentSearches(defaults: defaults)
        recent.add("One Piece")
        recent.add(" Naruto ")
        recent.add("one piece")
        recent.add("  ")
        XCTAssertEqual(recent.items, ["one piece", "Naruto"])
        for number in 1...20 { recent.add("title \(number)") }
        XCTAssertEqual(recent.items.count, RecentSearches.limit)
        XCTAssertEqual(RecentSearches(defaults: defaults).items, recent.items)
        recent.clear()
        XCTAssertTrue(RecentSearches(defaults: defaults).items.isEmpty)
    }
}

/// Serves page images, counts requests, and can fail one page.
private actor PageServer {
    private(set) var requests: [Int: Int] = [:]
    private var brokenPage: Int?

    init(brokenPage: Int? = nil) { self.brokenPage = brokenPage }

    func repair() { brokenPage = nil }

    func data(for page: Page) throws -> Data {
        requests[page.index, default: 0] += 1
        if page.index == brokenPage { throw RepositoryError.requestFailed("Broken page") }
        return Data([0xFF, 0xD8, 0xFF, 0x00])
    }
}

private struct FourPageRepository: MangaRepository {
    let source = MangaSource(id: "s", name: "S", coverage: "Tests")
    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { [] }
    func mangaDetails(id: String) async throws -> MangaDetails { throw RepositoryError.invalidResponse }
    func chapterPages(chapterID: String) async throws -> [Page] {
        (0..<4).map { Page(index: $0, url: URL(string: "https://example.test/\($0).jpg")!) }
    }
}
