import Foundation

/// Sites the reader added themselves from "Add a site". They run on one of the built-in
/// engines (Madara, MangaReader, ...) and are saved on the device.
enum UserSites {
    static let key = "kotatsu.user-sites.v1"
    static let idPrefix = "USER_"

    static func load(defaults: UserDefaults = .standard) -> [WordPressSite] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([WordPressSite].self, from: data)) ?? []
    }

    static func save(_ sites: [WordPressSite], defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(sites), forKey: key)
    }

    static func isUserSite(_ sourceID: String) -> Bool { sourceID.hasPrefix(idPrefix) }

    static func sourceID(for domain: String) -> String {
        idPrefix + domain.uppercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }.map(String.init).joined()
    }
}

extension WordPressSite: Equatable {
    static func == (lhs: WordPressSite, rhs: WordPressSite) -> Bool {
        lhs.id == rhs.id && lhs.domain == rhs.domain && lhs.engine == rhs.engine && lhs.options == rhs.options
            && lhs.name == rhs.name && lhs.language == rhs.language && lhs.isAdult == rhs.isAdult
    }
}

/// Works out which engine a website runs on, so it can be added without new code.
struct SiteDetector: Sendable {
    struct Guess: Equatable, Sendable {
        var engine: WordPressEngine
        var options: [String: String] = [:]
        /// What gave the engine away, shown to the reader and sent with a site request.
        var evidence: String
    }

    enum Outcome: Sendable {
        /// The site is already in the app (maybe just switched off).
        case alreadyInApp(sourceID: String, name: String)
        /// A built-in engine can read it; `sample` is the first page of its list.
        case supported(WordPressSite, sample: [Manga])
        /// It needs custom code: offer a site request.
        case needsCustomCode(SiteRequest)
    }

    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// "mangasite.com", "https://www.mangasite.com/manga/x" -> https://www.mangasite.com
    static func normalizedURL(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") { text = "https://" + text }
        guard let url = URL(string: text), let host = url.host?.lowercased(), host.contains(".") else { return nil }
        return URL(string: "https://\(host)")
    }

    static func bareHost(_ host: String) -> String {
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    /// Engine markers in a homepage's HTML. Order matters: the most specific checks come first.
    static func guessEngine(html: String, host: String) -> Guess? {
        let lower = html.lowercased()
        func has(_ marker: String) -> Bool { lower.contains(marker) }
        if has("themes/madara") || has("wp-manga") || has("manga_get_chapters") || has("c-tabs-item__content") || has("page-item-detail") {
            var guess = Guess(engine: .madara, evidence: "Madara theme (wp-manga markup)")
            if let list = listPath(html: html, host: host), list != "manga" { guess.options["listUrl"] = list + "/" }
            return guess
        }
        if has("themes/mangareader") || has("mangathemesia") || has("ts_reader") || (has("class=\"listupd") && has("bsx")) {
            var guess = Guess(engine: .mangareader, evidence: "MangaReader/MangaThemesia theme (listupd/bsx markup)")
            if let list = listPath(html: html, host: host), list != "manga" { guess.options["listUrl"] = "/" + list }
            return guess
        }
        if has("themes/madtheme") || (has("book-detailed-item") && has("mbcdn")) {
            return Guess(engine: .madtheme, evidence: "MadTheme markup")
        }
        if has("keyoapp") {
            return Guess(engine: .keyoapp, evidence: "Keyoapp theme")
        }
        if has("zeistmanga") {
            return Guess(engine: .zeistmanga, evidence: "ZeistManga Blogger template")
        }
        return nil
    }

    /// The folder series live in ("manga", "series", "comics", ...), from the homepage's links.
    static func listPath(html: String, host: String) -> String? {
        let candidates = ["manga", "series", "comics", "comic", "komik", "manhwa", "webtoon", "webtoons", "project", "manhua", "title"]
        var counts: [String: Int] = [:]
        let escapedHost = NSRegularExpression.escapedPattern(for: bareHost(host))
        let pattern = #"href=["']https?://(?:www\.)?"# + escapedHost + #"/([a-z0-9-]+)/[^"'/?#]+/?["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        for match in regex.matches(in: html, range: range) {
            guard let segment = Range(match.range(at: 1), in: html).map({ html[$0].lowercased() }), candidates.contains(segment) else { continue }
            counts[segment, default: 0] += 1
        }
        return counts.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key
    }

    static func language(html: String) -> String {
        guard let range = html.range(of: #"<html[^>]*\slang=["']([a-zA-Z]{2})"#, options: [.regularExpression, .caseInsensitive]) else { return "en" }
        let tag = html[range]
        guard let quote = tag.lastIndex(where: { $0 == "\"" || $0 == "'" }) else { return "en" }
        return String(tag[tag.index(after: quote)...]).lowercased()
    }

    static func siteName(html: String, host: String) -> String {
        for pattern in [#"<meta[^>]+property=["']og:site_name["'][^>]+content=["']([^"']+)"#, #"<title[^>]*>([^<|–—-]+)"#] {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                let name = html[range].trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#039;", with: "'")
                if !name.isEmpty && name.count <= 40 { return name }
            }
        }
        return bareHost(host)
    }

    func detect(_ input: String, existing: [MangaSource]) async -> Outcome? {
        guard let start = Self.normalizedURL(input), let typedHost = start.host else { return nil }
        if let match = existing.first(where: { ($0.domain).map(Self.bareHost) == Self.bareHost(typedHost) }) {
            return .alreadyInApp(sourceID: match.id, name: match.name)
        }
        var request = URLRequest(url: start)
        request.setValue(SourceHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let html: String
        let host: String
        do {
            let (data, response) = try await session.data(for: request)
            html = String(decoding: data, as: UTF8.self)
            host = response.url?.host ?? typedHost
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            if status == 403 || status == 503, html.lowercased().contains("cloudflare") || html.contains("cf-") {
                return .needsCustomCode(SiteRequest(url: start, name: Self.bareHost(host), engineHint: nil,
                                                    reason: "The site is behind a Cloudflare check, so the app couldn't look at it."))
            }
        } catch {
            return .needsCustomCode(SiteRequest(url: start, name: Self.bareHost(typedHost), engineHint: nil,
                                                reason: "The app couldn't open the site: \(error.localizedDescription)"))
        }
        if host != typedHost, let match = existing.first(where: { ($0.domain).map(Self.bareHost) == Self.bareHost(host) }) {
            return .alreadyInApp(sourceID: match.id, name: match.name)
        }
        let name = Self.siteName(html: html, host: host)
        guard let guess = Self.guessEngine(html: html, host: host) else {
            return .needsCustomCode(SiteRequest(url: URL(string: "https://\(host)") ?? start, name: name, engineHint: nil,
                                                reason: "It doesn't use any of the site engines built into the app."))
        }
        let site = WordPressSite(id: UserSites.sourceID(for: Self.bareHost(host)), name: name, language: Self.language(html: html),
                                 domain: host, engine: guess.engine, options: guess.options)
        // Prove it works before adding it: the first page of the list must load.
        let repository = WordPressRepository(site: site, session: session, policy: .all)
        let sample = (try? await repository.listManga(query: "", order: .popular, page: 0)) ?? []
        if sample.isEmpty {
            return .needsCustomCode(SiteRequest(url: URL(string: "https://\(host)") ?? start, name: name, engineHint: guess.engine.label,
                                                reason: "It looks like a \(guess.engine.label) site (\(guess.evidence)), but its manga list couldn't be read."))
        }
        return .supported(site, sample: sample)
    }
}

/// A prefilled GitHub issue asking for a site that needs its own code.
struct SiteRequest: Equatable, Sendable {
    static let repository = "tdm26/KotatsuApp-P"

    let url: URL
    let name: String
    let engineHint: String?
    let reason: String

    var title: String { "Site request: \(name) (\(url.host ?? url.absoluteString))" }

    var body: String {
        """
        **Site:** \(url.absoluteString)
        **Name:** \(name)
        **Detected engine:** \(engineHint ?? "none of the built-in engines")
        **Why it couldn't be added automatically:** \(reason)

        Sent from the iPhone app's "Add a site" screen.
        """
    }

    var issueURL: URL? {
        var components = URLComponents(string: "https://github.com/\(Self.repository)/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: body),
            URLQueryItem(name: "labels", value: "site-request")
        ]
        return components?.url
    }
}
