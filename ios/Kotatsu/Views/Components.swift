import SwiftUI

struct StateMessage: View {
    let title: String
    let message: String
    var systemImage: String = "exclamationmark.triangle"
    let actionTitle: String?
    let action: (() async -> Void)?

    init(title: String, message: String, systemImage: String = "exclamationmark.triangle", actionTitle: String? = nil, action: (() async -> Void)? = nil) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle) { Task { await action() } }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

struct MangaRow: View {
    let manga: Manga
    var subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: manga.coverURL)
                .frame(width: 60, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(manga.title).font(.headline).lineLimit(2)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Cover-and-title tile used in grids (Library, Explore), like Android's grid list mode.
struct MangaGridCell: View {
    let manga: Manga
    var badge: Int = 0
    var progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: manga.coverURL, cornerRadius: 8)
                .aspectRatio(13.0 / 18.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor))
                            .foregroundStyle(.white)
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let progress, progress > 0 {
                        GeometryReader { proxy in
                            Rectangle()
                                .fill(Color.accentColor)
                                .frame(width: proxy.size.width * min(progress, 1), height: 3)
                        }
                        .frame(height: 3)
                    }
                }
            Text(manga.title)
                .font(.caption.weight(.medium))
                .lineLimit(2, reservesSpace: true)
                .foregroundStyle(.primary)
        }
    }
}

enum GridLayout {
    static let columns = [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 12, alignment: .top)]
}

extension Int {
    var byteString: String {
        ByteCountFormatter.string(fromByteCount: Int64(self), countStyle: .file)
    }
}

/// Identifies one reader session so it can be shown full screen.
struct ReaderRoute: Identifiable {
    let manga: Manga
    let chapter: Chapter
    let chapters: [Chapter]?
    /// Opens at this page instead of the saved position (used by bookmarks).
    var startPage: Int? = nil
    var id: String { manga.key + "/" + chapter.id + "#" + String(startPage ?? -1) }
}

/// Presents the reader full screen from any tab.
struct ReaderPresenter: ViewModifier {
    @Binding var route: ReaderRoute?
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var readerSettings: ReaderSettingsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var contentSettings: ContentSettingsStore
    @EnvironmentObject private var bookmarks: BookmarksStore

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $route) { route in
            ReaderView(
                manga: route.manga,
                chapter: route.chapter,
                chapters: route.chapters,
                startPage: route.startPage,
                repository: registry.repository(for: route.manga.sourceID),
                progressStore: progressStore,
                downloads: downloads
            )
            .environmentObject(registry)
            .environmentObject(progressStore)
            .environmentObject(downloads)
            .environmentObject(readerSettings)
            .environmentObject(library)
            .environmentObject(contentSettings)
            .environmentObject(bookmarks)
        }
    }
}

extension View {
    func readerPresenter(_ route: Binding<ReaderRoute?>) -> some View {
        modifier(ReaderPresenter(route: route))
    }
}
