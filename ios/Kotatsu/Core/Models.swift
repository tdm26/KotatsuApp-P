import Foundation

/// Mirrors Android's `ContentRating` handling: every manga carries a rating so the
/// kids/adult filter can be applied consistently across sources.
enum ContentRating: String, Codable, CaseIterable, Sendable {
    case safe
    case suggestive
    case erotica
    case pornographic
    case unknown

    var isMature: Bool {
        self == .suggestive || self == .erotica || self == .pornographic
    }

    var displayName: String {
        switch self {
        case .safe: return "Safe"
        case .suggestive: return "Suggestive"
        case .erotica: return "Adult"
        case .pornographic: return "Explicit"
        case .unknown: return "Unclassified"
        }
    }
}

/// A manga as returned by a source. `id` is only unique inside its source, so
/// anything that mixes sources (library, history, downloads) keys by `key`.
struct Manga: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var sourceID: String
    let title: String
    let description: String
    let coverURL: URL?
    let contentRating: ContentRating
    var webURL: URL?
    var tags: [String]
    var authors: [String]
    var status: String?

    init(
        id: String,
        sourceID: String = MangaDexRepository.source.id,
        title: String,
        description: String = "",
        coverURL: URL? = nil,
        contentRating: ContentRating = .safe,
        webURL: URL? = nil,
        tags: [String] = [],
        authors: [String] = [],
        status: String? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.title = title
        self.description = description
        self.coverURL = coverURL
        self.contentRating = contentRating
        self.webURL = webURL
        self.tags = tags
        self.authors = authors
        self.status = status
    }

    var key: String { MangaKey.make(sourceID: sourceID, mangaID: id) }

    /// The site says no more chapters are coming.
    var isFinished: Bool { SiteStatus(status) == .completed }

    /// The status in the app's words, or the site's own when it isn't a known one.
    var statusTitle: String? { SiteStatus(status)?.rawValue ?? status }

    /// Takes a new cover, description and status from the site, keeping what the site leaves out.
    /// The title stays, so a title in the library doesn't change its name.
    func refreshed(from new: Manga) -> Manga {
        Manga(
            id: id, sourceID: sourceID, title: title,
            description: new.description.isEmpty ? description : new.description,
            coverURL: new.coverURL ?? coverURL,
            contentRating: new.contentRating == .unknown ? contentRating : new.contentRating,
            webURL: new.webURL ?? webURL,
            tags: new.tags.isEmpty ? tags : new.tags,
            authors: new.authors.isEmpty ? authors : new.authors,
            status: new.status ?? status
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, sourceID, title, description, coverURL, contentRating, webURL, tags, authors, status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sourceID = try c.decodeIfPresent(String.self, forKey: .sourceID) ?? MangaDexRepository.source.id
        title = try c.decode(String.self, forKey: .title)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        coverURL = try c.decodeIfPresent(URL.self, forKey: .coverURL)
        contentRating = try c.decodeIfPresent(ContentRating.self, forKey: .contentRating) ?? .unknown
        webURL = try c.decodeIfPresent(URL.self, forKey: .webURL)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        authors = try c.decodeIfPresent([String].self, forKey: .authors) ?? []
        status = try c.decodeIfPresent(String.self, forKey: .status)
    }
}

enum MangaKey {
    static func make(sourceID: String, mangaID: String) -> String { "\(sourceID):\(mangaID)" }
}

struct Chapter: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let chapterNumber: String?
    let volumeNumber: String?
    let publishedAt: Date?
    var scanlator: String?

    init(id: String, title: String, chapterNumber: String? = nil, volumeNumber: String? = nil, publishedAt: Date? = nil, scanlator: String? = nil) {
        self.id = id
        self.title = title
        self.chapterNumber = chapterNumber
        self.volumeNumber = volumeNumber
        self.publishedAt = publishedAt
        self.scanlator = scanlator
    }

    /// Short label used in the reader bar and history.
    var displayTitle: String {
        if let chapterNumber, !title.localizedCaseInsensitiveContains(chapterNumber) {
            return title.isEmpty ? "Chapter \(chapterNumber)" : "Ch. \(chapterNumber) · \(title)"
        }
        return title.isEmpty ? "Chapter" : title
    }
}

struct MangaDetails: Hashable, Sendable {
    let manga: Manga
    /// Chapters in reading order (oldest first), same as Android's `MangaDetails.chapters`.
    let chapters: [Chapter]
    /// Numbers of chapters the site lists but doesn't show for free (yet). They aren't in `chapters`.
    var locked: [String] = []
}

struct Page: Identifiable, Hashable, Sendable {
    let index: Int
    let url: URL
    /// Extra request headers (for example `Referer`) some sites require for images.
    var headers: [String: String] = [:]

    var id: Int { index }

    init(index: Int, url: URL, headers: [String: String] = [:]) {
        self.index = index
        self.url = url
        self.headers = headers
    }
}

struct ContentPolicy: Sendable {
    let allowedRatings: [ContentRating]

    static let safeOnly = ContentPolicy(allowedRatings: [.safe])
    static let adult = ContentPolicy(allowedRatings: [.suggestive, .erotica, .pornographic])
    static let all = ContentPolicy(allowedRatings: ContentRating.allCases)

    func allows(_ rating: ContentRating) -> Bool { allowedRatings.contains(rating) }
}

enum ContentFilterMode: String, CaseIterable, Identifiable, Sendable {
    case safe
    case adult
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .safe: return "Kids friendly"
        case .adult: return "Adult"
        case .all: return "Show all"
        }
    }

    var detail: String {
        switch self {
        case .safe: return "Only titles marked safe"
        case .adult: return "Suggestive and adult-rated titles"
        case .all: return "Safe, adult and unclassified titles"
        }
    }

    var policy: ContentPolicy {
        switch self {
        case .safe: return .safeOnly
        case .adult: return .adult
        case .all: return .all
        }
    }

    static let defaultsKey = "kotatsu.content-filter.v1"

    static func current(_ defaults: UserDefaults = .standard) -> ContentFilterMode {
        ContentFilterMode(rawValue: defaults.string(forKey: defaultsKey) ?? "") ?? .safe
    }
}

enum RepositoryError: LocalizedError, Equatable {
    case invalidResponse
    case requestFailed(String)
    /// The server says there's no such picture, so asking again won't help.
    case gone(String)
    /// Too many requests. `wait` is how many seconds the site asks for, when it says so.
    case busy(message: String, wait: Double?)
    case decodingFailed
    case unavailable(String)
    /// The site answered with a bot check (usually Cloudflare); open it in the browser once.
    case verificationRequired(source: String, url: URL)

    /// The chapter's own page, for sites that only show some chapters to members.
    case signInRequired(message: String, url: URL)

    var errorDescription: String? {
        switch self {
        case let .signInRequired(message, _), let .busy(message, _):
            return message
        case .invalidResponse:
            return "The source returned an unexpected response."
        case let .requestFailed(message), let .gone(message):
            return message
        case .decodingFailed:
            return "The source response could not be read."
        case let .unavailable(message):
            return message
        case let .verificationRequired(source, _):
            return "\(source) wants to check that you're not a robot. Tap \"Open website\", wait for the site to load, then close it and try again."
        }
    }
}

extension Error {
    var userMessage: String {
        (self as? LocalizedError)?.errorDescription ?? localizedDescription
    }

    /// The page to open when a site needs a browser check before the app can read it.
    var verificationURL: URL? {
        switch self as? RepositoryError {
        case let .verificationRequired(_, url)?, let .signInRequired(_, url)?: return url
        default: return nil
        }
    }

    var needsSignIn: Bool {
        if case .signInRequired? = self as? RepositoryError { return true }
        return false
    }
}

/// "1 title", "3 titles".
func counted(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }
