import SwiftUI
import XCTest
@testable import Kotatsu

/// Draws the main screens with made-up titles and saves pictures of them, so a change can be looked at
/// without a device. Only runs when SCREENSHOT_DIR is set (the workflow passes TEST_RUNNER_SCREENSHOT_DIR).
@MainActor
final class ScreenshotTests: XCTestCase {
    private var folder: URL!
    private var temporary: URL!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("SCREENSHOT_DIR isn't set")
        }
        folder = URL(fileURLWithPath: path, isDirectory: true)
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("shots-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: "shots-\(UUID().uuidString)")!
    }

    override func tearDown() async throws {
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
    }

    /// A made-up page with Japanese in columns and in lines.
    private static func comicPage() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1000), format: format).image { context in
            UIColor.lightGray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1000))
            for area in [CGRect(x: 780, y: 60, width: 340, height: 480), CGRect(x: 80, y: 80, width: 420, height: 240), CGRect(x: 150, y: 620, width: 800, height: 280)] {
                UIColor.white.setFill()
                UIColor.black.setStroke()
                let bubble = UIBezierPath(ovalIn: area)
                bubble.lineWidth = 5
                bubble.fill()
                bubble.stroke()
            }
            let ink: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 44, weight: .medium), .foregroundColor: UIColor.black]
            for (index, column) in ["明日学校に", "行きます。", "一緒に来ない"].enumerated() {
                for (row, letter) in column.enumerated() {
                    (String(letter) as NSString).draw(at: CGPoint(x: 990 - index * 60, y: 160 + row * 48), withAttributes: ink)
                }
            }
            ("いいえ、結構です" as NSString).draw(at: CGPoint(x: 115, y: 170), withAttributes: ink)
            ("それなら一人で行きます" as NSString).draw(at: CGPoint(x: 310, y: 690), withAttributes: ink)
            ("後悔しますよ" as NSString).draw(at: CGPoint(x: 410, y: 750), withAttributes: ink)
        }
    }

    func testDrawTheMainScreens() async throws {
        let sample = try SampleLibrary(folder: temporary, defaults: defaults)
        let manga = sample.titles[0]
        // The manga page looks its site up in the app's own list.
        let ownSites = SourceRegistry.shared.repositories
        SourceRegistry.shared.replaceRepositories(ownSites + sample.registry.repositories)
        defer { SourceRegistry.shared.replaceRepositories(ownSites) }
        let entry = try XCTUnwrap(sample.library.entry(for: manga.key))

        let pinned = [sample.titles[2].key, sample.titles[4].key]
        PinnedTitles.shared.set(true, for: pinned)
        try await draw("01-library", LibraryView(), sample)
        let layoutKey = "kotatsu.library.show-layout.v1"
        UserDefaults.standard.set(CoverSize.list.rawValue, forKey: layoutKey)
        try await draw("14-library-list", LibraryView(), sample)
        PinnedTitles.shared.set(false, for: pinned)
        UserDefaults.standard.removeObject(forKey: layoutKey)
        let groupingKey = "kotatsu.library.show-grouping.v1"
        UserDefaults.standard.set(LibraryGrouping.reading.rawValue, forKey: groupingKey)
        try await draw("19-library-groups", LibraryView(), sample)
        UserDefaults.standard.removeObject(forKey: groupingKey)
        var views = SavedViews()
        views.save(SavedView(name: "Finished, not started", query: "status:completed", show: LibraryFilter.notStarted.rawValue))
        UserDefaults.standard.set(views.rawValue, forKey: SavedViews.key)
        try await draw("38-library-view", LibraryView(), sample)
        UserDefaults.standard.removeObject(forKey: SavedViews.key)
        try await draw("39-tracking", NavigationStack { SettingsPageView(page: .tracking) }, sample)
        try await draw("40-home-server", NavigationStack { HomeServerView() }, sample)
        LeftOutTitles.shared.set([LeftOutTitle(id: "1", title: "Lantern Harbor", site: "Old Site", read: 41), LeftOutTitle(id: "2", title: "Paper Comets", site: "Old Site")], library: [])
        try await draw("57-left-out", NavigationStack { LeftOutTitlesView() }, sample)
        LeftOutTitles.shared.remove(["1", "2"])
        LeftOutTitles.pasted.set(PastedTitles.parse("1. Lantern Harbor ch. 41\n2. Paper Comets"), library: [])
        try await draw("59-pasted-list", NavigationStack { LeftOutTitlesView(isPasted: true) }, sample)
        LeftOutTitles.pasted.remove(Set(LeftOutTitles.pasted.titles.map(\.id)))
        try await draw("56-server-address", ServerAddressView(server: HomeServer(name: "Komga", baseURL: URL(string: "http://192.168.1.5:25600")!), repository: nil), sample)
        try await draw("02-manga", NavigationStack { MangaDetailsView(manga: manga) }, sample)
        try await draw("03-updates", NavigationStack { UpdatesFeedView() }, sample)
        try await draw("04-upcoming", NavigationStack { UpcomingView() }, sample)
        try await draw("05-downloads", DownloadsView(), sample)
        let search = SavedSearch(name: "Finished adventures", sourceID: "sample", query: "", order: .popular, filter: MangaFilter())
        SavedSearches.shared.add(search)
        try await draw("06-explore", ExploreView(), sample)
        try await draw("33-trip", TripView(), sample)
        try await draw("28-own-comics", NavigationStack { OwnComicsView() }, sample)
        try await draw("29-words", PageWordsView(page: PageText(bubbles: ["私は学校に行きます。", "Wait, don't go without me!"]), title: "Moon"), sample)
        let original = Self.comicPage()
        let found = try await PageTextRecognizer.bubbles(in: original, rightToLeft: true)
        print("BUBBLES", found.map(\.text))
        let english = ["I'm going to school tomorrow. Won't you come with me?", "No, thanks!", "Then I'll go alone, and you will be sorry."]
        let translated = BubblePainter.paint(found.enumerated().map { .init(box: $0.element.box, text: english[$0.offset % english.count]) }, on: original)
        try await draw("42-bubbles", VStack { Image(uiImage: original).resizable().scaledToFit(); Image(uiImage: translated).resizable().scaledToFit() }.padding(), sample)
        if let site = sample.registry.repository(for: "sample") {
            try await draw("24-site", NavigationStack { SourceBrowseView(repository: site, saved: search) }, sample)
        }
        SavedSearches.shared.remove(search.id)
        try await draw("07-history", HistoryView(), sample)
        let place = try XCTUnwrap(sample.progress.progress(for: manga.key))
        try await draw("34-look-back", LookBackView(manga: manga, progress: place, chapters: sample.chapters) {}, sample)
        try await draw("41-recap", StoryRecapView(title: manga.title, pages: { [] }).padding(), sample)
        try await draw("35-find-text", PageSearchView(manga: manga, query: "lamp") { _, _ in }, sample)
        try await draw("18-name-and-cover", EditLooksSheet(manga: manga), sample)
        try await draw("17-new-on-sites", NavigationStack { NewOnSitesView(repositories: sample.registry.repositories) }, sample)
        try await draw("08-move", MoveTitlesView(entries: [entry]), sample)
        try await draw("09-settings", SettingsView(), sample)
        try await draw("15-settings-sites", NavigationStack { SettingsPageView(page: .sites) }, sample)
        try await draw("58-settings-reader", NavigationStack { SettingsPageView(page: .reader) }, sample)
        try await draw("58-settings-taps", NavigationStack { ReaderPartPage(part: .taps) }, sample)
        try await draw("58-settings-layout", NavigationStack { ReaderPartPage(part: .layout) }, sample)
        try await draw("16-settings-downloads", NavigationStack { SettingsPageView(page: .downloads) }, sample)
        let goalKey = "kotatsu.stats.goal.v1"
        UserDefaults.standard.set(20, forKey: goalKey)
        try await draw("26-statistics", NavigationStack { StatsView() }, sample)
        try await draw("27-year", NavigationStack { YearReviewView() }, sample)
        UserDefaults.standard.removeObject(forKey: goalKey)
        try await draw("25-hidden", NavigationStack { HiddenTitlesView() }, sample)
        try await draw("10-reader", reader(manga, sample), sample)
        let eveningKeys = [EveningShade.isOnKey, EveningShade.fromKey, EveningShade.toKey]
        UserDefaults.standard.set(true, forKey: EveningShade.isOnKey)
        // The same hour twice: all day.
        UserDefaults.standard.set(0, forKey: EveningShade.fromKey)
        UserDefaults.standard.set(0, forKey: EveningShade.toKey)
        try await draw("23-reader-evening", reader(manga, sample), sample)
        eveningKeys.forEach(UserDefaults.standard.removeObject(forKey:))
        try await draw("43-translate-into", Form { TranslationLanguagePicker() }, sample)
        try await draw("11-reader-settings", ReaderSettingsSheet(mode: .constant(.webtoon), autoScrollOn: .constant(false), sleepMinutes: .constant(0)), sample)
        try await draw("13-elsewhere", ChapterElsewhereView(manga: sample.elsewhere, chapter: sample.chapters[4]) { _ in }, sample)
        try await draw("20-dark-library", LibraryView(), sample, dark: true)
        try await draw("21-dark-manga", NavigationStack { MangaDetailsView(manga: manga) }, sample, dark: true)
        try await draw("22-dark-explore", ExploreView(), sample, dark: true)
        let tablet = CGSize(width: 1024, height: 1366)
        try await draw("30-tablet-library", LibraryView(), sample, size: tablet)
        try await draw("31-tablet-manga", NavigationStack { MangaDetailsView(manga: manga) }, sample, size: tablet)
        try await draw("32-tablet-explore", ExploreView(), sample, size: tablet)
        let byGroups = (1...9).map { Chapter(id: "g\($0)", title: "", chapterNumber: String($0), scanlator: ["Lantern Scans", "Quick Pages", "Night Tide"][$0 % 3]) }
        try await draw("37-groups", HiddenGroupsSheet(mangaKey: "shots", chapters: byGroups) {}, sample)
        try await draw("36-tap-zones", NavigationStack { TapZonesEditor() }, sample)
        sample.readerSettings.webtoonWidth = 0.6
        sample.readerSettings.sidePageBar = true
        try await draw("12-reader-narrow", reader(manga, sample), sample)
        try await draw("47-large-library", LibraryView(), sample, largeText: true)
        try await draw("47-large-manga", NavigationStack { MangaDetailsView(manga: manga) }, sample, largeText: true)
        try await draw("47-large-explore", ExploreView(), sample, largeText: true)
        try await draw("47-large-history", HistoryView(), sample, largeText: true)
        try await draw("47-large-downloads", DownloadsView(), sample, largeText: true)
        try await draw("47-large-updates", NavigationStack { UpdatesFeedView() }, sample, largeText: true)
        try await draw("47-large-reader", reader(manga, sample), sample, largeText: true)
        try await draw("47-large-statistics", NavigationStack { StatsView() }, sample, largeText: true)
        try await draw("49-large-settings", SettingsView(), sample, largeText: true)
        try await draw("49-large-reader-settings", ReaderSettingsSheet(mode: .constant(.webtoon), autoScrollOn: .constant(false), sleepMinutes: .constant(0)), sample, largeText: true)
        try await draw("49-large-look-back", LookBackView(manga: manga, progress: place, chapters: sample.chapters) {}, sample, largeText: true)
        _ = WhatsNew(defaults: defaults, notes: ["Old"])
        let newer = WhatsNew(defaults: defaults, notes: Array(WhatsNew.shared.notes.prefix(5)) + ["Old"])
        try await draw("49-whats-new", NavigationStack { VStack { WhatsNewBanner(news: newer); WhatsNewView() } }, sample)
        let namesKey = "kotatsu.library.show-names.v1"
        UserDefaults.standard.set(false, forKey: namesKey)
        try await draw("46-covers-only", LibraryView(), sample)
        UserDefaults.standard.removeObject(forKey: namesKey)
        try await draw("46-categories", ManageCategoriesView(), sample)
        // The inner screen of an iPhone Duo.
        let duo = CGSize(width: 951, height: 669), duoTall = CGSize(width: 669, height: 951)
        try await draw("51-duo-library", LibraryView(), sample, size: duo)
        try await draw("51-duo-manga", NavigationStack { MangaDetailsView(manga: manga) }, sample, size: duo)
        try await draw("51-duo-tall-manga", NavigationStack { MangaDetailsView(manga: manga) }, sample, size: duoTall)
        sample.readerSettings.defaultMode = .rightToLeft
        try await draw("51-duo-book", reader(manga, sample, page: 1), sample, size: duo)
        try await draw("51-duo-tall-reader", reader(manga, sample, page: 1), sample, size: duoTall)
        try await draw("51-duo-unfolded-reader", reader(manga, sample, page: 1), sample, size: duoTall, unfolds: true)
        sample.readerSettings.barTools = [.bookmark, .translate, .aloud]
        try await draw("53-bar-buttons", reader(manga, sample, page: 1), sample)
        try await draw("53-bar-buttons-editor", NavigationStack { ReaderToolsEditor() }, sample)
        sample.readerSettings.barTools = ReaderTool.usual
        let sideways = CGSize(width: 844, height: 390)
        try await draw("48-sideways-library", LibraryView(), sample, size: sideways, isPhone: true)
        try await draw("48-sideways-manga", NavigationStack { MangaDetailsView(manga: manga) }, sample, size: sideways, isPhone: true)
        try await draw("48-sideways-explore", ExploreView(), sample, size: sideways, isPhone: true)
        sample.readerSettings.defaultMode = .leftToRight
        try await draw("44-two-pages", reader(manga, sample, page: 1), sample, size: sideways)
        sample.readerSettings.fillsWidth = true
        try await draw("45-fill-width", reader(manga, sample, page: 1), sample, size: sideways)
        let volumes = (1...6).map { Chapter(id: "v\($0)", title: "", chapterNumber: String($0), volumeNumber: String(($0 + 1) / 2)) }
        try await draw("46-volumes", ReaderChapterList(manga: manga, chapters: volumes, currentID: "v3") { _ in }, sample)
    }

    private func reader(_ manga: Manga, _ sample: SampleLibrary, page: Int? = nil) -> some View {
        ReaderView(manga: manga, chapter: sample.chapters[0], chapters: sample.chapters, startPage: page, repository: sample.registry.repository(for: manga.sourceID),
                   progressStore: sample.progress, downloads: sample.downloads)
    }

    private func draw(_ name: String, _ view: some View, _ sample: SampleLibrary, dark: Bool = false, size: CGSize? = nil, isPhone: Bool = false, largeText: Bool = false, unfolds: Bool = false) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        // The size comes first: what was laid out for the phone's own width may keep it.
        if let size, !unfolds { window.frame = CGRect(origin: .zero, size: size) }
        window.rootViewController = UIHostingController(rootView: sample.environment(view))
        if dark { window.overrideUserInterfaceStyle = .dark }
        if unfolds {
            // Shown at the phone's size first, like a folding phone that is opened while reading.
            window.makeKeyAndVisible()
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        if let size {
            // Laid out like a tablet, though the simulator is an iPhone.
            window.frame = CGRect(origin: .zero, size: size)
            window.traitOverrides.horizontalSizeClass = isPhone ? .compact : .regular
            if isPhone { window.traitOverrides.verticalSizeClass = .compact }
        }
        if largeText { window.traitOverrides.preferredContentSizeCategory = .accessibilityLarge }
        window.makeKeyAndVisible()
        // Covers and pages load in the background.
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = size == nil ? 1.5 : 1
        let data = UIGraphicsImageRenderer(bounds: window.bounds, format: format).jpegData(withCompressionQuality: 0.6) { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try data.write(to: folder.appendingPathComponent(name + ".jpg"))
        window.isHidden = true
        window.rootViewController = nil
    }
}

/// A small library of made-up titles with generated covers and pages.
@MainActor
private final class SampleLibrary {
    let titles: [Manga]
    /// The first title as another site has it.
    let elsewhere: Manga
    let chapters: [Chapter]
    let registry: SourceRegistry
    let library = LibraryStore(filename: nil)
    let progress: ReadingProgressStore
    let downloads: DownloadManager
    let readerSettings: ReaderSettingsStore
    let bookmarks: BookmarksStore
    let contentSettings: ContentSettingsStore
    let stats = ReadingStatsStore(store: nil)

    init(folder: URL, defaults: UserDefaults) throws {
        let names = ["The Lighthouse Keeper's Apprentice", "Moon Ledger", "Paper Swords", "A Quiet Garden", "Rook and River", "Ninth Bell"]
        let colors: [UIColor] = [.systemTeal, .systemIndigo, .systemRed, .systemGreen, .systemOrange, .systemPurple]
        func picture(_ name: String, _ text: String, _ color: UIColor, size: CGSize) throws -> URL {
            let url = folder.appendingPathComponent(name + ".png")
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                (text as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.boldSystemFont(ofSize: size.width / 8), .foregroundColor: UIColor.white])
            }
            try data.write(to: url)
            return url
        }
        titles = try names.enumerated().map { (index: Int, name: String) in
            Manga(id: "t\(index)", sourceID: index == 5 ? "closed" : "sample", title: name, description: "A made-up story used to check how screens look.",
                  coverURL: try picture("cover\(index)", "\(index + 1)", colors[index], size: CGSize(width: 300, height: 420)),
                  tags: ["Fantasy", "Slice of life"], authors: ["A. Writer"], status: index == 3 ? "completed" : "ongoing")
        }
        elsewhere = Manga(id: "x", sourceID: "another", title: names[0])
        let now = Date()
        chapters = (1...12).map { (number: Int) in
            Chapter(id: "c\(number)", title: "", chapterNumber: "\(number)", publishedAt: now.addingTimeInterval(Double(number - 12) * 7 * 86_400 - 3 * 86_400))
        }
        let pages = try (0..<4).map { (index: Int) in
            Page(index: index, url: try picture("page\(index)", "Page \(index + 1)", colors[index], size: CGSize(width: 800, height: 1200)))
        }
        defaults.set(["sample"], forKey: "kotatsu.sources.enabled.v1")
        registry = SourceRegistry(repositories: [SampleRepository(id: "sample", name: "Sample Scans", titles: titles, chapters: chapters, pages: pages),
                                                 SampleRepository(id: "closed", name: "Closed Site", titles: [], chapters: [], pages: [])], defaults: defaults)
        progress = ReadingProgressStore(defaults: defaults, key: "progress")
        let saved = folder.appendingPathComponent("downloads/sample/t0", isDirectory: true)
        for chapter in chapters.prefix(3) {
            let place = saved.appendingPathComponent(DownloadManager.folderName(for: chapter.id), isDirectory: true)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            for page in pages { try FileManager.default.copyItem(at: page.url, to: place.appendingPathComponent(page.url.lastPathComponent)) }
            let record = DownloadedChapter(manga: titles[0], chapter: chapter, pageFiles: pages.map(\.url.lastPathComponent), downloadedAt: now, byteCount: 40_000)
            try JSONEncoder.kotatsu.encode(record).write(to: place.appendingPathComponent("manifest.json"))
            PageSearch.save([[], ["THE LAMP WENT OUT LAST NIGHT."], ["Who lit it again?"], ["NOBODY. THAT LAMP LIGHTS ITSELF, AND IT ALWAYS HAS."]], in: place)
        }
        downloads = DownloadManager(registry: registry, root: folder.appendingPathComponent("downloads", isDirectory: true))
        readerSettings = ReaderSettingsStore(defaults: defaults)
        bookmarks = BookmarksStore(store: JSONFileStore(filename: "bookmarks.json", directory: folder))
        contentSettings = ContentSettingsStore(defaults: defaults)

        for title in titles { library.add(title, chapters: Array(chapters.prefix(10))) }
        library.applyUpdate(mangaKey: titles[0].key, chapters: chapters)
        for day in 0..<9 {
            for minute in 0..<(8 + day * 5 % 17) {
                stats.recordPage(manga: titles[day % 3], now: now.addingTimeInterval(Double(minute * 60 - day * 86_400)))
            }
            stats.endSession()
        }
        progress.save(manga: titles[0], chapter: chapters[4], pageIndex: 1, pageCount: 4)
        progress.save(manga: titles[1], chapter: chapters[2], pageIndex: 3, pageCount: 4, now: now.addingTimeInterval(-90_000))
        progress.setRead(true, chapterIDs: chapters.prefix(4).map(\.id), mangaKey: titles[0].key)
        downloads.pause()
        downloads.enqueue(manga: titles[2], chapters: Array(chapters.prefix(2)))
        // These screens read the app's shared stores; the simulator's own are empty.
        for _ in 0..<3 { SiteOutages.shared.record(answered: ["sample"], silent: ["closed"], now: now.addingTimeInterval(-5 * 86_400)) }
        UpdatesFeed.shared.clear()
        UpdatesFeed.shared.record([(titles[0], Array(chapters.suffix(2))), (titles[1], [chapters[11]])])
        ReadNextList.shared.clear()
        ReadNextList.shared.add(titles[3], now: now)
        ReadNextList.shared.add(titles[4], now: now)
        RecentSearches.shared.clear()
        for query in ["Moon", "Paper Swords", "garden story"] { RecentSearches.shared.add(query) }
    }

    func environment(_ view: some View) -> some View {
        view
            .environmentObject(contentSettings)
            .environmentObject(readerSettings)
            .environmentObject(progress)
            .environmentObject(registry)
            .environmentObject(library)
            .environmentObject(downloads)
            .environmentObject(bookmarks)
            .environmentObject(ChapterAlerts.shared)
            .environmentObject(AppLock.shared)
            .environmentObject(stats)
            .modifier(AppearanceModifier())
    }
}

private struct SampleRepository: MangaRepository {
    let source: MangaSource
    let titles: [Manga]
    let chapters: [Chapter]
    let pages: [Page]

    init(id: String, name: String, titles: [Manga], chapters: [Chapter], pages: [Page]) {
        source = MangaSource(id: id, name: name, coverage: "Tests")
        self.titles = titles
        self.chapters = chapters
        self.pages = pages
    }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] { titles }

    func mangaDetails(id: String) async throws -> MangaDetails {
        guard let manga = titles.first(where: { $0.id == id }) else { throw RepositoryError.invalidResponse }
        return MangaDetails(manga: manga, chapters: chapters)
    }

    func chapterPages(chapterID: String) async throws -> [Page] { pages }
}
