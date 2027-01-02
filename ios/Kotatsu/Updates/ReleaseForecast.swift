import SwiftUI

/// Guesses when the next chapter comes out from how far apart the last ones were, like Mihon's "Upcoming".
struct ReleaseForecast: Equatable, Sendable {
    /// Usual number of days between releases.
    let interval: Int
    /// The day the next chapter is expected; can be a little in the past when it's late.
    let expected: Date

    /// How many recent release dates are kept for each title.
    static let datesKept = 12
    private static let day = 86_400.0

    static func recentDates(in chapters: [Chapter]) -> [Date] {
        Array(chapters.compactMap(\.publishedAt).sorted(by: >).prefix(datesKept))
    }

    /// Nil when there's too little to go on, releases are too irregular, or the series seems to be on a break.
    static func make(from dates: [Date], now: Date = Date(), calendar: Calendar = .current) -> ReleaseForecast? {
        // Several chapters on one day are one release.
        let days = Set(dates.filter { $0 <= now }.map { calendar.startOfDay(for: $0) }).sorted()
        guard days.count >= 4, let last = days.last else { return nil }
        let gaps = zip(days, days.dropFirst()).map { ($1.timeIntervalSince($0) / day).rounded() }.sorted()
        let usual = gaps[gaps.count / 2]
        guard usual <= 45 else { return nil }
        // At least half of the gaps have to be close to the usual one, or the guess means nothing.
        let close = gaps.filter { abs($0 - usual) <= max(1, usual * 0.35) }.count
        guard close * 2 >= gaps.count, let expected = calendar.date(byAdding: .day, value: Int(usual), to: last) else { return nil }
        let daysLate = now.timeIntervalSince(expected) / day
        guard daysLate <= max(3, usual) else { return nil }
        return ReleaseForecast(interval: Int(usual), expected: expected)
    }

    func dayText(now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: expected)).day ?? 0
        switch days {
        case ..<0: return "Any day now"
        case 0: return "Today"
        case 1: return "Tomorrow"
        case 2...6: return expected.formatted(.dateTime.weekday(.wide))
        default: return expected.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }

    var intervalText: String {
        switch interval {
        case 1: return "Usually daily"
        case 7: return "Usually weekly"
        case 14: return "Usually every 2 weeks"
        default: return "Usually every \(interval) days"
        }
    }
}

/// Library titles by the day their next chapter is expected.
struct UpcomingView: View {
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var privacy = PrivateCategories.shared
    @State private var categoryID: UUID?

    private struct DayGroup: Identifiable {
        let day: String
        var items: [(entry: FavouriteEntry, forecast: ReleaseForecast)]
        var id: String { day }
    }

    private var groups: [DayGroup] {
        let entries = categoryID.map { library.entries(in: $0) } ?? library.entries
        let hidden = privacy.hidden(in: library.entries)
        let items = entries.filter { !hidden.contains($0.id) }.compactMap { entry in entry.forecast().map { (entry: entry, forecast: $0) } }
            .sorted { $0.forecast.expected < $1.forecast.expected }
        var groups: [DayGroup] = []
        for item in items {
            let day = item.forecast.dayText()
            if groups.last?.day == day {
                groups[groups.count - 1].items.append(item)
            } else {
                groups.append(DayGroup(day: day, items: [item]))
            }
        }
        return groups
    }

    var body: some View {
        let groups = groups
        List {
            ForEach(groups) { group in
                Section(group.day) {
                    ForEach(group.items, id: \.entry.id) { item in
                        NavigationLink(value: Screen.manga(item.entry.manga)) {
                            MangaRow(manga: item.entry.manga, subtitle: item.forecast.intervalText)
                        }
                    }
                }
            }
            if !groups.isEmpty {
                Section {} footer: {
                    Text("These are guesses from how often each title got new chapters lately.")
                }
            }
        }
        .overlay {
            if groups.isEmpty, categoryID != nil {
                ContentUnavailableView("Nothing expected in this category", systemImage: "line.3.horizontal.decrease.circle")
            } else if groups.isEmpty {
                ContentUnavailableView("Nothing to expect yet", systemImage: "calendar",
                                       description: Text("After an update check, titles in your library that get chapters regularly show up here."))
            }
        }
        .navigationTitle("Upcoming")
        .toolbar {
            if library.categories.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Category", selection: $categoryID) {
                            Text("All categories").tag(UUID?.none)
                            ForEach(privacy.visible(library.categories)) { Text($0.title).tag(UUID?.some($0.id)) }
                        }
                    } label: {
                        Label("Filter", systemImage: categoryID != nil ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }
                }
            }
        }
    }
}
