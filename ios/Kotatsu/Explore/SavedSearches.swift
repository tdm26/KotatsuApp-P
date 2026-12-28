import SwiftUI

/// A search on one site with its genres, status and sort order, kept under a name.
struct SavedSearch: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    let sourceID: String
    var query = ""
    var order: String
    var tags: [String] = []
    var status: String?
    /// Missing in searches saved before these filters were there.
    var excluded: [String]?
    var kind: String?

    init(name: String, sourceID: String, query: String, order: MangaSortOrder, filter: MangaFilter) {
        self.name = name
        self.sourceID = sourceID
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.order = order.rawValue
        tags = filter.tags.sorted()
        status = filter.status?.rawValue
        excluded = filter.excluded.isEmpty ? nil : filter.excluded.sorted()
        kind = filter.kind?.rawValue
    }

    var filter: MangaFilter { MangaFilter(tags: Set(tags), status: status.flatMap(MangaStatusFilter.init(rawValue:)), excluded: Set(excluded ?? []),
                                          kind: kind.flatMap(MangaKind.init(rawValue:))) }

    /// Whether both look for the same thing, whatever they're called.
    func isSame(as other: SavedSearch) -> Bool {
        sourceID == other.sourceID && query.caseInsensitiveCompare(other.query) == .orderedSame
            && order == other.order && tags == other.tags && status == other.status
            && excluded == other.excluded && kind == other.kind
    }

    /// "Isekai, Completed, A–Z": what to call it until the user picks a name.
    static func suggestedName(query: String, order: MangaSortOrder, filter: MangaFilter, options: FilterOptions?) -> String {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let genres = (options?.tags ?? []).filter { filter.tags.contains($0.key) }.map(\.title)
        var parts: [String] = text.isEmpty ? [] : [text]
        parts.append(contentsOf: genres.prefix(3))
        parts.append(contentsOf: (options?.tags ?? []).filter { filter.excluded.contains($0.key) }.prefix(2).map { "no \($0.title)" })
        if let kind = filter.kind { parts.append(kind.rawValue.capitalized) }
        if let status = filter.status { parts.append(status.title) }
        return parts.isEmpty ? order.title : parts.joined(separator: ", ")
    }
}

@MainActor
final class SavedSearches: ObservableObject {
    static let shared = SavedSearches()

    @Published private(set) var items: [SavedSearch]
    private let file: JSONFileStore<[SavedSearch]>?

    /// Pass nil to keep nothing on disk (tests).
    init(filename: String? = "saved-searches.json") {
        file = filename.map { JSONFileStore<[SavedSearch]>(filename: $0) }
        items = file?.load() ?? []
    }

    func items(for sourceID: String) -> [SavedSearch] {
        items.filter { $0.sourceID == sourceID }
    }

    /// Saving the same search again only changes its name.
    func add(_ search: SavedSearch) {
        if let index = items.firstIndex(where: { $0.isSame(as: search) }) {
            items[index].name = search.name
        } else {
            items.append(search)
        }
        file?.save(items)
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].name = name
        file?.save(items)
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        file?.save(items)
    }

    /// Adds a backup's searches that aren't here yet.
    func merge(_ incoming: [SavedSearch]) {
        let fresh = incoming.filter { search in !items.contains { $0.id == search.id || $0.isSame(as: search) } }
        guard !fresh.isEmpty else { return }
        items += fresh
        file?.save(items)
    }
}

/// The saved searches in Explore. Tapping one opens its site with everything filled in.
struct SavedSearchesSection: View {
    @ObservedObject private var saved = SavedSearches.shared
    @EnvironmentObject private var registry: SourceRegistry
    @Binding var renaming: SavedSearch?

    var body: some View {
        // A site that left the app has nothing to open.
        let items = saved.items.filter { registry.repository(for: $0.sourceID) != nil }
        if !items.isEmpty {
            Section("Saved searches") {
                ForEach(items) { search in
                    NavigationLink(value: Screen.savedSearch(search)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(search.name).lineLimit(2)
                            Text(registry.sourceName(search.sourceID))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { saved.remove(search.id) } label: { Label("Remove", systemImage: "trash") }
                        Button { renaming = search } label: { Label("Rename", systemImage: "pencil") }
                    }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") { renaming = search }
                        Button("Remove", systemImage: "trash", role: .destructive) { saved.remove(search.id) }
                    }
                }
            }
        }
    }
}

/// Asks for a saved search's new name. Goes on the whole list, because an alert on a section can show up twice.
struct RenameSavedSearch: ViewModifier {
    @Binding var search: SavedSearch?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: search) { _, new in name = new?.name ?? name }
            .alert("Rename search", isPresented: Binding(get: { search != nil }, set: { if !$0 { search = nil } }), presenting: search) { item in
                TextField("Name", text: $name)
                Button("Save") { SavedSearches.shared.rename(item.id, to: name) }
                Button("Cancel", role: .cancel) {}
            }
    }
}

/// The bookmark button on a site's page: opens saved searches and saves the one on screen.
struct SavedSearchMenu: View {
    @ObservedObject var viewModel: SearchViewModel
    let onOpen: (SavedSearch) -> Void
    @ObservedObject private var saved = SavedSearches.shared
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        let source = viewModel.repository.source
        let current = SavedSearch(name: "", sourceID: source.id, query: viewModel.query, order: viewModel.order, filter: viewModel.filter)
        let items = saved.items(for: source.id)
        let match = items.first { $0.isSame(as: current) }
        Menu {
            if !items.isEmpty {
                Section("Saved searches") {
                    ForEach(items) { search in
                        Button { onOpen(search) } label: {
                            if search.id == match?.id { Label(search.name, systemImage: "checkmark") } else { Text(search.name) }
                        }
                    }
                }
            }
            if let match {
                Button("Remove this search", systemImage: "bookmark.slash", role: .destructive) { saved.remove(match.id) }
            } else {
                Button("Save this search", systemImage: "bookmark") {
                    name = SavedSearch.suggestedName(query: viewModel.query, order: viewModel.order, filter: viewModel.filter, options: viewModel.filterOptions)
                    isNaming = true
                }
            }
        } label: {
            Image(systemName: match == nil ? "bookmark" : "bookmark.fill")
        }
        .accessibilityLabel("Saved searches")
        .alert("Save this search", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Save") {
                let chosen = name.trimmingCharacters(in: .whitespacesAndNewlines)
                saved.add(SavedSearch(name: chosen.isEmpty ? viewModel.order.title : chosen, sourceID: source.id,
                                      query: viewModel.query, order: viewModel.order, filter: viewModel.filter))
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It keeps the words, filters and sort order, and shows up in Explore.")
        }
    }
}
