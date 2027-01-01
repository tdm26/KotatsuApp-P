import UIKit
import UserNotifications
import XCTest
@testable import Kotatsu

final class NotificationRouteTests: XCTestCase {
    func testTappedNotificationOpensTheTitleAndReadContinues() {
        let info: [AnyHashable: Any] = ["mangaKey": "mangadex:abc"]
        XCTAssertEqual(ChapterAlerts.route(action: UNNotificationDefaultActionIdentifier, userInfo: info), .title("mangadex:abc"))
        XCTAssertEqual(ChapterAlerts.route(action: ChapterAlerts.readAction, userInfo: info), .read("mangadex:abc"))
        XCTAssertNil(ChapterAlerts.route(action: UNNotificationDismissActionIdentifier, userInfo: info))
        XCTAssertNil(ChapterAlerts.route(action: UNNotificationDefaultActionIdentifier, userInfo: [:]))
        XCTAssertNil(ChapterAlerts.route(action: ChapterAlerts.markReadAction, userInfo: info), "Works without opening the app")
        XCTAssertNil(ChapterAlerts.route(action: ChapterAlerts.downloadAction, userInfo: info))
    }

    @MainActor
    func testNotificationButtonsMarkAndDownload() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let progress = ReadingProgressStore(defaults: defaults, key: "progress"), library = LibraryStore(filename: nil), feed = UpdatesFeed(filename: nil)
        let downloads = DownloadManager(registry: SourceRegistry(repositories: [], defaults: defaults), root: folder)
        downloads.pause()
        let manga = Manga(id: "m", sourceID: "s", title: "M")
        let chapters = (1...3).map { Chapter(id: "c\($0)", title: "", chapterNumber: "\($0)") }
        feed.record([(manga, chapters)])
        func press(_ action: String) {
            ChapterAlerts.perform(action, mangaKey: manga.key, chapterIDs: ["c2", "c3"], library: library, progress: progress, downloads: downloads, feed: feed)
        }
        press(ChapterAlerts.markReadAction)
        XCTAssertEqual(progress.readChapters[manga.key], ["c2", "c3"])
        XCTAssertTrue(downloads.queue.isEmpty)
        press(ChapterAlerts.downloadAction)
        XCTAssertEqual(downloads.queue.map(\.chapter.id), ["c2", "c3"])
    }

    func testOnlyRealFailuresOfferToLoadMoreAgain() {
        XCTAssertTrue(SearchViewModel.isPastTheEnd(RepositoryError.requestFailed("Site returned HTTP 404.")))
        XCTAssertFalse(SearchViewModel.isPastTheEnd(RepositoryError.requestFailed("Site could not be reached.")))
        XCTAssertTrue(SearchViewModel.isPastTheEnd(RepositoryError.decodingFailed))
    }

    func testWidgetLinks() throws {
        var components = URLComponents()
        components.scheme = "kotatsu"
        components.host = "read"
        components.queryItems = [URLQueryItem(name: "key", value: "TOPMANHUA:/manhua/a&b=c/")]
        XCTAssertEqual(AppRoute(url: try XCTUnwrap(components.url)), .read("TOPMANHUA:/manhua/a&b=c/"))
        XCTAssertNil(AppRoute(url: try XCTUnwrap(URL(string: "kotatsu://history"))))
        XCTAssertNil(AppRoute(url: try XCTUnwrap(URL(string: "https://read/?key=x"))))
    }

    func testLeftOffFilter() {
        let now = Date()
        let old = now.addingTimeInterval(-40 * 86_400)
        XCTAssertTrue(LibraryFilter.leftOff.includes(unread: 3, newChapters: 0, started: true, lastRead: old, now: now))
        XCTAssertFalse(LibraryFilter.leftOff.includes(unread: 0, newChapters: 0, started: true, lastRead: old, now: now))
        XCTAssertFalse(LibraryFilter.leftOff.includes(unread: 3, newChapters: 0, started: true, lastRead: now, now: now))
        XCTAssertFalse(LibraryFilter.leftOff.includes(unread: 3, newChapters: 0, started: false, lastRead: nil, now: now))
    }

    func testManyImagesLoadTogether() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 80)).image { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 80)) }
        let data = try XCTUnwrap(image.pngData())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = (0..<12).map { folder.appendingPathComponent("\($0).png") }
        for file in files { try data.write(to: file) }
        let loader = ImageLoader()
        let count = await withTaskGroup(of: Bool.self) { group in
            for file in files { group.addTask { (try? await loader.image(for: file)) != nil } }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        XCTAssertEqual(count, 12)
    }

    func testPicturesNobodyWaitsForStop() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SilentPictures.self]
        let loader = ImageLoader(configuration: configuration)
        func wait(until isDone: () -> Bool) async throws {
            for _ in 0..<100 where !isDone() { try await Task.sleep(for: .milliseconds(50)) }
        }
        let passed = URL(string: "https://pictures.test/passed.jpg")!, kept = URL(string: "https://pictures.test/kept.jpg")!
        let cell = Task { try await loader.image(for: passed, maxWidth: 600, givesUp: true) }
        let reader = Task { try await loader.image(for: kept, maxWidth: 600) }
        try await wait { SilentPictures.started.isSuperset(of: [passed, kept]) }
        let second = Task { try await loader.image(for: kept, maxWidth: 600, givesUp: true) }
        try await Task.sleep(for: .milliseconds(100))
        cell.cancel()
        second.cancel()
        try await wait { SilentPictures.stopped.contains(passed) }
        XCTAssertTrue(SilentPictures.stopped.contains(passed))
        XCTAssertFalse(SilentPictures.stopped.contains(kept), "the reader still waits for it")
        do {
            _ = try await cell.value
            XCTFail("there is no such picture")
        } catch {}
        reader.cancel()
    }
}

@MainActor
final class SmallerPicturesTests: XCTestCase {
    func testOnlyPublicPicturesGoThroughTheService() throws {
        let address = try XCTUnwrap(SmallerPictures.address(for: XCTUnwrap(URL(string: "https://cdn.site.test/a b.jpg?x=1&y=2".replacingOccurrences(of: " ", with: "%20")))))
        XCTAssertEqual(address.host, "wsrv.nl")
        let items = URLComponents(url: address, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first { $0.name == "url" }?.value, "https://cdn.site.test/a%20b.jpg?x=1&y=2")
        for text in ["file:///a.jpg", "http://192.168.1.4:25600/a.jpg", "http://nas/a.jpg", "https://comics.local/a.jpg", "https://uploads.mangadex.org/a.jpg",
                     "https://me:secret@site.test/a.jpg", "http://[fe80::1]/a.jpg"] {
            XCTAssertNil(try SmallerPictures.address(for: XCTUnwrap(URL(string: text))), text)
        }
    }

    func testASiteThatRefusesIsLeftAlone() {
        var hosts = RefusingHosts()
        hosts.record("a.test", worked: false)
        XCTAssertFalse(hosts.refuses("a.test"))
        hosts.record("a.test", worked: false)
        XCTAssertTrue(hosts.refuses("a.test"))
        XCTAssertFalse(hosts.refuses("b.test"))
    }

    func testThePictureComesFromTheSiteWhenTheServiceHasNone() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PicturesWithoutService.self]
        let loader = ImageLoader(configuration: configuration, makesSmaller: { true })
        let data = try await loader.data(for: XCTUnwrap(URL(string: "https://pictures.test/page.png")))
        XCTAssertTrue(DownloadManager.isPicture(data))
        XCTAssertEqual(PicturesWithoutService.asked, ["wsrv.nl", "pictures.test"])
    }
}

/// The service answers "not found", the site has the picture.
private final class PicturesWithoutService: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var hosts: [String] = []
    static var asked: [String] { lock.withLock { hosts } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host else { return }
        Self.lock.withLock { Self.hosts.append(host) }
        let isService = host == SmallerPictures.host
        let response = HTTPURLResponse(url: url, statusCode: isService ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let picture = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
        client?.urlProtocol(self, didLoad: isService ? Data("{}".utf8) : picture)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Never answers, and notes which pictures were asked for and given up on.
private final class SilentPictures: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: (started: Set<URL>, stopped: Set<URL>) = ([], [])
    static var started: Set<URL> { lock.withLock { log.started } }
    static var stopped: Set<URL> { lock.withLock { log.stopped } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { if let url = request.url { Self.lock.withLock { _ = Self.log.started.insert(url) } } }
    override func stopLoading() { if let url = request.url { Self.lock.withLock { _ = Self.log.stopped.insert(url) } } }
}
