import SwiftUI

/// A suggested title. Tapping it looks for the title on your sites.
struct RecommendationRow: View {
    let item: Recommendation
    var showsReason = false

    var body: some View {
        NavigationLink {
            AlternativesView(manga: Manga(id: item.id, sourceID: "RECOMMENDATION", title: item.title, coverURL: item.coverURL))
                .navigationTitle(item.title)
        } label: {
            HStack(spacing: 12) {
                CoverImage(url: item.coverURL)
                    .frame(width: 52, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.headline).lineLimit(2)
                    if !item.genres.isEmpty {
                        Text(item.genres.prefix(3).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                    if showsReason {
                        Text("Because you read \(item.becauseOf.prefix(2).joined(separator: " and "))")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
        }
        .swipeActions {
            Button("Not interested", systemImage: "eye.slash") { HiddenTitles.shared.hide(item.title) }
                .tint(.gray)
        }
    }
}

/// Titles that people who liked this one recommend, without the ones you already have.
struct SimilarTitlesView: View {
    let manga: Manga
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var hidden = HiddenTitles.shared
    /// Nil while it's loading.
    @State private var items: [Recommendation]?
    @State private var failed = false

    var body: some View {
        List {
            if let items {
                let shown = items.filter { !hidden.rules.hides(title: $0.title, tags: $0.genres) }
                if shown.isEmpty {
                    Text(failed ? "The suggestions couldn't be loaded. Pull down to try again." : "Nobody has suggested titles like this one yet, or you have them all.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(shown) { RecommendationRow(item: $0) }
                } footer: {
                    if !shown.isEmpty { Text("Suggestions come from AniList's community. Tap one to find it on your sites.") }
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Finding titles like this one…").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Similar titles")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { if items == nil { await load() } }
    }

    private func load() async {
        let owned = Set(library.entries.map { LibraryStore.titleKey($0.manga.title) } + progressStore.entries.map { LibraryStore.titleKey($0.mangaTitle) })
        do {
            let found = try await RecommendationEngine.fetch(for: manga.title)
            items = RecommendationEngine.merge([found], excluding: owned.union([LibraryStore.titleKey(manga.title)]))
            failed = false
        } catch {
            guard !Task.isCancelled else { return }
            items = items ?? []
            failed = true
        }
    }
}

/// The same in a sheet of its own, for the end of the last chapter.
struct SimilarTitlesSheet: View {
    let manga: Manga
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SimilarTitlesView(manga: manga)
                .navigationDestination(for: Manga.self) { MangaDetailsView(manga: $0) }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
        }
    }
}
