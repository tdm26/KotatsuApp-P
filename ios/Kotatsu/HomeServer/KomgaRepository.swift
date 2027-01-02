import Foundation
import UIKit

extension HomeServer {
    var repository: MangaRepository {
        if catalog != nil { return CatalogRepository(server: self) }
        return KomgaRepository(server: self)
    }
}

/// Reads the comics on the reader's own Komga server through its API.
struct KomgaRepository: MangaRepository, ReadingServer, @unchecked Sendable {
    static let pageSize = 30

    let server: HomeServer
    let client: SiteClient
    /// Used while a server is being added; saved servers get their key from `HomeServers`.
    private let apiKey: String?
    private let extraHeaders: [String: String]
    private let policyOverride: ContentPolicy?

    init(server: HomeServer, apiKey: String? = nil, extraHeaders: [String: String] = [:], session: URLSession = .shared, policy: ContentPolicy? = nil) {
        self.server = server
        self.apiKey = apiKey
        self.extraHeaders = extraHeaders
        client = SiteClient(baseURL: server.baseURL, name: server.name, session: session)
        policyOverride = policy
    }

    var source: MangaSource {
        MangaSource(id: server.id, name: server.name, language: "multi", coverage: "Your Komga server", domain: server.baseURL.host, family: "Komga")
    }
    var sortOrders: [MangaSortOrder] { [.updated, .newest, .alphabetical] }

    /// The address of a series in Komga's own web page: ".../series/0ABC".
    func titleIDs(for link: URL) -> [String] {
        let parts = link.pathComponents
        guard let place = parts.lastIndex(of: "series"), parts.indices.contains(place + 1) else { return [] }
        return [parts[place + 1]]
    }

    private func json(_ path: String, _ query: [(String, String)] = []) async throws -> Any {
        let url = client.url("/api/v1/" + path, query)
        return try await client.json(url, headers: apiKey.map { extraHeaders.merging(["X-API-Key": $0]) { $1 } } ?? HomeServers.shared.headers(for: url))
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        var items = [("page", String(page)), ("size", String(Self.pageSize))]
        let path: String
        if !query.isEmpty {
            path = "series"
            items.append(("search", query))
        } else if order == .alphabetical {
            path = "series"
            items.append(("sort", "metadata.titleSort,asc"))
        } else {
            path = order == .newest ? "series/new" : "series/updated"
        }
        let policy = SiteClient.currentPolicy(policyOverride)
        return Self.content(try await json(path, items)).compactMap(parseManga).filter { policy.allows($0.contentRating) }
    }

    private static func content(_ json: Any) -> [[String: Any]] {
        (json as? [String: Any])?["content"] as? [[String: Any]] ?? []
    }

    func parseManga(_ item: [String: Any]) -> Manga? {
        guard let id = item["id"] as? String else { return nil }
        let info = item["metadata"] as? [String: Any] ?? [:]
        let books = item["booksMetadata"] as? [String: Any] ?? [:]
        func text(_ values: Any?...) -> String { values.compactMap { $0 as? String }.first { !$0.isEmpty } ?? "" }
        let tags = info["genres"] as? [String] ?? []
        let rated = WordPressRepository.rating(for: tags)
        var seen = Set<String>()
        let people = (books["authors"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.filter { seen.insert($0).inserted }
        let status = ["ONGOING": "Ongoing", "ENDED": "Completed", "ABANDONED": "Cancelled", "HIATUS": "On hiatus"][info["status"] as? String ?? ""]
        return Manga(
            id: id, sourceID: server.id, title: text(info["title"], item["name"], id), description: text(info["summary"], books["summary"]),
            coverURL: client.url("/api/v1/series/\(id)/thumbnail"),
            contentRating: (info["ageRating"] as? Int ?? 0) >= 18 ? .pornographic : rated,
            webURL: client.url("/series/\(id)"), tags: tags, authors: people, status: status
        )
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        guard let info = try await json("series/\(id)") as? [String: Any], let manga = parseManga(info) else { throw RepositoryError.decodingFailed }
        guard SiteClient.currentPolicy(policyOverride).allows(manga.contentRating) else {
            throw RepositoryError.unavailable("This manga is hidden by your content setting.")
        }
        let books = try await json("series/\(id)/books", [("unpaged", "true"), ("media_status", "READY")])
        return MangaDetails(manga: manga, chapters: Self.parseBooks(Self.content(books)))
    }

    /// The books of a series that were read or begun, on any device.
    func reading(seriesID: String) async throws -> ServerReading {
        Self.parseReading(Self.content(try await json("series/\(seriesID)/books", [("unpaged", "true"), ("read_status", "READ"), ("read_status", "IN_PROGRESS")])))
    }

    static func parseReading(_ books: [[String: Any]]) -> ServerReading {
        let days = ISO8601DateFormatter()
        var reading = ServerReading()
        for book in books {
            guard let id = book["id"] as? String, let progress = book["readProgress"] as? [String: Any] else { continue }
            let isFinished = progress["completed"] as? Bool == true
            if isFinished { reading.finished.append(id) }
            let count = (book["media"] as? [String: Any])?["pagesCount"] as? Int ?? 0
            // Some versions add parts of a second, which the formatter doesn't take.
            let day = (progress["readDate"] as? String ?? progress["lastModified"] as? String)?.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
            guard count > 0, let page = progress["page"] as? Int, let date = day.flatMap(days.date) else { continue }
            reading.places.append(.init(chapterID: id, pageIndex: isFinished ? count - 1 : min(max(0, page - 1), count - 1), pageCount: count, date: date))
        }
        return reading
    }

    /// `page` counts from 0; the server's count starts at 1.
    func placeRequest(bookID: String, page: Int) throws -> URLRequest {
        var request = try markRequest(bookID: bookID, read: true)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["completed": false, "page": page + 1] as [String: Any], options: .sortedKeys)
        return request
    }

    /// Passes the place in an unfinished book on, so that another device can go on there.
    @MainActor
    func sendPlace(bookID: String, page: Int) {
        // The app may be on its way to the background.
        let task = UIApplication.shared.beginBackgroundTask(withName: "kotatsu-place")
        Task {
            do {
                _ = try await client.http.data(for: placeRequest(bookID: bookID, page: page))
            } catch {
                AppLog.record("The place didn't reach \(server.name): \(error.userMessage)")
            }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    func markRequest(bookID: String, read: Bool) throws -> URLRequest {
        let url = client.url("/api/v1/books/\(bookID)/read-progress")
        var request = URLRequest(url: url)
        request.httpMethod = read ? "PATCH" : "DELETE"
        for (name, value) in HomeServers.shared.headers(for: url) { request.setValue(value, forHTTPHeaderField: name) }
        if read {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["completed": true])
        }
        return request
    }

    /// Passes read marks on to the server they belong to, so that its other apps know too.
    @MainActor
    static func sendMarks(mangaKey: String, chapterIDs: [String], read: Bool) {
        guard SourceRegistry.shared.repository(for: ServerMarks.server(of: mangaKey)) is KomgaRepository else { return }
        ServerMarks.shared.add(mangaKey: mangaKey, chapterIDs: chapterIDs, read: read)
        Task { await ServerMarks.shared.sendAll() }
    }

    @MainActor
    static func sendMark(mangaKey: String, chapterID: String, read: Bool) async throws {
        guard let site = SourceRegistry.shared.repository(for: ServerMarks.server(of: mangaKey)) as? KomgaRepository else {
            throw RepositoryError.unavailable("This server was removed from the app.")
        }
        _ = try await site.client.http.data(for: site.markRequest(bookID: chapterID, read: read))
    }

    static func parseBooks(_ items: [[String: Any]]) -> [Chapter] {
        let days = DateFormatter()
        days.locale = Locale(identifier: "en_US_POSIX")
        days.dateFormat = "yyyy-MM-dd"
        let books = items.compactMap { item -> (place: Double, chapter: Chapter)? in
            guard let id = item["id"] as? String else { return nil }
            let info = item["metadata"] as? [String: Any] ?? [:]
            let place = (info["numberSort"] as? NSNumber)?.doubleValue ?? (item["number"] as? NSNumber)?.doubleValue ?? 0
            // The release date if the file has one, otherwise the day it was added.
            let day = info["releaseDate"] as? String ?? (item["created"] as? String).map { String($0.prefix(10)) }
            return (place, Chapter(id: id, title: info["title"] as? String ?? item["name"] as? String ?? "",
                                   chapterNumber: info["number"] as? String, publishedAt: day.flatMap(days.date)))
        }
        return books.sorted { $0.place < $1.place }.map(\.chapter)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let pages = try await json("books/\(chapterID)/pages") as? [[String: Any]] ?? []
        let urls = pages.compactMap { $0["number"] as? Int }.map { client.url("/api/v1/books/\(chapterID)/pages/\($0)") }
        guard !urls.isEmpty else { throw RepositoryError.unavailable("This book has no pages that can be shown as pictures.") }
        // The image loader adds the key, so it's never saved with a page.
        return SiteClient.pages(urls, headers: [:])
    }
}
