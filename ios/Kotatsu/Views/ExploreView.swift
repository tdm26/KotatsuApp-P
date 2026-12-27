import SwiftUI

/// Android's Explore screen: the list of enabled sources plus a search across all of them.
struct ExploreView: View {
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var contentSettings: ContentSettingsStore
    @StateObject private var globalSearch = GlobalSearchViewModel()
    @State private var query = ""
    @State private var submittedQuery = ""
    @State private var renamingSearch: SavedSearch?
    @State private var showImporter = false
    @State private var importsFolder = false
    @State private var isImporting = false
    @State private var importMessage: String?
    @State private var openedLink: URL?
    @State private var path = NavigationPath()
    /// Language shown in Explore and used by the search across sources ("all" for every language).
    @AppStorage("kotatsu.explore.language.v1") private var language = "all"
    /// Also search sites that are turned off, to find the title on sites you haven't added yet.
    /// On by default; a site found this way can be turned on right from its results.
    @AppStorage("kotatsu.explore.search-all-sites.v2") private var searchAllSites = true
    @ObservedObject private var health = SourceHealthChecker.shared
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var recent = RecentSearches.shared

    /// Enabled sources in the chosen language (multilingual sites always count).
    private var sourcesInLanguage: [MangaRepository] {
        registry.enabled.filter { repository in
            repository.source.id != LocalRepository.source.id
                && (language == "all" || repository.source.language == language || repository.source.language == "multi")
        }
    }

    /// What a search goes through: turned-on sites, or every site in the language when asked.
    private var searchSources: [MangaRepository] {
        guard searchAllSites else { return sourcesInLanguage }
        let hideAdult = contentSettings.mode == .safe
        return registry.workingFirst(registry.repositories).filter { repository in
            let source = repository.source
            if source.id == LocalRepository.source.id { return false }
            if hideAdult && source.isAdultOnly { return false }
            // Sites known to be closed only slow the search down.
            if source.isDown && !registry.isEnabled(source.id) { return false }
            return language == "all" || source.language == language || source.language == "multi"
        }
    }

    private func runSearch() {
        globalSearch.start(submittedQuery, in: searchSources)
    }

    private func search(for text: String) {
        if let link = TitleLink.url(in: text) {
            query = ""
            openedLink = link
            return
        }
        query = text
        submittedQuery = text
        if !ReadingProgressStore.shared.incognito { recent.add(text) }
        runSearch()
    }

    /// "Search" from Shortcuts or Siri.
    private func searchIfAsked() {
        switch router.pending {
        case let .search(text)?:
            router.pending = nil
            // The results are on the first page, and this can come from a title further in.
            path = NavigationPath()
            openedLink = nil
            search(for: text)
        case let .link(url)?:
            router.pending = nil
            openedLink = url
        default: break
        }
    }

    private var enabledLanguages: [String] {
        Array(Set(registry.enabled.map(\.source.language) + (language == "all" ? [] : [language])).subtracting(["multi"]))
            .sorted { Self.languageName($0) < Self.languageName($1) }
    }

    static func languageName(_ code: String) -> String {
        if code == "all" { return "All languages" }
        if code == "multi" { return "Multilingual" }
        return Locale.current.localizedString(forLanguageCode: code)?.capitalized ?? code
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !submittedQuery.isEmpty {
                    globalResults
                } else {
                    recentSearches
                    SavedSearchesSection(renaming: $renamingSearch)
                    Section {
                        NavigationLink {
                            SourcesSettingsView()
                        } label: {
                            Label("Find and add sites (\(registry.repositories.count))", systemImage: "plus.magnifyingglass")
                        }
                    }
                    Section {
                        NavigationLink {
                            NewOnSitesView(repositories: sourcesInLanguage)
                        } label: {
                            Label("New on your sites", systemImage: "clock.arrow.circlepath")
                        }
                        NavigationLink {
                            RecommendationsView()
                        } label: {
                            Label("Recommended for you", systemImage: "sparkles")
                        }
                    }
                    Section {
                        NavigationLink(value: SourceRoute(sourceID: LocalRepository.source.id)) {
                            Label("On this iPhone", systemImage: "iphone")
                        }
                        Button {
                            importsFolder = false
                            showImporter = true
                        } label: {
                            Label("Open a CBZ, ZIP, EPUB or PDF file", systemImage: "doc.badge.plus")
                        }
                        Button {
                            importsFolder = true
                            showImporter = true
                        } label: {
                            HStack {
                                Label(isImporting ? "Copying…" : "Add a folder of comics", systemImage: "folder.badge.plus")
                                if isImporting { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(isImporting)
                        NavigationLink {
                            HomeServerView()
                        } label: {
                            Label("Your home server", systemImage: "server.rack")
                        }
                    } footer: {
                        Text("Comic archives you open here, or put in the Kotatsu › Local folder in the Files app. A folder becomes one title, with a chapter for each file or folder in it.")
                    }
                    Section {
                        languagePicker
                    } footer: {
                        Text(language == "all"
                             ? "Showing sites in every language. Pick one to only see and search sites in that language."
                             : "Only sites in \(Self.languageName(language)) (plus multilingual sites) are shown and searched.")
                    }
                    Section {
                        if sourcesInLanguage.isEmpty {
                            Text("No sites in \(Self.languageName(language)) are turned on. Turn some on with Find and add sites.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(sourcesInLanguage, id: \.source.id) { repository in
                            NavigationLink(value: SourceRoute(sourceID: repository.source.id)) {
                                HStack {
                                    SourceLabel(source: repository.source)
                                    Spacer()
                                    HealthDot(result: health.result(for: repository.source.id))
                                }
                            }
                        }
                    } header: {
                        Text("Sources")
                    } footer: {
                        Text("Search sites by name, language or type with Find and add sites.")
                    }
                }
            }
            .navigationTitle("Explore")
            .modifier(RenameSavedSearch(search: $renamingSearch))
            .searchable(text: $query, prompt: "Search all your sites, or paste a link")
            .onSubmit(of: .search) { search(for: query) }
            .onChange(of: language) { _, _ in
                guard !submittedQuery.isEmpty else { return }
                runSearch()
            }
            .onChange(of: searchAllSites) { _, _ in
                guard !submittedQuery.isEmpty else { return }
                runSearch()
            }
            .task(id: router.pending) { searchIfAsked() }
            // The task waits while another page is on top.
            .onChange(of: router.pending) { _, _ in searchIfAsked() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Language", selection: $language) {
                            Text("All languages").tag("all")
                            ForEach(enabledLanguages, id: \.self) { Text(Self.languageName($0)).tag($0) }
                        }
                    } label: {
                        Label(language == "all" ? "Language" : Self.languageName(language), systemImage: "globe")
                    }
                    .accessibilityLabel("Filter by language")
                }
            }
            .onChange(of: query) { _, value in
                if value.isEmpty {
                    submittedQuery = ""
                    globalSearch.cancel()
                }
            }
            .onChange(of: contentSettings.mode) { _, _ in
                guard !submittedQuery.isEmpty else { return }
                runSearch()
            }
            .navigationDestination(for: SourceRoute.self) { route in
                if let repository = registry.repository(for: route.sourceID) {
                    if let catalog = repository as? CatalogRepository {
                        CatalogView(repository: catalog)
                    } else {
                        SourceBrowseView(repository: repository)
                    }
                }
            }
            .navigationDestination(item: $openedLink) { TitleLinkView(link: $0) }
            .navigationDestination(for: SavedSearch.self) { search in
                if let repository = registry.repository(for: search.sourceID) {
                    SourceBrowseView(repository: repository, saved: search)
                }
            }
            .navigationDestination(for: Manga.self) { MangaDetailsView(manga: $0) }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: importsFolder ? [.folder] : LocalRepository.importTypes, allowsMultipleSelection: true) { result in
                isImporting = true
                Task {
                    importMessage = await Task.detached(priority: .userInitiated) { LocalImport.handle(result) }.value
                    isImporting = false
                }
            }
            .alert("Import", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importMessage ?? "")
            }
        }
    }

    @ViewBuilder
    private var recentSearches: some View {
        if !recent.items.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(recent.items, id: \.self) { text in
                            Button(text) { search(for: text) }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .lineLimit(1)
                                .contextMenu {
                                    Button("Remove", systemImage: "trash", role: .destructive) { recent.remove(text) }
                                }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Recent searches")
                    Spacer()
                    Button("Clear") { recent.clear() }
                        .font(.caption)
                }
            }
        }
    }

    private var languagePicker: some View {
        Picker(selection: $language) {
            Text("All languages").tag("all")
            ForEach(enabledLanguages, id: \.self) { Text(Self.languageName($0)).tag($0) }
        } label: {
            Label("Language", systemImage: "globe")
        }
    }

    @ViewBuilder
    private var globalResults: some View {
        Section {
            languagePicker
            Toggle("Include sites that are turned off", isOn: $searchAllSites)
        } footer: {
            Text(searchFooter)
        }
        searchStatus
        if !globalSearch.matches.isEmpty {
            Section {
                ForEach(globalSearch.matches) { match in
                    NavigationLink {
                        TitleSourcesView(match: match)
                    } label: {
                        TitleMatchRow(match: match)
                    }
                }
            } header: {
                Text("Best matches")
            } footer: {
                Text("The same title on several sites. Tap one to see every site that has it; working, fast sites come first.")
            }
        }
        // Each site appears here the moment it answers.
        ForEach(globalSearch.sitesWithResults) { result in
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(result.items, id: \.key) { manga in
                            NavigationLink(value: manga) {
                                BrowseCell(manga: manga)
                                    .frame(width: 104)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                SiteResultsHeader(result: result)
            }
        }
        if !globalSearch.sitesWithNothing.isEmpty || !globalSearch.sitesWithErrors.isEmpty {
            Section {
                if !globalSearch.sitesWithNothing.isEmpty {
                    DisclosureGroup("Not found on \(globalSearch.sitesWithNothing.count) site(s)") {
                        ForEach(globalSearch.sitesWithNothing) { result in
                            Text(result.source.name).foregroundStyle(.secondary)
                        }
                    }
                }
                if !globalSearch.sitesWithErrors.isEmpty {
                    DisclosureGroup("Couldn't search \(globalSearch.sitesWithErrors.count) site(s)") {
                        ForEach(globalSearch.sitesWithErrors) { result in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(result.source.name)
                                Text(result.error ?? "")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    /// "Searching 12 of 40 sites, found on 3" while it runs, and a summary when done.
    @ViewBuilder
    private var searchStatus: some View {
        let found = globalSearch.sitesWithResults.count
        Section {
            if globalSearch.isSearching {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Searched \(globalSearch.searched) of \(globalSearch.total) sites")
                        Spacer()
                        Button("Stop") { globalSearch.cancel() }
                            .buttonStyle(.borderless)
                    }
                    ProgressView(value: Double(globalSearch.searched), total: Double(max(globalSearch.total, 1)))
                    Text(found == 0 ? "Results show up here as each site answers." : "Found on \(found) site(s) so far")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if globalSearch.total == 0 {
                Text("No sites to search. Turn some on with Find and add sites, or include sites that are turned off.")
                    .foregroundStyle(.secondary)
            } else if found == 0 {
                Text("No site has \u{201C}\(submittedQuery)\u{201D}. Try fewer or different words, or include sites that are turned off.")
                    .foregroundStyle(.secondary)
            } else {
                Label("Found on \(found) of \(globalSearch.searched) sites", systemImage: "checkmark.circle")
            }
        }
    }

    private var searchFooter: String {
        let count = searchSources.count
        let place = language == "all" ? "" : " in " + Self.languageName(language)
        if searchAllSites {
            return "Searching all \(count) sites\(place), including ones you haven't turned on. Tap Turn on next to a site to add it to your sites."
        }
        return "Searching \(count) turned-on sites\(place)."
    }
}

/// A site's name and result count above its results. Sites that aren't turned on get a
/// "Turn on" button so a site found by searching can be added straight away.
private struct SiteResultsHeader: View {
    let result: GlobalSearchViewModel.SourceResult
    @EnvironmentObject private var registry: SourceRegistry

    var body: some View {
        let isOn = registry.isEnabled(result.source.id)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(result.source.name)
                Text(isOn
                     ? (result.items.count == 1 ? "1 result" : "\(result.items.count) results")
                     : "\(result.items.count) result(s) · not turned on yet")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isOn {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Turned on")
            } else {
                Button {
                    registry.setEnabled(true, sourceID: result.source.id)
                } label: {
                    Label("Turn on", systemImage: "plus.circle.fill")
                        .font(.caption.bold())
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .accessibilityLabel("Turn on \(result.source.name)")
            }
        }
        .textCase(nil)
    }
}

private struct TitleMatchRow: View {
    let match: GlobalSearchViewModel.TitleMatch

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: match.coverURL)
                .frame(width: 44, height: 62)
            VStack(alignment: .leading, spacing: 3) {
                Text(match.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(match.hits.count == 1 ? "On 1 site" : "On \(match.hits.count) sites")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let best = match.best {
                    Text("Best: \(best.source.name)")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
    }
}

/// Every site a title was found on, to pick where to read it.
private struct TitleSourcesView: View {
    let match: GlobalSearchViewModel.TitleMatch
    @ObservedObject private var health = SourceHealthChecker.shared

    var body: some View {
        List {
            Section {
                ForEach(match.hits) { hit in
                    NavigationLink(value: hit.manga) {
                        HitRow(hit: hit, health: health.result(for: hit.source.id))
                    }
                }
            } footer: {
                Text("Sorted by the last site health check, then by how fast each site answered this search.")
            }
        }
        .navigationTitle(match.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct HitRow: View {
    let hit: GlobalSearchViewModel.TitleMatch.Hit
    let health: SiteHealthResult?
    @EnvironmentObject private var registry: SourceRegistry

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.source.name)
                if !registry.isEnabled(hit.source.id) {
                    Text("Not turned on yet")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Text(hit.manga.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            HealthDot(result: health)
            Text(String(format: "%.1f s", hit.seconds))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

struct SourceRoute: Hashable {
    let sourceID: String
}

struct SourceLabel: View {
    let source: MangaSource

    var body: some View {
        HStack(spacing: 12) {
            Text(String(source.name.prefix(1)))
                .font(.headline)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
            VStack(alignment: .leading, spacing: 2) {
                Text(source.name)
                Text(source.language == "multi" ? "Multilingual" : (Locale.current.localizedString(forLanguageCode: source.language) ?? source.language))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// One source's catalogue as a cover grid with sorting, search and endless scrolling.
struct SourceBrowseView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var contentSettings: ContentSettingsStore
    @StateObject private var viewModel: SearchViewModel
    @State private var searchText: String
    @State private var showFilters = false
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var hidden = HiddenTitles.shared

    /// Without what the reader hid. A search on the site shows everything it finds, and so do comics on the phone.
    private var shown: [Manga] {
        guard viewModel.query.isEmpty, viewModel.repository.source.id != LocalRepository.source.id else { return viewModel.results }
        return hidden.visible(viewModel.results, owned: Set(library.entries.map(\.id)))
    }

    init(repository: MangaRepository, saved: SavedSearch? = nil) {
        _viewModel = StateObject(wrappedValue: SearchViewModel(repository: repository, saved: saved))
        _searchText = State(initialValue: saved?.query ?? "")
    }

    private func open(_ search: SavedSearch) {
        let before = (viewModel.order, viewModel.filter)
        viewModel.fill(from: search)
        searchText = search.query
        // A new order or filter reloads by itself.
        if before == (viewModel.order, viewModel.filter) {
            Task { await viewModel.reload() }
        }
    }

    var body: some View {
        Group {
            if viewModel.isLoading && viewModel.results.isEmpty {
                ProgressView("Loading \(viewModel.repository.source.name)")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.errorMessage, viewModel.results.isEmpty {
                VStack {
                    StateMessage(title: "Could not load manga", message: error, actionTitle: "Try again") {
                        await viewModel.reload()
                    }
                    if let url = viewModel.verificationURL {
                        VerifyInBrowserButton(url: url) { await viewModel.reload() }
                            .padding(.bottom, 40)
                    }
                }
            } else if viewModel.hasLoaded && viewModel.results.isEmpty {
                StateMessage(title: "No manga found", message: "Try a different title, or check your content setting.", systemImage: "magnifyingglass")
            } else {
                let shown = self.shown
                let last = shown.last?.key
                ScrollView {
                    LazyVGrid(columns: GridLayout.columns(for: typeSize), spacing: 16) {
                        ForEach(shown, id: \.key) { manga in
                            NavigationLink(value: manga) {
                                BrowseCell(manga: manga)
                            }
                            .buttonStyle(.plain)
                            // Runs again when a new page brought only hidden titles.
                            .task(id: manga.key == last ? viewModel.results.count : 0) {
                                if manga.key == last { await viewModel.loadMore() }
                            }
                        }
                    }
                    .padding(.horizontal)
                    if shown.isEmpty {
                        StateMessage(title: "Everything here is hidden", message: "You chose to hide these titles in Settings › Sites and content › Hidden titles.",
                                     systemImage: "eye.slash", actionTitle: viewModel.canLoadMore ? "Load more" : nil) {
                            await viewModel.loadMore()
                        }
                    }
                    if viewModel.isLoadingMore {
                        ProgressView().padding()
                    }
                }
                .refreshable { await viewModel.reload() }
            }
        }
        .navigationTitle(viewModel.repository.source.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search \(viewModel.repository.source.name)")
        .onSubmit(of: .search) {
            viewModel.updateQuery(searchText)
            Task { await viewModel.search() }
        }
        .onChange(of: searchText) { _, value in
            if value.isEmpty && !viewModel.query.isEmpty {
                Task { await viewModel.browse() }
            }
        }
        .onChange(of: contentSettings.mode) { _, _ in
            Task { await viewModel.reload() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SavedSearchMenu(viewModel: viewModel, onOpen: open)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showFilters = true
                } label: {
                    Image(systemName: viewModel.filter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityLabel(viewModel.filter.isEmpty ? "Filter" : "Filter, \(viewModel.filter.count) active")
            }
            if viewModel.repository.sortOrders.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort", selection: $viewModel.order) {
                            ForEach(viewModel.repository.sortOrders) { Text($0.title).tag($0) }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("Sort order")
                }
            }
        }
        .onChange(of: viewModel.order) { _, _ in
            Task { await viewModel.reload() }
        }
        .onChange(of: viewModel.filter) { _, _ in
            Task { await viewModel.reload() }
        }
        .sheet(isPresented: $showFilters) {
            FilterSheet(viewModel: viewModel)
                .presentationDetents([.medium, .large])
        }
        .task {
            if !viewModel.hasLoaded { await viewModel.reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: LocalRepository.didDelete)) { _ in
            guard viewModel.repository.source.id == LocalRepository.source.id else { return }
            Task { await viewModel.reload() }
        }
    }
}

/// Android's filter sheet: genres and publication status for one site.
struct FilterSheet: View {
    @ObservedObject var viewModel: SearchViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = MangaFilter()
    @State private var tagSearch = ""

    var body: some View {
        NavigationStack {
            Group {
                if let options = viewModel.filterOptions {
                    if options.isEmpty {
                        StateMessage(title: "No filters", message: "\(viewModel.repository.source.name) doesn't offer genre or status filters yet. Sorting and search still work.", systemImage: "line.3.horizontal.decrease.circle")
                    } else {
                        form(options)
                    }
                } else if let error = viewModel.filterOptionsError {
                    StateMessage(title: "Could not load filters", message: error, actionTitle: "Try again") {
                        await viewModel.loadFilterOptions()
                    }
                } else {
                    ProgressView("Loading genres")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") { draft = MangaFilter() }
                        .disabled(draft.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        viewModel.filter = draft
                        dismiss()
                    }
                }
            }
        }
        .onAppear { draft = viewModel.filter }
        .task { await viewModel.loadFilterOptions() }
    }

    private func form(_ options: FilterOptions) -> some View {
        List {
            if !options.statuses.isEmpty {
                Section("Status") {
                    Picker("Status", selection: $draft.status) {
                        Text("Any").tag(MangaStatusFilter?.none)
                        ForEach(options.statuses) { Text($0.title).tag(MangaStatusFilter?.some($0)) }
                    }
                    .pickerStyle(.menu)
                }
            }
            if !options.tags.isEmpty {
                Section {
                    ForEach(options.tags.filter { tagSearch.isEmpty || $0.title.localizedCaseInsensitiveContains(tagSearch) }) { tag in
                        Button {
                            toggle(tag, multiple: options.allowsMultipleTags)
                        } label: {
                            HStack {
                                Text(tag.title).foregroundStyle(.primary)
                                Spacer()
                                if draft.tags.contains(tag.key) {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                } header: {
                    Text(options.allowsMultipleTags ? "Genres" : "Genre (pick one)")
                } footer: {
                    if !draft.tags.isEmpty {
                        Text("\(draft.tags.count) selected")
                    }
                }
            }
        }
        .searchable(text: $tagSearch, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a genre")
    }

    private func toggle(_ tag: FilterTag, multiple: Bool) {
        if draft.tags.contains(tag.key) {
            draft.tags.remove(tag.key)
        } else {
            if !multiple { draft.tags.removeAll() }
            draft.tags.insert(tag.key)
        }
    }
}
