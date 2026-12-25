import Foundation

/// Which titles the library shows, like Mihon's library filters.
enum LibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case all, unread, newChapters, notStarted, caughtUp, leftOff

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Everything"
        case .unread: return "Unread chapters"
        case .newChapters: return "New chapters"
        case .notStarted: return "Not started"
        case .caughtUp: return "Caught up"
        case .leftOff: return "Not read for a month"
        }
    }

    /// `unread` is nil until the title's chapters have been loaded once.
    func includes(unread: Int?, newChapters: Int, started: Bool, lastRead: Date? = nil, now: Date = Date()) -> Bool {
        switch self {
        case .all: return true
        case .unread: return unread.map { $0 > 0 } ?? true
        case .newChapters: return newChapters > 0
        case .notStarted: return !started
        case .caughtUp: return unread == 0
        case .leftOff:
            // Started, with something left, and put down for a while.
            guard let lastRead, unread != 0 else { return false }
            return now.timeIntervalSince(lastRead) > 30 * 86_400
        }
    }
}

extension FavouriteEntry {
    /// Library search: every word has to be somewhere in the title, authors, tags, site name or note.
    func matches(_ query: String, siteName: String, note: String) -> Bool {
        let text = ([manga.title, siteName, note] + manga.authors + manga.tags).joined(separator: "\n")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedStandardContains($0) }
    }

    /// One key per chapter; copies of a chapter from different groups share a key.
    static func groupKeys(for chapters: [Chapter]) -> [String] {
        chapters.map { chapter in
            guard chapter.scanlator != nil, let number = chapter.chapterNumber else { return chapter.id }
            return "number:\(chapter.volumeNumber ?? "")|\(number)"
        }
    }

    /// How many chapters are left to read, or nil when the chapter list isn't known yet.
    func unreadCount(read: Set<String>) -> Int? {
        guard !knownChapterIDs.isEmpty else { return nil }
        guard let keys = chapterKeys, keys.count == knownChapterIDs.count else {
            return knownChapterIDs.reduce(0) { $0 + (read.contains($1) ? 0 : 1) }
        }
        var all = Set<String>(), finished = Set<String>()
        for (id, key) in zip(knownChapterIDs, keys) {
            all.insert(key)
            if read.contains(id) { finished.insert(key) }
        }
        return all.count - finished.count
    }
}

/// Remembers the unread counts, because the library asks for every title's each time it draws.
@MainActor
final class UnreadCounts {
    static let shared = UnreadCounts()

    private struct Known {
        let chapters: [String]
        let keys: [String]?
        let read: Set<String>
        let count: Int?
    }

    private var known: [String: Known] = [:]

    func count(_ entry: FavouriteEntry, read: Set<String>) -> Int? {
        // Comparing with an unchanged list is quick: Swift sees that it's the same one.
        if let saved = known[entry.id], saved.chapters == entry.knownChapterIDs, saved.keys == entry.chapterKeys, saved.read == read {
            return saved.count
        }
        let count = entry.unreadCount(read: read)
        known[entry.id] = Known(chapters: entry.knownChapterIDs, keys: entry.chapterKeys, read: read, count: count)
        return count
    }
}
