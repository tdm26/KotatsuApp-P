import Foundation

/// MangaUpdates, a catalogue that also counts chapters of scanlations. It only offers user name and password sign-in.
struct MangaUpdatesBackend: TrackerBackend {
    let id = "mangaupdates"
    let name = "MangaUpdates"
    let signIn = TrackerSignIn.password
    static let api = "https://api.mangaupdates.com/v1"

    /// Where a title is in the account's lists. Lists people made themselves have other numbers.
    struct Entry: Equatable {
        var list: Int
        var chapter: Int
    }

    private func request(_ method: String, _ path: String, body: Any? = nil, token: String?) throws -> URLRequest {
        var request = URLRequest(url: URL(string: Self.api + path)!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func call(_ method: String, _ path: String, body: Any? = nil, token: String?, session: URLSession) async throws -> [String: Any] {
        let request = try self.request(method, path, body: body, token: token)
        return try await TrackerHTTP.send(request, session: session, name: name) as? [String: Any] ?? [:]
    }

    func passwordSignIn(user: String, password: String, session: URLSession) async throws -> TrackTokens {
        do {
            let json = try await call("PUT", "/account/login", body: ["username": user, "password": password], token: nil, session: session)
            guard let token = (json["context"] as? [String: Any])?["session_token"] as? String else {
                throw TrackerError.server(name, json["reason"] as? String ?? "sign-in failed")
            }
            return TrackTokens(access: token, refresh: nil)
        } catch is TrackerUnauthorized {
            throw TrackerError.server(name, "the user name or password is wrong")
        }
    }

    func userName(token: String, session: URLSession) async throws -> String {
        try await call("GET", "/account/profile", token: token, session: session)["username"] as? String ?? "Signed in"
    }

    func search(_ query: String, token: String, session: URLSession) async throws -> [TrackMedia] {
        let body: [String: Any] = ["search": query, "perpage": 20, "filter_types": ["drama cd", "novel"]]
        let json = try await call("POST", "/series/search", body: body, token: token, session: session)
        return (json["results"] as? [[String: Any]] ?? []).compactMap(Self.parseResult)
    }

    let website = "mangaupdates.com"

    func title(_ reference: String, token: String, session: URLSession) async throws -> TrackMedia? {
        guard let id = Self.seriesID(reference) else { return nil }
        return Self.parseResult(["record": try await call("GET", "/series/\(id)", token: token, session: session)])
    }

    /// Links have the number written with letters too, such as "7g9jtbq". The numbers themselves are ten or more digits long.
    static func seriesID(_ reference: String) -> Int? {
        if reference.count >= 10, let number = Int(reference) { return number }
        return Int(reference, radix: 36)
    }

    static func parseResult(_ json: [String: Any]) -> TrackMedia? {
        guard let record = json["record"] as? [String: Any], let id = record["series_id"] as? Int,
              let title = record["title"] as? String else { return nil }
        let picture = (record["image"] as? [String: Any])?["url"] as? [String: Any]
        // The name that matched can be one of the title's other names.
        let hit = json["hit_title"] as? String
        return TrackMedia(
            id: id, title: decoded(title), nativeTitle: nil,
            coverURL: ((picture?["thumb"] ?? picture?["original"]) as? String).flatMap(URL.init(string:)),
            siteURL: (record["url"] as? String).flatMap(URL.init(string:)),
            // Its chapter count is the newest translated one, not where the story ends.
            chapters: nil,
            otherTitles: hit.map { [decoded($0)] } ?? [],
            isNovel: (record["type"] as? String)?.lowercased() == "novel"
        )
    }

    private static func decoded(_ text: String) -> String {
        [("&#039;", "'"), ("&#39;", "'"), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    static func list(for status: TrackStatus) -> Int {
        switch status {
        case .current, .repeating: return 0
        case .planning: return 1
        case .completed: return 2
        case .dropped: return 3
        case .paused: return 4
        }
    }

    static func trackStatus(list: Int) -> TrackStatus? {
        [0: .current, 1: .planning, 2: .completed, 3: .dropped, 4: .paused][list]
    }

    static func parseEntry(_ json: [String: Any]) -> Entry? {
        guard let list = json["list_id"] as? Int else { return nil }
        return Entry(list: list, chapter: (json["status"] as? [String: Any])?["chapter"] as? Int ?? 0)
    }

    /// Nil when the title isn't in any of the account's lists.
    private func entry(_ mediaID: Int, token: String, session: URLSession) async throws -> Entry? {
        let request = try self.request("GET", "/lists/series/\(mediaID)", token: token)
        let (data, response) = try await session.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 404 { return nil }
        if (response as? HTTPURLResponse)?.statusCode == 200 {
            return Self.parseEntry((try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
        }
        // Handles an expired sign-in, waiting and error texts.
        return Self.parseEntry(try await TrackerHTTP.send(request, session: session, name: name) as? [String: Any] ?? [:])
    }

    func current(mediaID: Int, token: String, session: URLSession) async throws -> TrackSavedEntry? {
        try await entry(mediaID, token: token, session: session).map {
            TrackSavedEntry(id: mediaID, progress: $0.chapter, status: Self.trackStatus(list: $0.list))
        }
    }

    func save(mediaID: Int, entryID: Int?, progress: Int?, status: TrackStatus?, token: String, session: URLSession) async throws -> TrackSavedEntry {
        let series = ["id": mediaID]
        var saved: Entry
        if let existing = try await entry(mediaID, token: token, session: session) {
            saved = existing
        } else {
            saved = Entry(list: Self.list(for: status ?? .current), chapter: 0)
            let body: [[String: Any]] = [["series": series, "list_id": saved.list]]
            _ = try await call("POST", "/lists/series", body: body, token: token, session: session)
        }
        var wanted = saved
        if let status { wanted.list = Self.list(for: status) }
        if let progress { wanted.chapter = progress }
        if wanted != saved {
            let body: [[String: Any]] = [["series": series, "list_id": wanted.list, "status": ["chapter": wanted.chapter]]]
            _ = try await call("POST", "/lists/series/update", body: body, token: token, session: session)
            saved = wanted
        }
        return TrackSavedEntry(id: mediaID, progress: saved.chapter, status: Self.trackStatus(list: saved.list))
    }
}
