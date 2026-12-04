import SwiftUI

/// Android's Explore screen: the list of enabled sources plus a search across all of them.
struct ExploreView: View {
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var contentSettings: ContentSettingsStore
    @StateObject private var globalSearch = GlobalSearchViewModel()
    @State private var query = ""
    @State private var submittedQuery = ""
    @State private var showImporter = false
    @State private var importMessage: String?
    /// Language shown in Explore and used by the search across sources ("all" for every language).
    @AppStorage("kotatsu.explore.language.v1") private var language = "all"

    /// Enabled sources in the chosen language (multilingual sites always count).
    private var sourcesInLanguage: [MangaRepository] {
        registry.enabled.filter { repository in
            repository.source.id != LocalRepository.source.id
                && (language == "all" || repository.source.language == language || repository.source.language == "multi")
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
        NavigationStack {
            List {
                if !submittedQuery.isEmpty {
                    globalResults
                } else {
                    Section {
                        NavigationLink {
                            SourcesSettingsView()
                        } label: {
                            Label("Find and add sites (\(registry.repositories.count))", systemImage: "plus.magnifyingglass")
                        }
                    }
                    Section {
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
                            showImporter = true
                        } label: {
                            Label("Open a CBZ, ZIP or PDF file", systemImage: "doc.badge.plus")
                        }
                    } footer: {
                        Text("Comic archives you open here, or put in the Kotatsu › Local folder in the Files app.")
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
                                SourceLabel(source: repository.source)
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
            .searchable(text: $query, prompt: "Search all sources")
            .onSubmit(of: .search) {
                submittedQuery = query
                Task { await globalSearch.search(query, in: sourcesInLanguage) }
            }
            .onChange(of: language) { _, _ in
                guard !submittedQuery.isEmpty else { return }
                Task { await globalSearch.search(submittedQuery, in: sourcesInLanguage) }
            }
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
                if value.isEmpty { submittedQuery = "" }
            }
            .onChange(of: contentSettings.mode) { _, _ in
                guard !submittedQuery.isEmpty else { return }
                Task { await globalSearch.search(submittedQuery, in: sourcesInLanguage) }
            }
            .navigationDestination(for: SourceRoute.self) { route in
                if let repository = registry.repository(for: route.sourceID) {
                    SourceBrowseView(repository: repository)
                }
            }
            .navigationDestination(for: Manga.self) { MangaDetailsView(manga: $0) }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: LocalRepository.importTypes, allowsMultipleSelection: true) { result in
                importMessage = LocalImport.handle(result)
            }
            .alert("Import", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importMessage ?? "")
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
        } footer: {
            Text("Searching \(sourcesInLanguage.count) sites\(language == "all" ? "" : " in " + Self.languageName(language)).")
        }
        if globalSearch.isSearching && globalSearch.results.isEmpty {
            HStack {
                Spacer()
                ProgressView("Searching \(sourcesInLanguage.count) sources")
                Spacer()
            }
        }
        ForEach(globalSearch.results) { result in
            Section(result.source.name) {
                if let error = result.error {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                } else if result.items.isEmpty {
                    Text("No results").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(result.items, id: \.key) { manga in
                                NavigationLink(value: manga) {
                                    MangaGridCell(manga: manga)
                                        .frame(width: 104)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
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
    @State private var searchText = ""
    @State private var showFilters = false

    init(repository: MangaRepository) {
        _viewModel = StateObject(wrappedValue: SearchViewModel(repository: repository))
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
                ScrollView {
                    LazyVGrid(columns: GridLayout.columns(for: typeSize), spacing: 16) {
                        ForEach(viewModel.results, id: \.key) { manga in
                            NavigationLink(value: manga) {
                                MangaGridCell(manga: manga)
                            }
                            .buttonStyle(.plain)
                            .task { await viewModel.loadMoreIfNeeded(current: manga) }
                        }
                    }
                    .padding(.horizontal)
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
