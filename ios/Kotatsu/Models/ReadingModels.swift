import Foundation

enum ContentRating: String, Codable, CaseIterable, Sendable {
    case safe
    case suggestive
    case erotica
    case pornographic
    case unknown

    var isMature: Bool {
        self == .erotica || self == .pornographic
    }
}

struct Manga: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let description: String
    let coverURL: URL?
    let contentRating: ContentRating
}

struct Chapter: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let chapterNumber: String?
    let volumeNumber: String?
    let publishedAt: Date?
}

struct MangaDetails: Hashable, Sendable {
    let manga: Manga
    let chapters: [Chapter]
}

struct Page: Identifiable, Hashable, Sendable {
    let index: Int
    let url: URL

    var id: Int { index }
}

struct ContentPolicy: Sendable {
    let allowedRatings: [ContentRating]

    static let safeOnly = ContentPolicy(allowedRatings: [.safe])
}

enum RepositoryError: LocalizedError, Equatable {
    case invalidResponse
    case requestFailed(String)
    case decodingFailed
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "The source returned an unexpected response."
        case let .requestFailed(message):
            return message
        case .decodingFailed:
            return "The source response could not be read."
        case let .unavailable(message):
            return message
        }
    }
}
