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
          nodes { rating mediaRecommendation { title { romaji english } coverImage { large } genres isAdult } }
        }
      }
    }
    """

    /// Parses one AniList answer into suggestions for `seed`.
    static func parse(_ json: Any, seed: String, allowsAdult: Bool = false) -> [Recommendation] {
        guard let root = json as? [String: Any], let data = root["data"] as? [String: Any],
              let media = data["Media"] as? [String: Any],
              let recommendations = media["recommendations"] as? [String: Any],
              let nodes = recommendations["nodes"] as? [[String: Any]] else { return [] }
        return nodes.compactMap { node in
            guard let item = node["mediaRecommendation"] as? [String: Any], allowsAdult || item["isAdult"] as? Bool != true,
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
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // AniList says "not found" when it doesn't know the title.
        if status == 404 { return [] }
        guard status == 200 else { throw RepositoryError.requestFailed("AniList returned HTTP \(status)") }
        return parse(try JSONSerialization.jsonObject(with: data), seed: seed,
                         allowsAdult: ContentFilterMode.current(.standard).policy.allows(.pornographic))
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
        // The suggestions name the titles they come from.
        let hidden = PrivateCategories.shared.hidden(in: library.entries)
        let seeds = Self.seeds(progress: progress.entries.filter { !hidden.contains($0.mangaKey) }, library: library.entries.filter { !hidden.contains($0.id) })
        guard !seeds.isEmpty else {
            message = "Read something or add titles to your library, and suggestions will show up here."
            return
        }
        isLoading = true
        message = nil
        defer { isLoading = false }
        var lists: [[Recommendation]] = []
        await withTaskGroup(of: [Recommendation]?.self) { group in
            for seed in seeds {
                group.addTask { try? await RecommendationEngine.fetch(for: seed) }
            }
            for await list in group { if let list { lists.append(list) } }
        }
        if Task.isCancelled { return }
        // Without an answer, what was there before stays.
        guard !lists.isEmpty else {
            if items.isEmpty { message = "AniList didn't answer. Check your connection, then pull down to try again." }
            return
        }
        let owned = Set(library.entries.map { LibraryStore.titleKey($0.manga.title) } + progress.entries.map { LibraryStore.titleKey($0.mangaTitle) })
        items = RecommendationEngine.merge(lists, excluding: owned)
        if items.isEmpty { message = "No suggestions were found right now. Pull down to try again." }
    }
}

struct RecommendationsView: View {
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var library: LibraryStore
    @StateObject private var viewModel = RecommendationsViewModel()
    @ObservedObject private var hidden = HiddenTitles.shared

    var body: some View {
        List {
            NavigationLink(value: Screen.suggestions) {
                Label("Popular in your genres", systemImage: "flame")
            }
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
                RecommendationRow(item: item, showsReason: true)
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
