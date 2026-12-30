import SwiftUI
import UIKit

/// The chapter list inside the reader: tap the title in the top bar to jump to any chapter.
struct ReaderChapterList: View {
    let manga: Manga
    let chapters: [Chapter]
    let currentID: String
    let onSelect: (Chapter) -> Void
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var mangaKey: String { manga.key }

    private var visible: [Chapter] {
        chapters.reversed().filter { ChapterFilter.matches($0, query: query) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                let visible = self.visible, volumes = VolumeGroup.make(from: visible)
                List {
                    if volumes.isEmpty {
                        ForEach(visible) { row($0).id($0.id) }
                    } else {
                        ForEach(volumes) { group in
                            Section(group.title) { ForEach(group.chapters) { row($0).id($0.id) } }
                        }
                    }
                }
                .listStyle(.plain)
                .searchable(text: $query, prompt: "Chapter number or name")
                .onAppear { proxy.scrollTo(currentID, anchor: .center) }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func row(_ chapter: Chapter) -> some View {
        let isCurrent = chapter.id == currentID
        let isRead = progressStore.isRead(chapterID: chapter.id, mangaKey: mangaKey)
        return Button {
            onSelect(chapter)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chapter.displayTitle)
                        .fontWeight(isCurrent ? .semibold : .regular)
                        .foregroundStyle(isCurrent ? Color.accentColor : (isRead ? Color.secondary : Color.primary))
                    if let group = chapter.scanlator {
                        Text(group).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if downloads.job(mangaKey: mangaKey, chapterID: chapter.id) != nil {
                    Image(systemName: "arrow.down.circle.dotted")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Downloading")
                }
                if downloads.isDownloaded(mangaKey: mangaKey, chapterID: chapter.id) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Downloaded")
                }
                if isCurrent {
                    Image(systemName: "book.fill")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Reading now")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading) {
            Button {
                progressStore.setRead(!isRead, chapterIDs: [chapter.id], mangaKey: mangaKey)
            } label: {
                Label(isRead ? "Mark unread" : "Mark read", systemImage: isRead ? "circle" : "checkmark.circle")
            }
            .tint(.blue)
        }
        .swipeActions(edge: .trailing) {
            if manga.sourceID != LocalRepository.source.id, !downloads.isDownloaded(mangaKey: mangaKey, chapterID: chapter.id) {
                Button {
                    downloads.enqueue(manga: manga, chapters: [chapter])
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
                .tint(.green)
            }
        }
    }
}

/// Time and battery level, since the status bar is hidden while reading.
struct ReaderClock: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 8) {
                Text(context.date, style: .time)
                if let level = Self.batteryPercent { Text("\(level)%") }
            }
        }
        .onAppear { UIDevice.current.isBatteryMonitoringEnabled = true }
    }

    /// Nil when the level isn't known, as on the simulator and some Macs.
    @MainActor
    private static var batteryPercent: Int? {
        let level = UIDevice.current.batteryLevel
        return level < 0 ? nil : Int((level * 100).rounded())
    }
}
