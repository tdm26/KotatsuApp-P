import Foundation

/// Android's "Images optimization proxy": a free service, wsrv.nl, fetches the picture, makes it smaller and sends that.
/// Off by default, because the service then sees which pictures are asked for.
enum SmallerPictures: String, CaseIterable, Identifiable {
    case off, mobileData, always

    static let key = "kotatsu.images.smaller.v1"
    static let host = "wsrv.nl"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .mobileData: return "On mobile data"
        case .always: return "Always"
        }
    }

    static var isOn: Bool {
        switch UserDefaults.standard.string(forKey: key).flatMap { Self(rawValue: $0) } ?? .off {
        case .off: return false
        case .mobileData: return !NetworkStatus.shared.isOnUnmeteredNetwork
        case .always: return true
        }
    }

    /// The smaller picture's address. Every size the app shows uses the same one, so a picture is fetched once.
    /// Nil when the service can't or shouldn't get it: home servers, pictures on this network, and sites with a saver of their own.
    static func address(for url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", let host = url.host?.lowercased(),
              host.contains("."), host != Self.host, !isLocal(host), !host.contains("mangadex"), url.user == nil,
              let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        // "we": pictures that are smaller already aren't made larger.
        return URL(string: "https://\(Self.host)/?url=\(encoded)&w=1400&we&output=webp&q=75")
    }

    /// Names that only exist at home, and plain numbers.
    static func isLocal(_ host: String) -> Bool {
        host.hasSuffix(".local") || host.hasSuffix(".lan") || host.hasSuffix(".home") || host.hasSuffix(".internal") || host.hasSuffix(".arpa") || host.hasSuffix(".ts.net")
            || host.contains(":") || host.allSatisfy { $0.isNumber || $0 == "." }
    }
}

/// Sites that don't let the service fetch their pictures. Asking again for every page would only take time.
struct RefusingHosts {
    private var failures: [String: Int] = [:]

    func refuses(_ host: String?) -> Bool { host.map { failures[$0, default: 0] >= 2 } ?? true }

    mutating func record(_ host: String?, worked: Bool) {
        guard let host else { return }
        failures[host] = worked ? 0 : failures[host, default: 0] + 1
    }
}
