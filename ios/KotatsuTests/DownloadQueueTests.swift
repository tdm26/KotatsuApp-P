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

    private func manager(_ server: PageServer, hasWiFi: @escaping () -> Bool = { true }) -> DownloadManager {
        let registry = SourceRegistry(repositories: [FourPageRepository()], defaults: UserDefaults(suiteName: "queue-\(UUID().uuidString)")!)
        return DownloadManager(registry: registry, root: root, mayFetchAutomatic: hasWiFi, fetchPage: { try await server.data(for: $0) })
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Timed out: \(what)")
    }

    func testQueueProgressCountsWholeChapters() {
        var progress = QueueProgress()
        XCTAssertTrue(progress.units(done: 5, of: 10, remainingChapters: 4) == (50, 400))
        progress.finishedChapters = 1
        XCTAssertTrue(progress.units(done: 0, of: 0, remainingChapters: 3) == (100, 400))
        XCTAssertTrue(progress.units(done: 9, of: 3, remainingChapters: 0) == (200, 200))
        XCTAssertEqual(QueueProgress.subtitle(chapter: "Chapter 5", remainingChapters: 1), "Chapter 5")
        XCTAssertEqual(QueueProgress.subtitle(chapter: "Chapter 5", remainingChapters: 3), "Chapter 5, 2 more after it")
        XCTAssertNotNil(ContinuedWork.downloads.identifier, "The name is missing in Info.plist, so downloads would stop in the background")
        XCTAssertNotNil(ContinuedWork.updates.identifier)
    }

    func testSiteRests() {
        var rests = SiteRests()
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNil(rests.end(for: "s", now: now))
        XCTAssertTrue(rests.refused(by: "s", wait: nil, now: now))
        XCTAssertEqual(rests.end(for: "s", now: now), now.addingTimeInterval(30))
        XCTAssertNil(rests.end(for: "other", now: now))
        XCTAssertNil(rests.end(for: "s", now: now.addingTimeInterval(31)))
        XCTAssertTrue(rests.refused(by: "s", wait: nil, now: now))
        XCTAssertEqual(rests.end(for: "s", now: now), now.addingTimeInterval(60), "Longer each time")
        rests.worked("s")
        XCTAssertTrue(rests.refused(by: "s", wait: 7, now: now))
        XCTAssertEqual(rests.end(for: "s", now: now), now.addingTimeInterval(7), "As long as the site says")
        XCTAssertFalse(rests.refused(by: "s", wait: 3600, now: now))
        for _ in 0..<SiteRests.mostRefusals { XCTAssertTrue(rests.refused(by: "s", wait: 1, now: now)) }
        XCTAssertFalse(rests.refused(by: "s", wait: 1, now: now))

        XCTAssertEqual(HTTPURLResponse.seconds(inRetryAfter: " 12 "), 12)
        XCTAssertEqual(HTTPURLResponse.seconds(inRetryAfter: "Mon, 12 Jan 1970 13:47:00 GMT", now: now), 20)
        XCTAssertNil(HTTPURLResponse.seconds(inRetryAfter: "soon"))
    }

    func testABusySiteGetsABreakAndTheChapterFinishes() async throws {
        let server = PageServer(refusals: 2)
        let downloads = manager(server)
        downloads.enqueue(manga: manga, chapters: [first, Chapter(id: "c2", title: "", chapterNumber: "2")])
        try await waitUntil("both chapters finish") { downloads.queue.isEmpty }
        XCTAssertEqual(downloads.downloadedChapters(mangaKey: manga.key).count, 2)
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

    func testAChapterWithOneLostPageIsStillSaved() async throws {
        let downloads = manager(PageServer(gonePages: [2]))
        downloads.enqueue(manga: manga, chapters: [first])
        try await waitUntil("the chapter finishes") { downloads.queue.isEmpty }
        let pages = try XCTUnwrap(downloads.localPages(mangaKey: manga.key, chapterID: "c1"))
        XCTAssertEqual(pages.map { $0.url.lastPathComponent }, ["0001.jpg", "0002.jpg", "0003.png", "0004.jpg"])
        XCTAssertTrue(DownloadManager.isPicture(try Data(contentsOf: pages[2].url)))
    }

    func testAChapterWithManyLostPagesFails() async throws {
        let downloads = manager(PageServer(gonePages: [1, 2]))
        downloads.enqueue(manga: manga, chapters: [first])
        try await waitUntil("the chapter fails") { downloads.queue.first?.isFailed == true }
        XCTAssertFalse(downloads.isDownloaded(mangaKey: manga.key, chapterID: "c1"))
        XCTAssertEqual([3, 4, 25, 60].map(DownloadManager.mayMiss), [0, 1, 2, 6])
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

    func testPagesKeepTheirOrder() async throws {
        // The first pages take longest.
        let server = PageServer(slowFirst: true)
        let downloads = manager(server)
        downloads.enqueue(manga: manga, chapters: [first])
        try await waitUntil("the chapter finishes") { downloads.queue.isEmpty }
        XCTAssertEqual(downloads.localPages(mangaKey: manga.key, chapterID: "c1")?.map(\.url.lastPathComponent), ["0001.jpg", "0002.jpg", "0003.jpg", "0004.jpg"])
        XCTAssertEqual(downloads.totalBytes, 16)
    }

    func testDownloadNextGoesFirst() {
        let downloads = manager(PageServer())
        downloads.pause()
        downloads.enqueue(manga: manga, chapters: ["c1", "c2", "c3"].map { Chapter(id: $0, title: "") })
        downloads.downloadNext(manga.key + "/c3")
        XCTAssertEqual(downloads.queue.map(\.chapter.id), ["c3", "c1", "c2"])
        downloads.downloadNext("unknown")
        XCTAssertEqual(downloads.queue.map(\.chapter.id), ["c3", "c1", "c2"])
    }

    func testAutomaticDownloadsKeepWaitingForWiFi() async throws {
        var hasWiFi = false
        let server = PageServer(), downloads = manager(server, hasWiFi: { hasWiFi })
        let second = Chapter(id: "c2", title: ""), third = Chapter(id: "c3", title: "")
        downloads.enqueue(manga: manga, chapters: [first, second], isAutomatic: true)
        downloads.enqueue(manga: manga, chapters: [third])
        try await waitUntil("the one asked for by hand finishes") { downloads.isDownloaded(mangaKey: self.manga.key, chapterID: "c3") }
        XCTAssertEqual(downloads.queue.map(\.chapter.id), ["c1", "c2"])
        XCTAssertTrue(downloads.queue.allSatisfy { downloads.waitsForWiFi($0) })
        // Also after the app was closed.
        XCTAssertTrue(manager(server, hasWiFi: { false }).queue.allSatisfy(\.isAutomatic))

        downloads.downloadNext(manga.key + "/c2")
        try await waitUntil("the chosen one finishes") { downloads.isDownloaded(mangaKey: self.manga.key, chapterID: "c2") }
        XCTAssertFalse(downloads.isDownloaded(mangaKey: manga.key, chapterID: "c1"))
        hasWiFi = true
        downloads.automaticMayStart()
        try await waitUntil("the rest finishes") { downloads.queue.isEmpty }
    }

    func testACheckStopsTheSitesOtherChapters() async throws {
        let server = PageServer(asksForCheck: true)
        let downloads = manager(server)
        downloads.enqueue(manga: manga, chapters: [first, Chapter(id: "c2", title: ""), Chapter(id: "c3", title: "")])
        try await waitUntil("all of them fail") { downloads.queue.allSatisfy(\.isFailed) }
        let counts = await server.requests
        XCTAssertEqual(counts[0], 1, "Only the first chapter was tried")
        XCTAssertTrue(downloads.queue.allSatisfy { $0.checkURL != nil })
        XCTAssertTrue(manager(server).queue.allSatisfy { $0.checkURL != nil && $0.isFailed })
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

    private let gonePages: Set<Int>
    private let slowFirst: Bool
    private let asksForCheck: Bool
    /// How many requests get "too many requests" as the answer.
    private var refusals: Int

    init(brokenPage: Int? = nil, gonePages: Set<Int> = [], slowFirst: Bool = false, asksForCheck: Bool = false, refusals: Int = 0) {
        self.brokenPage = brokenPage
        self.gonePages = gonePages
        self.slowFirst = slowFirst
        self.asksForCheck = asksForCheck
        self.refusals = refusals
    }

    func repair() { brokenPage = nil }

    func data(for page: Page) async throws -> Data {
        requests[page.index, default: 0] += 1
        if asksForCheck { throw RepositoryError.verificationRequired(source: "S", url: page.url) }
        if refusals > 0 {
            refusals -= 1
            throw RepositoryError.busy(message: "Too many", wait: 0.2)
        }
        if slowFirst { try await Task.sleep(nanoseconds: UInt64(4 - page.index) * 50_000_000) }
        if gonePages.contains(page.index) { throw RepositoryError.gone("HTTP 404") }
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
