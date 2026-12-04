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
            HeanCmsRepository(),
            DynastyScansRepository(),
            GuyaRepository(),
            MangaDNARepository(),
            XoxoComicsRepository(),
            MangaWorldRepository(),
            TeamXRepository(),
            InMangaRepository(),
            LocalRepository()
        ]
        let mangaBox: [MangaRepository] = MangaBoxRepository.sites.map { MangaBoxRepository(site: $0) }
        let iken: [MangaRepository] = IkenRepository.sites.map { IkenRepository(site: $0) }
        let liliana: [MangaRepository] = LilianaRepository.sites.map { LilianaRepository(site: $0) }
        let pizza: [MangaRepository] = PizzaReaderRepository.sites.map { PizzaReaderRepository(site: $0) }
        let generated: [MangaRepository] = GeneratedSites.all.map { WordPressRepository(site: $0) }
        let builtInIDs = Set((native + mangaBox + iken + liliana + pizza + generated).map(\.source.id))
        let userAdded: [MangaRepository] = UserSites.load().filter { !builtInIDs.contains($0.id) }.map { WordPressRepository(site: $0) }
        return native + mangaBox + iken + liliana + pizza + generated + userAdded
    }

    /// Sources turned on for a fresh install.
    static let defaultEnabled: Set<String> = [MangaDexRepository.source.id, ManhuaTopRepository.source.id]
}
