import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager
    @ObservedObject private var privacy = PrivateCategories.shared
    @State private var readerRoute: ReaderRoute?
    @State private var confirmClear = false
    @State private var query = ""
    @State private var onlyUnfinished = false
    @State private var sourceID: String?
    @State private var editMode = EditMode.inactive
    @State private var selected: Set<String> = []
    @ObservedObject private var router = AppRouter.shared

    private var isSelecting: Bool { editMode.isEditing }
    private var newest: ReadingProgress? { days.first?.items.first }

    private var days: [HistoryDay] {
        let hidden = privacy.hidden(in: library.entries)
        let entries = HistoryDay.filtered(progressStore.entries.filter { !hidden.contains($0.mangaKey) }, sourceID: sourceID, onlyUnfinished: onlyUnfinished)
        return HistoryDay.group(entries, matching: query) { PersonalLooks.shared.name(for: $0.mangaKey) }
    }

    /// Known for library titles only.
    private func unread(_ mangaKey: String) -> Int? {
        library.entry(for: mangaKey).flatMap { UnreadCounts.shared.count($0, read: progressStore.readChapters[mangaKey] ?? []) }
    }

    private var sources: [String] {
        Set(progressStore.entries.map(\.sourceID)).sorted { registry.sourceName($0) < registry.sourceName($1) }
    }

    private func stopSelecting() {
        selected = []
        withAnimation { editMode = .inactive }
    }

    @State private var path: [Screen] = []

    var body: some View {
        ScreenStack(path: $path) {
            Group {
                if progressStore.entries.isEmpty {
                    ContentUnavailableView(
                        progressStore.incognito ? "Incognito mode is on" : "No reading history",
                        systemImage: progressStore.incognito ? "eyeglasses" : "clock",
                        description: Text(progressStore.incognito
                            ? "Turn off incognito mode in Settings to save what you read."
                            : "Open a chapter to start tracking your reading progress.")
                    )
                } else {
                    let days = self.days
                    List(selection: $selected) {
                        if days.isEmpty {
                            Text("Nothing in your history matches.").foregroundStyle(.secondary)
                        }
                        ForEach(days) { day in
                            Section(day.title()) {
                                ForEach(day.items) { progress in
                                    HistoryRow(progress: progress, sourceName: registry.sourceName(progress.sourceID), unread: unread(progress.mangaKey)) {
                                        readerRoute = ReaderRoute(manga: progress.manga, chapter: progress.chapter, chapters: nil, resume: true)
                                    }
                                    .background {
                                        if !isSelecting { NavigationLink("", value: Screen.manga(progress.manga)).opacity(0) }
                                    }
                                    .tag(progress.mangaKey)
                                    .swipeActions {
                                        Button(role: .destructive) {
                                            UndoCenter.shared.remove(progress, from: progressStore)
                                        } label: {
                                            Label("Remove", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .searchable(text: $query, prompt: "Search history")
                    .listStyle(.plain)
                    .environment(\.editMode, $editMode)
                }
            }
            .navigationTitle(isSelecting && !selected.isEmpty ? "\(selected.count) selected" : "History")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: Screen.statistics) {
                        Label("Statistics", systemImage: "chart.bar")
                    }
                }
                if isSelecting {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) {
                            UndoCenter.shared.remove(selected, from: progressStore)
                            stopSelecting()
                        } label: {
                            Label("Remove selected", systemImage: "trash")
                        }
                        .disabled(selected.isEmpty)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { stopSelecting() }
                    }
                } else if !progressStore.entries.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Toggle("Only chapters I didn't finish", isOn: $onlyUnfinished)
                            Picker("Site", selection: $sourceID) {
                                Text("All sites").tag(String?.none)
                                ForEach(sources, id: \.self) { Text(registry.sourceName($0)).tag(String?.some($0)) }
                            }
                            .pickerStyle(.menu)
                            Divider()
                            Button("Select", systemImage: "checkmark.circle") { withAnimation { editMode = .active } }
                            Button("Clear history", systemImage: "trash", role: .destructive) { confirmClear = true }
                        } label: {
                            Label("History options", systemImage: onlyUnfinished || sourceID != nil ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        }
                    }
                }
            }
            .confirmationDialog("Clear all reading history?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear history", role: .destructive) {
                    progressStore.clearAll()
                    WaitingPlaces.shared.clearHistory()
                }
            }
            .readerPresenter($readerRoute)
            .task(id: router.pending) { continueReadingIfAsked() }
            .task(id: newest?.updatedAt) { if let newest { await PageLists.shared.warmUp(newest, registry: registry, downloads: downloads) } }
        }
    }
}

/// One day of history, newest first.
struct HistoryDay: Identifiable {
    let date: Date
    var items: [ReadingProgress]
    var id: Date { date }

    static func filtered(_ entries: [ReadingProgress], sourceID: String?, onlyUnfinished: Bool) -> [ReadingProgress] {
        entries.filter { (sourceID == nil || $0.sourceID == sourceID) && (!onlyUnfinished || !$0.isChapterFinished) }
    }

    static func group(_ entries: [ReadingProgress], matching query: String = "", calendar: Calendar = .current,
                      ownName: (ReadingProgress) -> String = { _ in "" }) -> [HistoryDay] {
        let text = query.trimmingCharacters(in: .whitespaces)
        let matching = text.isEmpty ? entries : entries.filter {
            $0.mangaTitle.localizedCaseInsensitiveContains(text) || ownName($0).localizedCaseInsensitiveContains(text)
        }
        return Dictionary(grouping: matching) { calendar.startOfDay(for: $0.updatedAt) }
            .map { HistoryDay(date: $0.key, items: $0.value.sorted { $0.updatedAt > $1.updatedAt }) }
            .sorted { $0.date > $1.date }
    }

    func title(calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

extension HistoryView {
    /// "Continue reading" from Shortcuts, Siri, the widget or a notification: opens the chapter that was left.
    private func continueReadingIfAsked() {
        let latest: ReadingProgress?
        switch router.pending {
        case .continueReading:
            let hidden = privacy.hidden(in: library.entries)
            latest = progressStore.entries.filter { !hidden.contains($0.mangaKey) }.max { $0.updatedAt < $1.updatedAt }
        case let .read(key):
            latest = progressStore.progress(for: key)
            if latest == nil {
                // Never opened before: show its page instead.
                router.pending = .title(key)
                return
            }
        default:
            return
        }
        router.pending = nil
        guard let latest else { return }
        readerRoute = ReaderRoute(manga: latest.manga, chapter: latest.chapter, chapters: nil, resume: true)
    }
}

private struct HistoryRow: View {
    let progress: ReadingProgress
    let sourceName: String
    let unread: Int?
    let onContinue: () -> Void
    @ObservedObject private var looks = PersonalLooks.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    /// One text, so large letters go on in the next line. The day is in the section header.
    private var caption: Text {
        let parts = [progress.pageText, progress.updatedAt.formatted(date: .omitted, time: .shortened), sourceName]
        let text = Text(verbatim: parts.joined(separator: " · "))
        guard let unread, unread > 0 else { return text }
        return text + Text(verbatim: " · ") + Text("\(unread) unread").foregroundStyle(Color.accentColor)
    }

    var body: some View {
        let shown = looks.apply(progress.manga)
        HStack(spacing: 12) {
            CoverImage(url: shown.coverURL)
                .frame(width: 52, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(shown.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(progress.chapter.displayTitle)
                    .font(.subheadline)
                    .lineLimit(1)
                caption
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .font(.caption)
                .foregroundStyle(.secondary)
                ProgressView(value: progress.fraction)
                    .tint(Color.accentColor)
            }
            Button(action: onContinue) {
                Image(systemName: "play.circle.fill")
                    .font(.title)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Continue reading")
        }
        .padding(.vertical, 4)
    }
}
