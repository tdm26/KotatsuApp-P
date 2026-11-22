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

    private let repository: MangaRepository
    let chapter: Chapter

    init(chapter: Chapter, repository: MangaRepository) {
        self.chapter = chapter
        self.repository = repository
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        do {
            pages = try await repository.chapterPages(chapterID: chapter.id)
            if pages.isEmpty {
                errorMessage = "This chapter has no readable pages."
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "Something went wrong."
        }
        isLoading = false
    }
}
