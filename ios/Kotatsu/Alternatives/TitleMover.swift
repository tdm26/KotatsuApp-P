import Foundation

/// Moves a library title to another site's copy of it, or adds that copy next to it.
@MainActor
enum TitleMover {
    /// Follows `target` as well: the same categories, note, reading position and read chapters, while the old site's
    /// entry stays as it is. Tracking stays with the old one, so a chapter isn't reported twice.
    @discardableResult
    static func copy(_ manga: Manga, from oldChapters: [Chapter] = [], to target: MangaDetails, library: LibraryStore, progress: ReadingProgressStore,
                     notes: NotesStore = .shared, waiting: WaitingPlaces? = nil) -> Chapter? {
        if !library.isFavourite(target.manga) {
            library.add(target.manga, to: library.entry(for: manga.key)?.categoryIDs, chapters: target.chapters)
        }
        let note = notes.text(for: manga.key)
        if !note.isEmpty, notes.text(for: target.manga.key).isEmpty { notes.set(note, for: target.manga.key) }
        // A place already kept on that site is worth more than a copied one.
        guard progress.progress(for: target.manga.key) == nil else { return nil }
        copyMarks(from: manga, chapters: oldChapters, to: target, progress: progress)
        return copyPlace(from: manga, to: target, progress: progress)
            ?? (waiting ?? WaitingPlaces.shared).places[manga.key]?.estimate(in: target, progress: progress)
    }

    /// The old site's chapters as they were seen last, to know which numbers were read.
    static func savedChapters(of manga: Manga) async -> [Chapter] {
        await DetailsCache.shared.load(key: manga.key)?.details.chapters ?? []
    }

    /// Moves the library entry, note, tracking links, reading position and read chapters. Returns the chapter the
    /// reading place moved to, or nil when there was none or it couldn't be matched.
    @discardableResult
    static func move(_ manga: Manga, from oldChapters: [Chapter] = [], to target: MangaDetails, library: LibraryStore, progress: ReadingProgressStore,
                     notes: NotesStore = .shared, looks: PersonalLooks = .shared, waiting: WaitingPlaces? = nil) -> Chapter? {
        library.replace(oldKey: manga.key, with: target.manga, chapters: target.chapters)
        // Last, so the place and read marks from before still move along.
        let wasPrivate = progress.privateTitles.contains(manga.key)
        defer {
            if wasPrivate {
                progress.setPrivate(false, mangaKey: manga.key)
                progress.setPrivate(true, mangaKey: target.manga.key)
            }
        }
        looks.move(from: manga.key, to: target.manga.key)
        TitleRules.shared.move(from: manga.key, to: target.manga.key)
        PersonalRatings.shared.move(from: manga.key, to: target.manga.key)
        PinnedTitles.shared.move(from: manga.key, to: target.manga.key)
        ChapterFills.shared.move(from: manga.key, to: target.manga.key)
        ChapterListing.move(from: manga.key, to: target.manga.key)
        ReaderSettingsStore.shared.moveMode(from: manga.key, to: target.manga.key)
        PageTranslator.move(from: manga.key, to: target.manga.key)
        for tracker in Tracker.all { tracker.move(from: manga.key, to: target.manga.key) }

        let note = notes.text(for: manga.key)
        if !note.isEmpty, notes.text(for: target.manga.key).isEmpty {
            notes.set(note, for: target.manga.key)
            notes.set("", for: manga.key)
        }

        copyMarks(from: manga, chapters: oldChapters, to: target, progress: progress)
        // From an Android backup, when the old site never answered here.
        let waiting = waiting ?? WaitingPlaces.shared
        let kept = waiting.places[manga.key]
        waiting.remove([manga.key])
        guard let chapter = copyPlace(from: manga, to: target, progress: progress) ?? kept?.estimate(in: target, progress: progress) else { return nil }
        // While incognito nothing was saved, so the old place has to stay.
        if progress.progress(for: target.manga.key) != nil { progress.remove(mangaKey: manga.key) }
        return chapter
    }

    /// Chapters marked as read by hand, or by an import, often have no place to go by.
    private static func copyMarks(from manga: Manga, chapters: [Chapter], to target: MangaDetails, progress: ReadingProgressStore) {
        let marked = progress.readChapters[manga.key] ?? []
        let numbers = Set(chapters.filter { marked.contains($0.id) }.compactMap { AlternativesViewModel.number(of: $0) })
        let read = target.chapters.filter { AlternativesViewModel.number(of: $0).map(numbers.contains) ?? false }.map(\.id)
        if !read.isEmpty { progress.setRead(true, chapterIDs: read, mangaKey: target.manga.key) }
    }

    /// The chapter it matched, or nil when there was no place or no such chapter.
    private static func copyPlace(from manga: Manga, to target: MangaDetails, progress: ReadingProgressStore) -> Chapter? {
        guard let saved = progress.progress(for: manga.key),
              let chapter = AlternativesViewModel.matchingChapter(for: saved.chapter, in: target.chapters) else { return nil }
        // Someone who already went on reading there stays where they are.
        let own = progress.progress(for: target.manga.key).flatMap { $0.updatedAt > saved.updatedAt ? $0 : nil }
        // Pages differ between sites, so only "read to the end" carries over, not the page.
        if own == nil { progress.save(manga: target.manga, chapter: chapter, pageIndex: 0, pageCount: saved.isChapterFinished ? 1 : 0, now: saved.updatedAt) }
        // Chapters numbered below the current one count as read, as on the old site.
        if let current = AlternativesViewModel.number(of: chapter) {
            let read = target.chapters.filter { (AlternativesViewModel.number(of: $0) ?? .infinity) < current }.map(\.id)
            progress.setRead(true, chapterIDs: read, mangaKey: target.manga.key)
        }
        return own.flatMap { own in target.chapters.first { $0.id == own.chapterID } } ?? chapter
    }
}
