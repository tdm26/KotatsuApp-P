import Foundation
#if !targetEnvironment(macCatalyst)
import ActivityKit

/// Download progress on the Lock Screen and in the Dynamic Island.
/// The same struct is in KotatsuWidget/DownloadActivity.swift.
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

/// Starts, updates and ends the downloads Live Activity as the queue runs.
@MainActor
final class DownloadLiveActivity {
    static let shared = DownloadLiveActivity()

    private var activity: Activity<DownloadActivityAttributes>?
    private var lastUpdate = Date.distantPast

    func update(job: DownloadJob, done: Int, total: Int, remainingChapters: Int) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = DownloadActivityAttributes.ContentState(
            title: job.manga.title, chapter: job.chapter.displayTitle, done: done, total: total, remainingChapters: remainingChapters
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))
        if let activity {
            // iOS limits how often an activity can change; twice a second is plenty for a progress bar.
            guard Date().timeIntervalSince(lastUpdate) > 0.5 || done == total else { return }
            lastUpdate = Date()
            Task { await activity.update(content) }
        } else {
            activity = try? Activity.request(attributes: DownloadActivityAttributes(), content: content)
            lastUpdate = Date()
        }
    }

    func end(message: String) {
        guard let activity else { return }
        self.activity = nil
        let state = DownloadActivityAttributes.ContentState(title: message, chapter: "", done: 1, total: 1, remainingChapters: 0)
        Task { await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(4))) }
    }
}
#else
/// Live Activities don't exist on the Mac, so this does nothing there.
@MainActor
final class DownloadLiveActivity {
    static let shared = DownloadLiveActivity()
    func update(job: DownloadJob, done: Int, total: Int, remainingChapters: Int) {}
    func end(message: String) {}
}
#endif
