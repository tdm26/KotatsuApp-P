import SwiftUI

struct MangaDetailsView: View {
    let manga: Manga
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var bookmarks: BookmarksStore
    @State private var showTracking = false
    @StateObject private var viewModel: MangaDetailsViewModel
    @State private var readerRoute: ReaderRoute?
    @State private var editingNote: PageBookmark?
    @State private var duplicateOf: FavouriteEntry?
    @State private var noteText = ""
    @State private var showCategories = false
    @State private var newestFirst = true
    @State private var showFullDescription = false

    init(manga: Manga) {
        self.manga = manga
        _viewModel = StateObject(wrappedValue: MangaDetailsViewModel(
            mangaID: manga.id,
            repository: SourceRegistry.shared.repository(for: manga.sourceID)
        ))
    }

    /// Online chapters, or the downloaded ones when offline.
    private var chapters: [Chapter] {
        if let details = viewModel.details { return details.chapters }
        return downloads.downloadedChapters(mangaKey: manga.key).map(\.chapter)
    }

    private var displayManga: Manga { viewModel.details?.manga ?? manga }

    private var savedProgress: ReadingProgress? { progressStore.progress(for: manga.key) }

    var body: some View {
        List {
            Section {
                header
                actionButtons
            }
            if viewModel.details == nil, let error = viewModel.errorMessage {
                Section {
                    Label(error, systemImage: "wifi.exclamationmark")
                        .foregroundStyle(.secondary)
                    if !chapters.isEmpty {
                        Text("Showing your downloaded chapters.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("Try again") { Task { await viewModel.load() } }
                    if let url = viewModel.verificationURL {
                        VerifyInBrowserButton(url: url) { await viewModel.load() }
                    }
                }
            }
            if viewModel.isLoading && chapters.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("Loading chapters")
                        Spacer()
                    }
                }
            }
            let saved = bookmarks.bookmarks(for: manga.key)
            if !saved.isEmpty {
                Section("Bookmarks") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) {
                            ForEach(saved) { bookmark in
                                bookmarkCell(bookmark)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            if !chapters.isEmpty {
                Section {
                    ForEach(newestFirst ? Array(chapters.reversed()) : chapters) { chapter in
                        chapterRow(chapter)
                    }
                } header: {
                    HStack {
                        Text("\(chapters.count) chapters")
                        Spacer()
                        Button {
                            newestFirst.toggle()
                        } label: {
                            Label(newestFirst ? "Newest first" : "Oldest first", systemImage: "arrow.up.arrow.down")
                                .font(.caption)
                        }
                    }
                }
            } else if viewModel.details != nil {
                Section {
                    Text("No chapters are available in your language yet.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(displayManga.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .refreshable { await viewModel.load() }
        .task {
            if viewModel.details == nil { await viewModel.load() }
        }
        .onChange(of: viewModel.details) { _, details in
            guard let details else { return }
            if library.isFavourite(details.manga) {
                library.markSeen(mangaKey: manga.key, chapters: details.chapters)
            }
        }
        .sheet(isPresented: $showCategories) {
            CategoryPickerSheet(manga: displayManga, chapters: chapters)
        }
        .sheet(isPresented: $showTracking) {
            TrackingHubSheet(manga: displayManga, readChapters: highestReadChapter)
        }
        .readerPresenter($readerRoute)
        .alert("Already in your library?", isPresented: Binding(get: { duplicateOf != nil }, set: { if !$0 { duplicateOf = nil } })) {
            Button("Add anyway") {
                library.add(displayManga, chapters: chapters)
                duplicateOf = nil
            }
            if let duplicateOf {
                Button("Replace the other copy") {
                    library.replace(oldKey: duplicateOf.id, with: displayManga, chapters: chapters)
                    self.duplicateOf = nil
                }
            }
            Button("Cancel", role: .cancel) { duplicateOf = nil }
        } message: {
            Text(duplicateOf.map { "You already follow \"\($0.manga.title)\" on \(registry.sourceName($0.manga.sourceID)). Replacing moves it to this site and keeps its categories." } ?? "")
        }
        .alert("Bookmark note", isPresented: Binding(get: { editingNote != nil }, set: { if !$0 { editingNote = nil } })) {
            TextField("Note", text: $noteText, axis: .vertical)
            Button("Save") {
                if let editingNote {
                    bookmarks.setNote(noteText, mangaKey: editingNote.manga.key, chapterID: editingNote.chapter.id, pageIndex: editingNote.pageIndex)
                }
                editingNote = nil
            }
            Button("Cancel", role: .cancel) { editingNote = nil }
        }
    }

    // MARK: Bookmarks

    private func bookmarkCell(_ bookmark: PageBookmark) -> some View {
        Button {
            readerRoute = ReaderRoute(manga: displayManga, chapter: bookmark.chapter, chapters: chapters.isEmpty ? nil : chapters, startPage: bookmark.pageIndex)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if let url = bookmark.imageURL {
                        RemoteImage(url: url, headers: refererHeaders)
                    } else {
                        Rectangle().fill(Color.secondary.opacity(0.2))
                            .overlay(Image(systemName: "bookmark.fill").foregroundStyle(.secondary))
                    }
                }
                .frame(width: 84, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                Text(bookmark.chapter.displayTitle).font(.caption2).lineLimit(1)
                Text("Page \(bookmark.pageIndex + 1)").font(.caption2).foregroundStyle(.secondary)
                if let note = bookmark.note {
                    Text(note).font(.caption2).italic().lineLimit(2)
                }
            }
            .frame(width: 84)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Bookmark, \(bookmark.chapter.displayTitle), page \(bookmark.pageIndex + 1)\(bookmark.note.map { ", note: \($0)" } ?? "")")
        .contextMenu {
            Button {
                noteText = bookmark.note ?? ""
                editingNote = bookmark
            } label: {
                Label(bookmark.note == nil ? "Add note" : "Edit note", systemImage: "note.text")
            }
            Button(role: .destructive) {
                bookmarks.remove(bookmark)
            } label: {
                Label("Remove bookmark", systemImage: "trash")
            }
        }
    }

    /// Most sites want their own address as Referer for page images.
    private var refererHeaders: [String: String] {
        guard let web = displayManga.webURL, let scheme = web.scheme, let host = web.host else { return [:] }
        return ["Referer": "\(scheme)://\(host)/"]
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                CoverImage(url: displayManga.coverURL, cornerRadius: 8)
                    .frame(width: 112, height: 158)
                VStack(alignment: .leading, spacing: 6) {
                    Text(displayManga.title).font(.title3.bold())
                    if !displayManga.authors.isEmpty {
                        Text(displayManga.authors.joined(separator: ", "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Label(registry.sourceName(manga.sourceID), systemImage: "globe")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        if let status = displayManga.status {
                            Text(status)
                        }
                        Text(displayManga.contentRating.displayName)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            if !displayManga.description.isEmpty {
                Text(displayManga.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(showFullDescription ? nil : 4)
                    .onTapGesture { showFullDescription.toggle() }
            }
            if !displayManga.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(displayManga.tags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        }
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var actionButtons: some View {
        HStack(spacing: 12) {
            Button {
                if let route = continueRoute { readerRoute = route }
            } label: {
                Label(continueTitle, systemImage: "book.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(continueRoute == nil)

            Button {
                if library.isFavourite(displayManga) {
                    showCategories = true
                } else if let duplicate = library.duplicates(of: displayManga).first {
                    duplicateOf = duplicate
                } else {
                    library.add(displayManga, chapters: chapters)
                }
            } label: {
                Image(systemName: library.isFavourite(displayManga) ? "heart.fill" : "heart")
                    .frame(width: 28)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(library.isFavourite(displayManga) ? "Edit library categories" : "Add to library")
        }
        .buttonBorderless()
    }

    private var continueRoute: ReaderRoute? {
        if let savedProgress, let chapter = chapters.first(where: { $0.id == savedProgress.chapterID }) {
            return ReaderRoute(manga: displayManga, chapter: chapter, chapters: chapters)
        }
        guard let first = chapters.first else { return nil }
        return ReaderRoute(manga: displayManga, chapter: first, chapters: chapters)
    }

    private var continueTitle: String {
        if let savedProgress, chapters.contains(where: { $0.id == savedProgress.chapterID }) {
            return "Continue"
        }
        return "Start reading"
    }

    // MARK: Chapters

    @ViewBuilder
    private func chapterRow(_ chapter: Chapter) -> some View {
        let isRead = progressStore.isRead(chapterID: chapter.id, mangaKey: manga.key)
        let isCurrent = savedProgress?.chapterID == chapter.id
        let isDownloaded = downloads.isDownloaded(mangaKey: manga.key, chapterID: chapter.id)
        let job = downloads.job(mangaKey: manga.key, chapterID: chapter.id)

        Button {
            readerRoute = ReaderRoute(manga: displayManga, chapter: chapter, chapters: chapters)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(chapter.displayTitle)
                        .foregroundStyle(isRead ? .secondary : .primary)
                        .fontWeight(isCurrent ? .semibold : .regular)
                    HStack(spacing: 8) {
                        if let volume = chapter.volumeNumber { Text("Vol. \(volume)") }
                        if let date = chapter.publishedAt { Text(date, style: .date) }
                        if let group = chapter.scanlator { Text(group).lineLimit(1) }
                        if isCurrent, let savedProgress {
                            Text("Page \(savedProgress.pageIndex + 1)/\(max(savedProgress.pageCount, 1))")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                downloadIndicator(isDownloaded: isDownloaded, job: job)
            }
        }
        .tint(.primary)
        .swipeActions(edge: .trailing) {
            if isDownloaded {
                Button(role: .destructive) {
                    downloads.delete(mangaKey: manga.key, chapterID: chapter.id)
                } label: {
                    Label("Delete download", systemImage: "trash")
                }
            } else if job == nil {
                Button {
                    downloads.enqueue(manga: displayManga, chapters: [chapter])
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
                .tint(.accentColor)
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                progressStore.setRead(!isRead, chapterIDs: [chapter.id], mangaKey: manga.key)
            } label: {
                Label(isRead ? "Mark unread" : "Mark read", systemImage: isRead ? "eye.slash" : "eye")
            }
            .tint(.indigo)
        }
        .contextMenu {
            Button {
                progressStore.setRead(!isRead, chapterIDs: [chapter.id], mangaKey: manga.key)
            } label: {
                Label(isRead ? "Mark as unread" : "Mark as read", systemImage: "eye")
            }
            if let index = chapters.firstIndex(of: chapter) {
                Button {
                    progressStore.setRead(true, chapterIDs: chapters[...index].map(\.id), mangaKey: manga.key)
                } label: {
                    Label("Mark previous as read", systemImage: "checkmark.circle")
                }
                Button {
                    downloads.enqueue(manga: displayManga, chapters: Array(chapters[index...]))
                } label: {
                    Label("Download from here", systemImage: "arrow.down.to.line")
                }
            }
        }
    }

    @ViewBuilder
    private func downloadIndicator(isDownloaded: Bool, job: DownloadJob?) -> some View {
        if isDownloaded {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel("Downloaded")
        } else if let job {
            switch job.state {
            case .queued:
                Image(systemName: "clock").foregroundStyle(.secondary)
            case let .running(done, total):
                if total > 0 {
                    ProgressView(value: Double(done), total: Double(total))
                        .progressViewStyle(.circular)
                        .frame(width: 22, height: 22)
                } else {
                    ProgressView().frame(width: 22, height: 22)
                }
            case .failed:
                Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink {
                AlternativesView(manga: displayManga)
            } label: {
                Label("Find on other sites", systemImage: "magnifyingglass.circle")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Section("Download") {
                    Button {
                        let unread = chapters.filter { !progressStore.isRead(chapterID: $0.id, mangaKey: manga.key) }
                        downloads.enqueue(manga: displayManga, chapters: unread)
                    } label: {
                        Label("Download unread chapters", systemImage: "arrow.down.circle")
                    }
                    Button {
                        downloads.enqueue(manga: displayManga, chapters: Array(nextChapters(5)))
                    } label: {
                        Label("Download next 5", systemImage: "5.circle")
                    }
                    Button {
                        downloads.enqueue(manga: displayManga, chapters: chapters)
                    } label: {
                        Label("Download all", systemImage: "square.and.arrow.down.on.square")
                    }
                }
                Section {
                    Button {
                        showTracking = true
                    } label: {
                        Label("Tracking (AniList, MAL, Kitsu)", systemImage: "chart.line.uptrend.xyaxis")
                    }
                    Button {
                        progressStore.setRead(true, chapterIDs: chapters.map(\.id), mangaKey: manga.key)
                    } label: {
                        Label("Mark all as read", systemImage: "checkmark.circle")
                    }
                    if let url = displayManga.webURL {
                        Link(destination: url) {
                            Label("Open in browser", systemImage: "safari")
                        }
                        ShareLink(item: url) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .disabled(chapters.isEmpty)
        }
    }

    /// The highest chapter number read here, sent to AniList when linking.
    private var highestReadChapter: Int {
        chapters
            .filter { progressStore.isRead(chapterID: $0.id, mangaKey: manga.key) }
            .compactMap(Tracker.chapterProgress)
            .max() ?? 0
    }

    private func nextChapters(_ count: Int) -> ArraySlice<Chapter> {
        let startIndex: Int
        if let savedProgress, let index = chapters.firstIndex(where: { $0.id == savedProgress.chapterID }) {
            startIndex = index
        } else {
            startIndex = chapters.firstIndex { !progressStore.isRead(chapterID: $0.id, mangaKey: manga.key) } ?? 0
        }
        return chapters[startIndex..<min(chapters.count, startIndex + count)]
    }
}

private extension View {
    /// Lets two buttons in one List row be tapped separately.
    func buttonBorderless() -> some View {
        self.buttonStyle(.borderless)
    }
}

/// Choose which library categories a manga belongs to (Android's "Add to favourites" dialog).
struct CategoryPickerSheet: View {
    let manga: Manga
    let chapters: [Chapter]
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<UUID> = []
    @State private var newCategory = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Categories") {
                    ForEach(library.categories) { category in
                        Button {
                            if selection.contains(category.id) { selection.remove(category.id) } else { selection.insert(category.id) }
                        } label: {
                            HStack {
                                Text(category.title).foregroundStyle(.primary)
                                Spacer()
                                if selection.contains(category.id) {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }
                Section {
                    HStack {
                        TextField("New category", text: $newCategory)
                        Button("Add") {
                            let category = library.createCategory(title: newCategory)
                            selection.insert(category.id)
                            newCategory = ""
                        }
                        .disabled(newCategory.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if library.isFavourite(manga) {
                    Section {
                        Button("Remove from library", role: .destructive) {
                            library.remove(mangaKey: manga.key)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Add to library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if library.isFavourite(manga) {
                            library.setCategories(selection, for: manga.key)
                        } else if !selection.isEmpty {
                            library.add(manga, to: selection, chapters: chapters)
                        }
                        dismiss()
                    }
                }
            }
            .onAppear {
                selection = library.entry(for: manga.key)?.categoryIDs ?? Set(library.categories.prefix(1).map(\.id))
            }
        }
        .presentationDetents([.medium, .large])
    }
}
