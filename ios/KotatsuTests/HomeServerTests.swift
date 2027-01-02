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

    @MainActor
    func testReadMarksWaitForTheServer() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "marks-\(UUID().uuidString)"))
        var isAway = true
        var sent: [String] = []
        let send: ServerMarks.Send = { title, chapter, read in
            if title.hasPrefix("KOMGA_A"), isAway { throw RepositoryError.requestFailed("Home could not be reached.") }
            if chapter == "gone" { throw RepositoryError.requestFailed("Home returned HTTP 404.") }
            sent.append("\(title) \(chapter) \(read)")
        }
        let marks = ServerMarks(defaults: defaults, send: send)
        marks.add(mangaKey: "KOMGA_A:s1", chapterIDs: ["b1", "b2", "gone"], read: true)
        marks.add(mangaKey: "KOMGA_B:s2", chapterIDs: ["b9"], read: true)
        await marks.sendAll()
        XCTAssertEqual(sent, ["KOMGA_B:s2 b9 true"], "one server that is away doesn't hold up the other")
        marks.add(mangaKey: "KOMGA_A:s1", chapterIDs: ["b2"], read: false)

        isAway = false
        let later = ServerMarks(defaults: defaults, send: send)
        XCTAssertTrue(later.isWaiting(mangaKey: "KOMGA_A:s1", chapterID: "b1"))
        await later.sendAll()
        XCTAssertEqual(sent.dropFirst(), ["KOMGA_A:s1 b1 true", "KOMGA_A:s1 b2 false"])
        XCTAssertTrue(later.waiting.isEmpty, "a book that is gone isn't tried for ever")
        XCTAssertTrue(ServerMarks(defaults: defaults, send: send).waiting.isEmpty)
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

    func testOwnHeadersStayWithTheServer() throws {
        XCTAssertEqual(HomeServer.headers(in: " CF-Access-Client-Id: a.access \n\nCF-Access-Client-Secret:b:c"),
                       ["CF-Access-Client-Id": "a.access", "CF-Access-Client-Secret": "b:c"])
        XCTAssertEqual(HomeServer.headers(in: " \n"), [:])
        XCTAssertNil(HomeServer.headers(in: "no header"))
        XCTAssertNil(HomeServer.headers(in: "Name:"))
        XCTAssertNil(HomeServer.headers(in: "Two words: x"))

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "home-headers-\(UUID().uuidString)"))
        let servers = HomeServers(defaults: defaults, readKey: { _ in nil }, writeKey: { _, _ in })
        servers.add(server, apiKey: "secret", headers: "X-Door: open\nX-API-Key: wrong")
        XCTAssertEqual(servers.headers(for: server.baseURL.appendingPathComponent("api")), ["X-Door": "open", "X-API-Key": "secret"])
        XCTAssertTrue(servers.headers(for: URL(string: "https://example.com/")!).isEmpty)
        XCTAssertFalse(String(decoding: try XCTUnwrap(defaults.data(forKey: "kotatsu.home-servers.v1")), as: UTF8.self).contains("open"))
        let start = server.baseURL.appendingPathComponent("api")
        var request = URLRequest(url: URL(string: "https://example.com/login")!)
        request.allHTTPHeaderFields = ["X-Door": "open", "X-API-Key": "secret", "Accept": "*/*"]
        XCTAssertEqual(servers.redirected(request, from: start).allHTTPHeaderFields, ["Accept": "*/*"])
        request.url = server.baseURL.appendingPathComponent("other")
        XCTAssertEqual(servers.redirected(request, from: start).value(forHTTPHeaderField: "X-Door"), "open")
        servers.add(server, apiKey: "secret")
        XCTAssertEqual(servers.headers(for: server.baseURL), ["X-API-Key": "secret"])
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

    func testThePlaceForTheServer() throws {
        let request = try KomgaRepository(server: server).placeRequest(bookID: "b1", page: 4)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(request.httpBody.map { String(decoding: $0, as: UTF8.self) }, #"{"completed":false,"page":5}"#)
    }

    @MainActor
    func testThePlaceFromAnotherDevice() throws {
        let suite = "HomeServerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ReadingProgressStore(defaults: defaults)
        let manga = Manga(id: "m", sourceID: server.id, title: "M")
        let chapters = ["b1", "b2", "b3"].map { Chapter(id: $0, title: $0) }
        func book(_ id: String, page: Int, done: Bool, _ date: String) -> [String: Any] {
            ["id": id, "media": ["pagesCount": 10] as [String: Any], "readProgress": ["page": page, "completed": done, "readDate": date] as [String: Any]]
        }
        let noon = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-05-01T12:00:00Z"))
        let reading = KomgaRepository.parseReading([book("b1", page: 10, done: true, "2026-05-01T11:00:00Z"), book("b2", page: 4, done: false, "2026-05-01T12:00:00.123Z"), ["id": "b3"]])
        XCTAssertEqual(reading.finished, ["b1"])
        XCTAssertEqual(reading.places.map(\.pageIndex), [9, 3])

        store.takeOver(reading, manga: manga, chapters: chapters)
        XCTAssertEqual(store.progress(for: manga.key)?.chapterID, "b2")
        XCTAssertEqual(store.progress(for: manga.key)?.pageIndex, 3)
        XCTAssertEqual(store.readChapters[manga.key], ["b1"])

        // Read on here since, or just before the server's clock says so.
        store.save(manga: manga, chapter: chapters[1], pageIndex: 6, pageCount: 10, now: noon.addingTimeInterval(-20))
        store.takeOver(reading, manga: manga, chapters: chapters)
        XCTAssertEqual(store.progress(for: manga.key)?.pageIndex, 6)
        // Marking an old chapter as read doesn't move the place back to it.
        store.save(manga: manga, chapter: chapters[2], pageIndex: 2, pageCount: 10, now: noon)
        store.takeOver(KomgaRepository.parseReading([book("b1", page: 10, done: true, "2026-05-02T12:00:00Z")]), manga: manga, chapters: chapters)
        XCTAssertEqual(store.progress(for: manga.key)?.chapterID, "b3")
        store.setPrivate(true, mangaKey: manga.key)
        store.takeOver(KomgaRepository.parseReading([book("b2", page: 9, done: false, "2026-05-03T12:00:00Z")]), manga: manga, chapters: chapters)
        XCTAssertEqual(store.progress(for: manga.key)?.chapterID, "b3")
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

    /// A server that moved, or is reached another way from outside, keeps its titles and its key.
    func testAServerWithTwoAddresses() async throws {
        let suite = "HomeServerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let servers = HomeServers(defaults: defaults, readKey: { _ in nil }, writeKey: { _, _ in })
        servers.add(server, apiKey: "secret")
        let page = URLRequest(url: try XCTUnwrap(URL(string: "http://192.168.1.5:25600/komga/api/books/1%202?x=1")))
        func asked(_ request: URLRequest, isOut: Bool, silent: String = "-", now: Date = Date()) async throws -> [String] {
            var tried: [String] = []
            _ = try await servers.send(request, isOut: isOut, now: now) { request -> Int in
                let address = request.url?.absoluteString ?? ""
                tried.append(address)
                if address.contains(silent) { throw URLError(.timedOut) }
                return 1
            }
            return tried
        }
        let first = try await asked(page, isOut: true)
        XCTAssertEqual(first, ["http://192.168.1.5:25600/komga/api/books/1%202?x=1"])

        servers.setAddresses(server.id, main: URL(string: "http://192.168.1.9:25600")!, away: URL(string: "https://comics.example.com/k")!)
        let home = "http://192.168.1.9:25600/api/books/1%202?x=1", away = "https://comics.example.com/k/api/books/1%202?x=1"
        let atHome = try await asked(page, isOut: false), outside = try await asked(page, isOut: true)
        XCTAssertEqual(atHome, [home])
        XCTAssertEqual(outside, [away])
        let now = Date()
        let otherWifi = try await asked(page, isOut: false, silent: "192.168", now: now)
        XCTAssertEqual(otherWifi, [home, away])
        let next = try await asked(page, isOut: false, silent: "192.168", now: now.addingTimeInterval(60))
        XCTAssertEqual(next, [away], "It doesn't wait for the home address each time")
        let later = try await asked(page, isOut: false, now: now.addingTimeInterval(3600))
        XCTAssertEqual(later, [home])
        let stranger = try await asked(URLRequest(url: URL(string: "https://example.com/a")!), isOut: true)
        XCTAssertEqual(stranger, ["https://example.com/a"])

        XCTAssertEqual(servers.headers(for: URL(string: away)!)["X-API-Key"], "secret")
        XCTAssertNil(servers.headers(for: URL(string: "https://comics.example.com/other")!)["X-API-Key"])
        XCTAssertEqual(servers.all.map(\.id), [server.id])
        XCTAssertEqual(HomeServers(defaults: defaults, readKey: { _ in nil }, writeKey: { _, _ in }).all.first?.away?.host, "comics.example.com")
    }

    // MARK: OPDS catalogs

    private let kavitaKey = "0b1c2d3e-aaaa-bbbb-cccc-1234567890ab"

    private func kavita() -> (CatalogRepository, URL) {
        let (catalog, login) = HomeServerLogin.split(path: "/api/opds/\(kavitaKey)", user: "", password: "")
        let server = HomeServer(name: "Shelf", baseURL: URL(string: "http://nas:5000")!, catalog: catalog)
        return (CatalogRepository(server: server, login: login), URL(string: "http://nas:5000/api/opds/\(kavitaKey)")!)
    }

    func testAKeyInTheAddressIsNeverSaved() throws {
        let (catalog, login) = HomeServerLogin.split(path: "/api/opds/\(kavitaKey)", user: "", password: "")
        XCTAssertEqual(catalog, "/api/opds/KOTATSU-KEY-0-")
        XCTAssertEqual(login.keys, [kavitaKey])
        XCTAssertEqual(HomeServerLogin.split(path: "/opds/v1.2/catalog", user: "", password: "").catalog, "/opds/v1.2/catalog")

        let suite = "HomeServerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let servers = HomeServers(defaults: defaults, readKey: { _ in nil }, writeKey: { _, _ in })
        let server = HomeServer(name: "Shelf", baseURL: URL(string: "http://nas:5000")!, catalog: catalog)
        let secret = HomeServerLogin(keys: [kavitaKey], user: "ann", password: "pw")
        servers.add(server, apiKey: String(decoding: try JSONEncoder().encode(secret), as: UTF8.self))
        XCTAssertFalse(String(decoding: try XCTUnwrap(defaults.data(forKey: "kotatsu.home-servers.v1")), as: UTF8.self).contains(kavitaKey))
        XCTAssertTrue(HomeServer.isServer(server.id))
        let sealed = try XCTUnwrap(URL(string: "http://nas:5000/api/image/cover?apiKey=KOTATSU-KEY-0-&id=1"))
        XCTAssertEqual(servers.opened(sealed).absoluteString, "http://nas:5000/api/image/cover?apiKey=\(kavitaKey)&id=1")
        XCTAssertEqual(servers.headers(for: sealed), ["Authorization": "Basic YW5uOnB3"])
        let elsewhere = try XCTUnwrap(URL(string: "http://other:5000/?apiKey=KOTATSU-KEY-0-"))
        XCTAssertEqual(servers.opened(elsewhere), elsewhere)
        XCTAssertTrue(servers.headers(for: elsewhere).isEmpty)
    }

    func testReadingACatalog() async throws {
        let (site, page) = kavita()
        let stream = "/api/opds/\(kavitaKey)/image?chapterId=7&amp;pageNumber={pageNumber}"
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:p5="http://vaemendis.net/opds-pse/ns">
          <title>Moon Ledger - Storyline</title>
          <link rel="next" type="application/atom+xml" href="/api/opds/\(kavitaKey)/series/1?pageNumber=2"/>
          <entry><title>Continue Reading from: Chapter 7</title>
            <link rel="http://vaemendis.net/opds-pse/stream" type="image/jpeg" href="\(stream)" p5:count="3"/></entry>
          <entry><title>⬤ Volume 2</title>
            <link rel="http://opds-spec.org/image/thumbnail" type="image/jpeg" href="/api/image/chapter-cover?chapterId=2&amp;apiKey=\(kavitaKey)"/>
            <link rel="http://opds-spec.org/acquisition/open-access" type="application/vnd.comicbook+zip" href="/x.cbz"/>
            <link rel="http://vaemendis.net/opds-pse/stream" type="image/jpeg" href="/pages/2/{pageNumber}?w={maxWidth}" p5:count="2"/></entry>
          <entry><title>◔ Chapter 7</title>
            <link rel="http://vaemendis.net/opds-pse/stream" type="image/jpeg" href="\(stream)" p5:count="3" p5:lastRead="1"/></entry>
        </feed>
        """
        let folder = site.read(try XCTUnwrap(CatalogFeed(Data(xml.utf8))), on: page)
        XCTAssertEqual(folder.title, "Moon Ledger")
        XCTAssertTrue(folder.isTitle)
        XCTAssertEqual(folder.next, "/api/opds/KOTATSU-KEY-0-/series/1?pageNumber=2")
        let titles = site.titles(in: folder)
        XCTAssertEqual(titles.map(\.title), ["Volume 2", "Chapter 7"])
        XCTAssertFalse(titles.contains { $0.id.contains(kavitaKey) || ($0.coverURL?.absoluteString ?? "").contains(kavitaKey) })
        guard case .comic(let volume, _, let isRead) = folder.items[0], case .comic(let chapter, _, let isOtherRead) = folder.items[1] else { return XCTFail() }
        XCTAssertTrue(isRead)
        XCTAssertFalse(isOtherRead)
        XCTAssertEqual(volume.volumeNumber, "2")
        XCTAssertNil(volume.chapterNumber)
        XCTAssertEqual(chapter.chapterNumber, "7")
        let pages = try await site.chapterPages(chapterID: volume.id)
        XCTAssertEqual(pages.map(\.url.absoluteString), ["http://nas:5000/pages/2/0?w=2000", "http://nas:5000/pages/2/1?w=2000"])
        let single = try await site.mangaDetails(id: titles[1].id)
        XCTAssertEqual(single.chapters.map(\.id), [chapter.id])
        XCTAssertEqual(single.manga.id, titles[1].id)
    }

    func testFoldersFilesAndSearch() throws {
        let (site, page) = kavita()
        let xml = """
        <atom:feed xmlns:atom="http://www.w3.org/2005/Atom" xmlns:thr="http://purl.org/syndication/thread/1.0"><atom:title>Home</atom:title>
          <atom:link rel="search" type="application/opensearchdescription+xml" href="search"/>
          <atom:entry><atom:title>All &amp; more</atom:title><atom:content type="html">&lt;b&gt;Every&lt;/b&gt; one</atom:content>
            <atom:link rel="subsection" type="application/atom+xml;profile=opds-catalog;kind=navigation" href="/all" thr:count="9"/></atom:entry>
          <atom:entry><atom:title>Loose</atom:title>
            <atom:link rel="http://opds-spec.org/acquisition" type="application/x-cbz" href="/get/1"/></atom:entry>
        </atom:feed>
        """
        let feed = try XCTUnwrap(CatalogFeed(Data(xml.utf8)))
        XCTAssertEqual(feed.search?.href, "search")
        let folder = site.read(feed, on: page)
        XCTAssertFalse(folder.isTitle)
        XCTAssertEqual(folder.items.map(\.id), ["folder /all", "file http://nas:5000/get/1"])
        XCTAssertEqual(site.titles(in: folder).first?.title, "All & more")
        XCTAssertEqual(site.titles(in: folder).first?.description, "Every one")
        XCTAssertNil(CatalogFeed(Data("<html><body/></html>".utf8)))

        let description = #"<OpenSearchDescription><Url type="text/html" template="/web?q={searchTerms}"/><Url type="application/atom+xml" template="/find?q={searchTerms}&amp;page={startPage?}"/></OpenSearchDescription>"#
        let template = try XCTUnwrap(CatalogFeed.searchTemplate(Data(description.utf8)))
        XCTAssertEqual(CatalogRepository.fill(template, with: "moon & sun"), "/find?q=moon%20%26%20sun&page=")
    }
}
