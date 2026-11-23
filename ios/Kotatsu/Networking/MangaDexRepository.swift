import Foundation

struct MangaDexRepository: MangaRepository, @unchecked Sendable {
    static let source = MangaSource(
        id: "mangadex",
        name: "MangaDex",
        coverage: "Browse, search, chapters and page reader"
    )

    private let session: URLSession
    private let baseURL: URL
    private let policyOverride: ContentPolicy?
    private let settingsDefaults: UserDefaults

    init(
        session: URLSession = .shared,
        baseURL: URL = URL(string: "https://api.mangadex.org")!,
        policy: ContentPolicy? = nil,
        settingsDefaults: UserDefaults = .standard
    ) {
        self.session = session
        self.baseURL = baseURL
        self.policyOverride = policy
        self.settingsDefaults = settingsDefaults
    }

    var source: MangaSource { Self.source }

    func searchManga(query: String) async throws -> [Manga] {
        let policy = currentPolicy()
        var components = URLComponents(url: baseURL.appendingPathComponent("manga"), resolvingAgainstBaseURL: false)!
        components.queryItems = queryItems([
            ("limit", "20"),
            ("includes[]", "cover_art"),
            ("order[followedCount]", "desc")
        ] + policy.allowedRatings.map { ("contentRating[]", $0.rawValue) } + (query.isEmpty ? [] : [("title", query)]))
        let response: APIResponse<APIEntity> = try await get(components.url!)
        return response.data.compactMap { makeManga($0, policy: policy) }
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let policy = currentPolicy()
        var mangaComponents = URLComponents(url: baseURL.appendingPathComponent("manga/\(id)"), resolvingAgainstBaseURL: false)!
        mangaComponents.queryItems = [URLQueryItem(name: "includes[]", value: "cover_art")]
        let mangaResponse: APIObjectResponse<APIEntity> = try await get(mangaComponents.url!)
        guard let manga = makeManga(mangaResponse.data, policy: policy) else {
            throw RepositoryError.unavailable("This manga is no longer available.")
        }

        var feedComponents = URLComponents(url: baseURL.appendingPathComponent("manga/\(id)/feed"), resolvingAgainstBaseURL: false)!
        feedComponents.queryItems = queryItems([
            ("limit", "100"),
            ("order[chapter]", "asc"),
            ("order[volume]", "asc"),
            ("translatedLanguage[]", "en")
        ])
        let feedResponse: APIResponse<APIEntity> = try await get(feedComponents.url!)
        let chapters = feedResponse.data.map(makeChapter)
        return MangaDetails(manga: manga, chapters: chapters)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        let url = baseURL.appendingPathComponent("at-home/server/\(chapterID)")
        let response: AtHomeResponse = try await get(url)
        let pageBase = response.baseURL.appendingPathComponent("data").appendingPathComponent(response.chapter.hash)
        return response.chapter.data.enumerated().map { index, filename in
            Page(index: index, url: pageBase.appendingPathComponent(filename))
        }
    }

    private func get<Response: Decodable>(_ url: URL) async throws -> Response {
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse else { throw RepositoryError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else {
                throw RepositoryError.requestFailed("MangaDex returned HTTP \(http.statusCode).")
            }
            do {
                return try JSONDecoder.mangaDex.decode(Response.self, from: data)
            } catch {
                throw RepositoryError.decodingFailed
            }
        } catch let error as RepositoryError {
            throw error
        } catch {
            throw RepositoryError.requestFailed("MangaDex could not be reached. Check your connection and try again.")
        }
    }

    private func queryItems(_ values: [(String, String)]) -> [URLQueryItem] {
        values.map { URLQueryItem(name: $0.0, value: $0.1) }
    }

    private func currentPolicy() -> ContentPolicy {
        if let policyOverride {
            return policyOverride
        }
        let mode = ContentFilterMode(rawValue: settingsDefaults.string(forKey: "kotatsu.content-filter.v1") ?? "") ?? .safe
        return mode.policy
    }

    private func makeManga(_ entity: APIEntity, policy: ContentPolicy) -> Manga? {
        guard entity.type == "manga" else { return nil }
        let attributes = entity.attributes
        let rating = ContentRating(rawValue: attributes.contentRating ?? "") ?? .unknown
        guard policy.allowedRatings.contains(rating) else { return nil }
        let title = attributes.title?.text(preferredLanguage: true) ?? "Untitled manga"
        let description = attributes.description?.text(preferredLanguage: true) ?? "No description available."
        let coverFileName = entity.relationships?.first(where: { $0.type == "cover_art" })?.attributes?.fileName
        let coverURL = coverFileName.flatMap { URL(string: "https://uploads.mangadex.org/covers/\(entity.id)/\($0).512.jpg") }
        return Manga(id: entity.id, title: title, description: description, coverURL: coverURL, contentRating: rating)
    }

    private func makeChapter(_ entity: APIEntity) -> Chapter {
        Chapter(
            id: entity.id,
            title: entity.attributes.title?.text(preferredLanguage: false) ?? "Chapter \(entity.attributes.chapter ?? "?")",
            chapterNumber: entity.attributes.chapter,
            volumeNumber: entity.attributes.volume,
            publishedAt: entity.attributes.publishedAt
        )
    }

}

private struct APIResponse<Entity: Decodable>: Decodable {
    let data: [Entity]
}

private struct APIObjectResponse<Entity: Decodable>: Decodable {
    let data: Entity
}

private struct APIEntity: Decodable {
    let id: String
    let type: String
    let attributes: APIAttributes
    let relationships: [APIRelationship]?
}

private struct APIAttributes: Decodable {
    let title: APIStringValue?
    let description: APIStringValue?
    let contentRating: String?
    let chapter: String?
    let volume: String?
    let publishedAt: Date?

    enum CodingKeys: String, CodingKey {
        case title
        case description
        case contentRating = "contentRating"
        case chapter
        case volume
        case publishedAt = "publishedAt"
    }
}

private enum APIStringValue: Decodable {
    case localized([String: String])
    case plain(String)

    init(from decoder: Decoder) throws {
        if let localized = try? decoder.singleValueContainer().decode([String: String].self) {
            self = .localized(localized)
        } else {
            self = .plain(try decoder.singleValueContainer().decode(String.self))
        }
    }

    func text(preferredLanguage: Bool) -> String? {
        switch self {
        case let .plain(value):
            return value.isEmpty ? nil : value
        case let .localized(values):
            guard !values.isEmpty else { return nil }
            if preferredLanguage {
                return values["en"] ?? values["ja-ro"] ?? values.values.sorted().first
            }
            return values.values.sorted().first
        }
    }
}

private struct APIRelationship: Decodable {
    let type: String
    let attributes: APIRelationshipAttributes?
}

private struct APIRelationshipAttributes: Decodable {
    let fileName: String?
}

private struct AtHomeResponse: Decodable {
    let baseURL: URL
    let chapter: AtHomeChapter

    enum CodingKeys: String, CodingKey {
        case baseURL = "baseUrl"
        case chapter
    }
}

private struct AtHomeChapter: Decodable {
    let hash: String
    let data: [String]
}

private extension JSONDecoder {
    static var mangaDex: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
