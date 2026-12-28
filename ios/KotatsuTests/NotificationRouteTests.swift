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
}
