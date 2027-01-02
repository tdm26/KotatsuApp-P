import Foundation
#if !targetEnvironment(macCatalyst)
import BackgroundTasks
import UIKit

/// iOS normally stops an app about half a minute after it's left. From iOS 26 on, an app can ask to go on
/// with work the user started; iOS then shows the progress itself, with a button to stop it.
@MainActor
final class ContinuedWork {
    static let downloads = ContinuedWork(".downloads")
    static let updates = ContinuedWork(".updates")

    private enum State {
        case idle
        /// Asked for, iOS hasn't started it yet.
        case requested
        case running(BGTask)
    }

    private var state = State.idle
    /// nil until the first request: whether iOS accepted the name of the task.
    private var isRegistered: Bool?
    private var lastTitleUpdate = Date.distantPast
    /// iOS ended the task, or the user stopped it from the Lock Screen.
    var onStop: (() -> Void)?

    /// The name from Info.plist, so it's always one iOS allows.
    let identifier: String?

    private init(_ ending: String) {
        identifier = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?.first { $0.hasSuffix(ending) }
    }

    /// While it runs, the app isn't stopped in the background.
    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    /// iOS only accepts this while the app is open.
    func request(title: String, subtitle: String) {
        guard #available(iOS 26.0, *), case .idle = state, let identifier,
              UIApplication.shared.applicationState != .background else { return }
        // Asking without a registered handler, or registering twice, would crash the app.
        if isRegistered == nil {
            isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
                MainActor.assumeIsolated { self?.begin(task) }
            }
        }
        guard isRegistered == true else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        // Now or not at all: without it, the work goes on as on older systems.
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
            state = .requested
        } catch {
            state = .idle
        }
    }

    private func begin(_ task: BGTask) {
        // The queue was done before iOS got to it.
        guard case .requested = state else { return task.setTaskCompleted(success: true) }
        state = .running(task)
        lastTitleUpdate = .distantPast
        task.expirationHandler = { [weak self] in
            // iOS doesn't say on which thread this comes.
            Task { @MainActor in self?.stopped() }
        }
    }

    private func stopped() {
        guard case let .running(task) = state else { return }
        state = .idle
        onStop?()
        task.setTaskCompleted(success: false)
    }

    func update(title: String, subtitle: String, done: Int64, total: Int64) {
        guard #available(iOS 26.0, *), case let .running(running) = state, let task = running as? BGContinuedProcessingTask else { return }
        task.progress.totalUnitCount = total
        task.progress.completedUnitCount = done
        guard Date().timeIntervalSince(lastTitleUpdate) > 1 else { return }
        lastTitleUpdate = Date()
        task.updateTitle(title, subtitle: subtitle)
    }

    func finish(success: Bool) {
        switch state {
        case .idle: break
        case .requested:
            if let identifier { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
        case let .running(task): task.setTaskCompleted(success: success)
        }
        state = .idle
    }
}
#else
/// The Mac doesn't stop apps in the background, so this does nothing there.
@MainActor
final class ContinuedWork {
    static let downloads = ContinuedWork()
    static let updates = ContinuedWork()
    var onStop: (() -> Void)?
    let isRunning = false
    func request(title: String, subtitle: String) {}
    func update(title: String, subtitle: String, done: Int64, total: Int64) {}
    func finish(success: Bool) {}
}
#endif

/// How far the whole queue is. Every chapter counts for 100, however many pages it has.
struct QueueProgress: Equatable {
    var finishedChapters = 0

    func units(done: Int, of pages: Int, remainingChapters: Int) -> (done: Int64, total: Int64) {
        let current = pages > 0 ? min(done * 100 / pages, 100) : 0
        let total = (finishedChapters + max(remainingChapters, 1)) * 100
        return (Int64(finishedChapters * 100 + current), Int64(total))
    }

    static func subtitle(chapter: String, remainingChapters: Int) -> String {
        remainingChapters > 1 ? "\(chapter), \(remainingChapters - 1) more after it" : chapter
    }
}
