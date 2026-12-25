import SwiftUI

/// "Similar manga" suggestions: AniList's community recommendations for the titles you read
/// most recently and the ones in your library, merged and ranked.
struct Recommendation: Identifiable, Hashable, Sendable {
    let title: String
    let coverURL: URL?
    let genres: [String]
    /// The titles of yours it was recommended for.
    var becauseOf: [String]
    var score: Int

    var id: String { LibraryStore.titleKey(title) }
}

enum RecommendationEngine {
    static let endpoint = URL(string: "https://graphql.anilist.co")!

    static let query = """
    query ($search: String) {
      Media(search: $search, type: MANGA) {
        recommendations(sort: RATING_DESC, perPage: 12) {
          nodes { rating mediaRecommendation { title { romaji english } coverImage { large } genres } }
        }
      }
    }
    """

    /// Parses one AniList answer into suggestions for `seed`.
    static func parse(_ json: Any, seed: String) -> [Recommendation] {
        guard let root = json as? [String: Any], let data = root["data"] as? [String: Any],
              let media = data["Media"] as? [String: Any],
              let recommendations = media["recommendations"] as? [String: Any],
              let nodes = recommendations["nodes"] as? [[String: Any]] else { return [] }
        return nodes.compactMap { node in
            guard let item = node["mediaRecommendation"] as? [String: Any],
                  let titles = item["title"] as? [String: Any],
                  let title = (titles["english"] as? String) ?? (titles["romaji"] as? String), !title.isEmpty else { return nil }
            let cover = ((item["coverImage"] as? [String: Any])?["large"] as? String).flatMap(URL.init(string:))
            let rating = (node["rating"] as? Int) ?? 0
            return Recommendation(title: title, coverURL: cover, genres: item["genres"] as? [String] ?? [],
                                  becauseOf: [seed], score: max(1, rating))
        }
    }

    /// Adds up suggestions that came from several of your titles and drops the ones you already have.
    static func merge(_ lists: [[Recommendation]], excluding owned: Set<String>) -> [Recommendation] {
        var merged: [String: Recommendation] = [:]
        var order: [String] = []
        for list in lists {
            for item in list where !owned.contains(item.id) && !item.id.isEmpty {
                if var existing = merged[item.id] {
                    existing.score += item.score + 10
                    existing.becauseOf += item.becauseOf.filter { !existing.becauseOf.contains($0) }
                    merged[item.id] = existing
                } else {
                    merged[item.id] = item
                    order.append(item.id)
                }
            }
        }
        return order.compactMap { merged[$0] }.sorted { $0.score > $1.score }
    }

    static func fetch(for seed: String, session: URLSession = .shared) async throws -> [Recommendation] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": ["search": seed]])
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return parse(try JSONSerialization.jsonObject(with: data), seed: seed)
    }
}

@MainActor
final class RecommendationsViewModel: ObservableObject {
    @Published private(set) var items: [Recommendation] = []
    @Published private(set) var isLoading = false
    @Published private(set) var message: String?

    /// Up to 8 titles: the most recently read first, then the newest in the library.
    nonisolated static func seeds(progress: [ReadingProgress], library: [FavouriteEntry]) -> [String] {
        var seen = Set<String>()
        let titles = progress.sorted { $0.updatedAt > $1.updatedAt }.map(\.mangaTitle)
            + library.sorted { $0.addedAt > $1.addedAt }.map(\.manga.title)
        return titles.filter { seen.insert(LibraryStore.titleKey($0)).inserted }.prefix(8).map { $0 }
    }

    func load(progress: ReadingProgressStore, library: LibraryStore) async {
        guard !isLoading else { return }
        let seeds = Self.seeds(progress: progress.entries, library: library.entries)
        guard !seeds.isEmpty else {
            message = "Read something or add titles to your library, and suggestions will show up here."
            return
        }
        isLoading = true
        message = nil
        var lists: [[Recommendation]] = []
        await withTaskGroup(of: [Recommendation].self) { group in
            for seed in seeds {
                group.addTask { (try? await RecommendationEngine.fetch(for: seed)) ?? [] }
            }
            for await list in group { lists.append(list) }
        }
        let owned = Set(library.entries.map { LibraryStore.titleKey($0.manga.title) } + progress.entries.map { LibraryStore.titleKey($0.mangaTitle) })
        items = RecommendationEngine.merge(lists, excluding: owned)
        if items.isEmpty { message = "No suggestions were found right now. Pull down to try again." }
        isLoading = false
    }
}

struct RecommendationsView: View {
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var library: LibraryStore
    @StateObject private var viewModel = RecommendationsViewModel()
    @ObservedObject private var hidden = HiddenTitles.shared

    var body: some View {
        List {
            if viewModel.isLoading && viewModel.items.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Finding titles like the ones you read…").foregroundStyle(.secondary)
                }
            }
            if let message = viewModel.message {
                Text(message).foregroundStyle(.secondary)
            }
            ForEach(viewModel.items.filter { !hidden.rules.hides(title: $0.title, tags: $0.genres) }) { item in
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
                            Text("Because you read \(item.becauseOf.prefix(2).joined(separator: " and "))")
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
                .swipeActions {
                    Button("Not interested", systemImage: "eye.slash") { hidden.hide(item.title) }
                        .tint(.gray)
                }
            }
        }
        .navigationTitle("Recommended for you")
        .refreshable { await viewModel.load(progress: progressStore, library: library) }
        .task { if viewModel.items.isEmpty { await viewModel.load(progress: progressStore, library: library) } }
        .safeAreaInset(edge: .bottom) {
            if !viewModel.items.isEmpty {
                Text("Suggestions come from AniList's community. Tap one to find it on your sites.")
                    .font(.caption2).foregroundStyle(.secondary).padding(.bottom, 4)
            }
        }
    }
}
