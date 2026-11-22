import Foundation

protocol MangaRepository: Sendable {
    func searchManga(query: String) async throws -> [Manga]
    func mangaDetails(id: String) async throws -> MangaDetails
    func chapterPages(chapterID: String) async throws -> [Page]
}
