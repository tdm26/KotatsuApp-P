#if DEBUG
import Foundation

/// Writes down what the main thread is busy with while the app doesn't answer, for the walkthrough on the build machine.
enum HangWatch {
    private static let lock = NSLock()
    private static var lastAnswer = Date()
    /// Used by the signal handler, so they're set up before it can run.
    fileprivate static var output: Int32 = -1
    fileprivate static let frames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 200)

    /// Does nothing unless the walkthrough names a file to write to. Call it on the main thread.
    static func startIfAsked() {
        guard output < 0, let path = ProcessInfo.processInfo.environment["ANIMATION_LOG"] else { return }
        output = open(path + ".hangs", O_WRONLY | O_CREAT | O_APPEND, 0o644)
        guard output >= 0 else { return }
        frames.initialize(repeating: nil, count: 200)
        let main = pthread_self()
        signal(SIGUSR2) { _ in
            backtrace_symbols_fd(HangWatch.frames, backtrace(HangWatch.frames, 200), HangWatch.output)
        }
        let thread = Thread {
            var noted = 0
            while true {
                DispatchQueue.main.async { lock.withLock { lastAnswer = Date() } }
                Thread.sleep(forTimeInterval: 5)
                let silence = Date().timeIntervalSince(lock.withLock { lastAnswer })
                guard silence > 9 else { noted = 0; continue }
                guard noted < 4 else { continue }
                noted += 1
                let line = "NOT ANSWERING for \(Int(silence)) s:\n"
                _ = line.withCString { write(output, $0, strlen($0)) }
                pthread_kill(main, SIGUSR2)
            }
        }
        thread.start()
    }
}
#endif
