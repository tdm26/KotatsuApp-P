import SwiftUI
import UserNotifications

/// A daily notification to read, on days when nothing was read yet or the goal wasn't reached.
enum ReadingReminder {
    static let isOnKey = "kotatsu.stats.reminder.v1"
    /// Minutes after midnight.
    static let timeKey = "kotatsu.stats.reminder-time.v1"
    static let goalKey = "kotatsu.stats.goal.v1"
    static let defaultTime = 20 * 60
    /// It stops by itself after this many days without opening the app.
    static let daysAhead = 7

    private static let ids = (0..<daysAhead).map { "reading-reminder-\($0)" }

    /// When to remind, starting today unless that's done or too late.
    static func dates(minuteOfDay: Int, doneToday: Bool, now: Date, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return (0..<daysAhead).compactMap { offset -> Date? in
            guard !(offset == 0 && doneToday), let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let date = calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: day) else { return nil }
            return date > now ? date : nil
        }
    }

    static func isDone(seconds: Double, pages: Int, goal: Int) -> Bool {
        goal > 0 ? seconds >= Double(goal * 60) : pages > 0
    }

    /// Plans the coming week again. Called when the app is left and when the setting changes.
    @MainActor
    static func plan(stats: ReadingStatsStore = .shared, defaults: UserDefaults = .standard, now: Date = Date()) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard defaults.bool(forKey: isOnKey) else { return }
        let today = stats.totals(since: now), streak = stats.streak(now: now)
        let done = isDone(seconds: today.seconds, pages: today.pages, goal: defaults.integer(forKey: goalKey))
        let time = defaults.object(forKey: timeKey) as? Int ?? defaultTime
        for (index, date) in dates(minuteOfDay: time, doneToday: done, now: now).enumerated() {
            let content = UNMutableNotificationContent()
            content.title = "Time to read"
            // On a later day it may be over.
            let stands = index == 0 && (today.pages > 0 || Calendar.current.isDate(date, inSameDayAs: now))
            content.body = stands && streak > 1 ? "Keep your streak of \(streak) days going." : "Pick up where you left off."
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            center.add(UNNotificationRequest(identifier: ids[index], content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }
}

/// The switch and time in the statistics.
struct ReadingReminderRows: View {
    @AppStorage(ReadingReminder.isOnKey) private var isOn = false
    @AppStorage(ReadingReminder.timeKey) private var time = ReadingReminder.defaultTime
    @State private var isDenied = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Toggle("Remind me to read", isOn: $isOn)
            .onChange(of: isOn) { _, isOn in
                Task {
                    if isOn {
                        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) ?? false
                        isDenied = !allowed
                    }
                    ReadingReminder.plan()
                }
            }
        if isOn {
            DatePicker("At", selection: Binding(
                get: { Calendar.current.date(bySettingHour: time / 60, minute: time % 60, second: 0, of: Date()) ?? Date() },
                set: { date in
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                    time = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                    ReadingReminder.plan()
                }
            ), displayedComponents: .hourAndMinute)
            if isDenied {
                Button("Notifications are off. Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .font(.footnote)
            }
        }
    }
}
