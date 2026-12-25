import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var registry: SourceRegistry
    @State private var readerRoute: ReaderRoute?
    @State private var confirmClear = false
    @State private var query = ""
    @ObservedObject private var router = AppRouter.shared

    var body: some View {
        NavigationStack {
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
                    List {
                        let days = HistoryDay.group(progressStore.entries, matching: query) { PersonalLooks.shared.name(for: $0.mangaKey) }
                        if days.isEmpty {
                            Text("Nothing in your history matches.").foregroundStyle(.secondary)
                        }
                        ForEach(days) { day in
                            Section(day.title()) {
                                ForEach(day.items) { progress in
                                    HistoryRow(progress: progress, sourceName: registry.sourceName(progress.sourceID)) {
                                        readerRoute = ReaderRoute(manga: progress.manga, chapter: progress.chapter, chapters: nil, resume: true)
                                    }
                                    .background(NavigationLink("", value: progress.manga).opacity(0))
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
                }
            }
            .navigationTitle("History")
            .navigationDestination(for: Manga.self) { MangaDetailsView(manga: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        StatsView()
                    } label: {
                        Label("Statistics", systemImage: "chart.bar")
                    }
                }
                if !progressStore.entries.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear", role: .destructive) { confirmClear = true }
                    }
                }
            }
            .confirmationDialog("Clear all reading history?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear history", role: .destructive) { progressStore.clearAll() }
            }
            .readerPresenter($readerRoute)
            .task(id: router.pending) { continueReadingIfAsked() }
        }
    }
}

/// One day of history, newest first.
struct HistoryDay: Identifiable {
    let date: Date
    var items: [ReadingProgress]
    var id: Date { date }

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
            latest = progressStore.entries.max { $0.updatedAt < $1.updatedAt }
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
    let onContinue: () -> Void
    @ObservedObject private var looks = PersonalLooks.shared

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
                HStack(spacing: 6) {
                    Text("Page \(progress.pageIndex + 1)/\(max(progress.pageCount, 1))")
                    Text("·")
                    // The day is in the section header.
                    Text(progress.updatedAt.formatted(date: .omitted, time: .shortened))
                    Text("·")
                    Text(sourceName)
                }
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
