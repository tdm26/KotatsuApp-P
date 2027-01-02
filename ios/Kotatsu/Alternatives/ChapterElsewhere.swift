import SwiftUI

/// Finds the chapter being read on other sites, for when it won't open or its pages look bad.
@MainActor
final class ChapterElsewhereViewModel: ObservableObject {
    struct Match: Identifiable, Sendable {
        let siteName: String
        let details: MangaDetails
        let chapter: Chapter
        var id: String { details.manga.key }
    }

    @Published private(set) var matches: [Match] = []
    @Published private(set) var searched = 0
    @Published private(set) var total = 0
    @Published private(set) var isSearching = false

    /// Only near-certain title matches: opening the wrong series would be worse than finding nothing.
    nonisolated static let minimumScore = 0.85
    private static let sitesAtOnce = 6

    func search(manga: Manga, chapter: Chapter, sites: [MangaRepository]) async {
        guard !isSearching else { return }
        isSearching = true
        defer { isSearching = false }
        matches = []
        searched = 0
        var waiting = sites.filter { $0.source.id != manga.sourceID && $0.source.id != LocalRepository.source.id }
        total = waiting.count
        await withTaskGroup(of: Match?.self) { group in
            func startNext() {
                guard !waiting.isEmpty, !Task.isCancelled else { return }
                let site = waiting.removeFirst()
                group.addTask { await Self.find(manga: manga, chapter: chapter, on: site) }
            }
            for _ in 0..<Self.sitesAtOnce { startNext() }
            for await match in group {
                searched += 1
                if let match { matches.append(match) }
                startNext()
            }
        }
    }

    nonisolated static func find(manga: Manga, chapter: Chapter, on site: MangaRepository) async -> Match? {
        guard let results = try? await GlobalSearchViewModel.withTimeout(GlobalSearchViewModel.siteTimeout, { try await site.searchManga(query: manga.title) }) else { return nil }
        let best = results
            .map { (manga: $0, score: AlternativesViewModel.similarity(manga.title, $0.title)) }
            .filter { $0.score >= minimumScore }
            .max { $0.score < $1.score }
        guard let id = best?.manga.id,
              let details = try? await GlobalSearchViewModel.withTimeout(GlobalSearchViewModel.siteTimeout, { try await site.mangaDetails(id: id) }),
              let found = AlternativesViewModel.matchingChapter(for: chapter, in: details.chapters) else { return nil }
        return Match(siteName: site.source.name, details: details, chapter: found)
    }
}

struct ChapterElsewhereView: View {
    let manga: Manga
    let chapter: Chapter
    let onOpen: (ChapterElsewhereViewModel.Match) -> Void
    @EnvironmentObject private var registry: SourceRegistry
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = ChapterElsewhereViewModel()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if viewModel.isSearching {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searched \(viewModel.searched) of \(viewModel.total) sites")
                                .foregroundStyle(.secondary)
                        }
                    } else if viewModel.matches.isEmpty {
                        Text(viewModel.total == 0
                             ? "Turn on more sites in Settings › Sites and content › Sources to search them."
                             : "None of your other sites has this chapter.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(viewModel.matches) { match in
                        Button {
                            dismiss()
                            onOpen(match)
                        } label: {
                            MangaRow(manga: match.details.manga, subtitle: "\(match.siteName) · \(match.chapter.displayTitle)")
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("Your library title stays on its own site. To move it, use Other sites on its page.")
                }
            }
            .navigationTitle(chapter.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { await viewModel.search(manga: manga, chapter: chapter, sites: registry.enabled) }
        }
    }
}
