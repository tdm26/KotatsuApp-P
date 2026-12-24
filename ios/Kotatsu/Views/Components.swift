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
    /// Chapters left to read; nil hides the count.
    var unread: Int?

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
                .overlay(alignment: .bottomTrailing) {
                    if let unread, unread > 0 {
                        Text("\(unread) left")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.black.opacity(0.65)))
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(title: manga.title, badge: badge, progress: progress, unread: unread))
    }

    /// What VoiceOver reads for a cover: title, new chapters and how far into the chapter you are.
    static func accessibilityText(title: String, badge: Int, progress: Double?, unread: Int? = nil) -> String {
        var parts = [title]
        if badge > 0 { parts.append(badge == 1 ? "1 new chapter" : "\(badge) new chapters") }
        if let unread, unread > 0 { parts.append("\(unread) left to read") }
        if let progress, progress > 0 { parts.append("\(Int((min(progress, 1) * 100).rounded())) percent through the chapter") }
        return parts.joined(separator: ", ")
    }
}

enum GridLayout {
    static let columns = [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 12, alignment: .top)]

    /// Wider tiles (so fewer per row) when the text size is large, so titles stay readable.
    @MainActor
    static func columns(for size: DynamicTypeSize) -> [GridItem] {
        let minimum = minimumWidth(for: size) * bigScreenScale
        return [GridItem(.adaptive(minimum: minimum, maximum: max(160, minimum * 1.5)), spacing: 12, alignment: .top)]
    }

    /// Bigger covers on iPad and Mac, where there is room for them.
    @MainActor
    static var bigScreenScale: CGFloat {
        let idiom = UIDevice.current.userInterfaceIdiom
        return idiom == .pad || idiom == .mac ? 1.4 : 1
    }

    static func minimumWidth(for size: DynamicTypeSize) -> CGFloat {
        switch size {
        case ...DynamicTypeSize.large: return 104
        case .xLarge, .xxLarge: return 124
        case .xxxLarge: return 144
        default: return 170
        }
    }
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
    /// Continue reading: goes on to the next chapter when this one was read to the end.
    var resume = false
    var id: String { manga.key + "/" + chapter.id + "#" + String(startPage ?? -1) }
}

/// Holds the open chapter, so switching to another site swaps the reader in place.
private struct ReaderHost: View {
    @State var route: ReaderRoute
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var downloads: DownloadManager

    var body: some View {
        ReaderView(
            manga: route.manga,
            chapter: route.chapter,
            chapters: route.chapters,
            startPage: route.startPage,
            resume: route.resume,
            repository: registry.repository(for: route.manga.sourceID),
            progressStore: progressStore,
            downloads: downloads,
            onSwitchSite: { route = $0 }
        )
        .id(route.id)
    }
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
            ReaderHost(route: route)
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
