import SwiftUI

/// Where a tap on a genre or author on a title's page leads.
enum TitleTopic: Hashable {
    /// A genre's titles on the site the title is from.
    case genre(String)
    /// The library, searched with this text.
    case library(String)

    /// The site's own genre for a name on a title's page: sites write "Sci-Fi" here and "Sci fi" there.
    static func tag(named name: String, in tags: [FilterTag]) -> FilterTag? {
        let wanted = key(name)
        guard !wanted.isEmpty else { return nil }
        return tags.first { key($0.title) == wanted } ?? tags.first { key($0.key) == wanted }
    }

    private static func key(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// A library search for a name with spaces or quotes in it.
    static func search(_ field: String, _ name: String) -> String {
        "\(field):\"\(name.replacingOccurrences(of: "\"", with: ""))\""
    }
}

struct TitleTopicView: View {
    let topic: TitleTopic
    let sourceID: String
    @EnvironmentObject private var registry: SourceRegistry

    var body: some View {
        switch topic {
        case .library(let query):
            LibraryMatchesView(query: query)
        case .genre(let name):
            if let repository = registry.repository(for: sourceID) {
                GenreOnSiteView(name: name, repository: repository)
            }
        }
    }
}

/// Looks up the site's own name for a genre, then shows its titles.
private struct GenreOnSiteView: View {
    let name: String
    let repository: MangaRepository
    @State private var search: SavedSearch?
    @State private var error: String?
    @State private var isMissing = false

    var body: some View {
        if let search {
            SourceBrowseView(repository: repository, saved: search)
        } else if let error {
            StateMessage(title: "Could not load the genres", message: error, actionTitle: "Try again") {
                self.error = nil
                await load()
            }
        } else if isMissing {
            StateMessage(title: "Can't look by this genre", message: "\(repository.source.name) has no list of \(name) titles that the app can open.", systemImage: "tag")
        } else {
            ProgressView("Loading \(name)")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task { await load() }
        }
    }

    private func load() async {
        do {
            let options = try await repository.filterOptions()
            guard let tag = TitleTopic.tag(named: name, in: options.tags) else {
                isMissing = true
                return
            }
            search = SavedSearch(name: tag.title, sourceID: repository.source.id, query: "", order: repository.sortOrders.first ?? .popular, filter: MangaFilter(tags: [tag.key]))
        } catch is CancellationError {
        } catch {
            self.error = error.userMessage
        }
    }
}

/// Library titles that match a search, on a page of their own.
private struct LibraryMatchesView: View {
    let query: String
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var registry: SourceRegistry
    @ObservedObject private var looks = PersonalLooks.shared

    var body: some View {
        let hidden = PrivateCategories.shared.hidden(in: library.entries)
        let found = library.entries(in: nil).filter { !hidden.contains($0.id) && looks.described($0).matches(query, siteName: registry.sourceName($0.manga.sourceID), note: "") }
        List(found) { LibraryCopyRow(entry: $0, title: looks.title(for: $0.id, original: $0.manga.title)) }
            .overlay {
                if found.isEmpty { StateMessage(title: "Nothing in your library", message: "None of your titles match.", systemImage: "heart") }
            }
            .navigationTitle("In your library")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// A library title with its cover and site.
struct LibraryCopyRow: View {
    let entry: FavouriteEntry
    let title: String
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @ObservedObject private var looks = PersonalLooks.shared

    var body: some View {
        NavigationLink(value: Screen.manga(entry.manga)) {
            HStack(spacing: 12) {
                CoverImage(url: looks.coverURL(for: entry.id) ?? entry.manga.coverURL, cornerRadius: 6)
                    .frame(width: 48, height: 68)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).lineLimit(2)
                    Text(registry.sourceName(entry.manga.sourceID)).font(.caption).foregroundStyle(.secondary)
                    Text(details).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var details: String {
        let count = entry.knownChapterIDs.count
        let chapters = count == 0 ? nil : count == 1 ? "1 chapter" : "\(count) chapters"
        let place = progressStore.progress(for: entry.id).map { "you're at \($0.chapter.displayTitle)" } ?? "not started"
        return [chapters, place].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Library › ⋯ › Find duplicates: the same title from more than one site.
struct DuplicatesView: View {
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var looks = PersonalLooks.shared

    var body: some View {
        let groups = library.duplicateGroups(tracked: Tracker.entries)
        List {
            ForEach(groups, id: \.first?.id) { group in
                Section(group.first.map { looks.title(for: $0.id, original: $0.manga.title) } ?? "") {
                    ForEach(group) { entry in
                        LibraryCopyRow(entry: entry, title: entry.manga.title)
                            .swipeActions {
                                Button("Remove", systemImage: "heart.slash", role: .destructive) {
                                    UndoCenter.shared.remove([entry.id], from: library)
                                }
                            }
                            .contextMenu {
                                Button("Remove from library", systemImage: "heart.slash", role: .destructive) {
                                    UndoCenter.shared.remove([entry.id], from: library)
                                }
                            }
                    }
                }
            }
            if !groups.isEmpty {
                Section {} footer: {
                    Text("Swipe a copy to the left to remove it. What you read of it stays in your history.")
                }
            }
        }
        .overlay {
            if groups.isEmpty { StateMessage(title: "No duplicates", message: "Every title is in your library once.", systemImage: "checkmark.circle") }
        }
        .navigationTitle("Duplicates")
        .navigationBarTitleDisplayMode(.inline)
    }
}
