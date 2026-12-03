import SwiftUI

/// Android's Explore screen: the list of enabled sources plus a search across all of them.
struct ExploreView: View {
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var contentSettings: ContentSettingsStore
    @StateObject private var globalSearch = GlobalSearchViewModel()
    @State private var query = ""
    @State private var submittedQuery = ""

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
                        ForEach(registry.enabled, id: \.source.id) { repository in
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
                Task { await globalSearch.search(query, in: registry.enabled) }
            }
            .onChange(of: query) { _, value in
                if value.isEmpty { submittedQuery = "" }
            }
            .onChange(of: contentSettings.mode) { _, _ in
                guard !submittedQuery.isEmpty else { return }
                Task { await globalSearch.search(submittedQuery, in: registry.enabled) }
            }
            .navigationDestination(for: SourceRoute.self) { route in
                if let repository = registry.repository(for: route.sourceID) {
                    SourceBrowseView(repository: repository)
                }
            }
            .navigationDestination(for: Manga.self) { MangaDetailsView(manga: $0) }
        }
    }

    @ViewBuilder
    private var globalResults: some View {
        if globalSearch.isSearching && globalSearch.results.isEmpty {
            HStack {
                Spacer()
                ProgressView("Searching \(registry.enabled.count) sources")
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
    @EnvironmentObject private var contentSettings: ContentSettingsStore
    @StateObject private var viewModel: SearchViewModel
    @State private var searchText = ""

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
                    LazyVGrid(columns: GridLayout.columns, spacing: 16) {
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
        .task {
            if !viewModel.hasLoaded { await viewModel.reload() }
        }
    }
}
