import WebKit

/// Keeps ads out of the app's browser: known ad networks aren't loaded, and a page can't send the person to another site unasked.
@MainActor
final class AdShield: NSObject, ObservableObject, WKNavigationDelegate {
    nonisolated static let key = "browser.blocksAds"

    /// Another site the page tried to open.
    @Published var stopped: URL?
    /// Signing in often goes by way of another site.
    var allowsOtherSites = false
    private var hasLoaded = false
    private var allowed: URL?

    /// Loads the page, with or without the ad networks.
    func open(_ url: URL, in webView: WKWebView, blocksAds: Bool) async {
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        if blocksAds, let rules = try? await WKContentRuleListStore.default()
            .compileContentRuleList(forIdentifier: "ads", encodedContentRuleList: Self.rules(for: Self.adHosts)) {
            controller.add(rules)
        }
        stopped = nil
        hasLoaded = false
        webView.navigationDelegate = self
        webView.load(URLRequest(url: url))
    }

    /// The person wants to go to the site that was stopped.
    func openStopped(in webView: WKWebView) {
        guard let url = stopped else { return }
        stopped = nil
        allowed = url
        webView.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, navigationAction.targetFrame?.isMainFrame == true else { return .allow }
        if url == allowed {
            allowed = nil
            // Its own redirects are part of opening it.
            hasLoaded = false
            return .allow
        }
        guard !allowsOtherSites, hasLoaded, Self.leaves(webView.url, for: url) else { return .allow }
        if !Self.isAd(url) { stopped = url }
        return .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        hasLoaded = true
    }

    // MARK: Rules

    nonisolated static let adHosts = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adnxs.com", "amazon-adsystem.com", "criteo.com",
        "pubmatic.com", "rubiconproject.com", "openx.net", "taboola.com", "outbrain.com", "mgid.com", "revcontent.com", "adskeeper.com",
        "exoclick.com", "exosrv.com", "exdynsrv.com", "magsrv.com", "tsyndicate.com", "trafficstars.com", "trafficjunky.net", "juicyads.com",
        "popads.net", "popcash.net", "propellerads.com", "onclickads.net", "adsterra.com", "highperformanceformat.com",
        "effectivegatecpm.com", "profitableratecpm.com", "hilltopads.net", "clickadu.com", "clickaine.com", "ad-maven.com",
        "adcash.com", "yllix.com", "bidgear.com", "a-ads.com"
    ]

    /// The list in the form WebKit reads.
    nonisolated static func rules(for hosts: [String]) -> String {
        let rules = hosts.map { host -> [String: Any] in
            let name = host.replacingOccurrences(of: ".", with: "\\.")
            return ["trigger": ["url-filter": "^https?://([^/:]+\\.)?\(name)[/:]"], "action": ["type": "block"]]
        }
        let data = (try? JSONSerialization.data(withJSONObject: rules)) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    nonisolated static func isAd(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return adHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Whether `url` belongs to another site than the page it was opened from.
    nonisolated static func leaves(_ page: URL?, for url: URL) -> Bool {
        guard let from = page?.host(), let to = url.host() else { return false }
        return site(from) != site(to)
    }

    /// "cdn.site.com" is part of "site.com", "www.site.co.uk" of "site.co.uk".
    nonisolated static func site(_ host: String) -> String {
        let parts = host.lowercased().split(separator: ".")
        guard parts.count > 2 else { return host.lowercased() }
        let isShared = parts[parts.count - 1].count == 2 && ["co", "com", "net", "org", "gov", "ac", "ne", "or"].contains(String(parts[parts.count - 2]))
        return parts.suffix(isShared ? 3 : 2).joined(separator: ".")
    }
}
