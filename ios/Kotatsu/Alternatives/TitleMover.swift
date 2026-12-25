import Foundation

/// Moves a library title to another site's copy of it.
@MainActor
enum TitleMover {
    /// Moves the library entry, note, tracking links, reading position and read chapters. Returns the chapter the
    /// reading place moved to, or nil when there was none or it couldn't be matched.
    @discardableResult
    static func move(_ manga: Manga, to target: MangaDetails, library: LibraryStore, progress: ReadingProgressStore,
                     notes: NotesStore = .shared, looks: PersonalLooks = .shared) -> Chapter? {
        library.replace(oldKey: manga.key, with: target.manga, chapters: target.chapters)
        looks.move(from: manga.key, to: target.manga.key)
        TitleRules.shared.move(from: manga.key, to: target.manga.key)
        for tracker in Tracker.all { tracker.move(from: manga.key, to: target.manga.key) }

        let note = notes.text(for: manga.key)
        if !note.isEmpty, notes.text(for: target.manga.key).isEmpty {
            notes.set(note, for: target.manga.key)
            notes.set("", for: manga.key)
        }

        guard let saved = progress.progress(for: manga.key),
              let chapter = AlternativesViewModel.matchingChapter(for: saved.chapter, in: target.chapters) else { return nil }
        // Pages differ between sites, so only "read to the end" carries over, not the page.
        progress.save(manga: target.manga, chapter: chapter, pageIndex: 0, pageCount: saved.isChapterFinished ? 1 : 0, now: saved.updatedAt)
        // Chapters numbered below the current one count as read, as on the old site.
        if let current = AlternativesViewModel.number(of: chapter) {
            let read = target.chapters.filter { (AlternativesViewModel.number(of: $0) ?? .infinity) < current }.map(\.id)
            progress.setRead(true, chapterIDs: read, mangaKey: target.manga.key)
        }
        // While incognito nothing was saved, so the old place has to stay.
        if progress.progress(for: target.manga.key) != nil { progress.remove(mangaKey: manga.key) }
        return chapter
    }
}
