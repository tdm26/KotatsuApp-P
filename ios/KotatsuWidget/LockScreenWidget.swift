#if !targetEnvironment(macCatalyst)
import SwiftUI
import WidgetKit

/// The last title for the Lock Screen: tap it to read on where it was left.
struct LockScreenView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ContinueReadingEntry

    private var item: WidgetSnapshot.Item? { entry.snapshot?.recent.first }
    private var newChapters: Int { entry.snapshot?.newChapters ?? 0 }

    var body: some View {
        content
            .containerBackground(.clear, for: .widget)
            .widgetURL(ContinueReadingView.readURL(item))
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryInline:
            Label(item.map { "\($0.title), \($0.chapter)" } ?? "Nothing to continue", systemImage: "book")
        case .accessoryCircular:
            Gauge(value: item?.progress ?? 0) {
                Image(systemName: "book.fill")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel(item.map { "Continue \($0.title), \($0.chapter)" } ?? "Kotatsu")
        default:
            VStack(alignment: .leading, spacing: 2) {
                if let item {
                    Text(item.title).font(.headline).lineLimit(1).widgetAccentable()
                    Text(item.chapter).font(.caption).lineLimit(1)
                    if newChapters > 0 {
                        Text("\(newChapters) new in your library").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        ProgressView(value: item.progress)
                    }
                } else {
                    Label("Kotatsu", systemImage: "book").font(.headline)
                    Text("Start reading and it shows up here").font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ContinueReadingLockScreen", provider: ContinueReadingProvider()) { entry in
            LockScreenView(entry: entry)
        }
        .configurationDisplayName("Continue reading")
        .description("The title you read last. Tap it to read on.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}
#endif
