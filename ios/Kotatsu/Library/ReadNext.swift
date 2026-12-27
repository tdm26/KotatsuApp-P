import SwiftUI

/// A title waiting to be read. A removed one stays with a mark, so removing syncs too.
struct ReadNextItem: Codable, Equatable, Identifiable, Sendable {
    var manga: Manga
    var updatedAt: Date
    var isRemoved = false

    var id: String { manga.key }
}

/// The "Read next" list: titles lined up for later. One leaves it by itself once you read it.
@MainActor
final class ReadNextList: ObservableObject {
    static let shared = ReadNextList()

    /// By title, with the removed ones.
    @Published private(set) var all: [String: ReadNextItem]
    private let file: JSONFileStore<[String: ReadNextItem]>?

    /// Pass nil to keep the list in memory only (tests).
    init(filename: String? = "read-next.json") {
        file = filename.map { JSONFileStore(filename: $0) }
        all = file?.load() ?? [:]
    }

    /// The first one added comes first. `lastRead` tells when a title was last read.
    func waiting(lastRead: (String) -> Date?) -> [Manga] {
        all.values
            .filter { !$0.isRemoved && (lastRead($0.id) ?? .distantPast) < $0.updatedAt }
            .sorted { ($0.updatedAt, $0.id) < ($1.updatedAt, $1.id) }
            .map(\.manga)
    }

    func add(_ manga: Manga, now: Date = Date()) {
        all[manga.key] = ReadNextItem(manga: manga, updatedAt: now)
        file?.save(all)
    }

    func remove(_ mangaKey: String, now: Date = Date()) {
        guard var item = all[mangaKey] else { return }
        item.isRemoved = true
        item.updatedAt = now
        all[mangaKey] = item
        file?.save(all)
    }

    func clear() {
        all = [:]
        file?.save(all)
    }

    /// Takes titles from a backup or another device; the newest change to each wins.
    func merge(_ incoming: [String: ReadNextItem]) {
        let newer = incoming.filter { $0.value.updatedAt > (all[$0.key]?.updatedAt ?? .distantPast) }
        guard !newer.isEmpty else { return }
        all.merge(newer) { $1 }
        file?.save(all)
    }
}

/// "Add to Read next" for a title's menus.
struct ReadNextButton: View {
    let manga: Manga
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @ObservedObject private var list = ReadNextList.shared

    var body: some View {
        if list.waiting(lastRead: { progressStore.progress(for: $0)?.updatedAt }).contains(where: { $0.key == manga.key }) {
            Button { list.remove(manga.key) } label: { Label("Remove from Read next", systemImage: "text.badge.minus") }
        } else {
            Button { list.add(manga) } label: { Label("Add to Read next", systemImage: "text.badge.plus") }
        }
    }
}

/// The list as a row of covers at the top of the library.
struct ReadNextRow: View {
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var privacy = PrivateCategories.shared
    @ObservedObject private var list = ReadNextList.shared
    @ObservedObject private var looks = PersonalLooks.shared

    var body: some View {
        let hidden = privacy.hidden(in: library.entries)
        let waiting = list.waiting { progressStore.progress(for: $0)?.updatedAt }.filter { !hidden.contains($0.key) }
        if !waiting.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Read next").font(.headline).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(waiting, id: \.key) { manga in
                            let shown = looks.apply(manga)
                            NavigationLink(value: Screen.manga(manga)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    CoverImage(url: shown.coverURL, cornerRadius: 8)
                                        .frame(width: 84, height: 116)
                                    Text(shown.title).font(.caption.weight(.medium)).lineLimit(1)
                                }
                                .frame(width: 84)
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .ignore)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel(shown.title)
                            .contextMenu { ReadNextButton(manga: manga) }
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.bottom, 12)
        }
    }
}

/// The next title's page in a sheet, for the end of the last chapter.
struct ReadNextSheet: View {
    let manga: Manga
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Screen] = []

    var body: some View {
        ScreenStack(path: $path) {
            MangaDetailsView(manga: manga)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
        }
    }
}
