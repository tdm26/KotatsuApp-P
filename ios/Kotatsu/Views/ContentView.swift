import SwiftUI

struct ContentView: View {
    let repository: MangaRepository
    @ObservedObject var progressStore: ReadingProgressStore
    @ObservedObject var contentSettings: ContentSettingsStore

    var body: some View {
        TabView {
            SearchView(repository: repository, progressStore: progressStore, contentSettings: contentSettings)
                .tabItem { Label("Browse", systemImage: "books.vertical") }
            HistoryView(repository: repository, progressStore: progressStore)
                .tabItem { Label("History", systemImage: "clock") }
            SettingsView(contentSettings: contentSettings, source: repository.source)
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(.indigo)
    }
}

struct SearchView: View {
    let repository: MangaRepository
    @ObservedObject var progressStore: ReadingProgressStore
    @ObservedObject var contentSettings: ContentSettingsStore
    @StateObject private var viewModel: SearchViewModel
    @State private var searchText = ""

    init(repository: MangaRepository, progressStore: ReadingProgressStore, contentSettings: ContentSettingsStore) {
        self.repository = repository
        self.progressStore = progressStore
        self.contentSettings = contentSettings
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
            .onChange(of: contentSettings.mode) { _, _ in
                guard viewModel.hasLoaded else { return }
                Task { await viewModel.browse() }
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
                MangaDetailsView(manga: manga, repository: repository, progressStore: progressStore)
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var contentSettings: ContentSettingsStore
    let source: MangaSource

    var body: some View {
        NavigationStack {
            Form {
                Section("Content") {
                    Picker("Show", selection: $contentSettings.mode) {
                        ForEach(ContentFilterMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)

                    Text(contentSettings.mode.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Sources") {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(source.name)
                            Text(source.coverage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }

                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Other Android sources")
                            Text("Requires a native iPhone provider")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Text("The Android parser catalog is Kotlin/JVM code and cannot be loaded by this iPhone app. Sources are added only after a native provider supports the complete browse, details, chapter and page flow.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
    }
}

struct MangaDetailsView: View {
    let manga: Manga
    let repository: MangaRepository
    @ObservedObject var progressStore: ReadingProgressStore
    @StateObject private var viewModel: MangaDetailsViewModel
    @State private var savedProgress: ReadingProgress?

    init(manga: Manga, repository: MangaRepository, progressStore: ReadingProgressStore) {
        self.manga = manga
        self.repository = repository
        self.progressStore = progressStore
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
                    if let savedProgress,
                       let chapter = details.chapters.first(where: { $0.id == savedProgress.chapterID }) {
                        Section("Continue reading") {
                            NavigationLink(value: chapter) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(chapter.title)
                                    Text("Page \(savedProgress.pageIndex + 1) of \(max(savedProgress.pageCount, 1))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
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
                    ReaderView(manga: details.manga, chapter: chapter, repository: repository, progressStore: progressStore)
                }
            }
        }
        .navigationTitle(manga.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.load()
            savedProgress = progressStore.progress(for: manga.id)
        }
    }
}

struct ReaderView: View {
    let manga: Manga
    let chapter: Chapter
    @StateObject private var viewModel: ReaderViewModel

    init(manga: Manga, chapter: Chapter, repository: MangaRepository, progressStore: ReadingProgressStore) {
        self.manga = manga
        self.chapter = chapter
        _viewModel = StateObject(wrappedValue: ReaderViewModel(manga: manga, chapter: chapter, repository: repository, progressStore: progressStore))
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
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(viewModel.pages) { page in
                                PageImageView(page: page)
                                .id(page.index)
                                .onAppear { viewModel.recordPage(page.index) }
                            }
                        }
                    }
                    .task {
                        await viewModel.load()
                        await Task.yield()
                        if viewModel.restoredPageIndex > 0 {
                            proxy.scrollTo(viewModel.restoredPageIndex, anchor: .top)
                        }
                        viewModel.finishRestoringPosition()
                    }
                }
                .background(Color.black)
            }
        }
        .navigationTitle(chapter.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HistoryView: View {
    let repository: MangaRepository
    @ObservedObject var progressStore: ReadingProgressStore

    var body: some View {
        NavigationStack {
            Group {
                if progressStore.entries.isEmpty {
                    ContentUnavailableView(
                        "No reading history",
                        systemImage: "clock",
                        description: Text("Open a chapter to start tracking your reading progress.")
                    )
                } else {
                    List {
                        ForEach(progressStore.entries) { progress in
                            NavigationLink {
                                ReaderView(
                                    manga: progress.manga,
                                    chapter: progress.chapter,
                                    repository: repository,
                                    progressStore: progressStore
                                )
                            } label: {
                                HistoryRow(progress: progress)
                            }
                        }
                        .onDelete { offsets in
                            offsets.map { progressStore.entries[$0].mangaID }.forEach(progressStore.remove)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("History")
            .toolbar {
                if !progressStore.entries.isEmpty {
                    EditButton()
                }
            }
        }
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
                Text("MangaDex | \(manga.contentRating.displayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct HistoryRow: View {
    let progress: ReadingProgress

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: progress.mangaCoverURL)
                .frame(width: 52, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(progress.mangaTitle)
                    .font(.headline)
                Text(progress.chapterTitle)
                    .font(.subheadline)
                Text("Page \(progress.pageIndex + 1) of \(max(progress.pageCount, 1))")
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
                Label("MangaDex | \(manga.contentRating.displayName) content", systemImage: "checkmark.shield")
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

private struct PageImageView: View {
    let page: Page
    @State private var retryToken = 0

    var body: some View {
        AsyncImage(url: page.url) { phase in
            switch phase {
            case .empty:
                ProgressView("Loading page \(page.index + 1)")
                    .frame(maxWidth: .infinity, minHeight: 240)
            case let .success(image):
                image
                    .resizable()
                    .scaledToFit()
            case let .failure(error):
                VStack(spacing: 8) {
                    Label("Page unavailable", systemImage: "photo.badge.exclamationmark")
                        .font(.headline)
                    Text("Page \(page.index + 1) could not be loaded.")
                        .font(.subheadline)
                    Button("Try again") {
                        retryToken += 1
                    }
                    .buttonStyle(.bordered)
                    Text(error.localizedDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 240)
                .padding()
            @unknown default:
                EmptyView()
            }
        }
        .id(retryToken)
        .accessibilityLabel("Page \(page.index + 1)")
    }
}

private struct EmptySearchState: View {
    let browse: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Start reading", systemImage: "books.vertical")
        } description: {
            Text("Search MangaDex or browse its latest results.")
        } actions: {
            Button("Browse manga") { Task { await browse() } }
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
