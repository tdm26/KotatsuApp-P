import Foundation

/// Follows sites that move to another address, which some do every few months. When a site stops answering, its front
/// page often still sends visitors on; if the new address clearly belongs to the same site, it's used from then on.
final class SiteMoves: @unchecked Sendable {
    static let shared = SiteMoves()

    private static let key = "kotatsu.site-moves.v1"
    private let lock = NSLock()
    private let defaults: UserDefaults
    private var moves: [String: String]
    private var looked: [String: Date] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        moves = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func newHost(for host: String) -> String? { lock.withLock { moves[host.lowercased()] } }

    func record(_ host: String, movedTo new: String?) {
        lock.withLock {
            moves[host.lowercased()] = new?.lowercased()
            defaults.set(moves, forKey: Self.key)
        }
    }

    /// The request as it should be sent now, with the new address in its Referer and Origin too.
    func applied(to request: URLRequest) -> URLRequest {
        var request = request
        if let url = request.url { request.url = applied(to: url) }
        for name in ["Referer", "Origin"] {
            guard let value = request.value(forHTTPHeaderField: name), let url = URL(string: value) else { continue }
            let new = applied(to: url)
            if new != url { request.setValue(new.absoluteString, forHTTPHeaderField: name) }
        }
        return request
    }

    private func applied(to url: URL) -> URL {
        guard let host = url.host, let new = newHost(for: host), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.host = new
        return parts.url ?? url
    }

    /// Whether an error can mean that the site is gone from this address, and not that the phone is offline.
    static func canMeanMoved(_ code: URLError.Code) -> Bool {
        [.cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .timedOut, .secureConnectionFailed, .serverCertificateUntrusted,
         .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .httpTooManyRedirects].contains(code)
    }

    /// Asks the front page where the site went, at most once an hour. True when a new address was found.
    func look(for host: String, session: URLSession, now: Date = Date()) async -> Bool {
        let host = host.lowercased()
        let isDue = lock.withLock { () -> Bool in
            if let last = looked[host], now.timeIntervalSince(last) < 3_600 { return false }
            looked[host] = now
            return true
        }
        guard isDue, let url = URL(string: "https://\(host)/") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue(SourceHTTP.userAgent(for: url), forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await session.data(for: request), let end = response.url, end.scheme == "https",
              let new = end.host?.lowercased(), new != host, new != newHost(for: host), Self.isSameSite(host, new) else { return false }
        record(host, movedTo: new)
        AppLog.record("\(host) moved to \(new)")
        return true
    }

    /// "truyenqqgo.com" and "truyenqqko.com", or one name with two endings. A sold address usually leads to another name.
    static func isSameSite(_ old: String, _ new: String) -> Bool {
        let a = name(old), b = name(new)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        let shared = a.commonPrefix(with: b).count
        return shared >= 5 && Double(shared) >= 0.6 * Double(max(a.count, b.count))
    }

    /// The part of an address before its ending: "mangasite" for "www.mangasite.co.uk".
    static func name(_ host: String) -> String {
        var parts = host.lowercased().split(separator: ".").map(String.init)
        guard parts.count > 1 else { return "" }
        parts.removeLast()
        if parts.count > 1, ["co", "com", "net", "org"].contains(parts[parts.count - 1]) { parts.removeLast() }
        return parts.last ?? ""
    }
}
