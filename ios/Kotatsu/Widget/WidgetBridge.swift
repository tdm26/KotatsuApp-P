import Foundation
import WidgetKit

/// What the home screen widget shows. The same struct is in KotatsuWidget/WidgetModels.swift.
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

    var recent: [Item]
    var newChapters: Int
    var updatedAt: Date
    var reading: Reading? = nil
}

/// Writes the widget's data to the shared app group and asks iOS to redraw the widget.
enum WidgetBridge {
    static let appGroup = "group.com.kotatsu.reader"
    static let fileName = "widget.json"

    static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent(fileName)
    }

    @MainActor
    static func reading(_ stats: ReadingStatsStore, goal: Int, now: Date = Date()) -> WidgetSnapshot.Reading {
        let today = stats.totals(since: now)
        return .init(day: now, minutes: Int(today.seconds / 60), goal: goal, streak: stats.streak(now: now), readToday: today.pages > 0)
    }

    static func snapshot(progress: [ReadingProgress], newChapters: Int, now: Date = Date(),
                         title: (ReadingProgress) -> String = { $0.mangaTitle }) -> WidgetSnapshot {
        WidgetSnapshot(
            recent: progress.prefix(4).map {
                WidgetSnapshot.Item(mangaKey: $0.mangaKey, title: title($0), chapter: $0.chapter.displayTitle,
                                    coverURL: $0.mangaCoverURL, progress: $0.pageCount > 1 ? $0.fraction : 0)
            },
            newChapters: newChapters,
            updatedAt: now
        )
    }

    /// Whether the goal widget would look the same; the time of day doesn't matter.
    private static func isSame(_ old: WidgetSnapshot.Reading?, _ new: WidgetSnapshot.Reading?) -> Bool {
        guard let old, let new else { return old == nil && new == nil }
        return Calendar.current.isDate(old.day, inSameDayAs: new.day) && old.minutes == new.minutes && old.goal == new.goal
            && old.streak == new.streak && old.readToday == new.readToday
    }

    /// Every page turn changes the progress bar, so that alone only counts when the app is left.
    @MainActor
    static func update(progress: ReadingProgressStore, library: LibraryStore, isLeaving: Bool = false) {
        guard let url = fileURL else { return }
        let hidden = PrivateCategories.shared.titles(in: library.entries)
        var value = snapshot(progress: progress.entries.filter { !hidden.contains($0.mangaKey) }, newChapters: library.totalNewChapters) {
            PersonalLooks.shared.title(for: $0.mangaKey, original: $0.mangaTitle)
        }
        value.reading = reading(.shared, goal: UserDefaults.standard.integer(forKey: ReadingReminder.goalKey))
        if let old = try? JSONDecoder.kotatsu.decode(WidgetSnapshot.self, from: Data(contentsOf: url)),
           old.recent.map(\.mangaKey) == value.recent.map(\.mangaKey),
           old.recent.map(\.title) == value.recent.map(\.title),
           old.recent.map(\.chapter) == value.recent.map(\.chapter),
           old.newChapters == value.newChapters,
           !isLeaving || (old.recent.map(\.progress) == value.recent.map(\.progress) && isSame(old.reading, value.reading)) {
            return
        }
        guard let data = try? JSONEncoder.kotatsu.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
