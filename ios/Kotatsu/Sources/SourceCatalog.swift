import Foundation

/// Every site the iPhone app supports. Hand-written sources come first, then the
/// Madara/MangaReader sites generated from the Android parser list.
enum SourceCatalog {
    static func all() -> [MangaRepository] {
        let native: [MangaRepository] = [
            MangaDexRepository(),
            ManhuaTopRepository(),
            AsuraComicRepository(),
            FlameComicsRepository(),
            MangaPillRepository(),
            WeebCentralRepository(),
            MangaGekoRepository(),
            MangaTownRepository(),
            WebtoonsRepository(),
            DemonicScansRepository(),
            LocalRepository()
        ]
        let mangaBox: [MangaRepository] = MangaBoxRepository.sites.map { MangaBoxRepository(site: $0) }
        let generated: [MangaRepository] = GeneratedSites.all.map { WordPressRepository(site: $0) }
        return native + mangaBox + generated
    }

    /// Sources turned on for a fresh install.
    static let defaultEnabled: Set<String> = [MangaDexRepository.source.id, ManhuaTopRepository.source.id]
}
