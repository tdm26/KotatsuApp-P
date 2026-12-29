import Foundation

/// Same shape as WidgetSnapshot in the app (Kotatsu/Widget/WidgetBridge.swift).
struct WidgetSnapshot: Codable, Equatable {
    struct Item: Codable, Equatable {
        let mangaKey: String
        let title: String
        let chapter: String
        let coverURL: URL?
        let progress: Double
    }

    /// Today's reading, for the goal widget.
    struct Reading: Codable, Equatable {
        let day: Date
        let minutes: Int
        let goal: Int
        let streak: Int
        let readToday: Bool
    }

    /// A library title with new chapters, or one that should get one this week.
    struct Title: Codable, Equatable {
        let mangaKey: String
        let title: String
        let coverURL: URL?
        let newChapters: Int
        let expected: Date?
    }

    var recent: [Item]
    var newChapters: Int
    var updatedAt: Date
    var reading: Reading? = nil
    var titles: [Title]? = nil

    static let appGroup = "group.com.kotatsu.reader"

    static func load() -> WidgetSnapshot? {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("widget.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    static let preview = WidgetSnapshot(
        recent: [
            Item(mangaKey: "a", title: "Your manga", chapter: "Chapter 12", coverURL: nil, progress: 0.4),
            Item(mangaKey: "b", title: "Another title", chapter: "Chapter 3", coverURL: nil, progress: 0.8)
        ],
        newChapters: 2,
        updatedAt: Date()
    )
}
