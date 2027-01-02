import SwiftUI

/// The pages just before the place in a title, to pick up the story again after a break. Nothing after the
/// place is shown, and looking doesn't change where you are.
enum LookBack {
    static let pageCount = 8
    /// Offered on the title's page by itself after this long.
    static let longBreak: TimeInterval = 14 * 86_400

    static func isOffered(_ progress: ReadingProgress, now: Date = Date()) -> Bool {
        now.timeIntervalSince(progress.updatedAt) >= longBreak
    }

    /// How many of the chapter's pages were read. The page the place is on may not have been.
    static func readPages(_ progress: ReadingProgress, of count: Int) -> Int {
        progress.isChapterFinished ? count : min(progress.pageIndex, count)
    }

    struct Part: Identifiable, Sendable {
        let chapter: Chapter
        let pages: [Page]
        var id: String { chapter.id }
    }

    /// The last pages read, going back into the chapter before when the place is near a chapter's start.
    @MainActor
    static func load(progress: ReadingProgress, chapters: [Chapter], count: Int = pageCount, pages: (Chapter) async throws -> [Page]) async throws -> [Part] {
        let current = progress.place(in: chapters) ?? progress.chapter
        let all = try await pages(current)
        let read = Array(all.prefix(readPages(progress, of: all.count)).suffix(count))
        var parts = read.isEmpty ? [] : [Part(chapter: current, pages: read)]
        if read.count < count, let before = ChapterNavigator.previous(before: current, in: chapters, skipDuplicates: true) {
            do {
                let last = Array(try await pages(before).suffix(count - read.count))
                if !last.isEmpty { parts.insert(Part(chapter: before, pages: last), at: 0) }
            } catch where !parts.isEmpty {
                // What was read of this chapter is still worth showing.
            }
        }
        return parts
    }
}

struct LookBackView: View {
    let manga: Manga
    let progress: ReadingProgress
    let chapters: [Chapter]
    /// Called just before this closes.
    let onContinue: () -> Void

    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var parts: [LookBack.Part]?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !manga.description.isEmpty {
                        DescriptionText(text: manga.description).padding(.horizontal)
                    }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "wifi.exclamationmark")
                            .foregroundStyle(.secondary)
                            .padding()
                        Button("Try again") { Task { await load() } }.padding(.horizontal)
                    } else if let parts {
                        if parts.isEmpty {
                            Text("You're at the start of this title, so there's nothing to look back at yet.")
                                .foregroundStyle(.secondary)
                                .padding()
                        }
                        if !parts.isEmpty, StoryRecap.isAvailable {
                            StoryRecapView(title: manga.title, rightToLeft: isRightToLeft) { try await lastPages(StoryRecap.pageCount).flatMap(\.pages) }.padding(.horizontal)
                        }
                        ForEach(parts) { part in
                            Text(part.chapter.displayTitle).font(.headline).padding(.horizontal)
                            ForEach(part.pages) { LookBackPage(page: $0) }
                        }
                    } else {
                        ProgressView("Loading the last pages you read").frame(maxWidth: .infinity).padding(40)
                    }
                    Button {
                        onContinue()
                        dismiss()
                    } label: {
                        Text("Continue reading").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding()
                }
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Where you were")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { if parts == nil { await load() } }
        }
    }

    private var isRightToLeft: Bool {
        let own = library.entry(for: manga.key)?.categoryIDs ?? []
        // In two categories, the first one in the library's order counts.
        let categories = library.categories.map(\.id).filter(own.contains)
        return ReaderSettingsStore.shared.mode(for: manga.key, tags: manga.tags, categories: categories) == .rightToLeft
    }

    private func load() async {
        errorMessage = nil
        do {
            parts = try await lastPages(LookBack.pageCount)
        } catch {
            errorMessage = error.userMessage
        }
    }

    private func lastPages(_ count: Int) async throws -> [LookBack.Part] {
        let repository = registry.filledRepository(for: manga.sourceID)
        return try await LookBack.load(progress: progress, chapters: chapters, count: count) { chapter in
            if let saved = downloads.localPages(mangaKey: manga.key, chapterID: chapter.id) { return saved }
            guard let repository else { throw RepositoryError.unavailable("This title's site isn't available, and the chapter isn't downloaded.") }
            return try await repository.chapterPages(chapterID: chapter.id)
        }
    }
}

private struct LookBackPage: View {
    let page: Page
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Color.secondary.opacity(0.15)
                    .aspectRatio(0.7, contentMode: .fit)
                    .overlay { if failed { Image(systemName: "photo").foregroundStyle(.secondary) } else { ProgressView() } }
            }
        }
        .frame(maxWidth: .infinity)
        .task {
            guard image == nil else { return }
            failed = false
            do { image = try await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: 1200) } catch { failed = true }
        }
        .accessibilityLabel("Page \(page.index + 1)")
    }
}
