import SwiftUI

struct ContentView: View {
    let repository: MangaRepository

    var body: some View {
        TabView {
            SearchView(repository: repository)
                .tabItem { Label("Browse", systemImage: "books.vertical") }
        }
        .tint(.indigo)
    }
}

struct SearchView: View {
    let repository: MangaRepository
    @StateObject private var viewModel: SearchViewModel
    @State private var searchText = ""

    init(repository: MangaRepository) {
        self.repository = repository
        _viewModel = StateObject(wrappedValue: SearchViewModel(repository: repository))
    }

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading {
                    ProgressView("Loading MangaDex")
                } else if let errorMessage = viewModel.errorMessage {
                    StateMessage(title: "Could not load manga", message: errorMessage, actionTitle: "Try again") {
                        await viewModel.search()
                    }
                } else if viewModel.hasLoaded && viewModel.results.isEmpty {
                    StateMessage(title: "No manga found", message: "Try a different title or browse the latest safe results.", actionTitle: "Browse") {
                        await viewModel.browse()
                    }
                } else if viewModel.results.isEmpty {
                    EmptySearchState {
                        await viewModel.browse()
                    }
                } else {
                    List(viewModel.results) { manga in
                        NavigationLink(value: manga) {
                            MangaRow(manga: manga)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Kotatsu")
            .searchable(text: $searchText, prompt: "Search MangaDex")
            .onSubmit(of: .search) {
                viewModel.updateQuery(searchText)
                Task { await viewModel.search() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        viewModel.updateQuery(searchText)
                        Task { await viewModel.browse() }
                    } label: {
                        Label("Browse", systemImage: "sparkles")
                    }
                    .accessibilityLabel("Browse safe manga")
                }
            }
            .navigationDestination(for: Manga.self) { manga in
                MangaDetailsView(manga: manga, repository: repository)
            }
        }
    }
}

struct MangaDetailsView: View {
    let manga: Manga
    let repository: MangaRepository
    @StateObject private var viewModel: MangaDetailsViewModel

    init(manga: Manga, repository: MangaRepository) {
        self.manga = manga
        self.repository = repository
        _viewModel = StateObject(wrappedValue: MangaDetailsViewModel(mangaID: manga.id, repository: repository))
    }

    var body: some View {
        Group {
            if viewModel.isLoading {
                ProgressView("Loading chapters")
            } else if let errorMessage = viewModel.errorMessage {
                StateMessage(title: "Could not load chapters", message: errorMessage, actionTitle: "Try again") {
                    await viewModel.load()
                }
            } else if let details = viewModel.details {
                List {
                    Section {
                        MangaHeader(manga: details.manga)
                    }
                    Section("Chapters") {
                        if details.chapters.isEmpty {
                            Text("No English chapters are available yet.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(details.chapters) { chapter in
                                NavigationLink(value: chapter) {
                                    ChapterRow(chapter: chapter)
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .navigationDestination(for: Chapter.self) { chapter in
                    ReaderView(chapter: chapter, repository: repository)
                }
            }
        }
        .navigationTitle(manga.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.load() }
    }
}

struct ReaderView: View {
    let chapter: Chapter
    @StateObject private var viewModel: ReaderViewModel

    init(chapter: Chapter, repository: MangaRepository) {
        self.chapter = chapter
        _viewModel = StateObject(wrappedValue: ReaderViewModel(chapter: chapter, repository: repository))
    }

    var body: some View {
        Group {
            if viewModel.isLoading {
                ProgressView("Loading pages")
            } else if let errorMessage = viewModel.errorMessage {
                StateMessage(title: "Could not open chapter", message: errorMessage, actionTitle: "Try again") {
                    await viewModel.load()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(viewModel.pages) { page in
                            AsyncImage(url: page.url) { phase in
                                switch phase {
                                case .empty:
                                    ProgressView()
                                        .frame(maxWidth: .infinity, minHeight: 240)
                                case let .success(image):
                                    image.resizable().scaledToFit()
                                case .failure:
                                    StateMessage(title: "Page unavailable", message: "Page \(page.index + 1) could not be loaded.", actionTitle: nil, action: nil)
                                @unknown default:
                                    EmptyView()
                                }
                            }
                            .accessibilityLabel("Page \(page.index + 1)")
                        }
                    }
                }
                .background(Color.black)
            }
        }
        .navigationTitle(chapter.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.load() }
    }
}

private struct MangaRow: View {
    let manga: Manga

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: manga.coverURL)
                .frame(width: 60, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(manga.title).font(.headline)
                Text("MangaDex · Safe")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct MangaHeader: View {
    let manga: Manga

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CoverImage(url: manga.coverURL)
                .frame(width: 112, height: 158)
            VStack(alignment: .leading, spacing: 8) {
                Text(manga.title).font(.title3.bold())
                Label("MangaDex · Safe content", systemImage: "checkmark.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(manga.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(7)
            }
        }
        .padding(.vertical, 8)
    }
}

private struct ChapterRow: View {
    let chapter: Chapter

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(chapter.title)
            HStack(spacing: 8) {
                if let chapterNumber = chapter.chapterNumber { Text("Ch. \(chapterNumber)") }
                if let volumeNumber = chapter.volumeNumber { Text("Vol. \(volumeNumber)") }
                if let date = chapter.publishedAt { Text(date, style: .date) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}

private struct CoverImage: View {
    let url: URL?

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case let .success(image): image.resizable().scaledToFill()
            default: Color.secondary.opacity(0.15)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

private struct EmptySearchState: View {
    let browse: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Start reading", systemImage: "books.vertical")
        } description: {
            Text("Search MangaDex or browse its latest safe manga.")
        } actions: {
            Button("Browse safe manga") { Task { await browse() } }
                .buttonStyle(.borderedProminent)
        }
    }
}

private struct StateMessage: View {
    let title: String
    let message: String
    let actionTitle: String?
    let action: (() async -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle) { Task { await action() } }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
