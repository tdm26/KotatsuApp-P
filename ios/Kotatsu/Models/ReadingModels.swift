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

struct ReadingProgress: Codable, Hashable, Identifiable, Sendable {
    let mangaID: String
    let mangaTitle: String
    let mangaCoverURL: URL?
    let chapterID: String
    let chapterTitle: String
    let chapterNumber: String?
    let volumeNumber: String?
    let publishedAt: Date?
    let pageIndex: Int
    let pageCount: Int
    let updatedAt: Date

    var id: String { mangaID }

    var manga: Manga {
        Manga(id: mangaID, title: mangaTitle, description: "", coverURL: mangaCoverURL, contentRating: .safe)
    }

    var chapter: Chapter {
        Chapter(id: chapterID, title: chapterTitle, chapterNumber: chapterNumber, volumeNumber: volumeNumber, publishedAt: publishedAt)
    }
}

@MainActor
final class ReadingProgressStore: ObservableObject {
    static let shared = ReadingProgressStore()

    @Published private(set) var entries: [ReadingProgress]

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = "kotatsu.reading-progress.v1") {
        self.defaults = defaults
        self.key = key
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([ReadingProgress].self, from: data) {
            entries = decoded.sorted { $0.updatedAt > $1.updatedAt }
        } else {
            entries = []
        }
    }

    func progress(for mangaID: String) -> ReadingProgress? {
        entries.first { $0.mangaID == mangaID }
    }

    func save(manga: Manga, chapter: Chapter, pageIndex: Int, pageCount: Int, now: Date = Date()) {
        let safePageCount = max(0, pageCount)
        let safePageIndex = safePageCount == 0 ? 0 : min(max(0, pageIndex), safePageCount - 1)
        let progress = ReadingProgress(
            mangaID: manga.id,
            mangaTitle: manga.title,
            mangaCoverURL: manga.coverURL,
            chapterID: chapter.id,
            chapterTitle: chapter.title,
            chapterNumber: chapter.chapterNumber,
            volumeNumber: chapter.volumeNumber,
            publishedAt: chapter.publishedAt,
            pageIndex: safePageIndex,
            pageCount: safePageCount,
            updatedAt: now
        )
        entries.removeAll { $0.mangaID == manga.id }
        entries.insert(progress, at: 0)
        persist()
    }

    func remove(mangaID: String) {
        entries.removeAll { $0.mangaID == mangaID }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: key)
    }
}
