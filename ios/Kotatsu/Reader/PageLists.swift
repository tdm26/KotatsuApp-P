import Foundation

/// Remembers the page lists of the last few chapters for a short while, so a chapter that was asked for early,
/// or is opened again, doesn't wait for the site. Links to pictures can expire, so it isn't for long.
@MainActor
final class PageLists {
    static let shared = PageLists()

    private struct Entry {
        let startedAt: Date
        let task: Task<[Page], Error>
    }

    static let lifetime: TimeInterval = 600
    private static let limit = 12
    private var entries: [String: Entry] = [:]

    private func key(_ manga: Manga, _ chapterID: String) -> String { manga.key + "\n" + chapterID }

    private func fresh(_ key: String, now: Date) -> Entry? {
        entries[key].flatMap { now.timeIntervalSince($0.startedAt) < Self.lifetime ? $0 : nil }
    }

    /// Asks the site for the list, unless it has been asked already. Returns nil when it has.
    @discardableResult
    func prepare(_ manga: Manga, chapterID: String, from repository: MangaRepository, now: Date = Date()) -> Task<[Page], Error>? {
        let key = key(manga, chapterID)
        guard fresh(key, now: now) == nil else { return nil }
        let task = Task { try await repository.chapterPages(chapterID: chapterID) }
        // Pages of files on the phone are unpacked to a folder that can be emptied at any time.
        guard manga.sourceID != LocalRepository.source.id else { return task }
        entries = entries.filter { now.timeIntervalSince($0.value.startedAt) < Self.lifetime }
        if entries.count >= Self.limit, let oldest = entries.min(by: { $0.value.startedAt < $1.value.startedAt })?.key {
            entries[oldest] = nil
        }
        entries[key] = Entry(startedAt: now, task: task)
        return task
    }

    func pages(_ manga: Manga, chapterID: String, from repository: MangaRepository, now: Date = Date()) async throws -> [Page] {
        let key = key(manga, chapterID)
        // An early try that failed says little; the site is asked again now that someone waits for it.
        if let known = fresh(key, now: now), let pages = try? await known.task.value, !pages.isEmpty { return pages }
        entries[key] = nil
        guard let task = prepare(manga, chapterID: chapterID, from: repository, now: now) else { return try await repository.chapterPages(chapterID: chapterID) }
        do {
            let pages = try await task.value
            if pages.isEmpty { entries[key] = nil }
            return pages
        } catch {
            entries[key] = nil
            throw error
        }
    }

    /// In History and the library: does the same for the title that was read last.
    func warmUp(_ progress: ReadingProgress, registry: SourceRegistry, downloads: DownloadManager) async {
        let settings = ReaderSettingsStore.shared
        guard settings.mayLoadAhead, progress.sourceID != LocalRepository.source.id,
              let repository = registry.filledRepository(for: progress.sourceID) else { return }
        var chapter = progress.chapter
        var page = progress.pageIndex
        if progress.isChapterFinished {
            // Continue opens the chapter after it.
            guard let saved = await DetailsCache.shared.load(key: progress.mangaKey)?.details.chapters,
                  let full = saved.first(where: { $0.id == chapter.id }),
                  let next = ChapterNavigator.next(after: full, in: saved, skipDuplicates: settings.skipDuplicates) else { return }
            chapter = next
            page = 0
        }
        guard !downloads.isDownloaded(mangaKey: progress.mangaKey, chapterID: chapter.id) else { return }
        try? await Task.sleep(for: .seconds(0.7))
        guard !Task.isCancelled else { return }
        await warmUp(progress.manga, chapter: chapter, page: page, from: repository)
    }

    /// On a title's page: gets the chapter behind the Continue button ready, with the pictures it opens on.
    func warmUp(_ manga: Manga, chapter: Chapter, page: Int, from repository: MangaRepository) async {
        guard let pages = try? await prepare(manga, chapterID: chapter.id, from: repository)?.value else { return }
        let first = min(max(page, 0), max(pages.count - 1, 0))
        for page in pages.dropFirst(first).prefix(2) {
            // Only saved, not opened: how big the reader wants it depends on the screen's shape.
            _ = try? await ImageLoader.shared.data(for: page.url, headers: page.headers)
        }
    }
}
