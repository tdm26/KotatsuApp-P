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
    func owns(_ url: URL) -> Bool {
        url.scheme?.lowercased() == baseURL.scheme && url.host?.lowercased() == baseURL.host && url.port == baseURL.port
            && (url.path + "/").hasPrefix(baseURL.path + "/")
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

    init(defaults: UserDefaults = .standard, readKey: @escaping @Sendable (String) -> String? = Keychain.get,
         writeKey: @escaping @Sendable (String?, String) -> Void = { Keychain.set($0, for: $1) }) {
        self.defaults = defaults
        self.readKey = readKey
        self.writeKey = writeKey
        saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([HomeServer].self, from: $0) } ?? []
    }

    var all: [HomeServer] { lock.withLock { saved } }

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
