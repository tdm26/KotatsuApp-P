import Charts
import SwiftUI

/// The stretch of time the statistics cover.
enum StatsPeriod: String, CaseIterable, Identifiable {
    case week, month, year, all

    var id: String { rawValue }
    var title: String {
        switch self {
        case .week: return "7 days"
        case .month: return "30 days"
        case .year: return "Year"
        case .all: return "All"
        }
    }

    /// The first day that counts, or nil for everything.
    func start(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .week: return calendar.date(byAdding: .day, value: -6, to: today)
        case .month: return calendar.date(byAdding: .day, value: -29, to: today)
        case .year: return calendar.date(byAdding: .year, value: -1, to: today)
        case .all: return nil
        }
    }
}

/// Reading statistics and suggestions, reached from the History tab.
struct StatsView: View {
    @EnvironmentObject private var stats: ReadingStatsStore
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var privacy = PrivateCategories.shared
    @State private var confirmClear = false
    @AppStorage(ReadingReminder.goalKey) private var goal = 0
    @AppStorage("kotatsu.stats.period.v1") private var period = StatsPeriod.week

    var body: some View {
        List {
            Section {
                NavigationLink(value: Screen.suggestions) {
                    Label("Popular in your genres", systemImage: "sparkles")
                }
                if !stats.records.isEmpty {
                    NavigationLink {
                        YearReviewView()
                    } label: {
                        Label("Year in review", systemImage: "calendar")
                    }
                }
                NavigationLink {
                    SavedWordsView()
                } label: {
                    Label("Saved words", systemImage: "character.book.closed")
                }
            } footer: {
                Text("Popular titles in the genres you read most, from the sites you have turned on. For titles like the ones you read, see Explore › Recommended for you.")
            }

            if stats.records.isEmpty {
                Section {
                    Text("Read a chapter and your reading time shows up here.")
                        .foregroundStyle(.secondary)
                }
            } else {
                let today = stats.totals(since: Date())
                Section("Today") {
                    LabeledContent("Read today", value: "\(ReadingStatsStore.durationText(today.seconds)) · \(today.pages) pages")
                    let streak = stats.streak()
                    if streak > 1 { LabeledContent("Reading streak", value: "\(streak) days in a row") }
                    Picker("Daily goal", selection: $goal) {
                        Text("Off").tag(0)
                        ForEach([5, 10, 15, 20, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    if goal > 0 {
                        let minutes = today.seconds / 60
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: min(minutes, Double(goal)), total: Double(goal))
                            Text(minutes >= Double(goal)
                                 ? "Goal reached. You made it on \(stats.daysReachingGoal(minutes: goal, days: 7)) of the last 7 days."
                                 : "\(Int((Double(goal) - minutes).rounded(.up))) min to go")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ReadingReminderRows()
                }

                Section("Minutes per day") {
                    Chart(stats.lastDays(14)) { day in
                        BarMark(x: .value("Day", day.date, unit: .day), y: .value("Minutes", day.minutes))
                            .foregroundStyle(Color.accentColor)
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day, count: 2)) { _ in
                            AxisValueLabel(format: .dateTime.day().month(.narrow))
                        }
                    }
                    .frame(height: 180)
                    .padding(.vertical, 6)
                }

                Section("Totals and most read") {
                    Picker("Period", selection: $period) {
                        ForEach(StatsPeriod.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    let start = period.start()
                    let totals = stats.totals(since: start)
                    LabeledContent("Time", value: ReadingStatsStore.durationText(totals.seconds))
                    LabeledContent("Pages", value: totals.pages.formatted())
                    LabeledContent("Titles", value: totals.titles.formatted())
                    ForEach(stats.topTitles(since: start, hiding: privacy.hidden(in: library.entries))) { item in
                        LabeledContent(PersonalLooks.shared.title(for: item.mangaKey, original: item.title), value: ReadingStatsStore.durationText(item.seconds))
                            .font(.subheadline)
                    }
                }

                let tags = stats.topTags(library: library.entries.map(\.manga))
                if !tags.isEmpty {
                    Section("Favourite genres") {
                        Text(tags.map(\.tag).joined(separator: " · "))
                            .font(.subheadline)
                    }
                }

                Section {
                    Button("Clear statistics", role: .destructive) { confirmClear = true }
                }
            }
        }
        .navigationTitle("Statistics")
        .confirmationDialog("Clear all reading statistics?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { stats.clear() }
        }
    }
}

@MainActor
final class SuggestionsViewModel: ObservableObject {
    struct Suggestion: Identifiable, Hashable {
        let manga: Manga
        let reason: String
        let sourceName: String
        var id: String { manga.key }
    }

    @Published private(set) var items: [Suggestion] = []
    @Published private(set) var isLoading = false
    @Published private(set) var message: String?

    func load(stats: ReadingStatsStore, library: LibraryStore, progress: ReadingProgressStore, registry: SourceRegistry) async {
        guard !isLoading else { return }
        isLoading = true
        message = nil
        defer { isLoading = false }

        let tags = stats.topTags(library: library.entries.map(\.manga), limit: 5).map(\.tag)
        guard !tags.isEmpty else {
            message = "Add a few titles to your library or read some chapters first, so the app knows which genres you like."
            items = []
            return
        }
        let known = Set(library.entries.map(\.id)).union(progress.entries.map(\.mangaKey))
        // Prefer the sites the user reads most.
        let usage = Dictionary(grouping: stats.records, by: \.sourceID).mapValues { $0.reduce(0) { $0 + $1.seconds } }
        let repositories = registry.enabled
            .sorted { (usage[$0.source.id] ?? 0) > (usage[$1.source.id] ?? 0) }
            .prefix(6)

        var found: [Suggestion] = []
        var seen = known
        await withTaskGroup(of: [Suggestion].self) { group in
            for repository in repositories {
                group.addTask {
                    guard let options = try? await repository.filterOptions() else { return [] }
                    var result: [Suggestion] = []
                    for tag in tags.prefix(3) {
                        guard let match = options.tags.first(where: { $0.title.caseInsensitiveCompare(tag) == .orderedSame }) else { continue }
                        let list = (try? await repository.listManga(query: "", order: .popular, page: 0, filter: MangaFilter(tags: [match.key]))) ?? []
                        result += list.prefix(12).map { Suggestion(manga: $0, reason: match.title, sourceName: repository.source.name) }
                    }
                    return result
                }
            }
            for await list in group {
                for item in list where seen.insert(item.manga.key).inserted {
                    found.append(item)
                }
            }
        }
        // Mix genres and sites instead of showing one site's list first.
        items = Self.interleave(found)
        if items.isEmpty {
            message = "No suggestions right now. Turn on sites that have genre filters (Settings › Sites and content › Sources) and try again."
        }
    }

    static func interleave(_ items: [Suggestion]) -> [Suggestion] {
        var groups = Dictionary(grouping: items) { "\($0.sourceName)|\($0.reason)" }.values.map { Array($0) }
        groups.sort { ($0.first?.sourceName ?? "") < ($1.first?.sourceName ?? "") }
        var result: [Suggestion] = []
        var index = 0
        while result.count < items.count {
            var added = false
            for group in groups where index < group.count {
                result.append(group[index])
                added = true
            }
            if !added { break }
            index += 1
        }
        return result
    }
}

struct SuggestionsView: View {
    @EnvironmentObject private var stats: ReadingStatsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var registry: SourceRegistry
    @StateObject private var viewModel = SuggestionsViewModel()

    var body: some View {
        List {
            if viewModel.isLoading && viewModel.items.isEmpty {
                HStack { Spacer(); ProgressView("Finding titles you may like"); Spacer() }
            } else if let message = viewModel.message {
                Text(message).foregroundStyle(.secondary)
            }
            ForEach(viewModel.items) { item in
                NavigationLink(value: Screen.manga(item.manga)) {
                    MangaRow(manga: item.manga, subtitle: "\(item.reason) · \(item.sourceName)")
                }
            }
        }
        .navigationTitle("Popular in your genres")
        .refreshable { await reload() }
        .task { if viewModel.items.isEmpty { await reload() } }
    }

    private func reload() async {
        await viewModel.load(stats: stats, library: library, progress: progressStore, registry: registry)
    }
}
