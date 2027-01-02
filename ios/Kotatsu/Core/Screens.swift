import SwiftUI

/// Every page that leads on to other pages.
///
/// All of them go through one `ScreenStack`, as values. A page opened by a plain link (`NavigationLink { … }`) must be
/// a last stop: SwiftUI puts whatever is opened from it by value underneath it, so nothing seems to happen.
enum Screen: Hashable {
    case manga(Manga)
    /// A site, or the comics on this device.
    case source(String)
    case savedSearch(SavedSearch)
    /// Where else a title can be read.
    case alternatives(Manga, chapters: [Chapter] = [], title: String? = nil)
    case similar(Manga)
    case topic(TitleTopic, sourceID: String)
    /// The sites a search found a title on.
    case titleSources(GlobalSearchViewModel.TitleMatch)
    case link(URL)
    /// A folder on a home server.
    case folder(Manga, sourceID: String)

    case newOnSites([String])
    case recommended
    case ownComics
    case homeServers

    case updates
    case upcoming
    case updateProblems
    case duplicates

    case statistics
    case suggestions
}

/// Opens a page on top of the current one, for menus and buttons that aren't links.
struct OpenScreenAction {
    var open: @MainActor (Screen) -> Void = { _ in }
    @MainActor func callAsFunction(_ screen: Screen) { open(screen) }
}

private struct OpenScreenKey: EnvironmentKey {
    static let defaultValue = OpenScreenAction()
}

extension EnvironmentValues {
    var openScreen: OpenScreenAction {
        get { self[OpenScreenKey.self] }
        set { self[OpenScreenKey.self] = newValue }
    }
}

/// A navigation stack that can show every `Screen`.
struct ScreenStack<Root: View>: View {
    @Binding var path: [Screen]
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack(path: $path) {
            root().navigationDestination(for: Screen.self) { ScreenView(screen: $0) }
        }
        .environment(\.openScreen, OpenScreenAction { path.append($0) })
    }
}

private struct ScreenView: View {
    let screen: Screen
    @EnvironmentObject private var registry: SourceRegistry

    var body: some View {
        switch screen {
        case .manga(let manga):
            MangaDetailsView(manga: manga).id(manga.key)
        case .source(let id):
            if let repository = registry.repository(for: id) {
                if let catalog = repository as? CatalogRepository {
                    CatalogView(repository: catalog)
                } else {
                    SourceBrowseView(repository: repository)
                }
            }
        case .savedSearch(let search):
            if let repository = registry.repository(for: search.sourceID) {
                SourceBrowseView(repository: repository, saved: search)
            }
        case .alternatives(let manga, let chapters, let title):
            if let title {
                AlternativesView(manga: manga, chapters: chapters).navigationTitle(title)
            } else {
                AlternativesView(manga: manga, chapters: chapters)
            }
        case .similar(let manga): SimilarTitlesView(manga: manga)
        case .topic(let topic, let sourceID): TitleTopicView(topic: topic, sourceID: sourceID)
        case .titleSources(let match): TitleSourcesView(match: match)
        case .link(let url): TitleLinkView(link: url).id(url)
        case .folder(let manga, let sourceID):
            if let catalog = registry.repository(for: sourceID) as? CatalogRepository {
                CatalogView(repository: catalog, manga: manga)
            }
        case .newOnSites(let ids): NewOnSitesView(repositories: ids.compactMap { registry.repository(for: $0) })
        case .recommended: RecommendationsView()
        case .ownComics: OwnComicsView()
        case .homeServers: HomeServerView()
        case .updates: UpdatesFeedView()
        case .upcoming: UpcomingView()
        case .updateProblems: UpdateProblemsView()
        case .duplicates: DuplicatesView()
        case .statistics: StatsView()
        case .suggestions: SuggestionsView()
        }
    }
}
