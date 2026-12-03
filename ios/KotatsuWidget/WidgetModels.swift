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

    var recent: [Item]
    var newChapters: Int
    var updatedAt: Date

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
