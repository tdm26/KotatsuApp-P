import SwiftUI

/// What each turned-on site updated last, side by side.
@MainActor
final class NewOnSitesViewModel: ObservableObject {
    @Published private(set) var rows: [GlobalSearchViewModel.SourceResult] = []
    @Published private(set) var isLoading = false
    @Published private(set) var total = 0

    /// Fewer than a search, because nobody is waiting on one answer here.
    nonisolated static let parallelSites = 5
    nonisolated static let titlesPerSite = 20

    var sitesWithTitles: [GlobalSearchViewModel.SourceResult] { rows.filter { !$0.items.isEmpty } }
    var sitesWithout: [GlobalSearchViewModel.SourceResult] { rows.filter { $0.items.isEmpty } }

    /// Recently updated titles, or the closest a site has to that.
    nonisolated static func order(for repository: MangaRepository) -> MangaSortOrder {
        let offered = repository.sortOrders
        return [.updated, .newest].first { offered.contains($0) } ?? offered.first ?? .popular
    }

    /// Rows appear as each site answers. A refresh keeps the old rows until the new ones are in.
    /// `onlyMissing` picks up where an interrupted load stopped.
    func load(_ repositories: [MangaRepository], onlyMissing: Bool = false) async {
        isLoading = true
        total = repositories.count
        defer { isLoading = false }
        let wanted = Set(repositories.map(\.source.id))
        rows.removeAll { !wanted.contains($0.source.id) }
        let shown = Set(rows.map(\.id))
        var pending = repositories.filter { !onlyMissing || !shown.contains($0.source.id) }[...]
        await withTaskGroup(of: GlobalSearchViewModel.SourceResult.self) { group in
            for _ in 0..<Self.parallelSites {
                guard let next = pending.popFirst() else { break }
                group.addTask { await Self.latest(on: next) }
            }
            while let result = await group.next() {
                if Task.isCancelled { break }
                if let index = rows.firstIndex(where: { $0.id == result.id }) {
                    // A site that fails now keeps what it showed before.
                    if !result.items.isEmpty { rows[index] = result }
                } else {
                    rows.append(result)
                }
                if let next = pending.popFirst() {
                    group.addTask { await Self.latest(on: next) }
                }
            }
            group.cancelAll()
        }
    }

    nonisolated private static func latest(on repository: MangaRepository) async -> GlobalSearchViewModel.SourceResult {
        do {
            let items = try await GlobalSearchViewModel.withTimeout(GlobalSearchViewModel.siteTimeout) {
                try await repository.listManga(query: "", order: order(for: repository), page: 0)
            }
            var seen = Set<String>()
            let unique = items.filter { seen.insert($0.key).inserted }
            return .init(source: repository.source, items: Array(unique.prefix(titlesPerSite)))
        } catch is GlobalSearchViewModel.SiteTimeout {
            return .init(source: repository.source, items: [], error: "The site took too long to answer.")
        } catch {
            return .init(source: repository.source, items: [], error: error.userMessage)
        }
    }
}

struct NewOnSitesView: View {
    let repositories: [MangaRepository]
    @StateObject private var viewModel = NewOnSitesViewModel()
    @EnvironmentObject private var library: LibraryStore
    @State private var hasLoaded = false

    var body: some View {
        let saved = Set(library.entries.map(\.id))
        List {
            if viewModel.isLoading, viewModel.rows.count < viewModel.total {
                Section {
                    ProgressView(value: Double(viewModel.rows.count), total: Double(max(viewModel.total, 1))) {
                        Text("Loaded \(viewModel.rows.count) of \(viewModel.total) sites").font(.footnote)
                    }
                }
            }
            ForEach(viewModel.sitesWithTitles) { row in
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(row.items, id: \.key) { manga in
                                NavigationLink(value: manga) {
                                    MangaGridCell(manga: manga)
                                        .frame(width: 104)
                                        .overlay(alignment: .topLeading) {
                                            if saved.contains(manga.key) { inLibraryMark }
                                        }
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint(saved.contains(manga.key) ? "In your library" : "")
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    NavigationLink(value: SourceRoute(sourceID: row.source.id)) {
                        HStack {
                            Text(row.source.name).font(.headline).foregroundStyle(Color.primary)
                            Spacer()
                            Text("See all").font(.subheadline)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        }
                    }
                    .textCase(nil)
                }
            }
            if !viewModel.sitesWithout.isEmpty {
                Section {
                    DisclosureGroup("Nothing from \(viewModel.sitesWithout.count) site(s)") {
                        ForEach(viewModel.sitesWithout) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.source.name)
                                Text(row.error ?? "The site listed no titles.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if repositories.isEmpty {
                ContentUnavailableView("No sites turned on", systemImage: "globe", description: Text("Turn some on with Find and add sites."))
            }
        }
        .navigationTitle("New on your sites")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await viewModel.load(repositories) }
        .task {
            // Coming back from a title keeps the list as it was.
            guard !hasLoaded else { return }
            await viewModel.load(repositories, onlyMissing: true)
            hasLoaded = !Task.isCancelled
        }
    }

    private var inLibraryMark: some View {
        Image(systemName: "heart.fill")
            .font(.caption2)
            .padding(5)
            .background(Circle().fill(Color.black.opacity(0.65)))
            .foregroundStyle(.white)
            .padding(6)
            .accessibilityHidden(true)
    }
}
