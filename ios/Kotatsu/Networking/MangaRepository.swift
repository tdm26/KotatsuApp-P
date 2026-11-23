import Foundation

struct MangaSource: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let coverage: String
}

protocol MangaRepository: Sendable {
    var source: MangaSource { get }
    func searchManga(query: String) async throws -> [Manga]
    func mangaDetails(id: String) async throws -> MangaDetails
    func chapterPages(chapterID: String) async throws -> [Page]
}
