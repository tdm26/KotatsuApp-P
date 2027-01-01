import Foundation

/// Reading status, using AniList's names; each service maps them to its own.
enum TrackStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case current = "CURRENT", planning = "PLANNING", completed = "COMPLETED", paused = "PAUSED", dropped = "DROPPED", repeating = "REPEATING"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .current: return "Reading"
        case .planning: return "Plan to read"
        case .completed: return "Completed"
        case .paused: return "On hold"
        case .dropped: return "Dropped"
        case .repeating: return "Re-reading"
        }
    }
}

/// A library title linked to an entry on a tracking service (Android's ScrobblingEntity).
struct TrackLink: Codable, Hashable, Sendable {
    var mediaID: Int
    var entryID: Int?
    var title: String
    var coverURL: URL?
    var siteURL: URL?
    var status: TrackStatus
    var progress: Int
    var totalChapters: Int?
    /// The user's own score out of 10 on the service. 0 is no score, nil is not known yet.
    var score: Double? = nil
    /// Whether only the user can see the entry on the service. nil is not known, or the service can't do it.
    var isPrivate: Bool? = nil
}

struct TrackMedia: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let nativeTitle: String?
    let coverURL: URL?
    let siteURL: URL?
    let chapters: Int?
    /// Names in other languages, to recognise a title by.
    var otherTitles: [String] = []
    var isNovel = false
}

struct TrackTokens: Sendable {
    let access: String
    let refresh: String?
}

struct TrackSavedEntry: Sendable {
    let id: Int
    let progress: Int
    let status: TrackStatus?
    var score: Double? = nil
    var isPrivate: Bool? = nil
}

/// A title on the user's list on a service.
struct TrackListEntry: Sendable {
    let media: TrackMedia
    let entryID: Int
    let progress: Int
    let status: TrackStatus
}

/// Finds the title that a pasted link or "id:123" stands for.
enum TrackReference {
    /// Nil for ordinary words to search for.
    static func find(in text: String, website: String, name: String) throws -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("id:") {
            let number = text.dropFirst(3).trimmingCharacters(in: .whitespaces)
            return !number.isEmpty && number.allSatisfy { $0.isASCII && $0.isNumber } ? number : nil
        }
        guard !text.contains(where: \.isWhitespace) else { return nil }
        let isLink = text.lowercased().hasPrefix("https://") || text.lowercased().hasPrefix("http://")
        guard let url = URL(string: isLink ? text : "https://" + text), let host = url.host()?.lowercased() else { return nil }
        var site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if site == "kitsu.io" { site = "kitsu.app" }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard site == website else {
            if isLink { throw TrackerError.server(name, "this link goes to another website") }
            return nil
        }
        guard parts.count >= 2, ["manga", "series"].contains(parts[0].lowercased()) else {
            throw TrackerError.server(name, "this link isn't a manga's page")
        }
        return parts[1]
    }
}

enum TrackerError: LocalizedError {
    case notSignedIn(String)
    case server(String, String)
    /// The service answered with an error: its name, the HTTP status and what it said.
    case refused(String, Int, String)

    var errorDescription: String? {
        switch self {
        case let .notSignedIn(name): return "Sign in to \(name) in Settings › Tracking first."
        case let .refused(name, status, _) where status >= 500 || status == 429:
            return "\(name) isn't answering right now (HTTP \(status)). Try again later."
        case let .server(name, message), let .refused(name, _, message): return "\(name): \(message)"
        }
    }

    /// No connection, or the service is down or busy: the same call can work later.
    static func isTemporary(_ error: Error) -> Bool {
        if case let .refused(_, status, _)? = error as? TrackerError { return status >= 500 || status == 429 }
        return error is URLError || error is CancellationError
    }
}

enum TrackerSignIn {
    /// Sign in on the service's website; it sends the user back to `callbackScheme`.
    case web(callbackScheme: String)
    /// The service only offers user name and password sign-in (Kitsu, MangaUpdates).
    case password
}

/// One tracking service's web API, ported from the Android scrobbler repositories.
protocol TrackerBackend: Sendable {
    var id: String { get }
    var name: String { get }
    var signIn: TrackerSignIn { get }
    /// Nanoseconds to wait between requests when many titles are looked up.
    var pause: UInt64 { get }
    /// `verifier` is a fresh PKCE code verifier, for services that use one.
    func authorizeURL(verifier: String) -> URL?
    func exchange(callback: URL, verifier: String, session: URLSession) async throws -> TrackTokens
    func passwordSignIn(user: String, password: String, session: URLSession) async throws -> TrackTokens
    func refresh(_ refreshToken: String, session: URLSession) async throws -> TrackTokens
    func userName(token: String, session: URLSession) async throws -> String
    func search(_ query: String, token: String, session: URLSession) async throws -> [TrackMedia]
    /// The website's address without "www.", for links that are pasted into the search.
    var website: String { get }
    /// One title by its number, or by the name its link has.
    func title(_ reference: String, token: String, session: URLSession) async throws -> TrackMedia?
    /// Creates or updates the list entry. `progress` or `status` nil means "leave as it is".
    func save(mediaID: Int, entryID: Int?, progress: Int?, status: TrackStatus?, token: String, session: URLSession) async throws -> TrackSavedEntry
    /// Where a title stands on the user's list, nil when it isn't there. Changes nothing.
    func current(mediaID: Int, token: String, session: URLSession) async throws -> TrackSavedEntry?
    /// The scores out of 10 the service takes; empty when the app can't set them there.
    var scores: [Double] { get }
    /// Sets the user's score. 0 takes it away.
    func setScore(_ score: Double, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws
    /// Whether single entries can be hidden from everyone else.
    var canHide: Bool { get }
    /// Hides an entry from everyone else or shows it again. Puts the title on the list first when it isn't there.
    func setPrivate(_ isPrivate: Bool, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws
    /// Whether `list` works for this service.
    var canList: Bool { get }
    /// Every title on the user's list.
    func list(token: String, session: URLSession) async throws -> [TrackListEntry]
}

extension TrackerBackend {
    var website: String { "" }
    func title(_ reference: String, token: String, session: URLSession) async throws -> TrackMedia? { nil }
    var scores: [Double] { [] }
    func setScore(_ score: Double, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws {
        throw TrackerError.server(name, "scores can't be set from here")
    }
    var canHide: Bool { false }
    func setPrivate(_ isPrivate: Bool, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws {
        throw TrackerError.server(name, "entries can't be hidden there")
    }
    var canList: Bool { false }
    func list(token: String, session: URLSession) async throws -> [TrackListEntry] { [] }
    var pause: UInt64 { 700_000_000 }
    func authorizeURL(verifier: String) -> URL? { nil }
    func exchange(callback: URL, verifier: String, session: URLSession) async throws -> TrackTokens {
        throw TrackerError.server(name, "web sign-in is not used")
    }
    func passwordSignIn(user: String, password: String, session: URLSession) async throws -> TrackTokens {
        throw TrackerError.server(name, "password sign-in is not used")
    }
    func refresh(_ refreshToken: String, session: URLSession) async throws -> TrackTokens {
        throw TrackerError.server(name, "please sign in again")
    }
}

/// HTTP 401 from a service: the token expired.
struct TrackerUnauthorized: Error {}

enum TrackerHTTP {
    static func send(_ request: URLRequest, session: URLSession, name: String) async throws -> Any {
        var (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 429 {
            // Too many requests: wait as long as the service asks, once.
            let seconds = min(max(http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 30, 1), 65)
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            (data, response) = try await session.data(for: request)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw TrackerUnauthorized() }
        let json = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
        if !(200..<300).contains(status) {
            throw TrackerError.refused(name, status, errorMessage(json) ?? "HTTP \(status)")
        }
        return json
    }

    /// The first error text a service put in its response, if any.
    private static func errorMessage(_ json: Any) -> String? {
        guard let object = json as? [String: Any] else { return nil }
        for key in ["message", "error_description", "error", "reason"] {
            if let text = object[key] as? String { return text }
        }
        guard let errors = object["errors"] as? [[String: Any]], let first = errors.first else { return nil }
        for key in ["message", "detail", "title"] {
            if let text = first[key] as? String { return text }
        }
        return nil
    }

    static func form(_ items: [(String, String)]) -> Data {
        var components = URLComponents()
        components.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents leaves "+" alone, which a form body reads as a space.
        let body = (components.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        return Data(body.utf8)
    }

    static func tokens(_ json: Any, name: String) throws -> TrackTokens {
        guard let object = json as? [String: Any], let access = object["access_token"] as? String else {
            throw TrackerError.server(name, "sign-in failed")
        }
        return TrackTokens(access: access, refresh: object["refresh_token"] as? String)
    }
}

/// Tracking for one service: sign-in, linked titles, and progress updates.
@MainActor
final class Tracker: ObservableObject, Identifiable {
    static let anilist = Tracker(backend: AniListBackend(), linksFile: "tracking.json")
    static let mal = Tracker(backend: MALBackend(), linksFile: "tracking-mal.json")
    static let kitsu = Tracker(backend: KitsuBackend(), linksFile: "tracking-kitsu.json")
    static let mangaUpdates = Tracker(backend: MangaUpdatesBackend(), linksFile: "tracking-mangaupdates.json")
    static let all: [Tracker] = [anilist, mal, kitsu, mangaUpdates]

    /// The services a title is linked to.
    static func names(for mangaKey: String) -> [String] { all.filter { $0.links[mangaKey] != nil }.map { $0.name } }

    let backend: TrackerBackend
    nonisolated var id: String { backend.id }
    var name: String { backend.name }

    @Published private(set) var userName: String?
    @Published private(set) var links: [String: TrackLink]
    @Published var lastError: String?
    @Published private(set) var isSignedIn: Bool
    /// Chapters finished while the service couldn't be reached, sent the next time.
    private(set) var pending: [String: Int] {
        didSet { UserDefaults.standard.set(pending, forKey: "kotatsu.\(backend.id).pending") }
    }

    private let session: URLSession
    private let store: JSONFileStore<[String: TrackLink]>?
    private var pendingVerifier = ""
    private var refreshing: Task<TrackTokens, Error>?

    private let readKey: @Sendable (String) -> String?
    private let writeKey: @Sendable (String?, String) -> Void

    init(backend: TrackerBackend, linksFile: String?, session: URLSession = .shared,
         readKey: @escaping @Sendable (String) -> String? = Keychain.get,
         writeKey: @escaping @Sendable (String?, String) -> Void = { Keychain.set($0, for: $1) }) {
        self.backend = backend
        self.readKey = readKey
        self.writeKey = writeKey
        self.session = session
        store = linksFile.map { JSONFileStore(filename: $0) }
        links = store?.load() ?? [:]
        pending = UserDefaults.standard.dictionary(forKey: "kotatsu.\(backend.id).pending") as? [String: Int] ?? [:]
        userName = UserDefaults.standard.string(forKey: "kotatsu.\(backend.id).user")
        isSignedIn = readKey("\(backend.id).token") != nil
    }

    private var tokenKey: String { "\(backend.id).token" }
    private var refreshKey: String { "\(backend.id).refresh" }

    // MARK: Sign in

    /// The page to open for web sign-in. Call once per attempt.
    func beginWebSignIn() -> URL? {
        pendingVerifier = Self.makeVerifier()
        return backend.authorizeURL(verifier: pendingVerifier)
    }

    nonisolated static func makeVerifier() -> String {
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<96).map { _ in characters[Int.random(in: 0..<characters.count)] })
    }

    nonisolated static func code(from callback: URL) -> String? {
        URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
    }

    func finishWebSignIn(callback: URL) async {
        await completeSignIn { [backend, session, pendingVerifier] in
            try await backend.exchange(callback: callback, verifier: pendingVerifier, session: session)
        }
    }

    func passwordSignIn(user: String, password: String) async {
        await completeSignIn { [backend, session] in
            try await backend.passwordSignIn(user: user, password: password, session: session)
        }
    }

    private func completeSignIn(_ getTokens: @escaping () async throws -> TrackTokens) async {
        do {
            let tokens = try await getTokens()
            storeTokens(tokens)
            let name = try await backend.userName(token: tokens.access, session: session)
            userName = name
            UserDefaults.standard.set(name, forKey: "kotatsu.\(backend.id).user")
            lastError = nil
            await sendPending()
        } catch {
            signOut()
            lastError = error.userMessage
        }
    }

    private func storeTokens(_ tokens: TrackTokens) {
        writeKey(tokens.access, tokenKey)
        if let refresh = tokens.refresh { writeKey(refresh, refreshKey) }
        isSignedIn = true
    }

    func signOut() {
        writeKey(nil, tokenKey)
        writeKey(nil, refreshKey)
        userName = nil
        isSignedIn = false
        UserDefaults.standard.removeObject(forKey: "kotatsu.\(backend.id).user")
    }

    /// Runs a call with the saved token, refreshing it once if the service says it expired.
    private func authorized<T>(_ call: (String) async throws -> T) async throws -> T {
        guard let token = readKey(tokenKey) else { throw TrackerError.notSignedIn(name) }
        do {
            return try await call(token)
        } catch is TrackerUnauthorized {
            return try await call(try await renewedToken(insteadOf: token))
        }
    }

    /// A refresh token often works only once, so calls that fail together share one refresh.
    private func renewedToken(insteadOf old: String) async throws -> String {
        if let current = readKey(tokenKey), current != old { return current }
        do {
            if let refreshing { return try await refreshing.value.access }
            guard let refreshToken = readKey(refreshKey) else { throw TrackerUnauthorized() }
            let task = Task { [backend, session] in try await backend.refresh(refreshToken, session: session) }
            refreshing = task
            defer { refreshing = nil }
            let fresh = try await task.value
            storeTokens(fresh)
            return fresh.access
        } catch {
            // Losing the connection just now doesn't mean the sign-in is gone.
            if TrackerError.isTemporary(error) { throw error }
            signOut()
            throw TrackerError.server(name, "your sign-in expired. Please sign in again in Settings › Tracking.")
        }
    }

    // MARK: Search and link

    func search(_ query: String) async throws -> [TrackMedia] {
        guard let reference = try TrackReference.find(in: query, website: backend.website, name: name) else {
            return try await authorized { [backend, session] token in try await backend.search(query, token: token, session: session) }
        }
        return try await authorized { [backend, session] token in
            try await backend.title(reference, token: token, session: session).map { [$0] } ?? []
        }
    }

    func list() async throws -> [TrackListEntry] {
        try await authorized { [backend, session] token in try await backend.list(token: token, session: session) }
    }

    /// Links a title to an entry that's on the user's list already, without changing anything there.
    func adopt(_ entry: TrackListEntry, for mangaKey: String) {
        links[mangaKey] = TrackLink(
            mediaID: entry.media.id, entryID: entry.entryID, title: entry.media.title, coverURL: entry.media.coverURL,
            siteURL: entry.media.siteURL, status: entry.status, progress: entry.progress, totalChapters: entry.media.chapters
        )
        persist()
    }

    /// A link from another app's backup. One that was made here stays.
    func takeOver(_ link: TrackLink, for mangaKey: String) {
        guard links[mangaKey] == nil else { return }
        links[mangaKey] = link
        persist()
    }

    private func save(mediaID: Int, entryID: Int?, progress: Int?, status: TrackStatus?) async throws -> TrackSavedEntry {
        try await authorized { [backend, session] token in
            try await backend.save(mediaID: mediaID, entryID: entryID, progress: progress, status: status, token: token, session: session)
        }
    }

    /// Links a title and adds it to the user's list (or reads the existing list entry).
    func link(mangaKey: String, media: TrackMedia, readChapters: Int, privately: Bool = false) async {
        do {
            // First, so what follows never shows up for others.
            if privately { try await sendPrivate(true, mediaID: media.id, entryID: nil) }
            let entry = try await save(mediaID: media.id, entryID: nil, progress: nil, status: nil)
            var link = TrackLink(
                mediaID: media.id, entryID: entry.id, title: media.title, coverURL: media.coverURL, siteURL: media.siteURL,
                status: entry.status ?? .current, progress: entry.progress, totalChapters: media.chapters, isPrivate: privately ? true : nil
            )
            // Bring the service up to what was read here, never down.
            if readChapters > link.progress {
                let updated = try await save(mediaID: media.id, entryID: entry.id, progress: readChapters,
                                             status: link.status == .planning ? .current : nil)
                link.progress = updated.progress
                link.status = updated.status ?? link.status
            }
            links[mangaKey] = link
            persist()
            lastError = nil
        } catch {
            lastError = error.userMessage
        }
    }

    func unlink(mangaKey: String) {
        links[mangaKey] = nil
        pending[mangaKey] = nil
        persist()
    }

    /// Keeps a title linked when it moves to another site.
    func move(from oldKey: String, to newKey: String) {
        guard oldKey != newKey, let link = links.removeValue(forKey: oldKey) else { return }
        if links[newKey] == nil { links[newKey] = link }
        if let number = pending.removeValue(forKey: oldKey) { pending[newKey] = max(number, pending[newKey] ?? 0) }
        persist()
    }

    /// False when the service couldn't be reached or refused it; `lastError` then says why.
    @discardableResult
    func update(mangaKey: String, status: TrackStatus? = nil, progress: Int? = nil) async -> Bool {
        do {
            return try await change(mangaKey, status: status, progress: progress)
        } catch {
            lastError = error.userMessage
            return false
        }
    }

    /// False when the title isn't linked.
    private func change(_ mangaKey: String, status: TrackStatus?, progress: Int?) async throws -> Bool {
        guard var link = links[mangaKey] else { return false }
        let entry = try await save(mediaID: link.mediaID, entryID: link.entryID, progress: progress, status: status)
        link.entryID = entry.id
        link.progress = entry.progress
        link.status = entry.status ?? status ?? link.status
        links[mangaKey] = link
        persist()
        lastError = nil
        return true
    }

    /// Called when a chapter is finished in the reader: moves the service's progress forward.
    func chapterFinished(mangaKey: String, chapter: Chapter) async {
        guard let link = links[mangaKey], let number = Self.chapterProgress(chapter), number > link.progress else { return }
        // Noted first, so it isn't lost when there's no connection or the sign-in expired.
        pending[mangaKey] = max(number, pending[mangaKey] ?? 0)
        await send(mangaKey)
    }

    /// Sends what couldn't be sent before.
    func sendPending() async {
        for key in pending.keys.sorted() {
            guard isSignedIn, await send(key) else { return }
        }
    }

    /// False when the service can't be reached, so other titles would fail too. A title it refuses waits without holding up the rest.
    @discardableResult
    private func send(_ mangaKey: String) async -> Bool {
        guard let number = pending[mangaKey] else { return true }
        guard let link = links[mangaKey], number > link.progress else {
            pending[mangaKey] = nil
            return true
        }
        guard isSignedIn else { return false }
        do {
            // The list may have been changed on the website or in another app, and must never go back.
            let now = try await current(link.mediaID)
            if let now {
                take(now, for: mangaKey)
                guard number > now.progress else {
                    if pending[mangaKey] == number { pending[mangaKey] = nil }
                    return true
                }
            }
            var status = Self.status(after: number, from: now?.status ?? link.status, total: link.totalChapters)
            // Taken off the list there: it goes back on the way it was.
            if now == nil, status == nil { status = link.status }
            guard try await change(mangaKey, status: status, progress: number) else { return true }
        } catch {
            lastError = error.userMessage
            return !TrackerError.isTemporary(error)
        }
        // A later chapter may have been finished meanwhile.
        if pending[mangaKey] == number { pending[mangaKey] = nil }
        return true
    }

    /// The status that goes with a newly finished chapter; nil leaves it as it is.
    nonisolated static func status(after number: Int, from status: TrackStatus, total: Int?) -> TrackStatus? {
        if let total, total > 0, number >= total { return .completed }
        return status == .planning || status == .paused ? .current : nil
    }

    private func current(_ mediaID: Int) async throws -> TrackSavedEntry? {
        try await authorized { [backend, session] token in
            try await backend.current(mediaID: mediaID, token: token, session: session)
        }
    }

    private func take(_ entry: TrackSavedEntry, for mangaKey: String) {
        guard var link = links[mangaKey] else { return }
        link.entryID = entry.id
        link.progress = entry.progress
        link.status = entry.status ?? link.status
        link.score = entry.score ?? link.score
        link.isPrivate = entry.isPrivate ?? link.isPrivate
        guard link != links[mangaKey] else { return }
        links[mangaKey] = link
        persist()
    }

    /// Reads where the title stands on the service now, for its Tracking page.
    func refresh(mangaKey: String) async {
        guard isSignedIn, let link = links[mangaKey] else { return }
        do {
            if let now = try await current(link.mediaID) { take(now, for: mangaKey) }
            lastError = nil
        } catch {
            if !(error is CancellationError) { lastError = error.userMessage }
        }
    }

    /// Sets the score of a linked title. False when that didn't work; `lastError` then says why.
    @discardableResult
    func setScore(_ score: Double, mangaKey: String) async -> Bool {
        guard let link = links[mangaKey], !backend.scores.isEmpty else { return false }
        do {
            try await authorized { [backend, session] token in
                try await backend.setScore(score, mediaID: link.mediaID, entryID: link.entryID, token: token, session: session)
            }
            links[mangaKey]?.score = score
            persist()
            lastError = nil
            return true
        } catch {
            lastError = error.userMessage
            return false
        }
    }

    private func sendPrivate(_ isPrivate: Bool, mediaID: Int, entryID: Int?) async throws {
        try await authorized { [backend, session] token in
            try await backend.setPrivate(isPrivate, mediaID: mediaID, entryID: entryID, token: token, session: session)
        }
    }

    /// Hides a linked title from everyone else on the service, or shows it again. False when that didn't work.
    @discardableResult
    func setPrivate(_ isPrivate: Bool, mangaKey: String) async -> Bool {
        guard let link = links[mangaKey], backend.canHide else { return false }
        do {
            try await sendPrivate(isPrivate, mediaID: link.mediaID, entryID: link.entryID)
            links[mangaKey]?.isPrivate = isPrivate
            persist()
            lastError = nil
            return true
        } catch {
            lastError = error.userMessage
            return false
        }
    }

    /// Settings > Tracking > Send my stars.
    static let sendsStarsKey = "kotatsu.tracking.send-stars.v1"
    /// Settings > Tracking > Offer tracking for new titles.
    static let offersKey = "kotatsu.tracking.offer.v1"

    /// Sends the stars given in the app to every service the title is linked to: five stars are 10 out of 10.
    static func starsChanged(_ stars: Int, mangaKey: String) async {
        guard UserDefaults.standard.bool(forKey: sendsStarsKey), !ReadingProgressStore.shared.isPrivate(mangaKey) else { return }
        for tracker in all where tracker.isSignedIn { await tracker.setScore(Double(stars * 2), mangaKey: mangaKey) }
    }

    /// Whether to show the Tracking page for a title that was just added.
    static func shouldOffer(for mangaKey: String) -> Bool {
        guard UserDefaults.standard.bool(forKey: offersKey) else { return false }
        let signedIn = all.filter(\.isSignedIn)
        return !signedIn.isEmpty && signedIn.allSatisfy { $0.links[mangaKey] == nil }
    }

    /// "8" or "8.5".
    nonisolated static func scoreText(_ score: Double) -> String {
        score == 0 ? "No score" : score.formatted(.number.precision(.fractionLength(0...1)))
    }

    /// The entries a title is linked to, such as "anilist:30013".
    static func entries(for mangaKey: String) -> [String] {
        all.compactMap { tracker in tracker.links[mangaKey].map { "\(tracker.id):\($0.mediaID)" } }
    }

    static func sendPendingEverywhere() async {
        for tracker in all { await tracker.sendPending() }
    }

    /// Tells every service the title is linked to.
    static func chapterFinishedEverywhere(mangaKey: String, chapter: Chapter) async {
        for tracker in all { await tracker.chapterFinished(mangaKey: mangaKey, chapter: chapter) }
    }

    /// Services count whole chapters, so 12.5 counts as 12.
    static func chapterProgress(_ chapter: Chapter) -> Int? {
        guard let value = AlternativesViewModel.number(of: chapter), value >= 1 else { return nil }
        return Int(value.rounded(.down))
    }

    private func persist() {
        store?.save(links)
    }
}
