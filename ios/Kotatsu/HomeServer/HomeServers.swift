import Foundation

/// A server the reader runs at home: Komga, or any that has an OPDS catalog. The address is saved in the settings and the
/// key or login in the Keychain.
struct HomeServer: Codable, Equatable, Identifiable, Sendable {
    static let idPrefix = "KOMGA_"
    static let catalogPrefix = "OPDS_"

    let name: String
    let baseURL: URL
    /// Where the OPDS catalog starts, without its key. Komga servers have none.
    var catalog: String?
    /// Set when the Keychain also has headers of the reader's own for this server.
    var hasHeaders: Bool?
    /// Where the server is now, when that changed. Saved titles and covers go on using `baseURL`.
    var moved: URL?
    /// Where the same server is found from outside the home.
    var away: URL?

    var id: String {
        (catalog == nil ? Self.idPrefix : Self.catalogPrefix) + (baseURL.absoluteString + (catalog ?? "")).uppercased().map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
    }

    static func isServer(_ sourceID: String) -> Bool { sourceID.hasPrefix(idPrefix) || sourceID.hasPrefix(catalogPrefix) }

    /// "192.168.1.5:25600" is http://192.168.1.5:25600, and "comics.example.com/komga/" is https://comics.example.com/komga.
    static func address(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if text.range(of: "://") == nil {
            let host = text.prefix { $0 != "/" && $0 != ":" }.lowercased()
            text = (isAtHome(host) ? "http://" : "https://") + text
        }
        guard let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        var clean = URLComponents()
        clean.scheme = scheme
        clean.host = host
        clean.port = parts.port
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        clean.path = path
        return clean.url
    }

    /// Names without a dot, ".local" names and plain IP addresses. Only these may go without encryption.
    static func isAtHome(_ host: String) -> Bool {
        !host.contains(".") || host.hasSuffix(".local") || host.allSatisfy { $0.isNumber || $0 == "." }
    }

    /// Headers typed one to a line, "Name: value". Cloudflare Access, Authelia and the like ask for them.
    /// Nil when a line isn't one.
    static func headers(in text: String) -> [String: String]? {
        var found: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            let isName = name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0)) }
            guard !name.isEmpty, isName, !value.isEmpty else { return nil }
            found[name] = value
        }
        return found
    }

    /// Whether an address belongs to this server, so that its key may be sent there.
    func owns(_ url: URL) -> Bool { address(of: url) != nil }

    /// The one of the server's addresses that a link starts with.
    private func address(of url: URL) -> URL? {
        [baseURL, moved, away].compactMap { $0 }.first { base in
            url.scheme?.lowercased() == base.scheme && url.host?.lowercased() == base.host && url.port == base.port
                && (url.path + "/").hasPrefix(base.path + "/")
        }
    }

    /// The same link at the addresses where the server may be now, the likely one first. Empty when it only has its first address.
    func routes(for url: URL, awayFirst: Bool) -> [URL] {
        guard moved != nil || away != nil, let start = address(of: url) else { return [] }
        let home = moved ?? baseURL
        let places = away.map { awayFirst ? [$0, home] : [home, $0] } ?? [home]
        return places.compactMap { place in
            guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true), let old = URLComponents(url: start, resolvingAgainstBaseURL: true),
                  let new = URLComponents(url: place, resolvingAgainstBaseURL: true) else { return nil }
            (parts.scheme, parts.host, parts.port) = (new.scheme, new.host, new.port)
            parts.percentEncodedPath = new.percentEncodedPath + parts.percentEncodedPath.dropFirst(old.percentEncodedPath.count)
            return parts.url
        }
    }
}

/// What opens an OPDS catalog: the keys in its address, and a name and password if the server asks for them.
struct HomeServerLogin: Codable, Equatable, Sendable {
    static let placeholder = "KOTATSU-KEY-"

    var keys: [String] = []
    var user = ""
    var password = ""

    /// Takes the keys out of a catalog's path: Kavita's ".../api/opds/<key>", and anything else that looks like one.
    static func split(path: String, user: String, password: String) -> (catalog: String, login: HomeServerLogin) {
        let parts = path.split(separator: "/").map(String.init)
        let keys = parts.enumerated().filter { index, part in
            let followsKavita = index >= 2 && parts[index - 1].lowercased() == "opds" && parts[index - 2].lowercased() == "api"
            let looksRandom = part.count >= 16 && part.contains(where: \.isNumber) && part.allSatisfy { $0.isLetter || $0.isNumber || "-_".contains($0) }
            return followsKavita || looksRandom
        }.map(\.element)
        let login = HomeServerLogin(keys: keys, user: user, password: password)
        return (login.seal(path.isEmpty ? "/" : path), login)
    }

    func seal(_ text: String) -> String {
        keys.enumerated().reduce(text) { $0.replacingOccurrences(of: $1.element, with: "\(Self.placeholder)\($1.offset)-") }
    }

    func open(_ url: URL) -> URL {
        let text = url.absoluteString
        guard text.contains(Self.placeholder) else { return url }
        return URL(string: keys.enumerated().reduce(text) { $0.replacingOccurrences(of: "\(Self.placeholder)\($1.offset)-", with: $1.element) }) ?? url
    }

    var headers: [String: String] {
        user.isEmpty ? [:] : ["Authorization": "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()]
    }
}

/// The saved servers. Covers and pages are loaded in many places, so the image loader asks here for the key.
final class HomeServers: @unchecked Sendable {
    static let shared = HomeServers()

    private static let key = "kotatsu.home-servers.v1"
    private static let headersSuffix = ".headers"
    private let lock = NSLock()
    private let defaults: UserDefaults
    private let readKey: @Sendable (String) -> String?
    private let writeKey: @Sendable (String?, String) -> Void
    private var saved: [HomeServer]
    private var keys: [String: String] = [:]
    /// When a server last answered at its other address after the one at home didn't.
    private var answeredAway: [String: Date] = [:]

    init(defaults: UserDefaults = .standard, readKey: @escaping @Sendable (String) -> String? = Keychain.get,
         writeKey: @escaping @Sendable (String?, String) -> Void = { Keychain.set($0, for: $1) }) {
        self.defaults = defaults
        self.readKey = readKey
        self.writeKey = writeKey
        saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([HomeServer].self, from: $0) } ?? []
    }

    var all: [HomeServer] { lock.withLock { saved } }

    func setAddresses(_ id: String, main: URL, away: URL?) {
        lock.withLock {
            guard let index = saved.firstIndex(where: { $0.id == id }) else { return }
            // A catalog's path is in its links already.
            func place(_ url: URL) -> URL {
                guard saved[index].catalog != nil, var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url }
                parts.path = ""
                return parts.url ?? url
            }
            saved[index].moved = place(main) == saved[index].baseURL ? nil : place(main)
            saved[index].away = away.map(place)
            answeredAway[id] = nil
            store()
        }
    }

    /// Sends a request to where its server is now: at home first, or at its other address on mobile data. The other one
    /// is tried when there's no answer. Requests to anything else go out as they are.
    func send<T>(_ request: URLRequest, isOut: Bool = !NetworkStatus.shared.isOnUnmeteredNetwork, now: Date = Date(), _ load: (URLRequest) async throws -> T) async throws -> T {
        guard let url = request.url, let server = all.first(where: { $0.owns(url) }) else { return try await load(request) }
        // Asking at home again after a while, in case the phone is back there.
        let wasAway = lock.withLock { answeredAway[server.id].map { now.timeIntervalSince($0) < 15 * 60 } ?? false }
        let routes = server.routes(for: url, awayFirst: isOut || wasAway)
        guard let first = routes.first else { return try await load(request) }
        var attempt = request
        attempt.url = first
        guard routes.count > 1 else { return try await load(attempt) }
        attempt.timeoutInterval = min(request.timeoutInterval, 15)
        do {
            return try await load(attempt)
        } catch let error as URLError where SiteMoves.canMeanMoved(error.code) {
            attempt.url = routes[1]
            attempt.timeoutInterval = request.timeoutInterval
            let answer = try await load(attempt)
            lock.withLock { answeredAway[server.id] = isOut || wasAway ? nil : now }
            return answer
        }
    }

    /// `headers` go with everything asked from the server, one to a line.
    func add(_ server: HomeServer, apiKey: String, headers: String = "") {
        let extra = HomeServer.headers(in: headers) ?? [:]
        var server = server
        server.hasHeaders = extra.isEmpty ? nil : true
        lock.withLock {
            saved.removeAll { $0.id == server.id }
            saved.append(server)
            keys[server.id] = apiKey
            keys[server.id + Self.headersSuffix] = extra.isEmpty ? nil : headers
            store()
        }
        writeKey(extra.isEmpty ? nil : headers, "home-server." + server.id + Self.headersSuffix)
        writeKey(apiKey, "home-server." + server.id)
    }

    func remove(_ id: String) {
        lock.withLock {
            saved.removeAll { $0.id == id }
            keys[id] = nil
            keys[id + Self.headersSuffix] = nil
            store()
        }
        writeKey(nil, "home-server." + id + Self.headersSuffix)
        writeKey(nil, "home-server." + id)
    }

    private func store() { defaults.set(try? JSONEncoder().encode(saved), forKey: Self.key) }

    /// The login of a server with an OPDS catalog.
    func login(for id: String) -> HomeServerLogin? { lock.withLock { login(id) } }

    private func login(_ id: String) -> HomeServerLogin? {
        secret(id).flatMap { try? JSONDecoder().decode(HomeServerLogin.self, from: Data($0.utf8)) }
    }

    private func secret(_ id: String) -> String? {
        // Before the first unlock after a restart the Keychain has no answer yet, so a miss isn't kept.
        if keys[id] == nil { keys[id] = readKey("home-server." + id) }
        return keys[id]
    }

    /// Puts the key back in an address of a catalog. Other addresses stay as they are.
    func opened(_ url: URL) -> URL {
        guard url.absoluteString.contains(HomeServerLogin.placeholder) else { return url }
        return lock.withLock {
            guard let server = saved.first(where: { $0.catalog != nil && $0.owns(url) }) else { return url }
            return login(server.id)?.open(url) ?? url
        }
    }

    /// A request that is sent on to another address, without the server's key and headers unless it's still the same server.
    func redirected(_ request: URLRequest, from original: URL?) -> URLRequest {
        guard let original, let target = request.url else { return request }
        let secrets = headers(for: original)
        guard !secrets.isEmpty, headers(for: target) != secrets else { return request }
        var clean = request
        for name in secrets.keys { clean.setValue(nil, forHTTPHeaderField: name) }
        return clean
    }

    /// The key for an address on one of the servers; nothing for any other address.
    func headers(for url: URL) -> [String: String] {
        lock.withLock {
            guard let server = saved.first(where: { $0.owns(url) }) else { return [:] }
            let own = server.catalog != nil ? login(server.id)?.headers ?? [:] : secret(server.id).map { ["X-API-Key": $0] } ?? [:]
            guard server.hasHeaders == true, let extra = secret(server.id + Self.headersSuffix).flatMap(HomeServer.headers(in:)) else { return own }
            return extra.merging(own) { $1 }
        }
    }
}

/// Keeps a home server's key from following a request to another server.
final class HomeServerRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = HomeServerRedirects()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(HomeServers.shared.redirected(request, from: task.originalRequest?.url))
    }
}
