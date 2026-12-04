#if !targetEnvironment(macCatalyst)
import ActivityKit
import SwiftUI
import WidgetKit

/// Download progress on the Lock Screen and in the Dynamic Island.
/// The same struct is in Kotatsu/Downloads/DownloadActivity.swift.
struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var chapter: String
        var done: Int
        var total: Int
        var remainingChapters: Int

        var fraction: Double { total > 0 ? min(Double(done) / Double(total), 1) : 0 }
    }
}

struct DownloadActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                    Text(context.state.title).font(.headline).lineLimit(1)
                    Spacer()
                    Text(remaining(context.state)).font(.caption).foregroundStyle(.secondary)
                }
                Text(context.state.chapter).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                ProgressView(value: context.state.fraction)
            }
            .padding()
            .activityBackgroundTint(Color(.systemBackground).opacity(0.8))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(.tint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(Int(context.state.fraction * 100))%").font(.headline.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("\(context.state.chapter) · \(remaining(context.state))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        ProgressView(value: context.state.fraction)
                    }
                }
            } compactLeading: {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
            } compactTrailing: {
                Text("\(Int(context.state.fraction * 100))%").font(.caption2.monospacedDigit())
            } minimal: {
                ProgressView(value: context.state.fraction).progressViewStyle(.circular)
            }
        }
    }

    private func remaining(_ state: DownloadActivityAttributes.ContentState) -> String {
        state.remainingChapters <= 1 ? "Last chapter" : "\(state.remainingChapters) chapters left"
    }
}
#endif
