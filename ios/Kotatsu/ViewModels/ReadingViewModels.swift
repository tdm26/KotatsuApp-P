import Foundation

@MainActor
final class SearchViewModel: ObservableObject {
    @Published private(set) var query = ""
    @Published private(set) var results: [Manga] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var hasLoaded = false

    private let repository: MangaRepository

    init(repository: MangaRepository) {
        self.repository = repository
    }

    func updateQuery(_ query: String) {
        self.query = query
    }

    func search() async {
        await load(query: query)
    }

    func browse() async {
        await load(query: "")
    }

    private func load(query: String) async {
        isLoading = true
        errorMessage = nil
        do {
            results = try await repository.searchManga(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
            hasLoaded = true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "Something went wrong."
        }
        isLoading = false
    }
}

@MainActor
final class MangaDetailsViewModel: ObservableObject {
    @Published private(set) var details: MangaDetails?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let repository: MangaRepository
    let mangaID: String

    init(mangaID: String, repository: MangaRepository) {
        self.mangaID = mangaID
        self.repository = repository
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        do {
            details = try await repository.mangaDetails(id: mangaID)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "Something went wrong."
        }
        isLoading = false
    }
}

@MainActor
final class ReaderViewModel: ObservableObject {
    @Published private(set) var pages: [Page] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var restoredPageIndex = 0

    private let repository: MangaRepository
    private let progressStore: ReadingProgressStore
    let manga: Manga
    let chapter: Chapter
    private var hasRestoredPosition = false

    init(manga: Manga, chapter: Chapter, repository: MangaRepository, progressStore: ReadingProgressStore) {
        self.manga = manga
        self.chapter = chapter
        self.repository = repository
        self.progressStore = progressStore
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        pages = []
        restoredPageIndex = 0
        hasRestoredPosition = false
        do {
            pages = try await repository.chapterPages(chapterID: chapter.id)
            if pages.isEmpty {
                errorMessage = "This chapter has no readable pages."
            } else {
                let saved = progressStore.progress(for: manga.id)
                restoredPageIndex = saved?.chapterID == chapter.id
                    ? min(max(0, saved?.pageIndex ?? 0), pages.count - 1)
                    : 0
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "Something went wrong."
        }
        isLoading = false
    }

    func finishRestoringPosition() {
        guard !pages.isEmpty else { return }
        hasRestoredPosition = true
        recordPage(restoredPageIndex)
    }

    func recordPage(_ index: Int) {
        guard hasRestoredPosition, !pages.isEmpty else { return }
        let safeIndex = min(max(0, index), pages.count - 1)
        progressStore.save(manga: manga, chapter: chapter, pageIndex: safeIndex, pageCount: pages.count)
    }
}
