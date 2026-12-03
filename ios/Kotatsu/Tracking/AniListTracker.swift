import Foundation
import Security

/// Tokens go in the iOS Keychain, not in plain settings.
enum Keychain {
    static func set(_ value: String?, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key, kSecAttrService as String: "kotatsu"]
        SecItemDelete(base as CFDictionary)
        guard let value else { return }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key, kSecAttrService as String: "kotatsu",
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// AniList reading status values (MediaListStatus).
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

/// A library title linked to an AniList entry (Android's ScrobblingEntity).
struct TrackLink: Codable, Hashable, Sendable {
    var mediaID: Int
    var entryID: Int?
    var title: String
    var coverURL: URL?
    var siteURL: URL?
    var status: TrackStatus
    var progress: Int
    var totalChapters: Int?
}

struct AniListMedia: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let nativeTitle: String?
    let coverURL: URL?
    let siteURL: URL?
    let chapters: Int?
}

enum AniListError: LocalizedError {
    case notSignedIn
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Sign in to AniList in Settings first."
        case let .server(message): return "AniList: \(message)"
        }
    }
}

/// AniList tracking, ported from Android's AniListRepository. It uses the Android app's
/// AniList client (app/src/main/res/values/constants.xml) and the same redirect address.
@MainActor
final class AniListTracker: ObservableObject {
    static let shared = AniListTracker()

    static let clientID = "9887"
    static let clientSecret = "wrMqFosItQWsmB8dtAHfIFPDt15FfQi2ZGiKkJoW"
    static let redirectURI = "kotatsu://anilist-auth"
    static let endpoint = URL(string: "https://graphql.anilist.co")!

    static var authorizeURL: URL {
        var components = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code")
        ]
        return components.url!
    }

    @Published private(set) var userName: String?
    @Published private(set) var links: [String: TrackLink]
    @Published private(set) var lastError: String?

    private let session: URLSession
    private let store: JSONFileStore<[String: TrackLink]>?
    private let tokenKey: String

    var isSignedIn: Bool { token != nil }
    private var token: String? { Keychain.get(tokenKey) }

    init(session: URLSession = .shared, store: JSONFileStore<[String: TrackLink]>? = JSONFileStore(filename: "tracking.json"), tokenKey: String = "anilist.token") {
        self.session = session
        self.store = store
        self.tokenKey = tokenKey
        links = store?.load() ?? [:]
        userName = UserDefaults.standard.string(forKey: "kotatsu.anilist.user")
    }

    // MARK: Sign in

    /// Pulls the `code` out of the redirect AniList sends back.
    static func code(from callback: URL) -> String? {
        URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
    }

    func finishSignIn(callback: URL) async {
        guard let code = Self.code(from: callback) else {
            lastError = "AniList did not return a sign-in code."
            return
        }
        do {
            var request = URLRequest(url: URL(string: "https://anilist.co/api/v2/oauth/token")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            var form = URLComponents()
            form.queryItems = [
                URLQueryItem(name: "grant_type", value: "authorization_code"),
                URLQueryItem(name: "client_id", value: Self.clientID),
                URLQueryItem(name: "client_secret", value: Self.clientSecret),
                URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
                URLQueryItem(name: "code", value: code)
            ]
            request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
            let (data, _) = try await session.data(for: request)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let accessToken = json?["access_token"] as? String else {
                throw AniListError.server((json?["message"] as? String) ?? (json?["hint"] as? String) ?? "sign-in failed")
            }
            Keychain.set(accessToken, for: tokenKey)
            try await loadUser()
            lastError = nil
        } catch {
            lastError = error.userMessage
        }
    }

    func loadUser() async throws {
        let data = try await graphQL("query { Viewer { id name } }")
        let name = ((data["Viewer"] as? [String: Any])?["name"] as? String)
        userName = name
        UserDefaults.standard.set(name, forKey: "kotatsu.anilist.user")
    }

    func signOut() {
        Keychain.set(nil, for: tokenKey)
        userName = nil
        UserDefaults.standard.removeObject(forKey: "kotatsu.anilist.user")
    }

    // MARK: Search and link

    func search(_ query: String) async throws -> [AniListMedia] {
        let data = try await graphQL("""
        query ($search: String) { Page(page: 1, perPage: 20) { media(type: MANGA, sort: SEARCH_MATCH, search: $search) {
          id chapters siteUrl title { userPreferred native } coverImage { medium } } } }
        """, variables: ["search": query])
        let media = ((data["Page"] as? [String: Any])?["media"] as? [[String: Any]]) ?? []
        return media.compactMap(Self.parseMedia)
    }

    static func parseMedia(_ json: [String: Any]) -> AniListMedia? {
        guard let id = json["id"] as? Int else { return nil }
        let title = json["title"] as? [String: Any]
        return AniListMedia(
            id: id,
            title: (title?["userPreferred"] as? String) ?? "Untitled",
            nativeTitle: title?["native"] as? String,
            coverURL: ((json["coverImage"] as? [String: Any])?["medium"] as? String).flatMap(URL.init(string:)),
            siteURL: (json["siteUrl"] as? String).flatMap(URL.init(string:)),
            chapters: json["chapters"] as? Int
        )
    }

    /// Links a title to an AniList entry and adds it to the user's list (or reads the existing list entry).
    func link(mangaKey: String, media: AniListMedia, readChapters: Int) async {
        do {
            let entry = try await saveEntry(mediaID: media.id, entryID: nil, progress: nil, status: nil)
            var link = TrackLink(
                mediaID: media.id, entryID: entry.id, title: media.title, coverURL: media.coverURL, siteURL: media.siteURL,
                status: entry.status ?? .current, progress: entry.progress, totalChapters: media.chapters
            )
            // Bring AniList up to what was read here, never down.
            if readChapters > link.progress {
                let updated = try await saveEntry(mediaID: media.id, entryID: entry.id, progress: readChapters, status: link.status == .planning ? .current : nil)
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
        persist()
    }

    func update(mangaKey: String, status: TrackStatus? = nil, progress: Int? = nil) async {
        guard var link = links[mangaKey] else { return }
        do {
            let entry = try await saveEntry(mediaID: link.mediaID, entryID: link.entryID, progress: progress, status: status)
            link.entryID = entry.id
            link.progress = entry.progress
            link.status = entry.status ?? link.status
            links[mangaKey] = link
            persist()
            lastError = nil
        } catch {
            lastError = error.userMessage
        }
    }

    /// Called when a chapter is finished in the reader: moves AniList progress forward.
    func chapterFinished(mangaKey: String, chapter: Chapter) async {
        guard isSignedIn, let link = links[mangaKey], let number = Self.chapterProgress(chapter), number > link.progress else { return }
        var status: TrackStatus? = link.status == .planning || link.status == .paused ? .current : nil
        if let total = link.totalChapters, number >= total { status = .completed }
        await update(mangaKey: mangaKey, status: status, progress: number)
    }

    /// AniList counts whole chapters, so 12.5 counts as 12.
    static func chapterProgress(_ chapter: Chapter) -> Int? {
        guard let value = AlternativesViewModel.number(of: chapter), value >= 1 else { return nil }
        return Int(value.rounded(.down))
    }

    private struct SavedEntry { let id: Int; let progress: Int; let status: TrackStatus? }

    private func saveEntry(mediaID: Int, entryID: Int?, progress: Int?, status: TrackStatus?) async throws -> SavedEntry {
        var variables: [String: Any] = ["mediaId": mediaID]
        if let progress { variables["progress"] = progress }
        if let status { variables["status"] = status.rawValue }
        let data = try await graphQL("""
        mutation ($mediaId: Int, $progress: Int, $status: MediaListStatus) {
          SaveMediaListEntry(mediaId: $mediaId, progress: $progress, status: $status) { id mediaId status progress } }
        """, variables: variables)
        guard let entry = data["SaveMediaListEntry"] as? [String: Any], let id = entry["id"] as? Int else {
            throw AniListError.server("unexpected answer")
        }
        return SavedEntry(id: id, progress: entry["progress"] as? Int ?? 0, status: (entry["status"] as? String).flatMap(TrackStatus.init(rawValue:)))
    }

    private func graphQL(_ query: String, variables: [String: Any] = [:]) async throws -> [String: Any] {
        guard let token else { throw AniListError.notSignedIn }
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let (data, response) = try await session.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let errors = json["errors"] as? [[String: Any]], let first = errors.first {
            if (response as? HTTPURLResponse)?.statusCode == 401 { signOut() }
            throw AniListError.server(first["message"] as? String ?? "request failed")
        }
        guard let payload = json["data"] as? [String: Any] else { throw AniListError.server("no data") }
        return payload
    }

    private func persist() {
        store?.save(links)
    }
}
