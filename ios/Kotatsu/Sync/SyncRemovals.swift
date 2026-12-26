import Foundation

/// Remembers what was removed on this device, so syncing doesn't bring it back from the others and they
/// remove it too. Nothing has to report a removal: each sync compares what's here with what was here before.
struct SyncRemovals: Codable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case library, history, readMarks, bookmark

        func id(_ key: String) -> String { "\(rawValue)|\(key)" }
    }

    /// Everything that was here at the end of the last sync.
    private(set) var known: Set<String> = []
    private(set) var removed: [String: Date] = [:]
    /// Things that came back after a removal, for example a title moved to another site and back.
    private(set) var revived: [String: Date] = [:]

    /// Notes what is gone or back since the last sync. A library or bookmark list that is suddenly empty is
    /// more likely a lost file than a wish, so that never empties the other devices.
    mutating func update(current: Set<String>, now: Date = Date()) {
        for kind in Kind.allCases {
            let prefix = kind.id("")
            let before = known.filter { $0.hasPrefix(prefix) }
            let after = current.filter { $0.hasPrefix(prefix) }
            let mayBeLost = (kind == .library || kind == .bookmark) && after.isEmpty && before.count > 2
            if !mayBeLost {
                for id in before.subtracting(after) { removed[id] = now }
            }
            for id in after.subtracting(before) where removed[id] != nil { revived[id] = now }
        }
        known = current
    }

    /// Takes over what another device knows; the newest date wins.
    mutating func merge(removed otherRemoved: [String: Date], revived otherRevived: [String: Date]) {
        removed.merge(otherRemoved, uniquingKeysWith: max)
        revived.merge(otherRevived, uniquingKeysWith: max)
    }

    /// `date` is when the item was added or last changed. Read marks have no date of their own; the title's last reading counts.
    func isRemoved(_ kind: Kind, _ key: String, date: Date = .distantPast) -> Bool {
        let id = kind.id(key)
        guard let removedAt = removed[id] else { return false }
        return removedAt > max(date, revived[id] ?? .distantPast)
    }

    /// After the stores were cleaned up: from here on, only new changes count.
    mutating func finish(current: Set<String>) { known = current }

    /// Leaves out what was removed from another device's data.
    func filter(_ state: inout IOSBackupState) {
        let lastRead = Dictionary(state.progress.map { ($0.mangaKey, $0.updatedAt) }, uniquingKeysWith: max)
        state.entries.removeAll { isRemoved(.library, $0.id, date: $0.addedAt) }
        state.progress.removeAll { isRemoved(.history, $0.mangaKey, date: $0.updatedAt) }
        state.readChapters = state.readChapters.filter { !isRemoved(.readMarks, $0.key, date: lastRead[$0.key] ?? .distantPast) }
        state.bookmarks.removeAll { isRemoved(.bookmark, $0.id, date: $0.createdAt) }
    }

    @MainActor
    static func current(library: LibraryStore, progress: ReadingProgressStore, bookmarks: BookmarksStore) -> Set<String> {
        var ids = Set(library.entries.map { Kind.library.id($0.id) })
        ids.formUnion(progress.entries.map { Kind.history.id($0.mangaKey) })
        ids.formUnion(progress.readChapters.filter { !$0.value.isEmpty }.keys.map { Kind.readMarks.id($0) })
        ids.formUnion(bookmarks.bookmarks.map { Kind.bookmark.id($0.id) })
        return ids
    }

    /// Removes here what was removed on another device.
    @MainActor
    func apply(library: LibraryStore, progress: ReadingProgressStore, bookmarks: BookmarksStore) {
        let titles = Set(library.entries.filter { isRemoved(.library, $0.id, date: $0.addedAt) }.map(\.id))
        if !titles.isEmpty { library.remove(mangaKeys: titles) }
        let history = Set(progress.entries.filter { isRemoved(.history, $0.mangaKey, date: $0.updatedAt) }.map(\.mangaKey))
        let marks = Set(progress.readChapters.keys.filter {
            isRemoved(.readMarks, $0, date: progress.progress(for: $0)?.updatedAt ?? .distantPast)
        })
        if !history.isEmpty || !marks.isEmpty { progress.remove(history: history, readMarks: marks) }
        for bookmark in bookmarks.bookmarks where isRemoved(.bookmark, bookmark.id, date: bookmark.createdAt) {
            bookmarks.remove(bookmark)
        }
    }
}
