import Foundation

/// Every site the iPhone app supports. Add new sources here.
enum SourceCatalog {
    static func all() -> [MangaRepository] {
        [
            MangaDexRepository(),
            ManhuaTopRepository()
        ]
    }
}
