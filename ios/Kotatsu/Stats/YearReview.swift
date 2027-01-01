import Charts
import SwiftUI

/// A year of reading, summed up.
struct YearReview: Equatable {
    let year: Int
    var seconds: Double = 0
    var pages = 0
    var titles = 0
    var days = 0
    var longestStreak = 0
    /// Minutes for each month, January first.
    var months = [Double](repeating: 0, count: 12)
    /// Without titles for adults, because the picture is made to be shown to others.
    var topTitles: [String] = []
    var topGenres: [String] = []

    /// The month with the most reading, 1 to 12.
    var busiestMonth: Int? {
        guard let most = months.max(), most > 0 else { return nil }
        return months.firstIndex(of: most).map { $0 + 1 }
    }

    /// Years with something read in them, newest first.
    static func years(in records: [ReadingStatRecord]) -> [Int] {
        Set(records.compactMap { Int($0.day.prefix(4)) }).sorted(by: >)
    }

    static func make(year: Int, records: [ReadingStatRecord], isAdult: (ReadingStatRecord) -> Bool = { _ in false }) -> YearReview {
        var review = YearReview(year: year)
        let prefix = String(format: "%04d-", year)
        let list = records.filter { $0.day.hasPrefix(prefix) && $0.pages > 0 }
        var time: [String: (title: String, seconds: Double)] = [:]
        var genres: [String: (title: String, seconds: Double)] = [:]
        for record in list {
            review.seconds += record.seconds
            review.pages += record.pages
            if let month = Int(record.day.dropFirst(5).prefix(2)), (1...12).contains(month) { review.months[month - 1] += record.seconds / 60 }
            guard !isAdult(record) else { continue }
            time[record.mangaKey] = (record.mangaTitle, (time[record.mangaKey]?.seconds ?? 0) + record.seconds)
            for tag in record.tags {
                let key = tag.lowercased().trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { continue }
                genres[key] = (genres[key]?.title ?? tag, (genres[key]?.seconds ?? 0) + record.seconds)
            }
        }
        review.titles = Set(list.map(\.mangaKey)).count
        let days = Set(list.map(\.day)).sorted()
        review.days = days.count
        review.longestStreak = longestStreak(days)
        /// Ties go by name, so the order doesn't change each time.
        func most(_ map: [String: (title: String, seconds: Double)], _ count: Int) -> [String] {
            map.values.sorted { $0.seconds == $1.seconds ? $0.title < $1.title : $0.seconds > $1.seconds }.prefix(count).map(\.title)
        }
        review.topTitles = most(time, 5)
        review.topGenres = most(genres, 3)
        return review
    }

    /// `days` are "yyyy-MM-dd", in order and without repeats.
    static func longestStreak(_ days: [String]) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        var best = 0, run = 0
        var previous: Date?
        for day in days {
            let parts = day.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { continue }
            let follows = previous.map { calendar.dateComponents([.day], from: $0, to: date).day == 1 } ?? false
            run = follows ? run + 1 : 1
            best = max(best, run)
            previous = date
        }
        return best
    }
}

/// The picture that can be shared.
struct YearReviewCard: View {
    let review: YearReview
    var showsTitles = true

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text("My year in manga").font(.headline).opacity(0.85)
                Text(String(review.year)).font(.system(size: 52, weight: .heavy, design: .rounded))
            }
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 14) {
                GridRow {
                    fact(ReadingStatsStore.durationText(review.seconds), "reading")
                    fact(review.pages.formatted(), review.pages == 1 ? "page" : "pages")
                }
                GridRow {
                    fact(review.titles.formatted(), review.titles == 1 ? "title" : "titles")
                    fact(review.days.formatted(), review.days == 1 ? "day with reading" : "days with reading")
                }
                GridRow {
                    fact("\(review.longestStreak)", review.longestStreak == 1 ? "day, longest streak" : "days, longest streak")
                    if let month = review.busiestMonth {
                        fact(Calendar.current.standaloneMonthSymbols[month - 1], "busiest month")
                    }
                }
            }
            if showsTitles, !review.topTitles.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Read the most").font(.subheadline.weight(.semibold)).opacity(0.85)
                    ForEach(Array(review.topTitles.enumerated()), id: \.offset) { index, title in
                        Text("\(index + 1). \(title)").font(.body.weight(.medium)).lineLimit(1)
                    }
                }
            }
            if !review.topGenres.isEmpty {
                Text(review.topGenres.joined(separator: " · ")).font(.subheadline).opacity(0.85)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(red: 0.16, green: 0.24, blue: 0.62), Color(red: 0.45, green: 0.16, blue: 0.52)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .accessibilityElement(children: .combine)
    }

    private func fact(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.title2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(name).font(.footnote).opacity(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct YearReviewView: View {
    @EnvironmentObject private var stats: ReadingStatsStore
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var library: LibraryStore
    @State private var year: Int?
    @State private var showsTitles = true
    @State private var shared: SharedPage?

    var body: some View {
        let years = YearReview.years(in: stats.records)
        let shown = year ?? years.first ?? Calendar.current.component(.year, from: Date())
        // Made to be shared, so private titles stay out of it also while they're open.
        let kept = PrivateCategories.shared.titles(in: library.entries)
        let review = YearReview.make(year: shown, records: named) { kept.contains($0.mangaKey) || isAdult($0) }
        List {
            Section {
                YearReviewCard(review: review, showsTitles: showsTitles)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                if years.count > 1 {
                    Picker("Year", selection: Binding(get: { shown }, set: { year = $0 })) {
                        ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                    }
                }
                Toggle("Show titles", isOn: $showsTitles)
                Button {
                    share(review)
                } label: {
                    Label("Share as a picture", systemImage: "square.and.arrow.up")
                }
            } footer: {
                Text("Titles for adults and titles in private categories are counted, but never named here.")
            }
            Section("Minutes per month") {
                Chart(Array(review.months.enumerated()), id: \.offset) { month, minutes in
                    BarMark(x: .value("Month", Calendar.current.shortStandaloneMonthSymbols[month]), y: .value("Minutes", minutes))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(height: 180)
                .padding(.vertical, 6)
            }
        }
        .navigationTitle("Year in review")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shared) { ShareSheet(items: [$0.image]).presentationDetents([.medium, .large]) }
    }

    /// With the names you gave your titles.
    private var named: [ReadingStatRecord] {
        stats.records.map { record in
            var record = record
            record.mangaTitle = PersonalLooks.shared.title(for: record.mangaKey, original: record.mangaTitle)
            return record
        }
    }

    private func isAdult(_ record: ReadingStatRecord) -> Bool {
        if registry.repository(for: record.sourceID)?.source.isAdultOnly == true { return true }
        let rating = WordPressRepository.rating(for: record.tags)
        return rating == .erotica || rating == .pornographic
    }

    private func share(_ review: YearReview) {
        let renderer = ImageRenderer(content: YearReviewCard(review: review, showsTitles: showsTitles).frame(width: 390))
        renderer.scale = 3
        shared = renderer.uiImage.map { SharedPage(image: $0) }
    }
}
