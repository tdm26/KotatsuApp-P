import SwiftUI
import WidgetKit

struct ReadingGoalEntry: TimelineEntry {
    let date: Date
    let minutes: Int
    let goal: Int
    let streak: Int
}

struct ReadingGoalProvider: TimelineProvider {
    func placeholder(in context: Context) -> ReadingGoalEntry { ReadingGoalEntry(date: Date(), minutes: 12, goal: 20, streak: 4) }

    func getSnapshot(in context: Context, completion: @escaping (ReadingGoalEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : Self.entry(WidgetSnapshot.load()?.reading, at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ReadingGoalEntry>) -> Void) {
        let reading = WidgetSnapshot.load()?.reading
        let now = Date(), calendar = Calendar.current
        // The minutes start at zero again at midnight, and a day later the streak may be over.
        let midnights = (1...2).compactMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now)) }
        completion(Timeline(entries: ([now] + midnights).map { Self.entry(reading, at: $0) }, policy: .atEnd))
    }

    static func entry(_ reading: WidgetSnapshot.Reading?, at date: Date) -> ReadingGoalEntry {
        guard let reading else { return ReadingGoalEntry(date: date, minutes: 0, goal: 0, streak: 0) }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: reading.day), to: Calendar.current.startOfDay(for: date)).day ?? 0
        // A streak that already lacked today ends a day earlier.
        let lasts = reading.readToday ? 1 : 0
        return ReadingGoalEntry(date: date, minutes: days == 0 ? reading.minutes : 0, goal: reading.goal, streak: days <= lasts ? reading.streak : 0)
    }
}

struct ReadingGoalView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ReadingGoalEntry

    private var part: Double { entry.goal > 0 ? min(1, Double(entry.minutes) / Double(entry.goal)) : 0 }

    var body: some View {
        if family == .systemSmall {
            VStack(spacing: 8) {
                ring
                Label(entry.streak == 1 ? "1 day" : "\(entry.streak) days", systemImage: "flame.fill")
                    .font(.caption.bold())
                    .foregroundStyle(entry.streak > 0 ? Color.orange : Color.secondary)
                    .accessibilityLabel("Reading streak: \(entry.streak) days")
            }
            .containerBackground(.fill.tertiary, for: .widget)
        } else {
            Gauge(value: part) {
                Text("min")
            } currentValueLabel: {
                Text("\(entry.minutes)")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .containerBackground(.clear, for: .widget)
            .accessibilityLabel("\(entry.minutes) minutes read today")
        }
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 9)
            Circle().trim(from: 0, to: part)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(entry.minutes)").font(.title2.bold())
                Text(entry.goal > 0 ? "of \(entry.goal) min" : "min today").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(4)
    }
}

struct ReadingGoalWidget: Widget {
    private var families: [WidgetFamily] {
        #if targetEnvironment(macCatalyst)
        [.systemSmall]
        #else
        [.systemSmall, .accessoryCircular]
        #endif
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ReadingGoal", provider: ReadingGoalProvider()) { entry in
            ReadingGoalView(entry: entry)
        }
        .configurationDisplayName("Reading goal")
        .description("What you read today, your daily goal and your streak.")
        .supportedFamilies(families)
    }
}
