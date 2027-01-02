import SwiftUI

/// Android's Favourites screen: categories as tabs and a cover grid, with new-chapter badges.
struct LibraryView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var downloads: DownloadManager
    @State private var selectedCategory: UUID?
    @State private var showManageCategories = false
    @State private var path: [Screen] = []
    @State private var filter = ""
    @AppStorage("kotatsu.library.sort.v1") private var sharedSort: LibrarySort = .recentlyAdded
    @AppStorage("kotatsu.library.sort-each.v1") private var sortsEach = false
    @AppStorage("kotatsu.library.sort-by-category.v1") private var categorySorts = CategorySorts()
    @State private var genre: String?
    @State private var genres: [LibraryGenre] = []
    @State private var isSelecting = false
    @State private var selection = Set<String>()
    @State private var bulkStatus: String?
    @State private var bulkDone = 0
    @State private var bulkMessage: String?
    @State private var confirmRemove = false
    @AppStorage("kotatsu.library.filter.v1") private var show: LibraryFilter = .all
    @AppStorage("kotatsu.library.filter-downloaded.v1") private var downloadedOnly = false
    @AppStorage("kotatsu.library.show-unread.v1") private var showUnread = true
    @AppStorage("kotatsu.library.show-continue.v1") private var showContinue = true
    @AppStorage("kotatsu.library.show-read-next.v1") private var showReadNext = true
    @AppStorage("kotatsu.library.show-names.v1") private var showNames = true
    @AppStorage("kotatsu.library.show-layout.v1") private var layout: CoverSize = .medium
    @AppStorage("kotatsu.library.show-grouping.v1") private var grouping: LibraryGrouping = .none
    @AppStorage(SavedViews.key) private var savedViews = SavedViews()
    @State private var namesView = false
    @State private var viewName = ""
    @State private var closedGroups = Set<String>()
    @State private var titlesToMove: TitlesToMove?
    @State private var readerRoute: ReaderRoute?
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var outages = SiteOutages.shared
    @ObservedObject private var privacy = PrivateCategories.shared
    @ObservedObject private var notes = NotesStore.shared
    @ObservedObject private var looks = PersonalLooks.shared
    @ObservedObject private var ratings = PersonalRatings.shared
    @ObservedObject private var pins = PinnedTitles.shared

    private var sort: LibrarySort { sortsEach ? categorySorts.sort(for: selectedCategory) ?? sharedSort : sharedSort }

    private var sortBinding: Binding<LibrarySort> {
        Binding(get: { sort }, set: { if sortsEach { categorySorts.set($0, for: selectedCategory) } else { sharedSort = $0 } })
    }

    private struct GenreSource: Equatable {
        let titles: Int
        let category: UUID?
        let showsPrivate: Bool
    }

    /// Kept, because going through every title's genres each time the library draws would be slow.
    private func findGenres() {
        let hidden = privacy.hidden(in: library.entries)
        genres = LibraryGenre.common(in: library.entries(in: selectedCategory).filter { !hidden.contains($0.id) }.map { looks.described($0) })
    }

    private var items: [FavouriteEntry] {
        let hidden = privacy.hidden(in: library.entries)
        var list = library.entries(in: selectedCategory).filter { !hidden.contains($0.id) }
        if !filter.isEmpty {
            list = list.filter { matchesSearch($0) }
        }
        if let genre { list = list.filter { LibraryGenre.has(genre, looks.described($0)) } }
        if downloadedOnly {
            let saved = Set(downloads.library.map(\.id))
            list = list.filter { saved.contains($0.id) }
        }
        if show != .all {
            let lastRead = Dictionary(progressStore.entries.map { ($0.mangaKey, $0.updatedAt) }, uniquingKeysWith: max)
            let bookmarked = show == .bookmarked ? Set(BookmarksStore.shared.bookmarks.map(\.manga.key)) : []
            list = list.filter { (entry: FavouriteEntry) -> Bool in
                let read: Set<String> = progressStore.readChapters[entry.id] ?? []
                let opened: Date? = lastRead[entry.id]
                let isTracked: Bool = show == .untracked && !Tracker.names(for: entry.id).isEmpty
                let isStarted: Bool = opened != nil || !read.isEmpty
                return show.includes(unread: chaptersLeft(entry), newChapters: entry.newChapterCount, started: isStarted, lastRead: opened,
                                     hasBookmarks: bookmarked.contains(entry.id), isTracked: isTracked)
            }
        }
        let title: (FavouriteEntry) -> String = { entry in looks.title(for: entry.id, original: entry.manga.title) }
        let stars: (String) -> Int = { key in ratings.stars(for: key) }
        let left: (FavouriteEntry) -> Int? = { entry in chaptersLeft(entry) }
        let lastRead: (String) -> Date? = { key in progressStore.progress(for: key)?.updatedAt }
        let sorted: [FavouriteEntry] = sort.apply(list, title: title, stars: stars, left: left, lastRead: lastRead)
        return pins.onTop(sorted)
    }

    /// "Not tracked" says nothing to someone who doesn't use a tracking service.
    private var filters: [LibraryFilter] {
        let usesTracking = show == .untracked || Tracker.all.contains { $0.isSignedIn }
        return LibraryFilter.allCases.filter { usesTracking || $0 != .untracked }
    }

    private func matchesSearch(_ entry: FavouriteEntry) -> Bool {
        let note: String = notes.text(for: entry.id) + "\n" + looks.name(for: entry.id)
        let siteName: String = registry.sourceName(entry.manga.sourceID)
        return looks.described(entry).matches(filter, siteName: siteName, note: note, numbers: numbers(of: entry), trackers: Tracker.names(for: entry.id))
    }

    private func chaptersLeft(_ entry: FavouriteEntry) -> Int? {
        UnreadCounts.shared.count(entry, read: progressStore.readChapters[entry.id] ?? [])
    }

    private func numbers(of entry: FavouriteEntry) -> LibrarySearch.Numbers {
        .init(unread: UnreadCounts.shared.count(entry, read: progressStore.readChapters[entry.id] ?? []),
              chapters: entry.knownChapterIDs.isEmpty ? nil : Set(entry.chapterKeys ?? entry.knownChapterIDs).count, stars: ratings.stars(for: entry.id))
    }

    /// What the library shows now, to keep under a name.
    private var currentView: SavedView {
        SavedView(name: "", query: filter.trimmingCharacters(in: .whitespaces), show: show.rawValue, downloadedOnly: downloadedOnly, genre: genre, category: selectedCategory)
    }

    private func open(_ view: SavedView) {
        filter = view.query
        show = LibraryFilter(rawValue: view.show) ?? .all
        downloadedOnly = view.downloadedOnly
        genre = view.genre
        selectedCategory = view.category.flatMap { id in library.categories.contains { $0.id == id } ? id : nil }
    }

    private var isFiltering: Bool { show != .all || downloadedOnly || genre != nil }

    /// The last titles read, for the row at the top of the library.
    private var recentlyRead: [ReadingProgress] {
        guard showContinue, !isSelecting, !isFiltering, filter.isEmpty, selectedCategory == nil else { return [] }
        let hidden = privacy.hidden(in: library.entries)
        return Array(progressStore.entries.lazy.filter { !hidden.contains($0.mangaKey) }.prefix(10))
    }

    private var selectedEntries: [FavouriteEntry] { library.entries.filter { selection.contains($0.id) } }

    var body: some View {
        ScreenStack(path: $path) {
            Group {
                if library.entries.isEmpty {
                    VStack {
                        // Titles can be lined up without being in the library.
                        ReadNextRow()
                        ContentUnavailableView {
                            Label("Your library is empty", systemImage: "heart")
                        } description: {
                            Text("Tap the heart on any manga to add it here. Pull down to check for new chapters.")
                        }
                    }
                } else {
                    ScrollView {
                        categoryChips
                        if !filter.trimmingCharacters(in: .whitespaces).isEmpty {
                            Button {
                                AppRouter.shared.pending = .search(filter)
                            } label: {
                                Label("Search all sites for \u{201C}\(filter)\u{201D}", systemImage: "magnifyingglass")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)
                            .padding(.horizontal)
                            Button { askForName() } label: {
                                Label("Keep this search as a view", systemImage: "bookmark")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)
                            .padding(.horizontal)
                        }
                        if let error = library.lastUpdateError {
                            NavigationLink(value: Screen.updateProblems) {
                                Label("\(error) See why", systemImage: "exclamationmark.circle")
                                    .font(.footnote)
                            }
                            .padding(.horizontal)
                        }
                        if library.isCheckingUpdates {
                            Text("Checking for new chapters: \(library.updateProgress.done) of \(library.updateProgress.total)")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal)
                        }
                        if !isSelecting, filter.isEmpty { outageBanners }
                        continueRow
                        if showReadNext, !isSelecting, !isFiltering, filter.isEmpty, selectedCategory == nil { ReadNextRow() }
                        let shown = items
                        if shown.isEmpty, isFiltering {
                            ContentUnavailableView {
                                Label("Nothing matches your filter", systemImage: "line.3.horizontal.decrease.circle")
                            } actions: {
                                Button("Show everything") { clearFilter() }
                            }
                        }
                        if shown.isEmpty, !isFiltering, !filter.isEmpty {
                            ContentUnavailableView("No titles found", systemImage: "magnifyingglass",
                                                   description: Text("You can also search with status:completed, unread:>10, chapters:<50, stars:5, tracked:no or genre:drama,comedy. Put - in front to leave titles out."))
                        }
                        LazyVGrid(
                            columns: layout == .list ? [GridItem(.flexible())] : GridLayout.columns(for: typeSize, covers: layout),
                            spacing: layout == .list ? 12 : 16
                        ) {
                            if grouping == .none {
                                ForEach(shown) { entry in cell(for: entry) }
                            } else {
                                groupedCells(shown)
                            }
                        }
                        .padding(.horizontal)
                    }
                    .refreshable { await checkShown() }
                    .searchable(text: $filter, prompt: "Title, author, genre, site or note")
                }
            }
            .navigationTitle(isSelecting ? "\(selection.count) selected" : "Library")
            .readerPresenter($readerRoute)
            .onChange(of: privacy.isOpen) { _, isOpen in
                if !isOpen, let selectedCategory, privacy.ids.contains(selectedCategory) { self.selectedCategory = nil }
                // Don't leave one of its titles on screen.
                let hidden = privacy.titles(in: library.entries)
                if !isOpen, path.contains(where: { if case let .manga(manga) = $0 { return hidden.contains(manga.key) } else { return false } }) { path = [] }
            }
            .task(id: GenreSource(titles: library.entries.count, category: selectedCategory, showsPrivate: privacy.isOpen)) { findGenres() }
            .task(id: router.pending) { openTitleIfAsked() }
            // The task waits while another page is on top.
            .onChange(of: router.pending) { _, _ in openTitleIfAsked() }
            .toolbar { toolbarContent }
            .overlay {
                if let bulkStatus {
                    ProgressView(selection.count > 1 ? "\(bulkStatus) \(min(bulkDone + 1, selection.count)) of \(selection.count)" : bulkStatus)
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .alert("Library", isPresented: Binding(get: { bulkMessage != nil }, set: { if !$0 { bulkMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(bulkMessage ?? "")
            }
            .confirmationDialog("Remove \(counted(selection.count, "title")) from your library?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    UndoCenter.shared.remove(selection, from: library)
                    endSelection()
                }
            }
            .alert("Name this view", isPresented: $namesView) {
                TextField("Name", text: $viewName)
                Button("Save") {
                    var view = currentView
                    view.name = viewName
                    savedViews.save(view)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It keeps the search and filter, and shows next to your categories.")
            }
            .sheet(item: $titlesToMove, onDismiss: endSelection) { MoveTitlesView(entries: $0.entries) }
            .sheet(isPresented: $showManageCategories) {
                ManageCategoriesView()
            }
        }
    }

    /// A tapped notification.
    private func openTitleIfAsked() {
        if router.pending == .updates {
            router.pending = nil
            path = [.updates]
            return
        }
        guard case let .title(key)? = router.pending else { return }
        router.pending = nil
        if let manga = library.entries.first(where: { $0.id == key })?.manga { path = [.manga(manga)] }
    }

    private func askForName() {
        viewName = ""
        namesView = true
    }

    private func clearFilter() {
        show = .all
        downloadedOnly = false
        genre = nil
    }

    /// Opens a random title from what's on screen, preferring ones with something left to read.
    private func openSurprise() {
        let candidates = items
        let unread = candidates.filter { UnreadCounts.shared.count($0, read: progressStore.readChapters[$0.id] ?? []) != 0 }
        if let manga = (unread.isEmpty ? candidates : unread).randomElement()?.manga { path.append(.manga(manga)) }
    }

    /// Wider with large text, so more than a few letters fit.
    private var continueWidth: CGFloat { typeSize.isAccessibilitySize ? 132 : 84 }

    @ViewBuilder
    private var continueRow: some View {
        let recent = recentlyRead
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Continue reading").font(.headline).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(recent) { progress in
                            let shown = looks.apply(progress.manga)
                            Button {
                                readerRoute = ReaderRoute(manga: progress.manga, chapter: progress.chapter, chapters: nil, resume: true)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    CoverImage(url: shown.coverURL, cornerRadius: 8)
                                        .frame(width: continueWidth, height: continueWidth * 1.38)
                                    Text(shown.title).font(.caption.weight(.medium)).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                                    Text(progress.chapter.displayTitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .frame(width: continueWidth)
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .ignore)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel("Continue \(shown.title), \(progress.chapter.displayTitle)")
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.bottom, 12)
            .task(id: recent.first?.updatedAt) {
                if let newest = recent.first { await PageLists.shared.warmUp(newest, registry: registry, downloads: downloads) }
            }
        }
    }

    private func groupedCells(_ shown: [FavouriteEntry]) -> some View {
        let read = progressStore.readChapters
        let opened = Set(progressStore.entries.map(\.mangaKey))
        let groups = grouping.groups(
            shown,
            authors: { looks.described($0.manga).authors },
            siteName: { registry.sourceName($0) },
            unread: { UnreadCounts.shared.count($0, read: read[$0.id] ?? []) },
            started: { opened.contains($0.id) || !(read[$0.id] ?? []).isEmpty }
        )
        return ForEach(groups) { group in
            // Everything stays visible while selecting, so nothing hidden gets changed.
            let isOpen = isSelecting || !closedGroups.contains(group.id)
            Section {
                if isOpen {
                    ForEach(group.entries) { entry in cell(for: entry) }
                }
            } header: {
                LibraryGroupHeader(title: group.title, count: group.entries.count, isOpen: isOpen) {
                    if closedGroups.remove(group.id) == nil { closedGroups.insert(group.id) }
                }
            }
        }
    }

    @ViewBuilder
    private func cell(for entry: FavouriteEntry) -> some View {
        let progress = progressStore.progress(for: entry.id)
        let gridCell = titleCell(for: entry, progress: progress)
        if isSelecting {
            Button {
                if selection.contains(entry.id) { selection.remove(entry.id) } else { selection.insert(entry.id) }
            } label: {
                gridCell
                    .opacity(selection.contains(entry.id) ? 1 : 0.55)
                    .overlay(alignment: .topLeading) {
                        Image(systemName: selection.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(selection.contains(entry.id) ? Color.accentColor : Color.white)
                            .shadow(radius: 2)
                            .padding(6)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection.contains(entry.id) ? .isSelected : [])
        } else {
            NavigationLink(value: Screen.manga(entry.manga)) { gridCell }
                .buttonStyle(.plain)
                .contextMenu {
                    if let progress {
                        Button {
                            readerRoute = ReaderRoute(manga: entry.manga, chapter: progress.chapter, chapters: nil, resume: true)
                        } label: {
                            Label("Continue reading", systemImage: "book")
                        }
                    }
                    PinButton(mangaKey: entry.id)
                    ReadNextButton(manga: entry.manga)
                    Button {
                        isSelecting = true
                        selection = [entry.id]
                    } label: {
                        Label("Select", systemImage: "checkmark.circle")
                    }
                    Button(role: .destructive) {
                        UndoCenter.shared.remove([entry.id], from: library)
                    } label: {
                        Label("Remove from library", systemImage: "heart.slash")
                    }
                }
        }
    }

    @ViewBuilder
    private func titleCell(for entry: FavouriteEntry, progress: ReadingProgress?) -> some View {
        let unread = showUnread ? UnreadCounts.shared.count(entry, read: progressStore.readChapters[entry.id] ?? []) : nil
        if layout == .list {
            LibraryListRow(manga: looks.apply(entry.manga), siteName: registry.sourceName(entry.manga.sourceID),
                           newChapters: entry.newChapterCount, unread: unread, progress: progress, isPinned: pins.contains(entry.id))
        } else {
            MangaGridCell(manga: entry.manga, badge: entry.newChapterCount, progress: progress?.fraction, unread: unread, showsName: showNames, isPinned: pins.contains(entry.id))
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                let shown = Set(items.map(\.id))
                let isAll = !shown.isEmpty && shown.isSubset(of: selection)
                // What was selected in another category stays.
                Button(isAll ? "Select none" : "Select all") {
                    if isAll { selection.subtract(shown) } else { selection.formUnion(shown) }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { endSelection() }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Menu {
                    Button {
                        runBulk("Marking as read…") { await markChapters(read: true) }
                    } label: { Label("Mark all chapters read", systemImage: "checkmark.circle") }
                    Button {
                        runBulk("Marking as unread…") { await markChapters(read: false) }
                    } label: { Label("Mark all chapters unread", systemImage: "circle") }
                    Button {
                        let chosen = selection
                        endSelection()
                        Task { await library.checkForUpdates(using: registry, only: chosen) }
                    } label: { Label("Check for new chapters", systemImage: "arrow.clockwise") }
                    .disabled(library.isCheckingUpdates || selection.isEmpty)
                    Button {
                        library.clearNewChapters(mangaKeys: selection)
                        endSelection()
                    } label: { Label("Clear new-chapter badges", systemImage: "bell.slash") }
                    PinSelectionButton(selection: selection, onDone: endSelection)
                } label: {
                    Label("Mark", systemImage: "checkmark.circle")
                }
                Spacer()
                Button {
                    runBulk("Queuing downloads…") { await downloadUnread() }
                } label: {
                    Label("Download unread", systemImage: "arrow.down.circle")
                }
                Spacer()
                Button {
                    titlesToMove = TitlesToMove(entries: selectedEntries)
                } label: {
                    Label("Move to another site", systemImage: "arrow.left.arrow.right")
                }
                .disabled(selection.isEmpty)
                Spacer()
                Menu {
                    Section("Add to") {
                        ForEach(privacy.visible(library.categories)) { category in
                            Button(category.title) {
                                library.assign(mangaKeys: selection, to: category.id, exclusive: false)
                                endSelection()
                            }
                        }
                    }
                    Section("Move to (only this category)") {
                        ForEach(privacy.visible(library.categories)) { category in
                            Button(category.title) {
                                library.assign(mangaKeys: selection, to: category.id, exclusive: true)
                                endSelection()
                            }
                        }
                    }
                } label: {
                    Label("Category", systemImage: "folder")
                }
                Spacer()
                Button(role: .destructive) {
                    confirmRemove = true
                } label: {
                    Label("Remove", systemImage: "trash")
                }
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: Screen.updates) {
                    Label("Updates", systemImage: "bell")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Show", selection: $show) {
                        ForEach(filters) { Text($0.title).tag($0) }
                    }
                    Toggle("Downloaded only", isOn: $downloadedOnly)
                    if !genres.isEmpty || genre != nil {
                        Picker("Genre", selection: $genre) {
                            Text("All genres").tag(String?.none)
                            ForEach(genres) { Text("\($0.name) (\($0.count))").tag(String?.some($0.id)) }
                            // Chosen in another category.
                            if let genre, !genres.contains(where: { $0.id == genre }) { Text(genre.capitalized).tag(String?.some(genre)) }
                        }
                        .pickerStyle(.menu)
                    }
                    if isFiltering {
                        Button { askForName() } label: { Label("Keep as a view", systemImage: "bookmark") }
                    }
                } label: {
                    Image(systemName: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .disabled(library.entries.isEmpty)
                .accessibilityLabel(isFiltering ? "Filter, on" : "Filter")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        openSurprise()
                    } label: {
                        Label("Surprise me", systemImage: "dice")
                    }
                    .disabled(library.entries.isEmpty)
                    Picker(selection: sortBinding) {
                        ForEach(LibrarySort.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label("Sort by", systemImage: "arrow.up.arrow.down")
                    }
                    .pickerStyle(.menu)
                    if library.categories.count > 1 {
                        Toggle("Sort each category its own way", isOn: $sortsEach)
                    }
                    Picker(selection: $grouping) {
                        ForEach(LibraryGrouping.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label("Group by", systemImage: "rectangle.3.group")
                    }
                    .pickerStyle(.menu)
                    Button {
                        isSelecting = true
                        selection = []
                    } label: {
                        Label("Select", systemImage: "checkmark.circle")
                    }
                    .disabled(library.entries.isEmpty)
                    Button {
                        Task { await library.checkForUpdates(using: registry) }
                    } label: {
                        Label("Check for new chapters", systemImage: "arrow.clockwise")
                    }
                    .disabled(library.isCheckingUpdates)
                    Picker("Layout", selection: $layout) {
                        ForEach(CoverSize.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                    if layout != .list { Toggle("Show names under covers", isOn: $showNames) }
                    Toggle("Show unread counts", isOn: $showUnread)
                    Toggle("Show Continue reading", isOn: $showContinue)
                    Toggle("Show Read next", isOn: $showReadNext)
                    Button {
                        path.append(.duplicates)
                    } label: {
                        Label("Find duplicates", systemImage: "square.on.square")
                    }
                    .disabled(library.entries.isEmpty)
                    Button {
                        showManageCategories = true
                    } label: {
                        Label("Manage categories", systemImage: "folder")
                    }
                    if !privacy.ids.isEmpty {
                        Button {
                            if privacy.isOpen { privacy.close() } else { Task { await privacy.open() } }
                        } label: {
                            Label(privacy.isOpen ? "Hide private categories" : "Show private categories", systemImage: privacy.isOpen ? "eye.slash" : "eye")
                        }
                    }
                } label: {
                    if library.isCheckingUpdates {
                        ProgressView()
                    } else {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
    }

    /// Pulling down in a category checks that category only.
    private func checkShown() async {
        let shown = selectedCategory.map { id in Set(library.entries(in: id).map(\.id)) }
        await library.checkForUpdates(using: registry, only: shown)
    }

    private func endSelection() {
        isSelecting = false
        selection = []
    }

    private func runBulk(_ status: String, _ work: @escaping () async -> String?) {
        guard !selection.isEmpty, bulkStatus == nil else { return }
        bulkStatus = status
        bulkDone = 0
        Task {
            let message = await work()
            bulkStatus = nil
            bulkMessage = message
            endSelection()
        }
    }

    /// Loads each selected title's chapter list from its site: several sites at once, but one title at a time from each.
    private func chapterLists() async -> (lists: [(FavouriteEntry, [Chapter])], failures: Int) {
        let chosen = selectedEntries
        var sites = Array(Dictionary(grouping: chosen, by: \.manga.sourceID).values)
        var found: [String: [Chapter]] = [:]
        await withTaskGroup(of: [String: [Chapter]].self) { group in
            func startNext() {
                guard let titles = sites.popLast() else { return }
                group.addTask { await chapterLists(ofOneSite: titles) }
            }
            for _ in 0..<6 { startNext() }
            for await lists in group {
                found.merge(lists) { $1 }
                startNext()
            }
        }
        let lists = chosen.compactMap { entry in found[entry.id].map { (entry, $0) } }
        return (lists, chosen.count - lists.count)
    }

    private func chapterLists(ofOneSite titles: [FavouriteEntry]) async -> [String: [Chapter]] {
        var found: [String: [Chapter]] = [:]
        for entry in titles {
            if let repository = registry.filledRepository(for: entry.manga.sourceID) {
                found[entry.id] = (try? await repository.mangaDetails(id: entry.manga.id))?.chapters
            }
            bulkDone += 1
        }
        return found
    }

    /// The bar with "Undo" tells how it went, unless no site answered.
    private func markChapters(read: Bool) async -> String? {
        let result = await chapterLists()
        var message = "Marked \(counted(result.lists.count, "title")) as \(read ? "read" : "unread")."
        if result.failures > 0 { message += " \(result.failures) could not be reached." }
        guard !result.lists.isEmpty else { return message }
        let chapters = Dictionary(result.lists.map { ($0.0.id, $0.1.map(\.id)) }) { first, _ in first }
        UndoCenter.shared.mark(read, chapters, in: progressStore, library: library, message: message) {
            guard read else { return }
            for (entry, chapters) in result.lists { library.markSeen(mangaKey: entry.id, chapters: chapters) }
        }
        return nil
    }

    private func downloadUnread() async -> String {
        let result = await chapterLists()
        var queued = 0
        for (entry, chapters) in result.lists {
            let unread = chapters.filter {
                !progressStore.isRead(chapterID: $0.id, mangaKey: entry.id)
                    && !downloads.isDownloaded(mangaKey: entry.id, chapterID: $0.id)
            }
            guard !unread.isEmpty else { continue }
            downloads.enqueue(manga: entry.manga, chapters: unread)
            queued += unread.count
        }
        var message = queued == 0 ? "Everything unread is already downloaded." : "Queued \(counted(queued, "chapter")) for download."
        if result.failures > 0 { message += " \(counted(result.failures, "title")) could not be reached." }
        return message
    }

    /// At most two, so they never push the library off the screen.
    @ViewBuilder
    private var outageBanners: some View {
        AppUpdateBanner(updates: .shared)
        WhatsNewBanner(news: .shared)
        let sources = registry.repositories.map(\.source)
        let notices = outages.notices(for: library.entries, knownSites: Set(sources.map(\.id)), knownDown: Set(sources.filter(\.isDown).map(\.id)))
        ForEach(notices.prefix(2)) { notice in
            SiteOutageBanner(
                notice: notice,
                siteName: registry.sourceName(notice.sourceID),
                since: outages.outages[notice.sourceID]?.since,
                onMove: { titlesToMove = TitlesToMove(entries: library.entries.filter { $0.manga.sourceID == notice.sourceID }) },
                onHide: { outages.hide(notice.sourceID, isMissing: notice.isMissing) }
            )
        }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "All", count: library.entries.count - privacy.hidden(in: library.entries).count, id: nil)
                ForEach(privacy.visible(library.categories)) { category in
                    chip(title: category.title, count: library.count(in: category.id), id: category.id)
                }
                ForEach(savedViews.list.filter { view in view.category.map { id in privacy.visible(library.categories).contains { $0.id == id } } ?? true }) { view in
                    savedChip(view)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private func savedChip(_ view: SavedView) -> some View {
        let selected = view.isSame(as: currentView)
        return Button {
            open(selected ? SavedView(name: "") : view)
        } label: {
            Label(view.name, systemImage: "line.3.horizontal.decrease")
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12)))
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button(role: .destructive) { savedViews.remove(view.id) } label: { Label("Remove this view", systemImage: "trash") }
        }
    }

    private func chip(title: String, count: Int, id: UUID?) -> some View {
        let isInView = savedViews.list.contains { $0.isSame(as: currentView) }
        let selected = selectedCategory == id && !isInView
        return Button {
            if isInView { open(SavedView(name: "")) }
            selectedCategory = id
        } label: {
            Text("\(title) \(count)")
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12)))
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

private struct TitlesToMove: Identifiable {
    let id = UUID()
    let entries: [FavouriteEntry]
}

struct ManageCategoriesView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var renaming: FavouriteCategory?
    @State private var renameText = ""
    @State private var deleting: FavouriteCategory?
    @ObservedObject private var privacy = PrivateCategories.shared
    @ObservedObject private var readerSettings = ReaderSettingsStore.shared

    private func mode(of category: FavouriteCategory) -> Binding<ReaderMode?> {
        Binding(get: { readerSettings.perCategory[category.id.uuidString] }, set: { readerSettings.setMode($0, forCategory: category.id) })
    }

    /// Nil while some are hidden: the places in the list don't match the library's then.
    private var move: ((IndexSet, Int) -> Void)? {
        guard privacy.visible(library.categories).count == library.categories.count else { return nil }
        return { library.moveCategories(from: $0, to: $1) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // Names of private ones only show once they're opened.
                    ForEach(privacy.visible(library.categories)) { category in
                        HStack {
                            Text(category.title)
                            if privacy.ids.contains(category.id) { Image(systemName: "lock").foregroundStyle(.secondary).accessibilityLabel("Private") }
                            Spacer()
                            Text("\(library.count(in: category.id))")
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            if library.categories.count > 1 {
                                // Not `.destructive`: that takes the row away before the question is answered.
                                Button {
                                    if library.count(in: category.id) == 0 { library.deleteCategory(category.id) } else { deleting = category }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .tint(.red)
                            }
                            Button {
                                privacy.set(!privacy.ids.contains(category.id), category.id)
                            } label: {
                                Label(privacy.ids.contains(category.id) ? "Not private" : "Make private", systemImage: "lock")
                            }
                            .tint(.indigo)
                            Button {
                                renameText = category.title
                                renaming = category
                            } label: {
                                Label("Rename", systemImage: "pencil")
                            }
                        }
                    }
                    .onMove(perform: move)
                } footer: {
                    Text("Swipe left to rename, delete or make private. Deleting a category keeps its manga in your library, and you can choose which category they go to.\n\nTitles in a private category are left out of your library, history, updates, downloads, widgets and notifications. To see them, choose Show private categories in the library's ⋯ menu. They hide again when you leave the app.")
                }
                Section {
                    HStack {
                        TextField("New category", text: $newTitle)
                        Button("Add") {
                            library.createCategory(title: newTitle)
                            newTitle = ""
                        }
                        .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section {
                    ForEach(privacy.visible(library.categories)) { category in
                        Picker(category.title, selection: mode(of: category)) {
                            Text("As usual").tag(ReaderMode?.none)
                            ForEach(ReaderMode.allCases) { Text($0.title).tag(ReaderMode?.some($0)) }
                        }
                    }
                } header: {
                    Text("Reading mode")
                } footer: {
                    Text("How titles of a category open in the reader. A mode you pick for a single title goes first. With Fit layout to screen shape on, pages still scroll down on a tall screen.")
                }
            }
            .navigationTitle("Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Delete \(deleting?.title ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { category in
                ForEach(privacy.visible(library.categories).filter { $0.id != category.id }) { other in
                    Button("Move its titles to \(other.title)") { library.mergeCategory(category.id, into: other.id) }
                }
                Button("Just delete it", role: .destructive) { library.deleteCategory(category.id) }
            } message: { _ in
                Text("The titles in it stay in your library either way.")
            }
            .alert("Rename category", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Save") {
                    if let renaming { library.renameCategory(renaming.id, to: renameText) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
    }
}
