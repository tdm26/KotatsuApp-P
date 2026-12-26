import Foundation

/// A Komga server the reader runs at home. The address is saved in the settings and the key in the Keychain.
struct HomeServer: Codable, Equatable, Identifiable, Sendable {
    static let idPrefix = "KOMGA_"

    let name: String
    let baseURL: URL

    var id: String {
        Self.idPrefix + baseURL.absoluteString.uppercased().map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
    }

    static func isServer(_ sourceID: String) -> Bool { sourceID.hasPrefix(idPrefix) }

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

    /// Whether an address belongs to this server, so that its key may be sent there.
    func owns(_ url: URL) -> Bool {
        url.scheme?.lowercased() == baseURL.scheme && url.host?.lowercased() == baseURL.host && url.port == baseURL.port
            && (url.path + "/").hasPrefix(baseURL.path + "/")
    }
}

/// The saved servers. Covers and pages are loaded in many places, so the image loader asks here for the key.
final class HomeServers: @unchecked Sendable {
    static let shared = HomeServers()

    private static let key = "kotatsu.home-servers.v1"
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

    func add(_ server: HomeServer, apiKey: String) {
        lock.withLock {
            saved.removeAll { $0.id == server.id }
            saved.append(server)
            keys[server.id] = apiKey
            store()
        }
        writeKey(apiKey, "home-server." + server.id)
    }

    func remove(_ id: String) {
        lock.withLock {
            saved.removeAll { $0.id == id }
            keys[id] = nil
            store()
        }
        writeKey(nil, "home-server." + id)
    }

    private func store() { defaults.set(try? JSONEncoder().encode(saved), forKey: Self.key) }

    /// The key for an address on one of the servers; nothing for any other address.
    func headers(for url: URL) -> [String: String] {
        lock.withLock {
            guard let server = saved.first(where: { $0.owns(url) }) else { return [:] }
            // Before the first unlock after a restart the Keychain has no answer yet, so a miss isn't kept.
            if keys[server.id] == nil { keys[server.id] = readKey("home-server." + server.id) }
            return keys[server.id].map { ["X-API-Key": $0] } ?? [:]
        }
    }
}
