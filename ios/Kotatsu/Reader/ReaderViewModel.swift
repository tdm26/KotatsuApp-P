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
    @Published var currentPage = 0

    let manga: Manga
    @Published private(set) var chapters: [Chapter]
    private let repository: MangaRepository?
    private let progressStore: ReadingProgressStore
    private let downloads: DownloadManager?
    private var hasRestoredPosition = false
    private var pendingStartPage: Int?
    private var hasRecordedStats = false
    private var finishedChapterID: String?
    /// Downloaded chapters read to the end here, removed when the reader moves on (if that setting is on).
    private var finishedChapters = Set<String>()

    init(
        manga: Manga,
        chapter: Chapter,
        chapters: [Chapter]? = nil,
        startPage: Int? = nil,
        repository: MangaRepository?,
        progressStore: ReadingProgressStore,
        downloads: DownloadManager? = nil
    ) {
        self.manga = manga
        self.chapter = chapter
        self.chapters = chapters ?? [chapter]
        self.repository = repository
        self.progressStore = progressStore
        self.downloads = downloads
        self.pendingStartPage = startPage
    }

    var chapterIndex: Int? { chapters.firstIndex { $0.id == chapter.id } }

    var nextChapter: Chapter? {
        guard let index = chapterIndex, index + 1 < chapters.count else { return nil }
        return chapters[index + 1]
    }

    var previousChapter: Chapter? {
        guard let index = chapterIndex, index > 0 else { return nil }
        return chapters[index - 1]
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        pages = []
        restoredPageIndex = 0
        currentPage = 0
        hasRestoredPosition = false
        do {
            if let local = downloads?.localPages(mangaKey: manga.key, chapterID: chapter.id) {
                pages = local
                isOffline = true
            } else if let repository {
                pages = try await repository.chapterPages(chapterID: chapter.id)
                isOffline = false
            } else {
                throw RepositoryError.unavailable("This chapter is not downloaded and its source is not available on iPhone.")
            }
            if chapters.count <= 1, let repository {
                // Opened from History: fetch the chapter list so next/previous work.
                let mangaID = manga.id
                Task { [weak self] in
                    if let details = try? await repository.mangaDetails(id: mangaID), !details.chapters.isEmpty {
                        self?.chapters = details.chapters
                    }
                }
            }
            if pages.isEmpty {
                errorMessage = "This chapter has no readable pages."
            } else {
                let saved = progressStore.progress(for: manga.key)
                restoredPageIndex = saved?.chapterID == chapter.id
                    ? min(max(0, saved?.pageIndex ?? 0), pages.count - 1)
                    : 0
                if let start = pendingStartPage {
                    restoredPageIndex = min(max(0, start), pages.count - 1)
                    pendingStartPage = nil
                }
                currentPage = restoredPageIndex
            }
        } catch {
            errorMessage = error.userMessage
            verificationURL = error.verificationURL
        }
        isLoading = false
    }

    /// Deletes finished downloaded chapters other than the one on screen.
    func cleanUpFinishedChapters(includingCurrent: Bool = false) {
        guard let downloads else { return }
        let done = includingCurrent ? finishedChapters : finishedChapters.subtracting([chapter.id])
        guard !done.isEmpty else { return }
        SmartDownloads.shared.chaptersFinished(done, mangaKey: manga.key, downloads: downloads)
        finishedChapters.subtract(done)
    }

    func open(_ chapter: Chapter) async {
        self.chapter = chapter
        cleanUpFinishedChapters()
        await load()
        finishRestoringPosition()
    }

    func finishRestoringPosition() {
        guard !pages.isEmpty else { return }
        hasRestoredPosition = true
        recordPage(restoredPageIndex)
    }

    func recordPage(_ index: Int) {
        guard hasRestoredPosition, !pages.isEmpty else { return }
        let safeIndex = min(max(0, index), pages.count - 1)
        if safeIndex != currentPage || !hasRecordedStats, !progressStore.incognito {
            hasRecordedStats = true
            ReadingStatsStore.shared.recordPage(manga: manga)
        }
        currentPage = safeIndex
        if safeIndex == pages.count - 1, finishedChapterID != chapter.id, !progressStore.incognito {
            finishedChapterID = chapter.id
            finishedChapters.insert(chapter.id)
            let key = manga.key, finished = chapter
            Task { await Tracker.chapterFinishedEverywhere(mangaKey: key, chapter: finished) }
        }
        progressStore.save(manga: manga, chapter: chapter, pageIndex: safeIndex, pageCount: pages.count)
        if !isOffline {
            let upcoming = pages.filter { $0.index > safeIndex && $0.index <= safeIndex + 3 }
            Task { await ImageLoader.shared.prefetch(upcoming) }
        }
    }
}
