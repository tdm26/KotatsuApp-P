import Foundation

/// Works out which chapter comes next, so the same chapter from another translation group isn't read twice.
enum ChapterNavigator {
    /// The same chapter uploaded by two different groups. Both need a group name, so sites that split
    /// one chapter into parts (same number, no group) never lose a part.
    static func isDuplicate(_ a: Chapter, _ b: Chapter) -> Bool {
        guard a.id != b.id,
              let numberA = a.chapterNumber, let numberB = b.chapterNumber, numberA == numberB,
              let groupA = a.scanlator, let groupB = b.scanlator, groupA != groupB else { return false }
        guard let volumeA = a.volumeNumber, let volumeB = b.volumeNumber else { return true }
        return volumeA == volumeB
    }

    static func next(after current: Chapter, in chapters: [Chapter], skipDuplicates: Bool) -> Chapter? {
        guard let index = chapters.firstIndex(where: { $0.id == current.id }) else { return nil }
        return neighbour(of: current, in: Array(chapters[(index + 1)...]), skipDuplicates: skipDuplicates)
    }

    static func previous(before current: Chapter, in chapters: [Chapter], skipDuplicates: Bool) -> Chapter? {
        guard let index = chapters.firstIndex(where: { $0.id == current.id }) else { return nil }
        return neighbour(of: current, in: Array(chapters[..<index].reversed()), skipDuplicates: skipDuplicates)
    }

    /// Where to go on in a title without a saved place, for example one whose chapters were marked as read or came from a
    /// tracker: after the last read chapter, or else the first one that was skipped. Nil when nothing or everything is read.
    static func firstUnread(in chapters: [Chapter], read: Set<String>) -> Chapter? {
        guard let last = chapters.lastIndex(where: { read.contains($0.id) }) else { return nil }
        // Another group's copy of a read chapter is read too.
        let keys = FavouriteEntry.groupKeys(for: chapters)
        let finished = Set(zip(chapters, keys).filter { read.contains($0.0.id) }.map(\.1))
        let unread = chapters.indices.filter { !finished.contains(keys[$0]) }
        return (unread.first { $0 > last } ?? unread.first).map { chapters[$0] }
    }

    /// `rest` is ordered by distance from the current chapter, nearest first.
    private static func neighbour(of current: Chapter, in rest: [Chapter], skipDuplicates: Bool) -> Chapter? {
        guard skipDuplicates else { return rest.first }
        guard let start = rest.firstIndex(where: { !isDuplicate($0, current) }) else { return nil }
        let nearest = rest[start]
        // Several groups may have the next chapter: stay with the group being read.
        guard let group = current.scanlator, nearest.scanlator != group else { return nearest }
        let copies = rest[start...].prefix { $0.id == nearest.id || isDuplicate($0, nearest) }
        return copies.first { $0.scanlator == group } ?? nearest
    }
}

/// Finds holes in a site's chapter list, for example when it goes from 11 to 15.
enum ChapterGaps {
    static func missing(in chapters: [Chapter]) -> [ClosedRange<Int>] {
        let numbers = Set(chapters.compactMap { chapter -> Int? in
            guard let text = chapter.chapterNumber, let value = Double(text), value >= 0, value < 10_000 else { return nil }
            return Int(value)
        }).sorted()
        guard numbers.count >= 3 else { return [] }
        return zip(numbers, numbers.dropFirst()).compactMap { lower, upper in
            upper - lower > 1 ? (lower + 1)...(upper - 1) : nil
        }
    }

    /// "Chapters 12–14 and 20 are missing on this site.", or nil when nothing is missing.
    static func message(for chapters: [Chapter], locked: [String] = []) -> String? {
        let held = Set(lockedRanges(locked, besides: chapters).flatMap { Array($0) })
        // Those have a line of their own.
        let gaps = missing(in: chapters).filter { !$0.allSatisfy(held.contains) }
        guard let list = listed(gaps) else { return nil }
        return isSingle(gaps) ? "Chapter \(list) is missing on this site." : "Chapters \(list) are missing on this site."
    }

    /// "Chapters 41–44 are still locked on this site.", or nil when everything can be read.
    static func lockedMessage(for chapters: [Chapter], locked: [String]) -> String? {
        let ranges = lockedRanges(locked, besides: chapters)
        guard let list = listed(ranges) else { return nil }
        return isSingle(ranges) ? "Chapter \(list) is still locked on this site." : "Chapters \(list) are still locked on this site."
    }

    private static func number(_ text: String?) -> Int? {
        guard let text, let value = Double(text), value >= 0, value < 10_000 else { return nil }
        return Int(value)
    }

    private static func lockedRanges(_ locked: [String], besides chapters: [Chapter]) -> [ClosedRange<Int>] {
        let free = Set(chapters.compactMap { number($0.chapterNumber) })
        var ranges: [ClosedRange<Int>] = []
        for value in Set(locked.compactMap { number($0) }).subtracting(free).sorted() {
            if let last = ranges.last, last.upperBound + 1 == value {
                ranges[ranges.count - 1] = last.lowerBound...value
            } else {
                ranges.append(value...value)
            }
        }
        return ranges
    }

    private static func isSingle(_ gaps: [ClosedRange<Int>]) -> Bool { gaps.count == 1 && gaps[0].count == 1 }

    /// "12–14 and 20"
    private static func listed(_ gaps: [ClosedRange<Int>]) -> String? {
        guard !gaps.isEmpty else { return nil }
        let shown = gaps.prefix(3).map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)–\($0.upperBound)" }
        var list = shown.joined(separator: ", ")
        if gaps.count > 3 {
            list += " and others"
        } else if shown.count > 1 {
            list = shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1]
        }
        return list
    }
}

/// Which chapters the manga page lists.
enum ChapterFilter: String, CaseIterable, Identifiable, Sendable {
    case all, unread, downloaded, bookmarked

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .unread: return "Unread"
        case .downloaded: return "Downloaded"
        case .bookmarked: return "Bookmarked"
        }
    }

    /// A number finds chapters starting with it ("12" finds 12, 12.5 and 120); other text searches titles.
    static func matches(_ chapter: Chapter, query: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return true }
        if Double(text) != nil, let number = chapter.chapterNumber { return number.hasPrefix(text) }
        return chapter.displayTitle.localizedCaseInsensitiveContains(text)
    }
}

/// Chapters of one volume that follow each other in the list.
struct VolumeGroup: Identifiable, Equatable, Sendable {
    let id: String
    /// Nil for chapters that aren't in a volume.
    let volume: String?
    var chapters: [Chapter]

    var title: String { volume.map { "Volume \($0)" } ?? "Not in a volume" }

    /// Empty when the list isn't told apart by volume, or jumps between volumes too much for headings to help.
    static func make(from chapters: [Chapter]) -> [VolumeGroup] {
        var groups: [VolumeGroup] = []
        var seen: [String: Int] = [:]
        for chapter in chapters {
            let volume = Self.volume(of: chapter)
            if let last = groups.last, last.volume == volume {
                groups[groups.count - 1].chapters.append(chapter)
                continue
            }
            let name = volume ?? ""
            seen[name, default: 0] += 1
            groups.append(VolumeGroup(id: "\(name)#\(seen[name] ?? 1)", volume: volume, chapters: [chapter]))
        }
        guard seen.keys.filter({ !$0.isEmpty }).count > 1, groups.count <= seen.count + 3, groups.count * 2 <= chapters.count else { return [] }
        return groups
    }

    /// What the site says, or "Vol. 3" in the chapter's name.
    static func volume(of chapter: Chapter) -> String? {
        if let given = chapter.volumeNumber?.trimmingCharacters(in: .whitespaces), !given.isEmpty { return given }
        guard let range = chapter.title.range(of: #"\bvol(?:ume)?[\s.]*\d+(?:\.\d+)?"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let number = chapter.title[range].drop { !$0.isNumber }.drop { $0 == "0" }
        return number.isEmpty || number.hasPrefix(".") ? "0\(number)" : String(number)
    }
}
