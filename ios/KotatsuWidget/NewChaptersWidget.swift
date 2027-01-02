import SwiftUI
import UIKit
import WidgetKit

struct NewChaptersEntry: TimelineEntry {
    let date: Date
    let titles: [WidgetSnapshot.Title]
    let newChapters: Int
    let covers: [String: UIImage]
}

struct NewChaptersProvider: TimelineProvider {
    func placeholder(in context: Context) -> NewChaptersEntry { Self.preview }

    func getSnapshot(in context: Context, completion: @escaping (NewChaptersEntry) -> Void) {
        let snapshot = WidgetSnapshot.load()
        guard !context.isPreview, let snapshot else { return completion(Self.preview) }
        completion(NewChaptersEntry(date: Date(), titles: snapshot.titles ?? [], newChapters: snapshot.newChapters, covers: [:]))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NewChaptersEntry>) -> Void) {
        let snapshot = WidgetSnapshot.load()
        let titles = Array((snapshot?.titles ?? []).prefix(context.family == .systemLarge ? 6 : 3))
        Task {
            var covers: [String: UIImage] = [:]
            // One after the other: widgets have little memory, and some covers are big.
            for item in titles {
                guard let url = item.coverURL, let image = await ContinueReadingProvider.loadCover(url) else { continue }
                covers[item.mangaKey] = image
            }
            // "Tomorrow" becomes "Today" at midnight.
            let now = Date(), calendar = Calendar.current
            let midnights = (1...3).compactMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now)) }
            let entries = ([now] + midnights).map { NewChaptersEntry(date: $0, titles: titles, newChapters: snapshot?.newChapters ?? 0, covers: covers) }
            completion(Timeline(entries: entries, policy: .atEnd))
        }
    }

    private static let preview = NewChaptersEntry(date: Date(), titles: [
        .init(mangaKey: "a", title: "Your manga", coverURL: nil, newChapters: 2, expected: nil),
        .init(mangaKey: "b", title: "Another title", coverURL: nil, newChapters: 1, expected: nil),
        .init(mangaKey: "c", title: "A weekly one", coverURL: nil, newChapters: 0, expected: Date().addingTimeInterval(86_400))
    ], newChapters: 3, covers: [:])
}

struct NewChaptersView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NewChaptersEntry

    private var isLarge: Bool { family == .systemLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: isLarge ? 8 : 5) {
            HStack {
                Text(entry.newChapters > 0 ? "New chapters" : "Coming up").font(.caption.bold())
                Spacer()
                if entry.newChapters > 0 { Text("\(entry.newChapters)").font(.caption.bold()).foregroundStyle(Color.accentColor) }
            }
            if entry.titles.isEmpty {
                Spacer(minLength: 0)
                Text("New chapters of titles in your library show up here.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                ForEach(entry.titles, id: \.mangaKey) { item in
                    Link(destination: Self.titleURL(item)) { row(item) }
                }
                Spacer(minLength: 0)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "kotatsu://updates"))
    }

    private func row(_ item: WidgetSnapshot.Title) -> some View {
        HStack(spacing: 8) {
            Group {
                if let image = entry.covers[item.mangaKey] {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Rectangle().fill(Color.secondary.opacity(0.25))
                }
            }
            .frame(width: isLarge ? 32 : 22, height: isLarge ? 44 : 30)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(item.title).font(.caption).fontWeight(item.newChapters > 0 ? .semibold : .regular).lineLimit(isLarge ? 2 : 1)
            Spacer(minLength: 4)
            Text(Self.detail(item, at: entry.date)).font(.caption2).foregroundStyle(item.newChapters > 0 ? Color.accentColor : Color.secondary).lineLimit(1)
        }
    }

    static func detail(_ item: WidgetSnapshot.Title, at date: Date, calendar: Calendar = .current) -> String {
        guard item.newChapters == 0, let expected = item.expected else { return "\(item.newChapters) new" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: expected)).day ?? 0
        switch days {
        case ..<0: return "Any day now"
        case 0: return "Today"
        case 1: return "Tomorrow"
        default: return expected.formatted(.dateTime.weekday(.wide))
        }
    }

    static func titleURL(_ item: WidgetSnapshot.Title) -> URL {
        var components = URLComponents()
        components.scheme = "kotatsu"
        components.host = "title"
        components.queryItems = [URLQueryItem(name: "key", value: item.mangaKey)]
        return components.url ?? URL(string: "kotatsu://updates")!
    }
}

struct NewChaptersWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NewChapters", provider: NewChaptersProvider()) { entry in
            NewChaptersView(entry: entry)
        }
        .configurationDisplayName("New chapters")
        .description("Titles in your library with new chapters, and the ones expected this week.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}
