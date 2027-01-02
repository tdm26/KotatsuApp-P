import Foundation

/// Which titles the library shows, like Mihon's library filters.
enum LibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case all, unread, newChapters, notStarted, caughtUp, leftOff, bookmarked, untracked

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Everything"
        case .unread: return "Unread chapters"
        case .newChapters: return "New chapters"
        case .notStarted: return "Not started"
        case .caughtUp: return "Caught up"
        case .leftOff: return "Not read for a month"
        case .bookmarked: return "With bookmarks"
        case .untracked: return "Not tracked"
        }
    }

    /// `unread` is nil until the title's chapters have been loaded once.
    func includes(unread: Int?, newChapters: Int, started: Bool, lastRead: Date? = nil, hasBookmarks: Bool = false, isTracked: Bool = false, now: Date = Date()) -> Bool {
        switch self {
        case .all: return true
        case .unread: return unread.map { $0 > 0 } ?? true
        case .newChapters: return newChapters > 0
        case .notStarted: return !started
        case .caughtUp: return unread == 0
        case .bookmarked: return hasBookmarks
        case .untracked: return !isTracked
        case .leftOff:
            // Started, with something left, and put down for a while.
            guard let lastRead, unread != 0 else { return false }
            return now.timeIntervalSince(lastRead) > 30 * 86_400
        }
    }
}

/// The parts of what's typed into the library search.
enum LibrarySearch {
    enum Field: String {
        case anything, genre, author, site, status, unread, chapters, stars, tracked

        var isNumber: Bool { [.unread, .chapters, .stars].contains(self) }
    }

    /// What a title's numbers are, for "unread:>10". Nil is not known yet.
    struct Numbers {
        var unread: Int?
        var chapters: Int?
        var stars = 0
    }

    /// Whether a number is ">10", "<=3" or "5". Nil while it's still being typed.
    static func compare(_ number: Int, with text: String) -> Bool? {
        let tests: [(String, (Int, Int) -> Bool)] = [(">=", { $0 >= $1 }), ("<=", { $0 <= $1 }), (">", { $0 > $1 }), ("<", { $0 < $1 }), ("=", { $0 == $1 }), ("", { $0 == $1 })]
        guard let test = tests.first(where: { text.hasPrefix($0.0) }), let limit = Int(text.dropFirst(test.0.count)) else { return nil }
        return test.1(number, limit)
    }

    struct Term: Equatable {
        var text: String
        var field = Field.anything
        var isExcluded = false
    }

    private static let names: [String: Field] = ["genre": .genre, "tag": .genre, "author": .author, "artist": .author, "site": .site, "source": .site,
                                                 "status": .status, "unread": .unread, "chapters": .chapters, "stars": .stars, "rating": .stars, "tracked": .tracked]

    static func terms(in query: String) -> [Term] {
        var words: [String] = []
        var word = ""
        var inQuotes = false
        // iPhone types curly quotes.
        for character in query {
            if "\"\u{201C}\u{201D}\u{201E}".contains(character) {
                inQuotes.toggle()
            } else if character.isWhitespace, !inQuotes {
                words.append(word)
                word = ""
            } else {
                word.append(character)
            }
        }
        words.append(word)
        return words.compactMap { word in
            var term = Term(text: word)
            if term.text.hasPrefix("-") {
                term.isExcluded = true
                term.text.removeFirst()
            }
            if let colon = term.text.firstIndex(of: ":"), let field = names[term.text[..<colon].lowercased()] {
                term.field = field
                term.text = String(term.text[term.text.index(after: colon)...])
            }
            // Still being typed.
            return term.text.isEmpty ? nil : term
        }
    }
}

extension FavouriteEntry {
    /// Library search: every word has to be somewhere in the title, authors, tags, site name or note.
    /// "-word" leaves titles with it out, "genre:", "author:", "site:" and "status:" look in one place, and "two words" stay together.
    /// There "drama,comedy" is either of them. "unread:>10", "chapters:<50" and "stars:5" compare numbers.
    /// "tracked:no", "tracked:yes" and "tracked:anilist" look at the tracking services a title is linked to.
    func matches(_ query: String, siteName: String, note: String, numbers: @autoclosure () -> LibrarySearch.Numbers = .init(),
                 trackers: @autoclosure () -> [String] = []) -> Bool {
        let everything = ([manga.title, siteName, note] + manga.authors + manga.tags).joined(separator: "\n")
        return LibrarySearch.terms(in: query).allSatisfy { term in
            if term.field.isNumber {
                let all = numbers()
                let number = term.field == .unread ? all.unread : term.field == .chapters ? all.chapters : all.stars
                guard let number else { return false }
                return LibrarySearch.compare(number, with: term.text).map { $0 != term.isExcluded } ?? true
            }
            let text: String
            switch term.field {
            case .unread, .chapters, .stars, .anything: text = everything
            case .status: text = [manga.status, manga.statusTitle].compactMap { $0 }.joined(separator: "\n")
            case .genre: text = manga.tags.joined(separator: "\n")
            case .author: text = manga.authors.joined(separator: "\n")
            case .site: text = siteName
            case .tracked:
                let names = trackers()
                text = (names + [names.isEmpty ? "no" : "yes"]).joined(separator: "\n")
            }
            let wanted = term.field == .anything ? [term.text] : term.text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            return wanted.contains { text.localizedStandardContains($0) } != term.isExcluded
        }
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
