import Foundation
import Network

/// Looks up the addresses of websites at a provider of your choice, over an encrypted connection.
/// Helps when an internet provider blocks sites by not giving out their address.
enum PrivateDNS: String, CaseIterable, Identifiable, Sendable {
    case off, cloudflare, google, quad9, adguard

    static let key = "kotatsu.network.private-dns.v1"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .cloudflare: return "Cloudflare"
        case .google: return "Google"
        case .quad9: return "Quad9"
        case .adguard: return "AdGuard (blocks ads)"
        }
    }

    /// The provider's address, and its servers by number: their names can't be looked up yet.
    var server: (url: String, addresses: [String])? {
        switch self {
        case .off: return nil
        case .cloudflare: return ("https://cloudflare-dns.com/dns-query", ["1.1.1.1", "1.0.0.1", "2606:4700:4700::1111"])
        case .google: return ("https://dns.google/dns-query", ["8.8.8.8", "8.8.4.4", "2001:4860:4860::8888"])
        case .quad9: return ("https://dns.quad9.net/dns-query", ["9.9.9.9", "149.112.112.112", "2620:fe::fe"])
        case .adguard: return ("https://dns.adguard-dns.com/dns-query", ["94.140.14.14", "94.140.15.15", "2a10:50c0::ad1:ff"])
        }
    }

    static var chosen: PrivateDNS {
        PrivateDNS(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .off
    }

    /// Counts for every connection the app makes from now on. Web pages shown in the app have their own.
    func apply() {
        guard let server, let url = URL(string: server.url) else {
            NWParameters.PrivacyContext.default.requireEncryptedNameResolution(false, fallbackResolver: nil)
            return
        }
        Self.require(url, addresses: server.addresses)
    }

    static func require(_ url: URL, addresses: [String]) {
        let endpoints = addresses.map { NWEndpoint.hostPort(host: NWEndpoint.Host($0), port: 443) }
        NWParameters.PrivacyContext.default.requireEncryptedNameResolution(true, fallbackResolver: .https(url, serverAddresses: endpoints))
    }
}
