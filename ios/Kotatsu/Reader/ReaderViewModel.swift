import Foundation

@MainActor
final class ReaderViewModel: ObservableObject {
    @Published private(set) var chapter: Chapter
    @Published private(set) var pages: [Page] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var restoredPageIndex = 0
    @Published private(set) var isOffline = false
    @Published private(set) var verificationURL: URL?
    @Published private(set) var needsSignIn = false
    @Published var currentPage = 0

    let manga: Manga
    @Published private(set) var chapters: [Chapter]
    private let repository: MangaRepository?
    private let progressStore: ReadingProgressStore
    private let downloads: DownloadManager?
    private var hasRestoredPosition = false
    /// How far into the restored page reading stopped, until the reader has gone there.
    private var restoredPageOffset: Double?
    private var pendingStartPage: Int?
    private var hasRecordedStats = false
    /// `chapters` is the list kept from the last visit, which the site's own should replace.
    private var hasSavedChapterList = false
    /// The next chapter, once its page list has been asked for.
    private var preloadedChapterID: String?
    private var finishedChapterID: String?
    /// Downloaded chapters read to the end here, removed when the reader moves on (if that setting is on).
    private var finishedChapters = Set<String>()
    /// Continue reading: when the saved chapter was read to the end, open the one after it.
    private var shouldResume: Bool
    private let pageLists: PageLists
    let renewal = PageRenewal()
    private let settings: ReaderSettingsStore
    /// Pixel width the reader shows pages at, so images loaded early are the ones it uses.
    var pageWidth: CGFloat = 1800

    init(
        manga: Manga,
        chapter: Chapter,
        chapters: [Chapter]? = nil,
        startPage: Int? = nil,
        resume: Bool = false,
        repository: MangaRepository?,
        progressStore: ReadingProgressStore,
        downloads: DownloadManager? = nil,
        settings: ReaderSettingsStore? = nil,
        pageLists: PageLists? = nil
    ) {
        self.manga = manga
        self.chapter = chapter
        self.chapters = chapters ?? [chapter]
        self.repository = repository
        self.progressStore = progressStore
        self.downloads = downloads
        self.pendingStartPage = startPage
        self.shouldResume = resume
        self.settings = settings ?? .shared
        self.pageLists = pageLists ?? PageLists()
    }

    var nextChapter: Chapter? {
        ChapterNavigator.next(after: chapter, in: chapters, skipDuplicates: settings.skipDuplicates)
    }

    var previousChapter: Chapter? {
        ChapterNavigator.previous(before: chapter, in: chapters, skipDuplicates: settings.skipDuplicates)
    }

    /// The chapter was entered from its end, by paging back. Being on its last page doesn't mean it was read then,
    /// and the place in the chapter you came from is kept until a page is turned.
    private var isLookingBack = false

    /// The page the server knows about, as far as the app can tell.
    private var sentPage = 0

    /// Goes up with every chapter that's opened. Tapping "next" twice opens one while the other is still loading.
    private var loadCount = 0

    /// False when another chapter was opened in the meantime: its pages must not end up under this one's name.
    @discardableResult
    func load() async -> Bool {
        loadCount += 1
        let turn = loadCount
        isLoading = true
        errorMessage = nil
        pages = []
        restoredPageIndex = 0
        restoredPageOffset = nil
        currentPage = 0
        hasRestoredPosition = false
        let continues = shouldResume
        await moveOnIfFinished()
        guard turn == loadCount else { return false }
        do {
            if let local = downloads?.localPages(mangaKey: manga.key, chapterID: chapter.id) {
                renewal.begin(local, fetch: nil)
                pages = local
                isOffline = true
            } else if let repository {
                var found: [Page]
                do {
                    found = try await pageLists.pages(manga, chapterID: chapter.id, from: repository)
                } catch {
                    guard turn == loadCount, await findRenamedChapter(turn) else { throw error }
                    found = try await repository.chapterPages(chapterID: chapter.id)
                }
                guard turn == loadCount else { return false }
                // A list that was asked for early can be older, but not much.
                renewal.begin(found) { [id = chapter.id] in try await repository.chapterPages(chapterID: id) }
                pages = found
                isOffline = false
            } else {
                throw RepositoryError.unavailable("This chapter is not downloaded and its source is not available on iPhone.")
            }
            if chapters.count <= 1 || hasSavedChapterList {
                hasSavedChapterList = false
                // Opened from History: fetch the chapter list so next/previous work.
                Task { [weak self] in await self?.loadChapterList() }
            }
            if pages.isEmpty {
                errorMessage = "This chapter has no readable pages."
            } else {
                let saved = progressStore.progress(for: manga.key)
                let place = Self.savedPlace(saved, chapterID: chapter.id, continues: continues)
                // Another chapter was read in between.
                let left = saved?.chapterID == chapter.id ? nil : progressStore.leftPlace(chapterID: chapter.id, mangaKey: manga.key)
                restoredPageIndex = min(max(0, place?.pageIndex ?? left?.pageIndex ?? 0), pages.count - 1)
                restoredPageOffset = place?.pageOffset ?? left?.pageOffset
                if let start = pendingStartPage {
                    restoredPageIndex = min(max(0, start), pages.count - 1)
                    pendingStartPage = nil
                    restoredPageOffset = nil
                }
                currentPage = restoredPageIndex
            }
        } catch {
            guard turn == loadCount else { return false }
            errorMessage = error.userMessage
            verificationURL = error.verificationURL
            needsSignIn = error.needsSignIn
        }
        isLoading = false
        return true
    }

    /// A chapter opened from History has the id the site used back then. A rebuilt site has another one for it.
    private func findRenamedChapter(_ turn: Int) async -> Bool {
        guard chapters.count <= 1, let repository, let details = try? await repository.mangaDetails(id: manga.id), turn == loadCount,
              !details.chapters.contains(where: { $0.id == chapter.id }) else { return false }
        let old = ReadingProgress(manga: manga, chapter: chapter, pageIndex: 0, pageCount: 0, updatedAt: .distantPast)
        guard let found = old.place(in: details.chapters) else { return false }
        if pendingStartPage == nil, let saved = progressStore.progress(for: manga.key), saved.chapterID == chapter.id, !saved.isChapterFinished {
            pendingStartPage = saved.pageIndex
        }
        chapters = details.chapters
        chapter = found
        return true
    }

    /// Where to open a chapter. One that was read to the end and is picked again starts over;
    /// "Continue" stays at the end when there is no next chapter yet.
    static func savedPlace(_ saved: ReadingProgress?, chapterID: String, continues: Bool) -> ReadingProgress? {
        guard let saved, saved.chapterID == chapterID, continues || !saved.isChapterFinished else { return nil }
        return saved
    }

    private func loadChapterList() async {
        // The saved list makes next and previous work at once; the site's own list replaces it below.
        if let saved = await DetailsCache.shared.load(key: manga.key)?.details.chapters, let full = saved.first(where: { $0.id == chapter.id }) {
            chapters = saved
            chapter = full
        }
        if let repository, let details = try? await repository.mangaDetails(id: manga.id), !details.chapters.isEmpty {
            chapters = details.chapters
        } else if let saved = downloads?.downloadedChapters(mangaKey: manga.key).map(\.chapter), saved.contains(where: { $0.id == chapter.id }) {
            // Offline: move between the downloaded chapters.
            chapters = saved
        }
        // History doesn't store everything about a chapter (such as its group), so take the full version.
        if let full = chapters.first(where: { $0.id == chapter.id }) { chapter = full }
        saveAhead()
    }

    /// Settings > Downloads > Save ahead while reading, for library titles.
    private func saveAhead() {
        guard let downloads, repository != nil, manga.sourceID != LocalRepository.source.id,
              LibraryStore.shared.entry(for: manga.key) != nil else { return }
        SmartDownloads.shared.saveAhead(manga: manga, chapter: chapter, chapters: chapters, skipDuplicates: settings.skipDuplicates,
                                        progress: progressStore, downloads: downloads)
    }

    private func moveOnIfFinished() async {
        guard shouldResume else { return }
        shouldResume = false
        guard let saved = progressStore.progress(for: manga.key), saved.chapterID == chapter.id, saved.isChapterFinished else { return }
        if chapters.count <= 1 {
            if let saved = await DetailsCache.shared.load(key: manga.key)?.details.chapters, let full = saved.first(where: { $0.id == chapter.id }),
               ChapterNavigator.next(after: full, in: saved, skipDuplicates: settings.skipDuplicates) != nil {
                // The saved list knows what comes next, so there's no need to wait for the site.
                chapters = saved
                chapter = full
                hasSavedChapterList = true
            } else {
                await loadChapterList()
            }
        }
        if !chapters.contains(where: { $0.id == chapter.id }), let renamed = saved.place(in: chapters) { chapter = renamed }
        if let next = nextChapter { chapter = next }
    }

    private var mayLoadAhead: Bool { settings.mayLoadAhead }

    /// Near the end of a chapter, gets the next one's page list and first images ready.
    private func preloadNextChapter() {
        guard let repository, mayLoadAhead, let next = nextChapter, preloadedChapterID != next.id,
              downloads?.isDownloaded(mangaKey: manga.key, chapterID: next.id) != true else { return }
        preloadedChapterID = next.id
        guard let task = pageLists.prepare(manga, chapterID: next.id, from: repository) else { return }
        let width = pageWidth
        Task {
            guard let pages = try? await task.value else { return }
            await ImageLoader.shared.prefetch(Array(pages.prefix(2)), maxWidth: width)
        }
    }

    /// Deletes finished downloaded chapters other than the one on screen.
    func cleanUpFinishedChapters(includingCurrent: Bool = false) {
        guard let downloads else { return }
        let done = includingCurrent ? finishedChapters : finishedChapters.subtracting([chapter.id])
        guard !done.isEmpty else { return }
        SmartDownloads.shared.chaptersFinished(done, mangaKey: manga.key, downloads: downloads)
        finishedChapters.subtract(done)
    }

    /// Tells the reader's own Komga server where an unfinished chapter was left. Only after turning a page: just opening
    /// a chapter says less than what another device sent before.
    func sendPlace() {
        guard hasRestoredPosition, !pages.isEmpty, currentPage != sentPage, currentPage < pages.count - 1,
              let server = repository as? KomgaRepository, !progressStore.isPrivate(manga.key),
              !progressStore.isRead(chapterID: chapter.id, mangaKey: manga.key) else { return }
        sentPage = currentPage
        server.sendPlace(bookID: chapter.id, page: currentPage)
    }

    /// False when another chapter was opened before this one had loaded.
    @discardableResult
    func open(_ chapter: Chapter, atEnd: Bool = false) async -> Bool {
        sendPlace()
        isLookingBack = atEnd
        // Also forgets where a chapter that never got to load was going to start.
        pendingStartPage = atEnd ? .max : nil
        self.chapter = chapter
        cleanUpFinishedChapters()
        guard await load() else { return false }
        finishRestoringPosition()
        return true
    }

    func finishRestoringPosition() {
        guard !pages.isEmpty else { return }
        hasRestoredPosition = true
        sentPage = restoredPageIndex
        recordPage(restoredPageIndex)
        saveAhead()
    }

    /// The place inside the restored page, once: later visits to that page start at its top.
    func takeRestoredOffset(for page: Int) -> Double? {
        guard page == restoredPageIndex else { return nil }
        defer { restoredPageOffset = nil }
        return restoredPageOffset
    }

    func savePageOffset(_ offset: Double?, page: Int) {
        // Closed before the saved place was reached (the page was still loading): keep it.
        let kept = page == restoredPageIndex ? restoredPageOffset : nil
        progressStore.setPageOffset(kept ?? offset, mangaKey: manga.key, chapterID: chapter.id, pageIndex: page)
    }

    func recordPage(_ index: Int) {
        guard hasRestoredPosition, !pages.isEmpty else { return }
        let safeIndex = min(max(0, index), pages.count - 1)
        if isLookingBack {
            if safeIndex == pages.count - 1 {
                currentPage = safeIndex
                return
            }
            isLookingBack = false
        }
        if safeIndex != currentPage || !hasRecordedStats, !progressStore.isPrivate(manga.key) {
            hasRecordedStats = true
            ReadingStatsStore.shared.recordPage(manga: manga)
        }
        currentPage = safeIndex
        if safeIndex == pages.count - 1, finishedChapterID != chapter.id, !progressStore.isPrivate(manga.key) {
            finishedChapterID = chapter.id
            finishedChapters.insert(chapter.id)
            if settings.skipDuplicates {
                // The same chapter from other groups counts as read too.
                let copies = chapters.filter { ChapterNavigator.isDuplicate($0, chapter) }.map(\.id)
                if !copies.isEmpty { progressStore.setRead(true, chapterIDs: copies, mangaKey: manga.key) }
            }
            let key = manga.key, finished = chapter
            Task { await Tracker.chapterFinishedEverywhere(mangaKey: key, chapter: finished) }
        }
        progressStore.save(manga: manga, chapter: chapter, pageIndex: safeIndex, pageCount: pages.count)
        if safeIndex >= pages.count - 6 { preloadNextChapter() }
        if !isOffline, mayLoadAhead {
            let width = pageWidth
            let upcoming = pages.filter { $0.index > safeIndex && $0.index <= safeIndex + 3 }.map(renewal.newest)
            Task { await ImageLoader.shared.prefetch(upcoming, maxWidth: width) }
        }
    }
}
