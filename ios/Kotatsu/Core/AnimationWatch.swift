#if DEBUG
import UIKit

/// Notes animations that keep running, for the walkthrough on the build machine: the test waits a minute at every step while one does.
@MainActor
enum AnimationWatch {
    private static var timer: Timer?

    /// Does nothing unless the walkthrough names a file to write to.
    static func startIfAsked() {
        guard timer == nil, let path = ProcessInfo.processInfo.environment["ANIMATION_LOG"] else { return }
        let start = Date()
        FileManager.default.createFile(atPath: path, contents: nil)
        var last = ""
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated {
                let found = running().joined(separator: "\n")
                guard found != last else { return }
                last = found
                let text = "ANIMATIONS after \(Int(Date().timeIntervalSince(start))) s:\n\(found.isEmpty ? "none" : found)\n"
                guard let file = FileHandle(forWritingAtPath: path) else { return }
                defer { try? file.close() }
                _ = try? file.seekToEnd()
                try? file.write(contentsOf: Data(text.utf8))
            }
        }
    }

    private static func running() -> [String] {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var lines: [String] = []
        func visit(_ layer: CALayer, _ path: [String]) {
            let owner = layer.delegate.map { String(describing: type(of: $0)) } ?? String(describing: type(of: layer))
            let path = path + [String(owner.prefix(60))]
            for key in layer.animationKeys() ?? [] {
                // The system's glass effects and idle refresh controls always have some that don't move anything.
                guard let animation = layer.animation(forKey: key), animation.duration.isFinite,
                      !path.contains(where: { $0.contains("RefreshControl") }) else { continue }
                lines.append("  \(key) \(animation.duration) s x\(animation.repeatCount) \(layer.frame.integral) in \(path.suffix(5).joined(separator: " > "))")
            }
            layer.sublayers?.forEach { visit($0, path) }
        }
        windows.forEach { visit($0.layer, []) }
        return Array(lines.prefix(12))
    }
}
#endif
