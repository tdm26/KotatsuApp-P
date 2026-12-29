import SwiftUI
import UIKit
import WidgetKit

struct ContinueReadingEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let covers: [String: UIImage]
}

struct ContinueReadingProvider: TimelineProvider {
    func placeholder(in context: Context) -> ContinueReadingEntry {
        ContinueReadingEntry(date: Date(), snapshot: .preview, covers: [:])
    }

    func getSnapshot(in context: Context, completion: @escaping (ContinueReadingEntry) -> Void) {
        completion(ContinueReadingEntry(date: Date(), snapshot: WidgetSnapshot.load() ?? .preview, covers: [:]))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ContinueReadingEntry>) -> Void) {
        let snapshot = WidgetSnapshot.load()
        Task {
            var covers: [String: UIImage] = [:]
            for item in snapshot?.recent.prefix(3) ?? [] {
                guard let url = item.coverURL else { continue }
                if let image = await Self.loadCover(url) { covers[item.mangaKey] = image }
            }
            let entry = ContinueReadingEntry(date: Date(), snapshot: snapshot, covers: covers)
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(6 * 3600))))
        }
    }

    /// Small covers only: widgets have a tight memory limit.
    static func loadCover(_ url: URL) async -> UIImage? {
        let data: Data?
        if url.isFileURL {
            data = try? Data(contentsOf: url)
        } else {
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
            request.setValue("\(url.scheme ?? "https")://\(url.host ?? "")/", forHTTPHeaderField: "Referer")
            data = try? await URLSession.shared.data(for: request).0
        }
        guard let data, let image = UIImage(data: data) else { return nil }
        return image.preparingThumbnail(of: CGSize(width: 180, height: 260)) ?? image
    }
}

struct ContinueReadingView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ContinueReadingEntry

    var body: some View {
        Group {
            if let snapshot = entry.snapshot, !snapshot.recent.isEmpty {
                switch family {
                case .systemSmall: small(snapshot)
                default: medium(snapshot)
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "book.closed").font(.title2)
                    Text("Open Kotatsu and start reading").font(.caption).multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(family == .systemSmall ? Self.readURL(entry.snapshot?.recent.first) : URL(string: "kotatsu://history"))
    }

    /// Opens the title where it was left.
    static func readURL(_ item: WidgetSnapshot.Item?) -> URL? {
        guard let item else { return URL(string: "kotatsu://history") }
        var components = URLComponents()
        components.scheme = "kotatsu"
        components.host = "read"
        components.queryItems = [URLQueryItem(name: "key", value: item.mangaKey)]
        return components.url
    }

    private func cover(_ item: WidgetSnapshot.Item) -> some View {
        Group {
            if let image = entry.covers[item.mangaKey] {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(Color.secondary.opacity(0.25)).overlay(Image(systemName: "book").foregroundStyle(.secondary))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func small(_ snapshot: WidgetSnapshot) -> some View {
        let item = snapshot.recent[0]
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                cover(item).frame(width: 46, height: 66)
                Spacer()
                if snapshot.newChapters > 0 {
                    Text("\(snapshot.newChapters) new").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.2), in: Capsule())
                }
            }
            Spacer(minLength: 0)
            Text(item.title).font(.caption.bold()).lineLimit(2)
            Text(item.chapter).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            ProgressView(value: item.progress).tint(.accentColor)
        }
    }

    private func medium(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Continue reading").font(.caption.bold())
                Spacer()
                if snapshot.newChapters > 0 {
                    Text("\(snapshot.newChapters) new chapters").font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(snapshot.recent.prefix(3).enumerated()), id: \.offset) { _, item in
                    Link(destination: Self.readURL(item) ?? URL(string: "kotatsu://history")!) {
                        VStack(alignment: .leading, spacing: 2) {
                            cover(item).frame(height: 72)
                            Text(item.title).font(.caption2.bold()).lineLimit(1)
                            Text(item.chapter).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

struct ContinueReadingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ContinueReading", provider: ContinueReadingProvider()) { entry in
            ContinueReadingView(entry: entry)
        }
        .configurationDisplayName("Continue reading")
        .description("The titles you read last, and new chapters in your library.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct KotatsuWidgetBundle: WidgetBundle {
    var body: some Widget {
        ContinueReadingWidget()
        NewChaptersWidget()
        ReadingGoalWidget()
        #if !targetEnvironment(macCatalyst)
        LockScreenWidget()
        DownloadActivityWidget()
        if #available(iOS 18.0, *) {
            ContinueReadingControl()
        }
        #endif
    }
}
