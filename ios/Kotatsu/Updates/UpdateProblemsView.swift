import SwiftUI

/// A library title the last update check couldn't read, and why.
struct UpdateProblem: Identifiable, Hashable, Sendable {
    let manga: Manga
    let reason: String
    var id: String { manga.key }
}

/// Opens from the note in the library when some titles couldn't be checked.
struct UpdateProblemsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var registry: SourceRegistry

    @ObservedObject private var privacy = PrivateCategories.shared

    /// One section per site, the site with the most trouble first.
    static func bySite(_ problems: [UpdateProblem]) -> [(sourceID: String, problems: [UpdateProblem])] {
        Dictionary(grouping: problems, by: \.manga.sourceID)
            .map { (sourceID: $0.key, problems: $0.value) }
            .sorted { ($1.problems.count, $0.sourceID) < ($0.problems.count, $1.sourceID) }
    }

    var body: some View {
        let hidden = privacy.hidden(in: library.entries)
        List {
            ForEach(Self.bySite(library.updateProblems.filter { !hidden.contains($0.id) }), id: \.sourceID) { group in
                Section(registry.sourceName(group.sourceID)) {
                    ForEach(group.problems) { problem in
                        NavigationLink(value: Screen.manga(problem.manga)) {
                            MangaRow(manga: problem.manga, subtitle: problem.reason)
                        }
                    }
                }
            }
        }
        .overlay {
            if library.updateProblems.isEmpty {
                ContentUnavailableView("Everything could be checked", systemImage: "checkmark.circle")
            }
        }
        .navigationTitle("Couldn't be checked")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Check again") { Task { await library.checkForUpdates(using: registry) } }
                    .disabled(library.isCheckingUpdates)
            }
        }
    }
}
