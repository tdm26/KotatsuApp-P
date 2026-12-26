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
            HoneyMangaRepository(),
            MangaParkRepository(),
            MangaParkRepository(domain: "mangapark.org", id: "MANGAPARK_ORG"),
            MangaParkRepository(domain: "mangapark.to", id: "MANGAPARK_TO"),
            MangaParkRepository(domain: "mangapark.com", id: "MANGAPARK_COM"),
            MangaParkRepository(domain: "mangapark.io", id: "MANGAPARK_IO"),
            MangaParkRepository(domain: "mangapark.me", id: "MANGAPARK_ME"),
            MangaParkRepository(domain: "comicpark.org", id: "MANGAPARK_CP"),
            MangaParkRepository(domain: "mpark.to", id: "MANGAPARK_MP"),
            MangaParkRepository(domain: "readpark.org", id: "MANGAPARK_RP"),
            LocalRepository()
        ]
        let mangaBox: [MangaRepository] = MangaBoxRepository.sites.map { MangaBoxRepository(site: $0) }
        let iken: [MangaRepository] = IkenRepository.sites.map { IkenRepository(site: $0) }
        let ezManhwa: [MangaRepository] = EzManhwaRepository.sites.map { EzManhwaRepository(site: $0) }
        let liliana: [MangaRepository] = LilianaRepository.sites.map { LilianaRepository(site: $0) }
        let pizza: [MangaRepository] = PizzaReaderRepository.sites.map { PizzaReaderRepository(site: $0) }
        let webtoons: [MangaRepository] = WebtoonsRepository.otherEditions.map { WebtoonsRepository(edition: $0) }
        let guya: [MangaRepository] = GuyaRepository.otherSites.map { GuyaRepository(site: $0) }
        let foolSlide: [MangaRepository] = FoolSlideRepository.sites.map { FoolSlideRepository(site: $0) }
        let fmReader: [MangaRepository] = FmReaderRepository.sites.map { FmReaderRepository(site: $0) }
        let mmrcms: [MangaRepository] = MmrcmsRepository.sites.map { MmrcmsRepository(site: $0) }
        let mangAdventure: [MangaRepository] = MangAdventureRepository.sites.map { MangAdventureRepository(site: $0) }
        let plain: [MangaRepository] = SelectorRepository.sites.map { SelectorRepository(site: $0) }
        let themed: [MangaRepository] = mangaBox + iken + ezManhwa + liliana + pizza + mmrcms
        let handWritten: [MangaRepository] = native + themed + webtoons + guya + foolSlide + fmReader + mangAdventure + plain
        // A site can move from the list to a hand-written source; a downloaded list may still have it.
        let handWrittenIDs = Set(handWritten.map(\.source.id))
        let generated: [MangaRepository] = GeneratedSites.all.filter { !handWrittenIDs.contains($0.id) }.map { WordPressRepository(site: $0) }
        let builtInIDs = Set((handWritten + generated).map(\.source.id))
        let userAdded: [MangaRepository] = UserSites.load().filter { !builtInIDs.contains($0.id) }.map { WordPressRepository(site: $0) }
        return handWritten + generated + userAdded
    }

    /// Sources turned on for a fresh install.
    static let defaultEnabled: Set<String> = [MangaDexRepository.source.id, ManhuaTopRepository.source.id]
}
