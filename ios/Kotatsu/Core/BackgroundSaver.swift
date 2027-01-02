import Foundation

/// Writes a store's data away from the main thread, so turning a page doesn't wait for a long history or a big
/// library to be written. When changes come faster than they can be written, only the newest is.
final class BackgroundSaver: @unchecked Sendable {
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var pending: (() -> Void)?

    private static let registryLock = NSLock()
    private static var savers: [BackgroundSaver] = []

    init(label: String) {
        queue = DispatchQueue(label: "kotatsu.save.\(label)", qos: .utility)
        Self.registryLock.lock()
        Self.savers.append(self)
        Self.registryLock.unlock()
    }

    /// `write` must only use values, not the store itself.
    func save(_ write: @escaping () -> Void) {
        lock.lock()
        let isScheduled = pending != nil
        pending = write
        lock.unlock()
        if !isScheduled { queue.async { self.writePending() } }
    }

    private func writePending() {
        lock.lock()
        let write = pending
        pending = nil
        lock.unlock()
        write?()
    }

    /// Returns when everything handed over so far is on disk.
    func flush() {
        queue.sync { writePending() }
    }

    /// For when iOS may stop the app: it went to the background or is closing.
    static func flushAll() {
        registryLock.lock()
        let all = savers
        registryLock.unlock()
        all.forEach { $0.flush() }
    }
}
