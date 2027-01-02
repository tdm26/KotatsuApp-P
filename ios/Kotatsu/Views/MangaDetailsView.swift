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
    @State private var showGroups = false
    @ObservedObject private var groups = HiddenGroups.shared
    @State private var listing: ChapterListing
    @ObservedObject private var notes = NotesStore.shared
    @EnvironmentObject private var readerSettings: ReaderSettingsStore
    @State private var showNote = false
    @Environment(\.openScreen) private var openScreen
    @State private var showExport = false
    @State private var confirmsDelete = false
    @Environment(\.dismiss) private var dismiss
    @State private var showLooks = false
    @State private var showLookBack = false
    @State private var readsAfterLookBack = false
    @State private var showPageSearch = false
    @State private var foundPage: ReaderRoute?
    @ObservedObject private var looks = PersonalLooks.shared
    @ObservedObject private var fills = ChapterFills.shared
    @State private var chapterQuery = ""
    /// Volumes whose chapters are folded away.
    @State private var folded = Set<String>()
    /// Set while chapters are being picked.
    @State private var choice: ChapterChoice?

    init(manga: Manga) {
        self.manga = manga
        _listing = State(initialValue: .saved(for: manga.key))
        _viewModel = StateObject(wrappedValue: MangaDetailsViewModel(
            mangaID: manga.id,
            repository: SourceRegistry.shared.filledRepository(for: manga.sourceID)
        ))
    }

    /// Online chapters, or the downloaded ones when offline.
    private var hiddenGroupCount: Int { groups.hidden(for: manga.key).count }

    private var chapters: [Chapter] {
        if let details = viewModel.details { return details.chapters }
        return downloads.downloadedChapters(mangaKey: manga.key).map(\.chapter)
    }

    /// The chapters to list, after the filter and search.
    private func visibleChapters() -> [Chapter] {
        var list = chapters
        // Without the filter on screen, nothing would say why chapters are missing.
        switch chapters.count > 10 ? listing.filter : .all {
        case .all: break
        case .unread: list = list.filter { !progressStore.isRead(chapterID: $0.id, mangaKey: manga.key) }
        case .downloaded: list = list.filter { downloads.isDownloaded(mangaKey: manga.key, chapterID: $0.id) }
        case .bookmarked:
            let marked = Set(bookmarks.bookmarks(for: manga.key).map(\.chapter.id))
            list = list.filter { marked.contains($0.id) }
        }
        if !chapterQuery.isEmpty { list = list.filter { ChapterFilter.matches($0, query: chapterQuery) } }
        return listing.newestFirst ? list.reversed() : list
    }

    private var displayManga: Manga { viewModel.details?.manga ?? manga }

    private var savedProgress: ReadingProgress? { progressStore.progress(for: manga.key) }

    var body: some View {
        ScrollViewReader { proxy in
            content(proxy)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let choice {
                let shown = visibleChapters().map(\.id)
                ChapterChoiceBar(chapters: chapters.filter { choice.ids.contains($0.id) }, manga: displayManga, hasAll: choice.hasAll(shown),
                                 toggleAll: { self.choice?.toggleAll(shown) }, done: { withAnimation { self.choice = nil } })
            }
        }
    }

    private func content(_ proxy: ScrollViewProxy) -> some View {
        List {
            Section {
                header
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                actionButtons
                    .listRowBackground(Color.clear)
            }
            if let savedProgress, LookBack.isOffered(savedProgress), !chapters.isEmpty {
                Section {
                    Button {
                        showLookBack = true
                    } label: {
                        Label("You last read this \(savedProgress.updatedAt.formatted(.relative(presentation: .named))). Look back at the last pages", systemImage: "clock.arrow.circlepath")
                            .font(.subheadline)
                    }
                }
            }
            if !notes.text(for: manga.key).isEmpty {
                Section("My note") {
                    Button {
                        showNote = true
                    } label: {
                        Text(notes.text(for: manga.key))
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .tint(.primary)
                    .accessibilityHint("Edits the note")
                }
            }
            if let date = viewModel.savedCopyDate, let error = viewModel.errorMessage {
                Section {
                    Label("Showing the chapters saved \(date.formatted(.relative(presentation: .named))).", systemImage: "wifi.exclamationmark")
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Try again") { Task { await viewModel.load() } }
                    if let url = viewModel.verificationURL {
                        VerifyInBrowserButton(url: url) { await viewModel.load() }
                    }
                }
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
                    NavigationLink(value: Screen.alternatives(displayManga)) {
                        Label("Look on other sites", systemImage: "arrow.triangle.swap")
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
                if !displayManga.isFinished, let forecast = ReleaseForecast.make(from: ReleaseForecast.recentDates(in: chapters)) {
                    Section {
                        LabeledContent {
                            Text(forecast.dayText())
                        } label: {
                            Label("Next chapter expected", systemImage: "calendar")
                            Text(forecast.intervalText)
                        }
                        .font(.subheadline)
                    }
                }
                if let locked = viewModel.details?.locked, let message = ChapterGaps.lockedMessage(for: chapters, locked: locked) {
                    Section {
                        NavigationLink(value: Screen.alternatives(displayManga, chapters: chapters)) {
                            Label("\(message) Sites often open them later. Look on other sites", systemImage: "lock")
                                .font(.footnote)
                        }
                    }
                }
                if let details = viewModel.details, let message = ChapterGaps.message(for: chapters, locked: details.locked) {
                    Section {
                        NavigationLink(value: Screen.alternatives(displayManga, chapters: chapters)) {
                            Label("\(message) Look on other sites", systemImage: "exclamationmark.magnifyingglass")
                                .font(.footnote)
                        }
                    }
                }
                if let fill = fills.fill(for: manga.key) {
                    Section {
                        LabeledContent {
                            Button("Stop") { fills.set(nil, for: manga.key) }
                                .buttonStyle(.borderless)
                        } label: {
                            Label("Missing chapters come from \(registry.sourceName(fill.manga.sourceID))", systemImage: "puzzlepiece")
                        }
                        .font(.footnote)
                    }
                }
                Section {
                    if chapters.count > 10 { chapterTools }
                    let visible = visibleChapters()
                    if visible.isEmpty {
                        Text("No chapters match.").foregroundStyle(.secondary)
                    }
                    let volumes = VolumeGroup.make(from: visible)
                    if volumes.isEmpty {
                        ForEach(visible) { chapterRow($0).id($0.id) }
                    } else {
                        ForEach(volumes) { group in
                            volumeRow(group)
                            if !folded.contains(group.id) {
                                ForEach(group.chapters) { chapterRow($0).id($0.id) }
                            }
                        }
                    }
                } header: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(chapters.count) chapters")
                            if hiddenGroupCount > 0 {
                                Text("\(counted(hiddenGroupCount, "translation group")) hidden").font(.caption).textCase(nil)
                            }
                            if let savedProgress, let rest = ReadingStatsStore.shared.restText(chapters: chapters, read: readMarks, place: savedProgress) {
                                Text(rest).font(.caption).textCase(nil)
                            }
                        }
                        Spacer()
                        if let current = savedProgress?.chapterID, chapters.count > 10, chapters.contains(where: { $0.id == current }) {
                            Button {
                                listing.filter = .all
                                chapterQuery = ""
                                folded = []
                                Task {
                                    // Let the list show every chapter again before scrolling to one of them.
                                    try? await Task.sleep(for: .milliseconds(150))
                                    withAnimation { proxy.scrollTo(current, anchor: .center) }
                                }
                            } label: {
                                Label("My chapter", systemImage: "scope").font(.caption)
                            }
                        }
                        Menu {
                            Picker("Order", selection: $listing.newestFirst) {
                                Text("Newest first").tag(true)
                                Text("Oldest first").tag(false)
                            }
                            Button("Use this order for all titles") { ChapterListing.useForAll(newestFirst: listing.newestFirst) }
                        } label: {
                            Label(listing.newestFirst ? "Newest first" : "Oldest first", systemImage: "arrow.up.arrow.down")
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
        .scrollContentBackground(.hidden)
        .background { CoverBackdrop(url: looks.coverURL(for: manga.key) ?? displayManga.coverURL) }
        .navigationTitle(looks.title(for: manga.key, original: displayManga.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .refreshable { await viewModel.load() }
        .onChange(of: listing) { _, new in new.save(for: manga.key) }
        .task {
            if viewModel.details == nil { await viewModel.load() }
        }
        .task(id: continueRoute?.chapter.id) { await warmUpContinue() }
        .onChange(of: fills.fill(for: manga.key)?.manga.key) { _, _ in
            Task { await viewModel.load() }
        }
        .onChange(of: viewModel.refreshCount) { _, _ in
            // Only what the site says now counts as seen, not the saved copy.
            guard let details = viewModel.details else { return }
            if library.isFavourite(details.manga) {
                library.markSeen(mangaKey: manga.key, chapters: details.chapters)
            }
        }
        .sheet(isPresented: $showGroups) {
            HiddenGroupsSheet(mangaKey: manga.key, chapters: chapters) { Task { await viewModel.load() } }
        }
        .sheet(isPresented: $showCategories) {
            CategoryPickerSheet(manga: displayManga, chapters: chapters)
        }
        .sheet(isPresented: $showTracking) {
            TrackingHubSheet(manga: displayManga, chapters: chapters, readChapters: highestReadChapter)
        }
        .sheet(isPresented: $showLooks) { EditLooksSheet(manga: displayManga) }
        .sheet(isPresented: $showLookBack, onDismiss: {
            // The reader can only open once the sheet is gone.
            if readsAfterLookBack { readerRoute = continueRoute }
            readsAfterLookBack = false
        }) {
            if let savedProgress {
                LookBackView(manga: displayManga, progress: savedProgress, chapters: chapters) { readsAfterLookBack = true }
            }
        }
        .sheet(isPresented: $showPageSearch, onDismiss: {
            if let foundPage { readerRoute = foundPage }
            foundPage = nil
        }) {
            PageSearchView(manga: displayManga) { chapter, page in
                foundPage = ReaderRoute(manga: displayManga, chapter: chapter, chapters: chapters.isEmpty ? nil : chapters, startPage: page)
            }
        }
        .sheet(isPresented: $showExport) { ComicExportView(manga: displayManga) }
        .confirmationDialog("Delete \(manga.title) from this device?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                LocalRepository.delete(fileName: manga.id)
                library.remove(mangaKey: manga.key)
                dismiss()
            }
        } message: {
            Text("This deletes the comic itself. It can't be undone.")
        }
        .sheet(isPresented: $showNote) { NoteEditorSheet(mangaKey: manga.key) }
        .readerPresenter($readerRoute)
        .alert("Already in your library?", isPresented: Binding(get: { duplicateOf != nil }, set: { if !$0 { duplicateOf = nil } })) {
            Button("Add anyway") {
                library.add(displayManga, chapters: chapters)
                duplicateOf = nil
            }
            if let duplicateOf {
                Button("Replace the other copy") {
                    let old = duplicateOf.manga
                    let target = MangaDetails(manga: displayManga, chapters: chapters)
                    self.duplicateOf = nil
                    Task {
                        let before = await TitleMover.savedChapters(of: old)
                        TitleMover.move(old, from: before, to: target, library: library, progress: progressStore)
                    }
                }
            }
            Button("Cancel", role: .cancel) { duplicateOf = nil }
        } message: {
            Text(duplicateOf.map { "You already follow \"\($0.manga.title)\" on \(registry.sourceName($0.manga.sourceID)). Replacing moves it to this site, with its categories, your place and what you read." } ?? "")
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

    /// Search and filter, shown for titles with more than a few chapters.
    @ViewBuilder
    private var chapterTools: some View {
        Picker("Chapters", selection: $listing.filter) {
            ForEach(ChapterFilter.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find a chapter by number or name", text: $chapterQuery)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !chapterQuery.isEmpty {
                Button {
                    chapterQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear search")
            }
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
        let described = looks.described(displayManga)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                CoverImage(url: looks.coverURL(for: manga.key) ?? displayManga.coverURL, cornerRadius: 8)
                    .frame(width: 112, height: 158)
                VStack(alignment: .leading, spacing: 6) {
                    Text(looks.title(for: manga.key, original: displayManga.title)).font(.title3.bold())
                        .fixedSize(horizontal: false, vertical: true)
                    if !looks.name(for: manga.key).isEmpty {
                        Text(displayManga.title).font(.caption).foregroundStyle(.secondary)
                    }
                    if !described.authors.isEmpty {
                        authorMenu
                    }
                    // Not a Label: in a list those get a wide column for the icon.
                    HStack(spacing: 4) {
                        Image(systemName: "globe").accessibilityHidden(true)
                        Text(registry.sourceName(manga.sourceID))
                    }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        if let status = displayManga.statusTitle {
                            Text(status.capitalized)
                        }
                        // "Safe" alone says little, and most titles are.
                        if ![.safe, .unknown].contains(displayManga.contentRating) { Text(displayManga.contentRating.displayName) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            if library.isFavourite(manga) || savedProgress != nil {
                RatingStars(mangaKey: manga.key)
            }
            if !displayManga.description.isEmpty {
                DescriptionText(text: displayManga.description, opensTitles: true)
            }
            if !described.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(described.tags, id: \.self) { tag in
                            Menu {
                                if manga.sourceID != LocalRepository.source.id {
                                    Button("More on \(registry.sourceName(manga.sourceID))", systemImage: "globe") { openScreen(.topic(.genre(tag), sourceID: manga.sourceID)) }
                                }
                                Button("In your library", systemImage: "heart") { openScreen(.topic(.library(TitleTopic.search("genre", tag)), sourceID: manga.sourceID)) }
                            } label: {
                                Text(tag)
                                    .font(.caption)
                                    .foregroundStyle(Color.primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(Color.secondary.opacity(0.15)))
                            }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    /// The names, with a way to more of their titles.
    private var authorMenu: some View {
        let authors = looks.described(displayManga).authors.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return Menu {
            ForEach(authors, id: \.self) { author in
                Section(author) {
                    Button("Search all sites", systemImage: "magnifyingglass") { AppRouter.shared.pending = .search(author) }
                    Button("In your library", systemImage: "heart") { openScreen(.topic(.library(TitleTopic.search("author", author)), sourceID: manga.sourceID)) }
                }
            }
        } label: {
            Text(authors.joined(separator: ", "))
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.leading)
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 12) {
            Button {
                if let route = continueRoute { readerRoute = route }
            } label: {
                Label(continueTitle, systemImage: "book.fill")
                    // Lists color label icons with the accent, which can't be seen on the button.
                    .foregroundStyle(.white)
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
                    if Tracker.shouldOffer(for: manga.key) { showTracking = true }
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

    /// Gets the chapter behind Continue ready for titles that are being read, so it opens at once.
    private func warmUpContinue() async {
        guard library.isFavourite(manga) || savedProgress != nil, let chapter = continueRoute?.chapter,
              ReaderSettingsStore.shared.mayLoadAhead, manga.sourceID != LocalRepository.source.id,
              !downloads.isDownloaded(mangaKey: manga.key, chapterID: chapter.id),
              let repository = registry.filledRepository(for: manga.sourceID) else { return }
        // Not for a page that's only passed through.
        try? await Task.sleep(for: .seconds(0.7))
        guard !Task.isCancelled else { return }
        let page = savedProgress.flatMap { $0.chapterID == chapter.id ? $0.pageIndex : nil } ?? 0
        await PageLists.shared.warmUp(displayManga, chapter: chapter, page: page, from: repository)
    }

    private var continueRoute: ReaderRoute? {
        if let nextAfterFinished {
            return ReaderRoute(manga: displayManga, chapter: nextAfterFinished, chapters: chapters)
        }
        if let savedProgress, let chapter = savedProgress.place(in: chapters) {
            return ReaderRoute(manga: displayManga, chapter: chapter, chapters: chapters)
        }
        guard let first = firstUnread ?? chapters.first else { return nil }
        return ReaderRoute(manga: displayManga, chapter: first, chapters: chapters)
    }

    private var readMarks: Set<String> { progressStore.readChapters[manga.key] ?? [] }
    private var firstUnread: Chapter? { ChapterNavigator.firstUnread(in: chapters, read: readMarks) }

    /// The chapter to read next when the last one was read to the end.
    private var nextAfterFinished: Chapter? {
        guard let savedProgress, savedProgress.isChapterFinished,
              let finished = savedProgress.place(in: chapters) else { return nil }
        return ChapterNavigator.next(after: finished, in: chapters, skipDuplicates: readerSettings.skipDuplicates)
    }

    private var continueTitle: String {
        if nextAfterFinished != nil { return "Next chapter" }
        if let savedProgress, savedProgress.place(in: chapters) != nil {
            return "Continue"
        }
        if let firstUnread { return firstUnread.chapterNumber.map { "Read chapter \($0)" } ?? "Read next unread" }
        return chapters.contains { readMarks.contains($0.id) } ? "Read again" : "Start reading"
    }

    // MARK: Chapters

    /// A volume's heading: a tap folds its chapters, the menu acts on all of them.
    private func volumeRow(_ group: VolumeGroup) -> some View {
        let isFolded = folded.contains(group.id)
        let unread = group.chapters.filter { !progressStore.isRead(chapterID: $0.id, mangaKey: manga.key) }
        let missing = group.chapters.filter { !downloads.isDownloaded(mangaKey: manga.key, chapterID: $0.id) }
        return HStack {
            Button {
                withAnimation { if isFolded { folded.remove(group.id) } else { folded.insert(group.id) } }
            } label: {
                HStack {
                    Image(systemName: isFolded ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    Text(group.title).font(.subheadline.weight(.semibold))
                    Text(unread.isEmpty ? "Read" : "\(unread.count) of \(group.chapters.count) unread")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .accessibilityHint(isFolded ? "Shows its chapters" : "Hides its chapters")
            Menu {
                Button(unread.isEmpty ? "Mark as unread" : "Mark as read", systemImage: "eye") {
                    UndoCenter.shared.mark(!unread.isEmpty, [manga.key: group.chapters.map(\.id)], in: progressStore)
                }
                if !missing.isEmpty, manga.sourceID != LocalRepository.source.id {
                    // Oldest first, whichever way the list is sorted.
                    Button("Download", systemImage: "arrow.down.circle") {
                        downloads.enqueue(manga: displayManga, chapters: listing.newestFirst ? missing.reversed() : missing)
                    }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 32, height: 28)
            }
            .accessibilityLabel("Options for \(group.title)")
        }
        .buttonStyle(.borderless)
        .tint(.primary)
    }

    @ViewBuilder
    private func chapterRow(_ chapter: Chapter) -> some View {
        let isRead = progressStore.isRead(chapterID: chapter.id, mangaKey: manga.key)
        let isCurrent = savedProgress?.chapterID == chapter.id
        let isDownloaded = downloads.isDownloaded(mangaKey: manga.key, chapterID: chapter.id)
        let job = downloads.job(mangaKey: manga.key, chapterID: chapter.id)

        Button {
            if choice != nil {
                choice?.toggle(chapter.id)
            } else {
                readerRoute = ReaderRoute(manga: displayManga, chapter: chapter, chapters: chapters)
            }
        } label: {
            HStack(spacing: 10) {
                if let choice {
                    let isChosen = choice.ids.contains(chapter.id)
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isChosen ? Color.accentColor : Color.secondary)
                        .accessibilityLabel(isChosen ? "Chosen" : "Not chosen")
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(chapter.displayTitle)
                        .foregroundStyle(isRead ? .secondary : .primary)
                        .fontWeight(isCurrent ? .semibold : .regular)
                    HStack(spacing: 8) {
                        if let volume = chapter.volumeNumber { Text("Vol. \(volume)") }
                        if let date = chapter.publishedAt { Text(date, style: .date) }
                        if let group = chapter.scanlator { Text(group).lineLimit(1) }
                        if isCurrent, let savedProgress {
                            Text(savedProgress.pageText)
                                .foregroundStyle(Color.accentColor)
                        } else if !isRead, let left = progressStore.leftPlace(chapterID: chapter.id, mangaKey: manga.key) {
                            Text(ReadingProgress.pageText(left.pageIndex, of: left.pageCount))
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
            if choice == nil {
                Button("Choose several", systemImage: "checkmark.circle") { withAnimation { choice = ChapterChoice(chapter.id) } }
            } else {
                Button("Choose up to here", systemImage: "arrow.up.and.down.text.horizontal") {
                    choice?.extend(to: chapter.id, in: visibleChapters().map(\.id))
                }
            }
            Button {
                progressStore.setRead(!isRead, chapterIDs: [chapter.id], mangaKey: manga.key)
            } label: {
                Label(isRead ? "Mark as unread" : "Mark as read", systemImage: "eye")
            }
            if let index = chapters.firstIndex(of: chapter) {
                Button {
                    UndoCenter.shared.mark(true, [manga.key: chapters[...index].map(\.id)], in: progressStore)
                } label: {
                    Label("Mark previous as read", systemImage: "checkmark.rectangle.stack")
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
            NavigationLink(value: Screen.alternatives(displayManga, chapters: chapters)) {
                Label("Find on other sites", systemImage: "magnifyingglass.circle")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if manga.sourceID != LocalRepository.source.id {
                    Button {
                        openScreen(.similar(displayManga))
                    } label: {
                        Label("Similar titles", systemImage: "sparkles")
                    }
                }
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
                    let marked = Set(bookmarks.bookmarks(for: manga.key).map(\.chapter.id))
                    if !marked.isEmpty {
                        Button {
                            downloads.enqueue(manga: displayManga, chapters: chapters.filter { marked.contains($0.id) })
                        } label: {
                            Label("Download bookmarked chapters", systemImage: "bookmark")
                        }
                    }
                    if !downloads.downloadedChapters(mangaKey: manga.key).isEmpty {
                        Button {
                            showExport = true
                        } label: {
                            Label("Save as comic files", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            showPageSearch = true
                        } label: {
                            Label("Find text in downloaded chapters", systemImage: "text.magnifyingglass")
                        }
                    }
                }
                if library.isFavourite(manga) {
                    TitleRulesMenu(mangaKey: manga.key)
                }
                if hiddenGroupCount > 0 || HiddenGroups.names(in: chapters).count > 1 {
                    Button {
                        showGroups = true
                    } label: {
                        Label("Translation groups", systemImage: "person.2")
                    }
                }
                Button {
                    withAnimation { choice = ChapterChoice() }
                } label: {
                    Label("Choose chapters", systemImage: "checkmark.circle")
                }
                Section {
                    if library.isFavourite(displayManga) { PinButton(mangaKey: displayManga.key) }
                    ReadNextButton(manga: displayManga)
                    if savedProgress != nil {
                        Button {
                            showLookBack = true
                        } label: {
                            Label("Look back at the last pages", systemImage: "clock.arrow.circlepath")
                        }
                    }
                    Button {
                        showNote = true
                    } label: {
                        Label(notes.text(for: manga.key).isEmpty ? "Add a note" : "Edit note", systemImage: "square.and.pencil")
                    }
                    Button {
                        showLooks = true
                    } label: {
                        Label("Edit details", systemImage: "pencil")
                    }
                    Button {
                        showTracking = true
                    } label: {
                        Label("Tracking", systemImage: "chart.line.uptrend.xyaxis")
                    }
                    Button {
                        UndoCenter.shared.mark(true, [manga.key: chapters.map(\.id)], in: progressStore)
                    } label: {
                        Label("Mark all as read", systemImage: "checkmark.circle")
                    }
                    Toggle(isOn: Binding(
                        get: { progressStore.privateTitles.contains(manga.key) || progressStore.isOnPrivateSite(manga.key) },
                        set: { progressStore.setPrivate($0, mangaKey: manga.key) }
                    )) {
                        Label("Read privately", systemImage: "eyeglasses")
                    }
                    .disabled(progressStore.isOnPrivateSite(manga.key))
                    if let url = displayManga.webURL {
                        Link(destination: url) {
                            Label("Open in browser", systemImage: "safari")
                        }
                        ShareLink(item: url) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                if manga.sourceID == LocalRepository.source.id {
                    Section {
                        Button(role: .destructive) {
                            confirmsDelete = true
                        } label: {
                            Label("Delete from this device", systemImage: "trash")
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
                    ForEach(PrivateCategories.shared.visible(library.categories)) { category in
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
                            UndoCenter.shared.remove([manga.key], from: library)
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
