import Foundation

/// Where you were in a title from an Android backup. The backup has no chapter names, only codes made from
/// their addresses, so the chapter can only be found once the title's site has answered.
struct WaitingPlace: Codable, Equatable, Sendable {
    struct Mark: Codable, Equatable, Sendable {
        let chapterCode: Int64
        let page: Int
        let createdAt: Date
        var imageURL: URL?
    }

    /// The site's name on Android, which is part of the codes.
    let source: String
    /// Nil when the backup only has bookmarks for the title.
    var chapterCode: Int64?
    var page = 0
    var updatedAt = Date.distantPast
    /// How many chapters were read to the end, going by how far along Android says you were. 0 when it doesn't say.
    var read = 0
    var isChapterFinished = false
    var marks: [Mark] = []

    init(source: String) { self.source = source }

    mutating func take(_ item: AndroidBackup.History) {
        chapterCode = item.chapterId
        page = max(0, item.page)
        updatedAt = Date(timeIntervalSince1970: Double(item.updatedAt) / 1000)
        (read, isChapterFinished) = Self.chaptersRead(percent: item.percent, of: item.chapters)
    }

    mutating func take(_ bookmark: AndroidBackup.Bookmark) {
        marks.append(Mark(chapterCode: bookmark.chapterId, page: max(0, bookmark.page),
                          createdAt: Date(timeIntervalSince1970: Double(bookmark.createdAt) / 1000), imageURL: URL(string: bookmark.imageUrl)))
    }

    /// Android counts a chapter's part of the whole, and the page's part of the chapter: 0.5 of 10 chapters is the end of the fifth.
    static func chaptersRead(percent: Double?, of count: Int?) -> (read: Int, endsThere: Bool) {
        guard let percent, let count, percent.isFinite, percent > 0, percent <= 1.001, count > 0, count < 100_000 else { return (0, false) }
        let position = min(percent, 1) * Double(count), nearest = position.rounded()
        let endsThere = nearest >= 1 && abs(position - nearest) < 0.002
        return (Int(endsThere ? nearest : position.rounded(.down)), endsThere)
    }

    struct Found {
        var progress: ReadingProgress?
        var read = Set<String>()
        var bookmarks: [PageBookmark] = []
        /// The site has the title, but no longer lists the chapter.
        var isPlaceMissing = false
        var missedMarks = 0
    }

    @MainActor
    func find(in chapters: [Chapter], of manga: Manga) -> Found {
        var found = Found()
        if let chapterCode {
            if let index = BackupManager.chapterIndex(in: chapters, androidID: chapterCode, source: source, host: manga.webURL?.host) {
                // One page, already seen: "Continue" then goes to the chapter after a finished one.
                found.progress = ReadingProgress(manga: manga, chapter: chapters[index], pageIndex: isChapterFinished ? 0 : page,
                                                 pageCount: isChapterFinished ? 1 : 0, updatedAt: updatedAt)
                // Android counts every chapter before the current one as read.
                found.read = Set(chapters[..<index].map(\.id))
                if isChapterFinished { found.read.insert(chapters[index].id) }
            } else {
                found.isPlaceMissing = true
            }
        }
        for mark in marks {
            if let index = BackupManager.chapterIndex(in: chapters, androidID: mark.chapterCode, source: source, host: manga.webURL?.host) {
                found.bookmarks.append(PageBookmark(manga: manga, chapter: chapters[index], pageIndex: mark.page, createdAt: mark.createdAt, imageURL: mark.imageURL))
            } else {
                found.missedMarks += 1
            }
        }
        return found
    }

    /// Without the chapter itself: marks as many chapters as were read. Returns where that leaves you.
    @MainActor
    func estimate(in details: MangaDetails, progress: ReadingProgressStore) -> Chapter? {
        let key = details.manga.key
        guard read > 0, progress.progress(for: key) == nil else { return nil }
        progress.markRead(upTo: read, of: details.manga, chapters: details.chapters, now: updatedAt)
        return progress.progress(for: key)?.chapter
    }
}

/// Places and bookmarks from an Android backup whose site didn't answer while restoring, or isn't in this app.
/// They come back when the title loads, or move along to another site.
@MainActor
final class WaitingPlaces {
    static let shared = WaitingPlaces()

    private(set) var places: [String: WaitingPlace]
    private let file: JSONFileStore<[String: WaitingPlace]>?

    init(filename: String? = "waiting-places.json") {
        file = filename.map { JSONFileStore(filename: $0) }
        places = file?.load() ?? [:]
    }

    func add(_ found: [String: WaitingPlace]) {
        guard !found.isEmpty else { return }
        places.merge(found) { old, new in new.updatedAt >= old.updatedAt ? new : old }
        file?.save(places)
    }

    func remove(_ keys: some Sequence<String>) {
        let before = places.count
        for key in keys { places[key] = nil }
        if places.count != before { file?.save(places) }
    }

    /// For "Clear history": the bookmarks stay.
    func clearHistory() {
        guard !places.isEmpty else { return }
        places = places.compactMapValues { place in
            guard !place.marks.isEmpty else { return nil }
            var kept = WaitingPlace(source: place.source)
            kept.marks = place.marks
            return kept
        }
        file?.save(places)
    }

    /// The title's site answered: puts the place and bookmarks back.
    func settle(_ details: MangaDetails, key: String, progress: ReadingProgressStore = .shared, bookmarks: BookmarksStore = .shared) {
        guard let place = places[key], !details.chapters.isEmpty else { return }
        let found = place.find(in: details.chapters, of: details.manga)
        _ = progress.mergeBackup(progress: found.progress.map { [$0] } ?? [], readChapters: [details.manga.key: found.read])
        if found.isPlaceMissing { _ = place.estimate(in: details, progress: progress) }
        if !found.bookmarks.isEmpty { _ = bookmarks.mergeBackup(found.bookmarks) }
        remove([key])
    }
}
