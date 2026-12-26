import XCTest
@testable import Kotatsu

final class HomeServerTests: XCTestCase {
    private let server = HomeServer(name: "Home", baseURL: URL(string: "http://192.168.1.5:25600/komga")!)

    func testAddresses() {
        func read(_ text: String) -> String? { HomeServer.address(text)?.absoluteString }
        XCTAssertEqual(read(" 192.168.1.5:25600 "), "http://192.168.1.5:25600")
        XCTAssertEqual(read("nas.local/komga/"), "http://nas.local/komga")
        XCTAssertEqual(read("Comics.Example.com"), "https://comics.example.com")
        XCTAssertEqual(read("http://nas:25600/"), "http://nas:25600")
        XCTAssertNil(read("my server"))
        XCTAssertNil(read("ftp://nas"))
        XCTAssertFalse(HomeServer.isAtHome("comics.example.com"))
    }

    func testTheKeyOnlyGoesToItsServer() throws {
        let suite = "HomeServerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let servers = HomeServers(defaults: defaults, readKey: { _ in "saved" }, writeKey: { _, _ in })
        servers.add(server, apiKey: "secret")
        func key(_ url: String) -> String? { servers.headers(for: URL(string: url)!)["X-API-Key"] }
        XCTAssertEqual(key("http://192.168.1.5:25600/komga/api/v1/books/1/pages/1"), "secret")
        XCTAssertNil(key("http://192.168.1.5:25600/komga-other/x"))
        XCTAssertNil(key("http://192.168.1.5:8080/komga/api"))
        XCTAssertNil(key("https://example.com/komga/api"))

        let later = HomeServers(defaults: defaults, readKey: { _ in "saved" }, writeKey: { _, _ in })
        XCTAssertEqual(later.all, [server])
        XCTAssertEqual(later.headers(for: server.baseURL.appendingPathComponent("api"))["X-API-Key"], "saved")
        XCTAssertFalse(String(decoding: try XCTUnwrap(defaults.data(forKey: "kotatsu.home-servers.v1")), as: UTF8.self).contains("secret"))
        later.remove(server.id)
        XCTAssertTrue(later.all.isEmpty)
    }

    func testReadingKomgasAnswers() throws {
        let site = KomgaRepository(server: server)
        let manga = try XCTUnwrap(site.parseManga([
            "id": "0A1", "name": "folder", "metadata": ["title": "Moon Ledger", "summary": "", "status": "ENDED", "genres": ["Drama"]] as [String: Any],
            "booksMetadata": ["summary": "From the first book", "authors": [["name": "Ann", "role": "writer"], ["name": "Ann", "role": "penciller"]]] as [String: Any]
        ]))
        XCTAssertEqual(manga.title, "Moon Ledger")
        XCTAssertEqual(manga.description, "From the first book")
        XCTAssertEqual(manga.authors, ["Ann"])
        XCTAssertEqual(manga.status, "Completed")
        XCTAssertEqual(manga.coverURL?.absoluteString, "http://192.168.1.5:25600/komga/api/v1/series/0A1/thumbnail")
        XCTAssertEqual(site.titleIDs(for: try XCTUnwrap(manga.webURL)), ["0A1"])
        XCTAssertEqual(site.parseManga(["id": "0A2", "metadata": ["title": "B", "ageRating": 18] as [String: Any]])?.contentRating, .pornographic)

        let books = KomgaRepository.parseBooks([
            ["id": "b10", "name": "v10", "number": 2, "created": "2026-01-02T10:00:00Z", "metadata": ["title": "Volume 10", "number": "10", "numberSort": 10.0] as [String: Any]],
            ["id": "b2", "name": "v2", "number": 1, "metadata": ["title": "Volume 2", "number": "2", "numberSort": 2.0, "releaseDate": "2020-05-01"] as [String: Any]]
        ])
        XCTAssertEqual(books.map(\.id), ["b2", "b10"])
        XCTAssertEqual(books.map(\.displayTitle), ["Volume 2", "Volume 10"])
        XCTAssertNotNil(books[0].publishedAt)
        XCTAssertNotNil(books[1].publishedAt)
    }

    func testMarksForTheServer() throws {
        let site = KomgaRepository(server: server)
        let read = try site.markRequest(bookID: "b1", read: true)
        XCTAssertEqual(read.url?.absoluteString, "http://192.168.1.5:25600/komga/api/v1/books/b1/read-progress")
        XCTAssertEqual(read.httpMethod, "PATCH")
        XCTAssertEqual(read.httpBody.map { String(decoding: $0, as: UTF8.self) }, #"{"completed":true}"#)
        XCTAssertEqual(try site.markRequest(bookID: "b1", read: false).httpMethod, "DELETE")
    }

    @MainActor
    func testOnlyMarksMadeHereArePassedOn() throws {
        let suite = "HomeServerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ReadingProgressStore(defaults: defaults)
        var sent: [String] = []
        store.marksChanged = { key, ids, read in sent.append("\(key) \(ids.joined(separator: ",")) \(read)") }
        let manga = Manga(id: "m", sourceID: "S", title: "M")
        store.addReadElsewhere(["1"], mangaKey: manga.key)
        store.setRead(true, chapterIDs: ["1", "2"], mangaKey: manga.key)
        store.save(manga: manga, chapter: Chapter(id: "3", title: ""), pageIndex: 4, pageCount: 5)
        store.save(manga: manga, chapter: Chapter(id: "3", title: ""), pageIndex: 4, pageCount: 5)
        store.setPrivate(true, mangaKey: manga.key)
        store.setRead(false, chapterIDs: ["1"], mangaKey: manga.key)
        XCTAssertEqual(sent, ["S:m 2 true", "S:m 3 true"])
        XCTAssertEqual(store.readChapters[manga.key], ["2", "3"])
    }
}
