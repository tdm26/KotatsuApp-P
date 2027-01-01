import Foundation

/// AniList, ported from Android's AniListRepository (same client and redirect address,
/// app/src/main/res/values/constants.xml).
struct AniListBackend: TrackerBackend {
    let id = "anilist"
    let name = "AniList"
    let signIn = TrackerSignIn.web(callbackScheme: "kotatsu")
    /// AniList allows 30 requests a minute when it's busy.
    let pause: UInt64 = 2_200_000_000
    static let clientID = "9887"
    static let clientSecret = "wrMqFosItQWsmB8dtAHfIFPDt15FfQi2ZGiKkJoW"
    static let redirectURI = "kotatsu://anilist-auth"
    static let endpoint = URL(string: "https://graphql.anilist.co")!

    func authorizeURL(verifier: String) -> URL? {
        var components = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "response_type", value: "code")
        ]
        return components.url
    }

    func exchange(callback: URL, verifier: String, session: URLSession) async throws -> TrackTokens {
        guard let code = Tracker.code(from: callback) else { throw TrackerError.server(name, "no sign-in code was returned") }
        return try await token([("grant_type", "authorization_code"), ("redirect_uri", Self.redirectURI), ("code", code)], session: session)
    }

    func refresh(_ refreshToken: String, session: URLSession) async throws -> TrackTokens {
        try await token([("grant_type", "refresh_token"), ("refresh_token", refreshToken)], session: session)
    }

    private func token(_ items: [(String, String)], session: URLSession) async throws -> TrackTokens {
        var request = URLRequest(url: URL(string: "https://anilist.co/api/v2/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = TrackerHTTP.form([("client_id", Self.clientID), ("client_secret", Self.clientSecret)] + items)
        return try TrackerHTTP.tokens(await TrackerHTTP.send(request, session: session, name: name), name: name)
    }

    func userName(token: String, session: URLSession) async throws -> String {
        let data = try await graphQL("query { Viewer { id name } }", token: token, session: session)
        return ((data["Viewer"] as? [String: Any])?["name"] as? String) ?? "Signed in"
    }

    func search(_ query: String, token: String, session: URLSession) async throws -> [TrackMedia] {
        let data = try await graphQL("""
        query ($search: String) { Page(page: 1, perPage: 20) { media(type: MANGA, sort: SEARCH_MATCH, search: $search) {
          id chapters siteUrl format synonyms title { userPreferred native english romaji } coverImage { medium } } } }
        """, variables: ["search": query], token: token, session: session)
        let media = ((data["Page"] as? [String: Any])?["media"] as? [[String: Any]]) ?? []
        return media.compactMap(Self.parseMedia)
    }

    let website = "anilist.co"

    func title(_ reference: String, token: String, session: URLSession) async throws -> TrackMedia? {
        guard let id = Int(reference) else { return nil }
        let data = try await graphQL("""
        query ($id: Int) { Page(page: 1, perPage: 1) { media(type: MANGA, id: $id) {
          id chapters siteUrl format synonyms title { userPreferred native english romaji } coverImage { medium } } } }
        """, variables: ["id": id], token: token, session: session)
        return ((data["Page"] as? [String: Any])?["media"] as? [[String: Any]])?.first.flatMap(Self.parseMedia)
    }

    static func parseMedia(_ json: [String: Any]) -> TrackMedia? {
        guard let id = json["id"] as? Int else { return nil }
        let title = json["title"] as? [String: Any]
        return TrackMedia(
            id: id,
            title: (title?["userPreferred"] as? String) ?? "Untitled",
            nativeTitle: title?["native"] as? String,
            coverURL: ((json["coverImage"] as? [String: Any])?["medium"] as? String).flatMap(URL.init(string:)),
            siteURL: (json["siteUrl"] as? String).flatMap(URL.init(string:)),
            chapters: json["chapters"] as? Int,
            otherTitles: [title?["english"], title?["romaji"]].compactMap { $0 as? String } + (json["synonyms"] as? [String] ?? []),
            isNovel: json["format"] as? String == "NOVEL"
        )
    }

    func save(mediaID: Int, entryID: Int?, progress: Int?, status: TrackStatus?, token: String, session: URLSession) async throws -> TrackSavedEntry {
        var variables: [String: Any] = ["mediaId": mediaID]
        if let progress { variables["progress"] = progress }
        if let status { variables["status"] = status.rawValue }
        let data = try await graphQL("""
        mutation ($mediaId: Int, $progress: Int, $status: MediaListStatus) {
          SaveMediaListEntry(mediaId: $mediaId, progress: $progress, status: $status) { id mediaId status progress } }
        """, variables: variables, token: token, session: session)
        guard let entry = data["SaveMediaListEntry"] as? [String: Any], let id = entry["id"] as? Int else {
            throw TrackerError.server(name, "unexpected answer")
        }
        return TrackSavedEntry(id: id, progress: entry["progress"] as? Int ?? 0, status: (entry["status"] as? String).flatMap(TrackStatus.init(rawValue:)))
    }

    func current(mediaID: Int, token: String, session: URLSession) async throws -> TrackSavedEntry? {
        let data = try await graphQL("query ($id: Int) { Media(id: $id) { mediaListEntry { id status progress private score(format: POINT_100) } } }",
                                     variables: ["id": mediaID], token: token, session: session)
        return Self.parseCurrent(data)
    }

    static func parseCurrent(_ data: [String: Any]) -> TrackSavedEntry? {
        guard let entry = (data["Media"] as? [String: Any])?["mediaListEntry"] as? [String: Any], let id = entry["id"] as? Int else { return nil }
        return TrackSavedEntry(id: id, progress: entry["progress"] as? Int ?? 0, status: (entry["status"] as? String).flatMap(TrackStatus.init(rawValue:)),
                               score: (entry["score"] as? NSNumber).map { $0.doubleValue / 10 }, isPrivate: entry["private"] as? Bool)
    }

    var canHide: Bool { true }

    func setPrivate(_ isPrivate: Bool, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws {
        _ = try await graphQL("mutation ($mediaId: Int, $private: Boolean) { SaveMediaListEntry(mediaId: $mediaId, private: $private) { id } }",
                              variables: ["mediaId": mediaID, "private": isPrivate], token: token, session: session)
    }

    var scores: [Double] { stride(from: 1, through: 10, by: 0.5).map { $0 } }

    func setScore(_ score: Double, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws {
        _ = try await graphQL("mutation ($mediaId: Int, $score: Int) { SaveMediaListEntry(mediaId: $mediaId, scoreRaw: $score) { id } }",
                              variables: ["mediaId": mediaID, "score": Int((score * 10).rounded())], token: token, session: session)
    }

    var canList: Bool { true }

    func list(token: String, session: URLSession) async throws -> [TrackListEntry] {
        let viewer = try await graphQL("query { Viewer { id } }", token: token, session: session)
        guard let user = (viewer["Viewer"] as? [String: Any])?["id"] as? Int else { throw TrackerError.server(name, "could not read your account") }
        let data = try await graphQL("""
        query ($user: Int) { MediaListCollection(userId: $user, type: MANGA) { lists { entries { id status progress media {
          id chapters siteUrl format synonyms title { userPreferred native english romaji } coverImage { medium } } } } } }
        """, variables: ["user": user], token: token, session: session)
        return Self.parseList(data)
    }

    static func parseList(_ data: [String: Any]) -> [TrackListEntry] {
        let lists = (data["MediaListCollection"] as? [String: Any])?["lists"] as? [[String: Any]] ?? []
        // A title can also be in lists people made themselves.
        var seen = Set<Int>()
        return lists.flatMap { $0["entries"] as? [[String: Any]] ?? [] }.compactMap { entry in
            guard let id = entry["id"] as? Int, let media = (entry["media"] as? [String: Any]).flatMap(parseMedia),
                  let status = (entry["status"] as? String).flatMap(TrackStatus.init(rawValue:)), seen.insert(media.id).inserted else { return nil }
            return TrackListEntry(media: media, entryID: id, progress: entry["progress"] as? Int ?? 0, status: status)
        }
    }

    private func graphQL(_ query: String, variables: [String: Any] = [:], token: String, session: URLSession) async throws -> [String: Any] {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let json: [String: Any]
        do {
            json = try await TrackerHTTP.send(request, session: session, name: name) as? [String: Any] ?? [:]
        } catch let TrackerError.refused(_, 400, message) where message.localizedCaseInsensitiveContains("invalid token") {
            // How AniList says that a sign-in ended; others answer 401.
            throw TrackerUnauthorized()
        }
        if let errors = json["errors"] as? [[String: Any]], let first = errors.first {
            if (first["status"] as? Int) == 401 { throw TrackerUnauthorized() }
            throw TrackerError.server(name, first["message"] as? String ?? "request failed")
        }
        guard let payload = json["data"] as? [String: Any] else { throw TrackerError.server(name, "no data") }
        return payload
    }
}

/// MyAnimeList, ported from Android's MALRepository (PKCE sign-in, same client id and redirect).
struct MALBackend: TrackerBackend {
    let id = "mal"
    let name = "MyAnimeList"
    let signIn = TrackerSignIn.web(callbackScheme: "kotatsu")
    static let clientID = "6cd8e6349e9a36bc1fc1ab97703c9fd1"
    static let redirectURI = "kotatsu://mal-auth"
    static let api = "https://api.myanimelist.net/v2"

    func authorizeURL(verifier: String) -> URL? {
        var components = URLComponents(string: "https://myanimelist.net/v1/oauth2/authorize")!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge", value: verifier),
            URLQueryItem(name: "code_challenge_method", value: "plain")
        ]
        return components.url
    }

    func exchange(callback: URL, verifier: String, session: URLSession) async throws -> TrackTokens {
        guard let code = Tracker.code(from: callback) else { throw TrackerError.server(name, "no sign-in code was returned") }
        return try await token([("grant_type", "authorization_code"), ("code", code), ("redirect_uri", Self.redirectURI), ("code_verifier", verifier)], session: session)
    }

    func refresh(_ refreshToken: String, session: URLSession) async throws -> TrackTokens {
        try await token([("grant_type", "refresh_token"), ("refresh_token", refreshToken)], session: session)
    }

    private func token(_ items: [(String, String)], session: URLSession) async throws -> TrackTokens {
        var request = URLRequest(url: URL(string: "https://myanimelist.net/v1/oauth2/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = TrackerHTTP.form([("client_id", Self.clientID)] + items)
        return try TrackerHTTP.tokens(await TrackerHTTP.send(request, session: session, name: name), name: name)
    }

    private func get(_ path: String, _ query: [URLQueryItem], token: String, session: URLSession) async throws -> [String: Any] {
        var components = URLComponents(string: Self.api + path)!
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await TrackerHTTP.send(request, session: session, name: name) as? [String: Any] ?? [:]
    }

    func userName(token: String, session: URLSession) async throws -> String {
        try await get("/users/@me", [], token: token, session: session)["name"] as? String ?? "Signed in"
    }

    func search(_ query: String, token: String, session: URLSession) async throws -> [TrackMedia] {
        // MAL answers 400 to searches over 64 characters.
        let json = try await get("/manga", [
            URLQueryItem(name: "q", value: String(query.prefix(64))),
            URLQueryItem(name: "limit", value: "20"),
            URLQueryItem(name: "nsfw", value: "true"),
            URLQueryItem(name: "fields", value: "num_chapters,alternative_titles,media_type")
        ], token: token, session: session)
        return ((json["data"] as? [[String: Any]]) ?? []).compactMap { Self.parseNode($0["node"] as? [String: Any]) }
    }

    let website = "myanimelist.net"

    func title(_ reference: String, token: String, session: URLSession) async throws -> TrackMedia? {
        guard let id = Int(reference) else { return nil }
        let fields = URLQueryItem(name: "fields", value: "num_chapters,alternative_titles,media_type")
        return Self.parseNode(try await get("/manga/\(id)", [fields], token: token, session: session))
    }

    static func parseNode(_ node: [String: Any]?) -> TrackMedia? {
        guard let node, let id = node["id"] as? Int, let title = node["title"] as? String else { return nil }
        let picture = node["main_picture"] as? [String: Any]
        let chapters = node["num_chapters"] as? Int
        let names = node["alternative_titles"] as? [String: Any]
        return TrackMedia(
            id: id, title: title,
            nativeTitle: names?["ja"] as? String,
            coverURL: ((picture?["medium"] ?? picture?["large"]) as? String).flatMap(URL.init(string:)),
            siteURL: URL(string: "https://myanimelist.net/manga/\(id)"),
            chapters: chapters == 0 ? nil : chapters,
            otherTitles: [names?["en"] as? String].compactMap { $0 } + (names?["synonyms"] as? [String] ?? []),
            isNovel: ["novel", "light_novel"].contains(node["media_type"] as? String ?? "")
        )
    }

    var canList: Bool { true }

    func list(token: String, session: URLSession) async throws -> [TrackListEntry] {
        var found: [TrackListEntry] = []
        let size = 500
        // More pages than anyone's list has; it only stops a service that never says it's done.
        for page in 0..<40 {
            let json = try await get("/users/@me/mangalist", [
                URLQueryItem(name: "limit", value: String(size)),
                URLQueryItem(name: "offset", value: String(page * size)),
                URLQueryItem(name: "nsfw", value: "true"),
                URLQueryItem(name: "fields", value: "list_status,num_chapters,alternative_titles,media_type")
            ], token: token, session: session)
            found += Self.parseList(json)
            guard (json["paging"] as? [String: Any])?["next"] is String else { break }
        }
        return found
    }

    static func parseList(_ json: [String: Any]) -> [TrackListEntry] {
        (json["data"] as? [[String: Any]] ?? []).compactMap { item in
            let place = item["list_status"] as? [String: Any]
            guard let media = parseNode(item["node"] as? [String: Any]), let status = trackStatus(place?["status"] as? String) else { return nil }
            return TrackListEntry(media: media, entryID: media.id, progress: place?["num_chapters_read"] as? Int ?? 0, status: status)
        }
    }

    static func malStatus(_ status: TrackStatus) -> String {
        switch status {
        case .current, .repeating: return "reading"
        case .planning: return "plan_to_read"
        case .completed: return "completed"
        case .paused: return "on_hold"
        case .dropped: return "dropped"
        }
    }

    static func trackStatus(_ value: String?) -> TrackStatus? {
        switch value {
        case "reading": return .current
        case "plan_to_read": return .planning
        case "completed": return .completed
        case "on_hold": return .paused
        case "dropped": return .dropped
        default: return nil
        }
    }

    func current(mediaID: Int, token: String, session: URLSession) async throws -> TrackSavedEntry? {
        let json = try await get("/manga/\(mediaID)", [URLQueryItem(name: "fields", value: "my_list_status")], token: token, session: session)
        guard let existing = json["my_list_status"] as? [String: Any] else { return nil }
        return TrackSavedEntry(id: mediaID, progress: existing["num_chapters_read"] as? Int ?? 0, status: Self.trackStatus(existing["status"] as? String),
                               score: (existing["score"] as? NSNumber)?.doubleValue)
    }

    var scores: [Double] { (1...10).map(Double.init) }

    func setScore(_ score: Double, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws {
        _ = try await update(mediaID, [("score", String(Int(score.rounded())))], token: token, session: session)
    }

    private func update(_ mediaID: Int, _ items: [(String, String)], token: String, session: URLSession) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "\(Self.api)/manga/\(mediaID)/my_list_status")!)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = TrackerHTTP.form(items)
        return try await TrackerHTTP.send(request, session: session, name: name) as? [String: Any] ?? [:]
    }

    func save(mediaID: Int, entryID: Int?, progress: Int?, status: TrackStatus?, token: String, session: URLSession) async throws -> TrackSavedEntry {
        var items: [(String, String)] = []
        if let progress { items.append(("num_chapters_read", String(progress))) }
        if let status { items.append(("status", Self.malStatus(status))) }
        if entryID == nil && status == nil {
            // First link: keep an existing list entry as it is, or start one as "reading".
            if let existing = try await current(mediaID: mediaID, token: token, session: session) { return existing }
            items.append(("status", "reading"))
        }
        let json = try await update(mediaID, items, token: token, session: session)
        return TrackSavedEntry(id: mediaID, progress: json["num_chapters_read"] as? Int ?? progress ?? 0, status: Self.trackStatus(json["status"] as? String))
    }
}

/// Kitsu, ported from Android's KitsuRepository. Kitsu only offers user name and password sign-in.
struct KitsuBackend: TrackerBackend {
    let id = "kitsu"
    let name = "Kitsu"
    let signIn = TrackerSignIn.password
    static let base = "https://kitsu.app"
    static let clientID = "dd031b32d2f56c990b1425efe6c42ad847e7fe3ab46bf1299f05ecd856bdb7dd"
    static let clientSecret = "54d7307928f63414defd96399fc31ba847961ceaecef3a5fd93144e960c0e151"

    func passwordSignIn(user: String, password: String, session: URLSession) async throws -> TrackTokens {
        try await token([("grant_type", "password"), ("username", user), ("password", password)], session: session)
    }

    func refresh(_ refreshToken: String, session: URLSession) async throws -> TrackTokens {
        try await token([("grant_type", "refresh_token"), ("refresh_token", refreshToken)], session: session)
    }

    private func token(_ items: [(String, String)], session: URLSession) async throws -> TrackTokens {
        var request = URLRequest(url: URL(string: "\(Self.base)/api/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = TrackerHTTP.form(items + [("client_id", Self.clientID), ("client_secret", Self.clientSecret)])
        return try TrackerHTTP.tokens(await TrackerHTTP.send(request, session: session, name: name), name: name)
    }

    private func call(_ method: String, _ path: String, body: [String: Any]? = nil, token: String, session: URLSession) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: Self.base + path)!)
        request.httpMethod = method
        request.setValue("application/vnd.api+json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/vnd.api+json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        return try await TrackerHTTP.send(request, session: session, name: name) as? [String: Any] ?? [:]
    }

    private func user(token: String, session: URLSession) async throws -> (id: String, name: String) {
        let json = try await call("GET", "/api/edge/users?filter%5Bself%5D=true", token: token, session: session)
        guard let first = (json["data"] as? [[String: Any]])?.first, let id = first["id"] as? String else {
            throw TrackerError.server(name, "could not read your account")
        }
        return (id, ((first["attributes"] as? [String: Any])?["name"] as? String) ?? "Signed in")
    }

    func userName(token: String, session: URLSession) async throws -> String {
        try await user(token: token, session: session).name
    }

    func search(_ query: String, token: String, session: URLSession) async throws -> [TrackMedia] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        let json = try await call("GET", "/api/edge/manga?page%5Blimit%5D=20&filter%5Btext%5D=\(encoded)", token: token, session: session)
        return ((json["data"] as? [[String: Any]]) ?? []).compactMap(Self.parseManga)
    }

    let website = "kitsu.app"

    func title(_ reference: String, token: String, session: URLSession) async throws -> TrackMedia? {
        let field = Int(reference) == nil ? "slug" : "id"
        let encoded = reference.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? reference
        let json = try await call("GET", "/api/edge/manga?filter%5B\(field)%5D=\(encoded)", token: token, session: session)
        return (json["data"] as? [[String: Any]])?.first.flatMap(Self.parseManga)
    }

    static func parseManga(_ json: [String: Any]) -> TrackMedia? {
        guard let id = (json["id"] as? String).flatMap({ Int($0) }), let attributes = json["attributes"] as? [String: Any] else { return nil }
        let titles = attributes["titles"] as? [String: Any]
        return TrackMedia(
            id: id,
            title: (attributes["canonicalTitle"] as? String) ?? "Untitled",
            nativeTitle: titles?["ja_jp"] as? String,
            coverURL: ((attributes["posterImage"] as? [String: Any])?["small"] as? String).flatMap(URL.init(string:)),
            siteURL: (attributes["slug"] as? String).flatMap { URL(string: "\(base)/manga/\($0)") },
            chapters: attributes["chapterCount"] as? Int,
            otherTitles: (titles?.values.compactMap { $0 as? String } ?? []) + (attributes["abbreviatedTitles"] as? [String] ?? []),
            isNovel: attributes["subtype"] as? String == "novel"
        )
    }

    var canList: Bool { true }

    func list(token: String, session: URLSession) async throws -> [TrackListEntry] {
        let account = try await user(token: token, session: session)
        var found: [TrackListEntry] = []
        let size = 200
        for page in 0..<100 {
            let json = try await call("GET", "/api/edge/library-entries?filter%5BuserId%5D=\(account.id)&filter%5Bkind%5D=manga&include=manga&page%5Blimit%5D=\(size)&page%5Boffset%5D=\(page * size)",
                                      token: token, session: session)
            found += Self.parseList(json)
            guard (json["links"] as? [String: Any])?["next"] is String else { break }
        }
        return found
    }

    /// The titles come in a list of their own, next to the entries.
    static func parseList(_ json: [String: Any]) -> [TrackListEntry] {
        let titles = (json["included"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "manga" }.compactMap(parseManga)
        let media = Dictionary(titles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return (json["data"] as? [[String: Any]] ?? []).compactMap { entry in
            let attributes = entry["attributes"] as? [String: Any]
            let manga = ((entry["relationships"] as? [String: Any])?["manga"] as? [String: Any])?["data"] as? [String: Any]
            guard let id = (entry["id"] as? String).flatMap({ Int($0) }), let title = (manga?["id"] as? String).flatMap({ Int($0) }).flatMap({ media[$0] }),
                  let status = trackStatus(attributes?["status"] as? String) else { return nil }
            return TrackListEntry(media: title, entryID: id, progress: attributes?["progress"] as? Int ?? 0, status: status)
        }
    }

    static func kitsuStatus(_ status: TrackStatus) -> String {
        switch status {
        case .current, .repeating: return "current"
        case .planning: return "planned"
        case .completed: return "completed"
        case .paused: return "on_hold"
        case .dropped: return "dropped"
        }
    }

    static func trackStatus(_ value: String?) -> TrackStatus? {
        switch value {
        case "current": return .current
        case "planned": return .planning
        case "completed": return .completed
        case "on_hold": return .paused
        case "dropped": return .dropped
        default: return nil
        }
    }

    var scores: [Double] { stride(from: 1, through: 10, by: 0.5).map { $0 } }

    func setScore(_ score: Double, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws {
        var number = entryID
        if number == nil { number = try await current(mediaID: mediaID, token: token, session: session)?.id }
        guard let number else { throw TrackerError.server(name, "the title isn't on your list") }
        // Kitsu counts in twentieths, and null takes the score away.
        let rating: Any = score > 0 ? Int((score * 2).rounded()) as Any : NSNull() as Any
        let body: [String: Any] = ["data": ["type": "libraryEntries", "id": String(number), "attributes": ["ratingTwenty": rating]]]
        _ = try await call("PATCH", "/api/edge/library-entries/\(number)", body: body, token: token, session: session)
    }

    static func parseEntry(_ json: [String: Any]) -> TrackSavedEntry? {
        guard let data = json["data"] as? [String: Any] ?? (json["data"] as? [[String: Any]])?.first,
              let id = (data["id"] as? String).flatMap({ Int($0) }) else { return nil }
        let attributes = data["attributes"] as? [String: Any]
        return TrackSavedEntry(id: id, progress: attributes?["progress"] as? Int ?? 0, status: trackStatus(attributes?["status"] as? String),
                               score: attributes.map { ($0["ratingTwenty"] as? NSNumber).map { $0.doubleValue / 2 } ?? 0 },
                               isPrivate: attributes?["private"] as? Bool)
    }

    var canHide: Bool { true }

    func setPrivate(_ isPrivate: Bool, mediaID: Int, entryID: Int?, token: String, session: URLSession) async throws {
        var number = entryID
        if number == nil { number = try await save(mediaID: mediaID, entryID: nil, progress: nil, status: nil, token: token, session: session).id }
        guard let number else { return }
        let body: [String: Any] = ["data": ["type": "libraryEntries", "id": String(number), "attributes": ["private": isPrivate]]]
        _ = try await call("PATCH", "/api/edge/library-entries/\(number)", body: body, token: token, session: session)
    }

    private func entry(_ json: [String: Any]) -> TrackSavedEntry? { Self.parseEntry(json) }

    func current(mediaID: Int, token: String, session: URLSession) async throws -> TrackSavedEntry? {
        try await current(mediaID, account: try await user(token: token, session: session).id, token: token, session: session)
    }

    private func current(_ mediaID: Int, account: String, token: String, session: URLSession) async throws -> TrackSavedEntry? {
        entry(try await call("GET", "/api/edge/library-entries?filter%5BuserId%5D=\(account)&filter%5BmangaId%5D=\(mediaID)", token: token, session: session))
    }

    func save(mediaID: Int, entryID: Int?, progress: Int?, status: TrackStatus?, token: String, session: URLSession) async throws -> TrackSavedEntry {
        var attributes: [String: Any] = [:]
        if let progress { attributes["progress"] = progress }
        if let status { attributes["status"] = Self.kitsuStatus(status) }
        if let entryID {
            let body: [String: Any] = ["data": ["type": "libraryEntries", "id": String(entryID), "attributes": attributes]]
            do {
                guard let saved = entry(try await call("PATCH", "/api/edge/library-entries/\(entryID)", body: body, token: token, session: session)) else {
                    throw TrackerError.server(name, "unexpected answer")
                }
                return saved
            } catch TrackerError.refused(_, 404, _) {
                // The entry was removed on the website, and may have been added again under another number.
            }
        }
        let account = try await user(token: token, session: session)
        // Reuse an existing list entry if there is one.
        if let found = try await current(mediaID, account: account.id, token: token, session: session) {
            if attributes.isEmpty { return found }
            return try await save(mediaID: mediaID, entryID: found.id, progress: progress, status: status, token: token, session: session)
        }
        if attributes["status"] == nil { attributes["status"] = "current" }
        if attributes["progress"] == nil { attributes["progress"] = 0 }
        let body: [String: Any] = ["data": [
            "type": "libraryEntries",
            "attributes": attributes,
            "relationships": [
                "manga": ["data": ["type": "manga", "id": String(mediaID)]],
                "user": ["data": ["type": "users", "id": account.id]]
            ]
        ]]
        guard let saved = entry(try await call("POST", "/api/edge/library-entries", body: body, token: token, session: session)) else {
            throw TrackerError.server(name, "unexpected answer")
        }
        return saved
    }
}
