import SwiftUI

/// Chapters picked on a title's page, to mark, download or delete them together.
struct ChapterChoice: Equatable {
    private(set) var ids = Set<String>()
    /// The last one picked, where "Choose up to here" starts.
    private(set) var last: String?

    init(_ first: String? = nil) {
        guard let first else { return }
        ids = [first]
        last = first
    }

    mutating func toggle(_ id: String) {
        if ids.remove(id) != nil {
            if last == id { last = nil }
        } else {
            ids.insert(id)
            last = id
        }
    }

    /// Everything between the last one picked and this one, whichever comes first. `list` is what's on screen, in its order.
    mutating func extend(to id: String, in list: [String]) {
        guard let end = list.firstIndex(of: id) else { return }
        let start = last.flatMap { list.firstIndex(of: $0) } ?? end
        ids.formUnion(list[min(start, end)...max(start, end)])
        last = id
    }

    mutating func toggleAll(_ list: [String]) {
        if hasAll(list) { ids.subtract(list) } else { ids.formUnion(list) }
        last = nil
    }

    func hasAll(_ list: [String]) -> Bool { !list.isEmpty && ids.isSuperset(of: list) }
}

/// Along the bottom while chapters are being picked.
struct ChapterChoiceBar: View {
    /// The picked chapters, oldest first.
    let chapters: [Chapter]
    let manga: Manga
    let hasAll: Bool
    let toggleAll: () -> Void
    let done: () -> Void
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var downloads: DownloadManager
    @State private var confirmsDelete = false

    var body: some View {
        let unread = chapters.filter { !progressStore.isRead(chapterID: $0.id, mangaKey: manga.key) }
        let saved = chapters.filter { downloads.isDownloaded(mangaKey: manga.key, chapterID: $0.id) }
        let missing = chapters.filter { !downloads.isDownloaded(mangaKey: manga.key, chapterID: $0.id) }
        VStack(spacing: 10) {
            HStack {
                Button(hasAll ? "Choose none" : "Choose all", action: toggleAll)
                Spacer()
                Text(chapters.isEmpty ? "Tap chapters" : counted(chapters.count, "chapter")).font(.subheadline.weight(.semibold))
                Spacer()
                Button("Done", action: done).fontWeight(.semibold)
            }
            HStack(alignment: .top) {
                action("Mark read", "eye", isOff: unread.isEmpty) {
                    UndoCenter.shared.mark(true, [manga.key: unread.map(\.id)], in: progressStore)
                    done()
                }
                action("Mark unread", "eye.slash", isOff: unread.count == chapters.count) {
                    UndoCenter.shared.mark(false, [manga.key: chapters.map(\.id)], in: progressStore)
                    done()
                }
                if manga.sourceID != LocalRepository.source.id {
                    action("Download", "arrow.down.circle", isOff: missing.isEmpty) {
                        downloads.enqueue(manga: manga, chapters: missing)
                        done()
                    }
                    action("Delete", "trash", isOff: saved.isEmpty) { confirmsDelete = true }
                        .confirmationDialog("Delete the downloads of \(counted(saved.count, "chapter"))?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) {
                                downloads.delete(downloads.downloadedChapters(mangaKey: manga.key).filter { item in saved.contains { $0.id == item.chapter.id } })
                                done()
                            }
                        } message: {
                            Text("You can download them again.")
                        }
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func action(_ title: String, _ icon: String, isOff: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3).frame(height: 24)
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .disabled(isOff)
    }
}
