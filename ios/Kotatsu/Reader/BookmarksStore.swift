import Foundation

/// A saved page, like Android's reader bookmarks.
struct PageBookmark: Identifiable, Codable, Hashable, Sendable {
    let manga: Manga
    let chapter: Chapter
    let pageIndex: Int
    let createdAt: Date
    /// Remote image URL of the page, used as a thumbnail.
    let imageURL: URL?
    /// The reader's own note about the page.
    var note: String? = nil

    var id: String { "\(manga.key)|\(chapter.id)|\(pageIndex)" }
}

@MainActor
final class BookmarksStore: ObservableObject {
    static let shared = BookmarksStore()

    @Published private(set) var bookmarks: [PageBookmark]
    private let store: JSONFileStore<[PageBookmark]>

    init(store: JSONFileStore<[PageBookmark]> = JSONFileStore(filename: "bookmarks.json")) {
        self.store = store
        bookmarks = store.load() ?? []
    }

    func bookmarks(for mangaKey: String) -> [PageBookmark] {
        bookmarks.filter { $0.manga.key == mangaKey }.sorted { $0.createdAt > $1.createdAt }
    }

    func contains(mangaKey: String, chapterID: String, pageIndex: Int) -> Bool {
        bookmarks.contains { $0.manga.key == mangaKey && $0.chapter.id == chapterID && $0.pageIndex == pageIndex }
    }

    /// Adds the page, or removes it if it was already bookmarked. Returns true when added.
    @discardableResult
    func toggle(manga: Manga, chapter: Chapter, pageIndex: Int, imageURL: URL?) -> Bool {
        if let index = bookmarks.firstIndex(where: { $0.manga.key == manga.key && $0.chapter.id == chapter.id && $0.pageIndex == pageIndex }) {
            bookmarks.remove(at: index)
            store.save(bookmarks)
            return false
        }
        bookmarks.append(PageBookmark(manga: manga, chapter: chapter, pageIndex: pageIndex, createdAt: Date(), imageURL: imageURL))
        store.save(bookmarks)
        return true
    }

    /// Adds bookmarks from a backup that are not saved yet. Returns how many were added.
    @discardableResult
    func mergeBackup(_ incoming: [PageBookmark]) -> Int {
        let existing = Set(bookmarks.map(\.id))
        let fresh = incoming.filter { !existing.contains($0.id) }
        var seen = Set<String>()
        let unique = fresh.filter { seen.insert($0.id).inserted }
        bookmarks.append(contentsOf: unique)
        store.save(bookmarks)
        return unique.count
    }

    /// Saves a note on a bookmarked page; an empty note removes it.
    func setNote(_ note: String, mangaKey: String, chapterID: String, pageIndex: Int) {
        guard let index = bookmarks.firstIndex(where: { $0.manga.key == mangaKey && $0.chapter.id == chapterID && $0.pageIndex == pageIndex }) else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        bookmarks[index].note = trimmed.isEmpty ? nil : trimmed
        store.save(bookmarks)
    }

    func bookmark(mangaKey: String, chapterID: String, pageIndex: Int) -> PageBookmark? {
        bookmarks.first { $0.manga.key == mangaKey && $0.chapter.id == chapterID && $0.pageIndex == pageIndex }
    }

    func remove(_ bookmark: PageBookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        store.save(bookmarks)
    }
}
