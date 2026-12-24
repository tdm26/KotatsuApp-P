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

    /// Filters by site and read state, as the feed screen does.
    static func filtered(_ items: [FeedItem], sourceID: String?, hideRead: Bool, isRead: (FeedItem) -> Bool) -> [FeedItem] {
        items.filter { item in
            (sourceID == nil || item.manga.sourceID == sourceID) && (!hideRead || !isRead(item))
        }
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
    @State private var sourceID: String?
    @AppStorage("kotatsu.feed.hide-read.v1") private var hideRead = false
    @State private var confirmClear = false
    @EnvironmentObject private var downloads: DownloadManager
    @State private var readerRoute: ReaderRoute?

    private var visible: [FeedItem] {
        UpdatesFeed.filtered(feed.items, sourceID: sourceID, hideRead: hideRead) {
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
                        Section(group.day.formatted(.relative(presentation: .named, unitsStyle: .wide)).capitalized) {
                            ForEach(group.items) { item in
                                NavigationLink(value: item.manga) {
                                    row(item)
                                }
                                .swipeActions(edge: .leading) {
                                    let read = isRead(item)
                                    Button {
                                        progressStore.setRead(!read, chapterIDs: [item.chapter.id], mangaKey: item.manga.key)
                                    } label: {
                                        Label(read ? "Mark unread" : "Mark read", systemImage: read ? "circle" : "checkmark.circle")
                                    }
                                    .tint(.blue)
                                }
                                .swipeActions(edge: .trailing) {
                                    if !downloads.isDownloaded(mangaKey: item.manga.key, chapterID: item.chapter.id) {
                                        Button {
                                            downloads.enqueue(manga: item.manga, chapters: [item.chapter])
                                        } label: {
                                            Label("Download", systemImage: "arrow.down.circle")
                                        }
                                        .tint(.green)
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
                NavigationLink {
                    UpcomingView()
                } label: {
                    Label("Upcoming", systemImage: "calendar")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Site", selection: $sourceID) {
                        Text("All sites").tag(String?.none)
                        ForEach(sources, id: \.self) { Text(registry.sourceName($0)).tag(String?.some($0)) }
                    }
                    Toggle("Hide read chapters", isOn: $hideRead)
                    Button { markAllRead() } label: { Label("Mark all as read", systemImage: "checkmark.circle") }
                        .disabled(visible.isEmpty)
                    Button(role: .destructive) { confirmClear = true } label: { Label("Clear updates", systemImage: "trash") }
                        .disabled(feed.items.isEmpty)
                } label: {
                    Label("Filter", systemImage: sourceID != nil || hideRead ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
        }
        .confirmationDialog("Clear the updates list?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { feed.clear() }
        }
    }

    private func isRead(_ item: FeedItem) -> Bool {
        progressStore.isRead(chapterID: item.chapter.id, mangaKey: item.manga.key)
    }

    /// Marks what's listed now, so one site's updates can be cleared on its own.
    private func markAllRead() {
        for (key, items) in Dictionary(grouping: visible, by: \.manga.key) {
            progressStore.setRead(true, chapterIDs: items.map(\.chapter.id), mangaKey: key)
        }
    }

    private func row(_ item: FeedItem) -> some View {
        let read = isRead(item)
        return HStack(spacing: 12) {
            CoverImage(url: item.manga.coverURL)
                .frame(width: 44, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.manga.title).font(.headline).lineLimit(1)
                Text(item.chapter.title).font(.subheadline).foregroundStyle(read ? .secondary : .primary).lineLimit(1)
                Text(registry.sourceName(item.manga.sourceID)).font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.manga.title), \(item.chapter.title)\(read ? ", read" : ""), on \(registry.sourceName(item.manga.sourceID))")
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
