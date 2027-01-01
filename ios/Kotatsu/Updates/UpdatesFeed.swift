import SwiftUI

/// One new chapter found by an update check (Android's "Feed").
struct FeedItem: Codable, Identifiable, Hashable, Sendable {
    var manga: Manga
    var chapter: Chapter
    var foundAt: Date

    var id: String { manga.key + "/" + chapter.id }
}

/// A timeline of new chapters across every site, newest first.
@MainActor
final class UpdatesFeed: ObservableObject {
    static let shared = UpdatesFeed()
    /// Older entries are dropped so the file stays small.
    static let maxItems = 1_000

    @Published private(set) var items: [FeedItem]
    private let file: JSONFileStore<[FeedItem]>?

    init(filename: String? = "updates-feed.json") {
        file = filename.map { JSONFileStore<[FeedItem]>(filename: $0) }
        items = file?.load() ?? []
    }

    func record(_ found: [(manga: Manga, chapters: [Chapter])], now: Date = Date()) {
        let known = Set(items.map(\.id))
        // Newest chapter first within a title, so the feed reads top-down.
        let fresh = found.flatMap { entry in entry.chapters.reversed().map { FeedItem(manga: entry.manga, chapter: $0, foundAt: now) } }
            .filter { !known.contains($0.id) }
        guard !fresh.isEmpty else { return }
        items = Array((fresh + items).prefix(Self.maxItems))
        file?.save(items)
    }

    func clear() {
        items = []
        file?.save(items)
    }

    /// Filters by site, library category and read state, as the feed screen does.
    /// `titles` holds the keys of the titles in the chosen category, or nil for every category.
    static func filtered(
        _ items: [FeedItem], sourceID: String?, titles: Set<String>? = nil, hideRead: Bool, isRead: (FeedItem) -> Bool
    ) -> [FeedItem] {
        items.filter { item in
            (sourceID == nil || item.manga.sourceID == sourceID)
                && (titles?.contains(item.manga.key) ?? true)
                && (!hideRead || !isRead(item))
        }
    }

    /// A day's chapters of one title, newest first.
    struct TitleGroup: Identifiable {
        var items: [FeedItem]
        /// The oldest chapter is part of it, so a title that shows up on two days has two ids.
        var id: String { items.last?.id ?? "" }

        /// Where to start reading: the oldest chapter that isn't read yet, or the oldest.
        func next(isRead: (FeedItem) -> Bool) -> FeedItem? {
            items.last { !isRead($0) } ?? items.last
        }
    }

    /// Puts chapters of the same title together, in the order the titles first appear.
    static func byTitle(_ items: [FeedItem]) -> [TitleGroup] {
        var places: [String: Int] = [:]
        var groups: [TitleGroup] = []
        for item in items {
            if let place = places[item.manga.key] {
                groups[place].items.append(item)
            } else {
                places[item.manga.key] = groups.count
                groups.append(TitleGroup(items: [item]))
            }
        }
        return groups
    }

    /// Groups items by the day they were found, newest day first.
    static func byDay(_ items: [FeedItem], calendar: Calendar = .current) -> [(day: Date, items: [FeedItem])] {
        let groups = Dictionary(grouping: items) { calendar.startOfDay(for: $0.foundAt) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0] ?? []) }
    }
}

struct UpdatesFeedView: View {
    @ObservedObject private var feed = UpdatesFeed.shared
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @ObservedObject private var looks = PersonalLooks.shared
    @ObservedObject private var privacy = PrivateCategories.shared
    @State private var sourceID: String?
    @State private var categoryID: UUID?
    @AppStorage("kotatsu.feed.hide-read.v1") private var hideRead = false
    @State private var confirmClear = false
    @EnvironmentObject private var downloads: DownloadManager
    @State private var readerRoute: ReaderRoute?
    @State private var open: Set<String> = []

    private var visible: [FeedItem] {
        let titles = categoryID.map { Set(library.entries(in: $0).map(\.manga.key)) }
        let hidden = privacy.hidden(in: library.entries)
        return UpdatesFeed.filtered(feed.items.filter { !hidden.contains($0.manga.key) }, sourceID: sourceID, titles: titles, hideRead: hideRead) {
            progressStore.isRead(chapterID: $0.chapter.id, mangaKey: $0.manga.key)
        }
    }

    private var sources: [String] {
        Array(Set(feed.items.map(\.manga.sourceID))).sorted { registry.sourceName($0) < registry.sourceName($1) }
    }

    var body: some View {
        Group {
            if feed.items.isEmpty {
                ContentUnavailableView {
                    Label("No updates yet", systemImage: "bell")
                } description: {
                    Text("New chapters of titles in your library show up here after each update check.")
                } actions: {
                    Button("Check now") { Task { await library.checkForUpdates(using: registry) } }
                        .disabled(library.isCheckingUpdates)
                }
            } else if visible.isEmpty {
                ContentUnavailableView("Nothing matches these filters", systemImage: "line.3.horizontal.decrease.circle")
            } else {
                List {
                    ForEach(UpdatesFeed.byDay(visible), id: \.day) { group in
                        Section(HistoryDay(date: group.day, items: []).title()) {
                            ForEach(UpdatesFeed.byTitle(group.items)) { title in
                                if title.items.count == 1 {
                                    link(title.items[0])
                                } else {
                                    titleRow(title)
                                    if open.contains(title.id) {
                                        ForEach(title.items) { link($0).padding(.leading, 20) }
                                    }
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .refreshable { await library.checkForUpdates(using: registry) }
        .navigationTitle("Updates")
        .readerPresenter($readerRoute)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Screen.upcoming) {
                    Label("Upcoming", systemImage: "calendar")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Site", selection: $sourceID) {
                        Text("All sites").tag(String?.none)
                        ForEach(sources, id: \.self) { Text(registry.sourceName($0)).tag(String?.some($0)) }
                    }
                    if library.categories.count > 1 {
                        Picker("Category", selection: $categoryID) {
                            Text("All categories").tag(UUID?.none)
                            ForEach(privacy.visible(library.categories)) { Text($0.title).tag(UUID?.some($0.id)) }
                        }
                    }
                    Toggle("Hide read chapters", isOn: $hideRead)
                    Button { downloadUnread() } label: { Label("Download unread chapters", systemImage: "arrow.down.circle") }
                        .disabled(!visible.contains { !isRead($0) && !isDownloaded($0) })
                    Button { markAllRead() } label: { Label("Mark all as read", systemImage: "checkmark.circle") }
                        .disabled(visible.isEmpty)
                    Button(role: .destructive) { confirmClear = true } label: { Label("Clear updates", systemImage: "trash") }
                        .disabled(feed.items.isEmpty)
                } label: {
                    Label("Filter", systemImage: sourceID != nil || categoryID != nil || hideRead ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
        }
        .confirmationDialog("Clear the updates list?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { feed.clear() }
        }
    }

    private func link(_ item: FeedItem) -> some View {
        NavigationLink(value: Screen.manga(item.manga)) {
            row(item)
        }
        .swipeActions(edge: .leading) { markButton([item]) }
        .swipeActions(edge: .trailing) { downloadButton([item]) }
    }

    /// Several new chapters of one title. Tapping shows them; the play button starts with the oldest unread one.
    private func titleRow(_ title: UpdatesFeed.TitleGroup) -> some View {
        let first = title.items[0]
        let shown = looks.apply(first.manga)
        let unread = title.items.filter { !isRead($0) }.count
        let isOpen = open.contains(title.id)
        let summary = "\(title.items.count) new chapters" + (unread == title.items.count ? "" : unread == 0 ? ", all read" : ", \(unread) unread")
        return HStack(spacing: 12) {
            Button {
                withAnimation { if isOpen { open.remove(title.id) } else { open.insert(title.id) } }
            } label: {
                HStack(spacing: 12) {
                    CoverImage(url: shown.coverURL)
                        .frame(width: 44, height: 62)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(shown.title).font(.headline).lineLimit(1)
                        HStack(spacing: 4) {
                            Text(summary)
                            Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                        }
                        .font(.subheadline)
                        .foregroundStyle(unread == 0 ? Color.secondary : Color.primary)
                        Text(registry.sourceName(first.manga.sourceID)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(shown.title), \(summary), on \(registry.sourceName(first.manga.sourceID))")
            .accessibilityHint(isOpen ? "Hides the chapters" : "Shows the chapters")
            if let next = title.next(isRead: isRead) {
                Button {
                    readerRoute = ReaderRoute(manga: next.manga, chapter: next.chapter, chapters: nil)
                } label: {
                    Image(systemName: "play.circle.fill").font(.title2)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Read \(next.chapter.displayTitle)")
            }
        }
        .opacity(unread == 0 ? 0.6 : 1)
        .swipeActions(edge: .leading) { markButton(title.items) }
        .swipeActions(edge: .trailing) { downloadButton(title.items) }
    }

    private func markButton(_ items: [FeedItem]) -> some View {
        let read = items.allSatisfy(isRead)
        return Button {
            UndoCenter.shared.mark(!read, [items[0].manga.key: items.map(\.chapter.id)], in: progressStore)
        } label: {
            Label(read ? "Mark unread" : "Mark read", systemImage: read ? "circle" : "checkmark.circle")
        }
        .tint(.blue)
    }

    @ViewBuilder
    private func downloadButton(_ items: [FeedItem]) -> some View {
        // Oldest first, the order they're read in.
        let missing = items.reversed().filter { !isDownloaded($0) }
        if let manga = missing.first?.manga {
            Button {
                downloads.enqueue(manga: manga, chapters: missing.map(\.chapter))
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
            }
            .tint(.green)
        }
    }

    private func isRead(_ item: FeedItem) -> Bool {
        progressStore.isRead(chapterID: item.chapter.id, mangaKey: item.manga.key)
    }

    private func isDownloaded(_ item: FeedItem) -> Bool {
        downloads.isDownloaded(mangaKey: item.manga.key, chapterID: item.chapter.id)
    }

    /// Downloads what's listed now, each title's oldest chapter first.
    private func downloadUnread() {
        let wanted = visible.filter { !isRead($0) && !isDownloaded($0) }
        for items in Dictionary(grouping: wanted, by: \.manga.key).values {
            downloads.enqueue(manga: items[0].manga, chapters: items.reversed().map(\.chapter))
        }
    }

    /// Marks what's listed now, so one site's updates can be cleared on its own.
    private func markAllRead() {
        UndoCenter.shared.mark(true, Dictionary(grouping: visible, by: \.manga.key).mapValues { $0.map(\.chapter.id) }, in: progressStore)
    }

    private func row(_ item: FeedItem) -> some View {
        let read = isRead(item)
        let started = progressStore.startedText(chapterID: item.chapter.id, mangaKey: item.manga.key)
        let shown = looks.apply(item.manga)
        return HStack(spacing: 12) {
            CoverImage(url: shown.coverURL)
                .frame(width: 44, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(shown.title).font(.headline).lineLimit(1)
                Text(item.chapter.displayTitle).font(.subheadline).foregroundStyle(read ? .secondary : .primary).lineLimit(1)
                HStack(spacing: 6) {
                    if let started { Text(started).foregroundStyle(Color.accentColor) }
                    Text(registry.sourceName(item.manga.sourceID)).foregroundStyle(.secondary).lineLimit(1)
                }
                .font(.caption)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(shown.title), \(item.chapter.displayTitle)\(read ? ", read" : started.map { ", \($0)" } ?? ""), on \(registry.sourceName(item.manga.sourceID))")
            Spacer(minLength: 0)
            Button {
                readerRoute = ReaderRoute(manga: item.manga, chapter: item.chapter, chapters: nil)
            } label: {
                Image(systemName: "play.circle.fill").font(.title2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Read \(item.chapter.displayTitle)")
        }
        .opacity(read ? 0.6 : 1)
    }
}
