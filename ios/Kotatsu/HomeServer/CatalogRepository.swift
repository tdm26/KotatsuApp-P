import Foundation

/// Servers whose other apps can have read something too.
protocol ReadingServer {
    func reading(seriesID: String) async throws -> ServerReading
}

/// What was read of a title, on any device.
struct ServerReading {
    struct Place: Equatable {
        let chapterID: String
        let pageIndex: Int
        let pageCount: Int
        let date: Date
    }

    /// The chapters that were read to the end.
    var finished: [String] = []
    /// Where each chapter was left, from servers that say when that was.
    var places: [Place] = []

    /// The place to go on from, if it's newer than the one on this device. A chapter that is known as read here says nothing
    /// new, and the minute makes up for clocks that differ a little.
    func newerPlace(than saved: ReadingProgress?, read: Set<String>) -> Place? {
        guard let latest = places.filter({ !($0.pageIndex >= $0.pageCount - 1 && read.contains($0.chapterID)) }).max(by: { $0.date < $1.date }) else { return nil }
        guard let saved else { return latest }
        if saved.chapterID == latest.chapterID, saved.pageIndex == latest.pageIndex { return nil }
        return latest.date.timeIntervalSince(saved.updatedAt) > 60 ? latest : nil
    }
}

/// Reads comics from a home server through its OPDS catalog. A page of the catalog that lists comics is a title, and the
/// comics on it are its chapters.
///
/// Many of these servers put a key in every address. Ids and covers end up in backups and the sync folder, so the key is
/// replaced by a placeholder everywhere and only put back when something is loaded (`HomeServerLogin`).
struct CatalogRepository: MangaRepository, ReadingServer, @unchecked Sendable {
    enum Item: Identifiable {
        case folder(Manga)
        case comic(Chapter, cover: URL?, isRead: Bool)
        case file(title: String, address: URL, ending: String, cover: URL?)

        var id: String {
            switch self {
            case .folder(let manga): return "folder " + manga.id
            case .comic(let chapter, _, _): return "comic " + chapter.id
            case .file(_, let address, _, _): return "file " + address.absoluteString
            }
        }
    }

    struct Folder {
        var title: String
        var items: [Item]
        var next: String?

        /// Nothing but comics that can be read here, so the whole page is one title.
        var isTitle: Bool {
            !items.isEmpty && items.allSatisfy { if case .comic = $0 { return true } else { return false } }
        }
    }

    private static let pageToken = "PAGENUMBER"
    private static let bookPrefix = "book "
    /// Kavita puts how far a title was read in front of its name.
    private static let progressMarks = CharacterSet(charactersIn: "⭘◔◑◕⬤").union(.whitespacesAndNewlines)

    let server: HomeServer
    let client: SiteClient
    /// Used while a server is being added; saved servers get their login from `HomeServers`.
    private let login: HomeServerLogin?
    private let extraHeaders: [String: String]

    init(server: HomeServer, login: HomeServerLogin? = nil, extraHeaders: [String: String] = [:], session: URLSession = .shared) {
        self.server = server
        self.login = login
        self.extraHeaders = extraHeaders
        client = SiteClient(baseURL: server.baseURL, name: server.name, session: session)
    }

    var source: MangaSource {
        MangaSource(id: server.id, name: server.name, language: "multi", coverage: "Your home server", domain: server.baseURL.host, family: "OPDS")
    }
    var sortOrders: [MangaSortOrder] { [.updated] }
    var rootPlace: String { server.catalog ?? "/" }

    func titleIDs(for link: URL) -> [String] { [] }

    // MARK: Places

    private func seal(_ text: String) -> String {
        login?.seal(text) ?? HomeServers.shared.login(for: server.id)?.seal(text) ?? text
    }

    /// Path and query for an address on this server, the whole address for any other. Without the key either way.
    func place(_ href: String, on page: URL) -> String? {
        guard let url = URL(string: href.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: page)?.absoluteURL,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        guard (HomeServers.shared.all.first { $0.id == server.id } ?? server).owns(url) else { return ["http", "https"].contains(parts.scheme ?? "") ? url.absoluteString : nil }
        return seal(parts.percentEncodedPath + (parts.percentEncodedQuery.map { "?" + $0 } ?? ""))
    }

    private func opened(_ place: String) -> (page: URL, headers: [String: String]) {
        let address = client.url(place)
        let page = login?.open(address) ?? HomeServers.shared.opened(address)
        var headers = ["Accept": "application/atom+xml, application/xml;q=0.9, */*;q=0.8"]
        headers.merge(login.map { server.owns(page) ? extraHeaders.merging($0.headers) { $1 } : [:] } ?? HomeServers.shared.headers(for: page)) { $1 }
        return (page, headers)
    }

    private func load(_ place: String) async throws -> (data: Data, page: URL) {
        let request = opened(place)
        return (try await client.http.data(for: request.page, headers: request.headers), request.page)
    }

    func folder(_ place: String) async throws -> Folder {
        let (data, page) = try await load(place)
        guard let feed = CatalogFeed(data) else { throw RepositoryError.unavailable("\(server.name) didn't answer with an OPDS catalog.") }
        return read(feed, on: page)
    }

    func read(_ feed: CatalogFeed, on page: URL) -> Folder {
        var items: [Item] = []
        for entry in feed.entries {
            let title = entry.title.trimmingCharacters(in: Self.progressMarks)
            let cover = entry.cover.flatMap { place($0.href, on: page) }.map { client.url($0) }
            if let stream = entry.stream {
                let template = stream.href.replacingOccurrences(of: "{pageNumber}", with: Self.pageToken).replacingOccurrences(of: "{maxWidth}", with: "2000")
                guard let place = place(template, on: page) else { continue }
                let isVolume = title.range(of: #"(?i)\bvol"#, options: .regularExpression) != nil && title.range(of: #"(?i)\bch"#, options: .regularExpression) == nil
                let number = SiteClient.chapterNumber(title)
                let chapter = Chapter(id: "\(stream.pageCount) \(place)", title: title, chapterNumber: isVolume ? nil : number, volumeNumber: isVolume ? number : nil)
                items.append(.comic(chapter, cover: cover, isRead: entry.title.hasPrefix("⬤") || stream.lastRead >= stream.pageCount))
            } else if let file = entry.file, let place = place(file.link.href, on: page) {
                items.append(.file(title: title, address: client.url(place), ending: file.ending, cover: cover))
            } else if let link = entry.folder, let place = place(link.href, on: page) {
                items.append(.folder(Manga(id: place, sourceID: server.id, title: title, description: entry.summary, coverURL: cover, authors: entry.authors)))
            }
        }
        // A "Continue from" entry at the top repeats a comic further down; the one in its own place is kept.
        var seen = Set<String>()
        items = items.reversed().filter { seen.insert($0.id).inserted }.reversed()
        var title = feed.title
        if title.hasSuffix(" - Storyline") { title.removeLast(" - Storyline".count) }
        return Folder(title: title.trimmingCharacters(in: Self.progressMarks), items: items, next: feed.next.flatMap { place($0, on: page) })
    }

    // MARK: Titles

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        guard page == 0 else { return [] }
        let (data, address) = try await load(rootPlace)
        guard let feed = CatalogFeed(data) else { throw RepositoryError.decodingFailed }
        if query.isEmpty {
            // What the catalog itself calls new.
            let folders = read(feed, on: address).items.compactMap { item -> Manga? in if case .folder(let manga) = item { return manga } else { return nil } }
            guard let fresh = folders.first(where: { $0.title.range(of: "recent|latest|new", options: [.regularExpression, .caseInsensitive]) != nil }) else { return [] }
            return titles(in: try await folder(fresh.id))
        }
        guard let search = feed.search else { return [] }
        var template: String? = search.href.contains("{searchTerms") ? search.href : nil
        var page = address
        if template == nil, let place = place(search.href, on: address) {
            let description = try await load(place)
            template = CatalogFeed.searchTemplate(description.data)
            page = description.page
        }
        guard let template, let found = place(Self.fill(template, with: query), on: page) else { return [] }
        return titles(in: try await folder(found))
    }

    /// Puts the words in a search address and drops its other, optional blanks.
    static func fill(_ template: String, with query: String) -> String {
        let words = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        return template.replacingOccurrences(of: #"\{searchTerms\??\}"#, with: NSRegularExpression.escapedTemplate(for: words), options: .regularExpression)
            .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
    }

    func titles(in folder: Folder) -> [Manga] {
        folder.items.compactMap { item in
            switch item {
            case .folder(let manga): return manga
            case .comic(let chapter, let cover, _): return single(chapter, cover: cover)
            case .file: return nil
            }
        }
    }

    /// One comic as a title of its own.
    func single(_ chapter: Chapter, cover: URL?) -> Manga {
        Manga(id: Self.bookPrefix + chapter.id + " " + chapter.title, sourceID: server.id, title: chapter.title, coverURL: cover)
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        if id.hasPrefix(Self.bookPrefix) {
            let parts = id.dropFirst(Self.bookPrefix.count).split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { throw RepositoryError.decodingFailed }
            let chapter = Chapter(id: parts[0] + " " + parts[1], title: parts[2])
            return MangaDetails(manga: single(chapter, cover: try await chapterPages(chapterID: chapter.id).first?.url), chapters: [chapter])
        }
        let (title, comics) = try await comics(at: id)
        guard !comics.isEmpty else { throw RepositoryError.unavailable("There are no comics on this page that can be read here.") }
        let cover = comics.lazy.compactMap(\.cover).first
        return MangaDetails(manga: Manga(id: id, sourceID: server.id, title: title.isEmpty ? comics[0].chapter.title : title, coverURL: cover), chapters: comics.map(\.chapter))
    }

    func reading(seriesID: String) async throws -> ServerReading {
        guard !seriesID.hasPrefix(Self.bookPrefix) else { return ServerReading() }
        return ServerReading(finished: try await comics(at: seriesID).comics.filter(\.isRead).map(\.chapter.id))
    }

    /// All comics of a page and the pages after it. A page with only folders, such as one for each volume, is read one level down.
    private func comics(at place: String, goesDeeper: Bool = true) async throws -> (title: String, comics: [(chapter: Chapter, cover: URL?, isRead: Bool)]) {
        var title = "", folders: [String] = []
        var found: [(chapter: Chapter, cover: URL?, isRead: Bool)] = []
        var next: String? = place
        var visited = Set<String>()
        while let current = next, visited.insert(current).inserted, visited.count <= 60 {
            let page = try await folder(current)
            if title.isEmpty { title = page.title }
            for item in page.items {
                switch item {
                case .comic(let chapter, let cover, let isRead): found.append((chapter, cover, isRead))
                case .folder(let manga): folders.append(manga.id)
                case .file: break
                }
            }
            next = page.next
        }
        if found.isEmpty, goesDeeper, folders.count <= 40 {
            for folder in folders { found += try await comics(at: folder, goesDeeper: false).comics }
        }
        var seen = Set<String>()
        return (title, found.filter { seen.insert($0.chapter.id).inserted })
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let parts = chapterID.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, let count = Int(parts[0]), count > 0 else { throw RepositoryError.decodingFailed }
        // The image loader adds the login, so it's never saved with a page.
        return SiteClient.pages((0..<count).map { client.url(parts[1].replacingOccurrences(of: Self.pageToken, with: String($0))) }, headers: [:])
    }

    /// Copies a whole comic to this device, for servers that don't hand out single pages.
    func download(title: String, address: URL, ending: String) async throws -> Manga {
        let request = opened(address.absoluteString)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
        let file = folder.appendingPathComponent(String((name.isEmpty ? "Comic" : name).prefix(80)) + "." + ending)
        try await client.http.file(for: request.page, headers: request.headers, to: file)
        return try await Task.detached(priority: .userInitiated) { try LocalRepository.importFile(at: file) }.value
    }
}
