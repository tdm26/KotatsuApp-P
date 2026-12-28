import Foundation

/// Reading time and pages per title per day, like Android's reading statistics.
struct ReadingStatRecord: Codable, Hashable, Sendable {
    let mangaKey: String
    var mangaTitle: String
    var sourceID: String
    var tags: [String]
    /// Calendar day in the phone's time zone, "yyyy-MM-dd".
    let day: String
    var seconds: Double
    var pages: Int
}

@MainActor
final class ReadingStatsStore: ObservableObject {
    static let shared = ReadingStatsStore()

    /// Gaps longer than this between page turns count as a break, not reading time.
    static let maxGap: TimeInterval = 120

    /// Page turns are announced when the reader closes; nothing on screen shows them before that.
    private(set) var records: [ReadingStatRecord]
    private let store: JSONFileStore<[ReadingStatRecord]>?
    private let saver = BackgroundSaver(label: "stats")
    private var lastActivity: (key: String, date: Date)?

    init(store: JSONFileStore<[ReadingStatRecord]>? = JSONFileStore(filename: "stats.json")) {
        self.store = store
        records = store?.load() ?? []
    }

    static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Called on each page turn in the reader.
    func recordPage(manga: Manga, now: Date = Date()) {
        var seconds: Double = 0
        if let last = lastActivity, last.key == manga.key {
            seconds = min(max(0, now.timeIntervalSince(last.date)), Self.maxGap)
        }
        lastActivity = (manga.key, now)
        let day = Self.dayString(now)
        if let index = records.lastIndex(where: { $0.day == day && $0.mangaKey == manga.key }) {
            records[index].seconds += seconds
            records[index].pages += 1
            if !manga.tags.isEmpty { records[index].tags = manga.tags }
        } else {
            records.append(ReadingStatRecord(
                mangaKey: manga.key, mangaTitle: manga.title, sourceID: manga.sourceID,
                tags: manga.tags, day: day, seconds: seconds, pages: 1
            ))
        }
        save()
    }

    private func save() {
        guard let store else { return }
        let records = records
        saver.save { store.save(records) }
    }

    /// The reader closed: the next page turn starts a new session.
    func endSession() {
        lastActivity = nil
        objectWillChange.send()
    }

    func clear() {
        objectWillChange.send()
        records = []
        save()
    }

    // MARK: Summaries

    struct Totals: Equatable {
        var seconds: Double = 0
        var pages = 0
        var titles = 0
    }

    func totals(since: Date?, now: Date = Date()) -> Totals {
        let from = since.map { Self.dayString($0) }
        let list = records.filter { from == nil || $0.day >= from! }
        return Totals(
            seconds: list.reduce(0) { $0 + $1.seconds },
            pages: list.reduce(0) { $0 + $1.pages },
            titles: Set(list.map(\.mangaKey)).count
        )
    }

    struct DayTotal: Identifiable, Equatable {
        let date: Date
        let minutes: Double
        var id: Date { date }
    }

    func lastDays(_ count: Int, now: Date = Date(), calendar: Calendar = .current) -> [DayTotal] {
        let today = calendar.startOfDay(for: now)
        var byDay: [String: Double] = [:]
        for record in records { byDay[record.day, default: 0] += record.seconds }
        return (0..<count).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return DayTotal(date: date, minutes: (byDay[Self.dayString(date, calendar: calendar)] ?? 0) / 60)
        }
    }

    /// Days in a row with reading. Today only counts once something was read, but doesn't break the streak before that.
    func streak(now: Date = Date(), calendar: Calendar = .current) -> Int {
        let days = Set(records.filter { $0.pages > 0 }.map(\.day))
        var date = calendar.startOfDay(for: now)
        if !days.contains(Self.dayString(date, calendar: calendar)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: date) else { return 0 }
            date = yesterday
        }
        var count = 0
        while days.contains(Self.dayString(date, calendar: calendar)) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: date) else { break }
            date = previous
        }
        return count
    }

    struct TitleTotal: Identifiable, Equatable {
        let mangaKey: String
        let title: String
        let seconds: Double
        let pages: Int
        var id: String { mangaKey }
    }

    func topTitles(since: Date? = nil, limit: Int = 10) -> [TitleTotal] {
        let from = since.map { Self.dayString($0) } ?? ""
        var map: [String: TitleTotal] = [:]
        for record in records where record.day >= from {
            let old = map[record.mangaKey]
            map[record.mangaKey] = TitleTotal(
                mangaKey: record.mangaKey, title: record.mangaTitle,
                seconds: (old?.seconds ?? 0) + record.seconds, pages: (old?.pages ?? 0) + record.pages
            )
        }
        return map.values.sorted { $0.seconds == $1.seconds ? $0.pages > $1.pages : $0.seconds > $1.seconds }.prefix(limit).map { $0 }
    }

    /// Genres weighted by reading time, plus the library's genres.
    func topTags(library: [Manga], limit: Int = 8) -> [(tag: String, weight: Double)] {
        var weights: [String: (title: String, weight: Double)] = [:]
        func add(_ tag: String, _ weight: Double) {
            let key = tag.lowercased().trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { return }
            weights[key] = (weights[key]?.title ?? tag, (weights[key]?.weight ?? 0) + weight)
        }
        for record in records { for tag in record.tags { add(tag, 1 + record.seconds / 600) } }
        for manga in library { for tag in manga.tags { add(tag, 2) } }
        return weights.values.sorted { $0.weight > $1.weight }.prefix(limit).map { ($0.title, $0.weight) }
    }

    /// Days with at least `minutes` of reading, of the last `days` days.
    func daysReachingGoal(minutes: Int, days: Int, now: Date = Date()) -> Int {
        lastDays(days, now: now).filter { $0.minutes >= Double(minutes) }.count
    }

    /// How long you take for a page: of this title once enough was read, otherwise of what you read lately.
    func secondsPerPage(mangaKey: String, now: Date = Date()) -> Double? {
        func pace(_ list: [ReadingStatRecord]) -> Double? {
            let pages = list.reduce(0) { $0 + $1.pages }, seconds = list.reduce(0) { $0 + $1.seconds }
            return pages >= 30 && seconds > 0 ? seconds / Double(pages) : nil
        }
        let recently = Self.dayString(now.addingTimeInterval(-60 * 86_400))
        return pace(records.filter { $0.mangaKey == mangaKey }) ?? pace(records.filter { $0.day >= recently })
    }

    /// "4 min left", or nil when it can't be told or hardly anything is left.
    func timeLeftText(pages: Int, mangaKey: String, now: Date = Date()) -> String? {
        guard pages > 0, let pace = secondsPerPage(mangaKey: mangaKey, now: now) else { return nil }
        let minutes = Int((Double(pages) * pace / 60).rounded())
        return minutes < 1 ? nil : "\(Self.durationText(Double(minutes) * 60)) left"
    }

    /// "About 6 h to read the rest": the chapters left, taken to be as long as the one read last.
    func restText(chapters: [Chapter], read: Set<String>, place: ReadingProgress, now: Date = Date()) -> String? {
        // A very short chapter is likely a notice, which says nothing about the others.
        guard place.pageCount >= 5, let current = place.place(in: chapters), let pace = secondsPerPage(mangaKey: place.mangaKey, now: now) else { return nil }
        // The same chapter from two groups is read once.
        func name(_ chapter: Chapter) -> String { chapter.chapterNumber ?? chapter.id }
        var done: Set<String> = [name(current)], left: Set<String> = []
        for chapter in chapters {
            if read.contains(chapter.id) { done.insert(name(chapter)) } else { left.insert(name(chapter)) }
        }
        let inChapter = place.isChapterFinished || read.contains(current.id) ? 0 : place.pageCount - place.pageIndex - 1
        let minutes = (Double(left.subtracting(done).count * place.pageCount + inChapter) * pace / 60).rounded()
        guard minutes >= 1 else { return nil }
        // Minutes would look more exact than this is.
        let rounded = minutes >= 180 ? (minutes / 60).rounded() * 60 : minutes
        return "About \(Self.durationText(rounded * 60)) to read the rest"
    }

    static func durationText(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return seconds > 0 ? "<1 min" : "0 min" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
