import Foundation
import MetricKit
import SwiftUI
import UIKit

/// A short running log of what the app did (site checks, sync, errors), kept on the device
/// so it can be sent along with a crash report.
enum AppLog {
    private static let queue = DispatchQueue(label: "kotatsu.applog")
    private static let maxLines = 400

    static var fileURL: URL {
        AppPaths.dataDirectory.appendingPathComponent("app-log.txt")
    }

    static func record(_ message: String) {
        let line = "[\(Date().formatted(.iso8601))] \(message)\n"
        queue.async {
            var text = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
            text += line
            let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
            if lines.count > maxLines {
                text = lines.suffix(maxLines).joined(separator: "\n") + "\n"
            }
            try? text.write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }

    static func read() -> String {
        queue.sync { (try? String(contentsOf: fileURL, encoding: .utf8)) ?? "" }
    }

    static func clear() {
        queue.sync { try? FileManager.default.removeItem(at: fileURL) }
    }
}

/// One saved crash or problem report.
struct CrashReport: Identifiable, Hashable {
    let url: URL
    let date: Date
    let summary: String

    var id: URL { url }
}

/// Collects crash reports: Apple's own crash data (MetricKit, delivered on the next launch),
/// uncaught exceptions, and a note when the app didn't close properly last time.
@MainActor
final class CrashReporter: NSObject, ObservableObject {
    static let shared = CrashReporter()

    @Published private(set) var reports: [CrashReport] = []
    /// Set on launch when the last session ended in a crash; the app offers to send it.
    @Published var showCrashPrompt = false

    private let openKey = "kotatsu.crash.open.v2"
    private var started = false

    nonisolated static var directory: URL {
        let url = AppPaths.dataDirectory.appendingPathComponent("CrashReports", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func start() {
        guard !started else { return }
        started = true
        NSSetUncaughtExceptionHandler { exception in
            CrashReporter.saveException(exception)
        }
        MXMetricManager.shared.add(self)
        // The system or an older version may have started the app in the background, so only `markRunning` says it's open.
        let left = UserDefaults.standard.dictionary(forKey: openKey)
        markRunning(false)
        if Self.endedUnexpectedly(left, build: Self.versionLine(), bootedAt: Self.bootedAt) {
            let note = "The app closed unexpectedly while it was open (it may have crashed or run out of memory).\n\n" + CrashReporter.deviceInfo()
            CrashReporter.write(note, kind: "unexpected-exit")
            showCrashPrompt = true
        }
        reload()
        if !reports.isEmpty, hasUnseenReport() { showCrashPrompt = true }
        AppLog.record("App started, \(CrashReporter.versionLine())")
    }

    /// True while the app is open; cleared when it goes to the background or quits normally.
    func markRunning(_ running: Bool) {
        UserDefaults.standard.set(running ? ["build": Self.versionLine(), "booted": Self.bootedAt] as [String: Any] : nil, forKey: openKey)
    }

    /// The app was still open when it ended, and neither an update nor a restart of the device explains that.
    nonisolated static func endedUnexpectedly(_ left: [String: Any]?, build: String, bootedAt: Double) -> Bool {
        guard let left, left["build"] as? String == build, let booted = left["booted"] as? Double else { return false }
        // Setting the clock moves this time a little.
        return abs(booted - bootedAt) < 120
    }

    /// When the device was started, in seconds since 1970.
    nonisolated static var bootedAt: Double {
        var time = timeval()
        var size = MemoryLayout<timeval>.stride
        return sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 ? Double(time.tv_sec) : 0
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        var list: [CrashReport] = []
        for file in files where file.pathExtension == "txt" {
            let date = (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            let firstLine = text.split(separator: "\n").first.map(String.init) ?? "Report"
            list.append(CrashReport(url: file, date: date, summary: firstLine))
        }
        reports = list.sorted { $0.date > $1.date }
    }

    private let seenKey = "kotatsu.crash.seen-count"

    /// After a freeze the app went on, so nobody needs to be told that it closed.
    private var crashCount: Int { reports.filter { !$0.url.lastPathComponent.hasPrefix("hang-") }.count }

    private func hasUnseenReport() -> Bool {
        crashCount > UserDefaults.standard.integer(forKey: seenKey)
    }

    func markSeen() {
        UserDefaults.standard.set(crashCount, forKey: seenKey)
        showCrashPrompt = false
    }

    func clear() {
        for report in reports { try? FileManager.default.removeItem(at: report.url) }
        AppLog.clear()
        UserDefaults.standard.set(0, forKey: seenKey)
        reload()
    }

    /// Everything in one text: device, reports and the recent log.
    func fullReport() -> String {
        var parts = ["Kotatsu problem report", CrashReporter.deviceInfo()]
        for report in reports.prefix(5) {
            let text = (try? String(contentsOf: report.url, encoding: .utf8)) ?? ""
            parts.append("---- \(report.date.formatted(.iso8601)) ----\n" + text)
        }
        parts.append("---- Recent activity ----\n" + AppLog.read())
        return parts.joined(separator: "\n\n")
    }

    /// The full report saved as a file, for sharing.
    func reportFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Kotatsu report.txt")
        try? fullReport().write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A prefilled GitHub issue. The body is kept short; the full report is attached by hand.
    func issueURL() -> URL? {
        let latest = reports.first?.summary ?? "No crash saved"
        let body = "**What happened:** \n\n**Latest report:** \(latest)\n\n```\n\(CrashReporter.deviceInfo())\n```\n\nPlease attach the \"Kotatsu report.txt\" file from Settings › Updates, help and about › Crash reports."
        var components = URLComponents(string: "https://github.com/\(SiteRequest.repository)/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "title", value: "Problem report: \(latest.prefix(60))"),
            URLQueryItem(name: "body", value: body),
            URLQueryItem(name: "labels", value: "bug")
        ]
        return components?.url
    }

    // MARK: Writing reports

    nonisolated static func versionLine() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "version \(version) (build \(build))"
    }

    nonisolated static func deviceInfo() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        var system = utsname()
        uname(&system)
        let model = withUnsafePointer(to: &system.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
        }
        let mac = ProcessInfo.processInfo.isMacCatalystApp ? " (Mac)" : ""
        return "Kotatsu \(versionLine())\nDevice: \(model)\(mac)\nSystem: \(os)"
    }

    nonisolated static func write(_ text: String, kind: String) {
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let url = directory.appendingPathComponent("\(kind)-\(stamp).txt")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    nonisolated static func saveException(_ exception: NSException) {
        var lines = ["Crash: \(exception.name.rawValue): \(exception.reason ?? "no reason given")", deviceInfo(), "", "Stack:"]
        lines.append(contentsOf: exception.callStackSymbols)
        write(lines.joined(separator: "\n"), kind: "exception")
    }

    nonisolated static func describe(_ crash: MXCrashDiagnostic) -> String {
        var first = "Crash"
        if let type = crash.exceptionType { first += " (exception type \(type))" }
        if let signal = crash.signal { first += ", signal \(signal)" }
        if let reason = crash.terminationReason { first += ": \(reason)" }
        let tree = String(decoding: crash.callStackTree.jsonRepresentation(), as: UTF8.self)
        return first + "\n" + deviceInfo() + "\nApp version at crash: \(crash.applicationVersion)\n\nCall stack:\n" + tree
    }
}

extension CrashReporter: MXMetricManagerSubscriber {
    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var saved = 0, crashes = 0
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                CrashReporter.write(CrashReporter.describe(crash), kind: "crash")
                saved += 1
                crashes += 1
            }
            for hang in payload.hangDiagnostics ?? [] {
                let text = "The app froze for \(hang.hangDuration.formatted())\n" + CrashReporter.deviceInfo() + "\n\n"
                    + String(decoding: hang.callStackTree.jsonRepresentation(), as: UTF8.self)
                CrashReporter.write(text, kind: "hang")
                saved += 1
            }
        }
        guard saved > 0 else { return }
        let hasCrashed = crashes > 0
        Task { @MainActor in
            CrashReporter.shared.reload()
            if hasCrashed { CrashReporter.shared.showCrashPrompt = true }
        }
    }
}

/// Settings › Crash reports.
struct CrashReportsView: View {
    @ObservedObject private var reporter = CrashReporter.shared
    @Environment(\.openURL) private var openURL
    @State private var confirmClear = false
    @State private var shareURL: URL?

    var body: some View {
        List {
            Section {
                ShareLink(item: reporter.reportFile()) {
                    Label("Send report", systemImage: "square.and.arrow.up")
                }
                Button {
                    if let url = reporter.issueURL() { openURL(url) }
                } label: {
                    Label("Report the problem on GitHub", systemImage: "ladybug")
                }
            } footer: {
                Text("The report has your device model, system version, app version, crash details and the app's recent activity (like which site checks ran). It doesn't include what you read or your library.")
            }
            Section("Saved reports") {
                if reporter.reports.isEmpty {
                    Text("No crashes recorded. Nice.")
                        .foregroundStyle(.secondary)
                }
                ForEach(reporter.reports) { report in
                    NavigationLink {
                        ReportTextView(url: report.url)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.summary).lineLimit(2)
                            Text(report.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Recent activity") {
                NavigationLink("Show activity log") {
                    LogTextView()
                }
            }
            Section {
                Button("Clear reports and log", role: .destructive) { confirmClear = true }
            }
        }
        .navigationTitle("Crash reports")
        .onAppear {
            reporter.reload()
            reporter.markSeen()
        }
        .confirmationDialog("Delete all saved reports?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { reporter.clear() }
        }
    }
}

private struct ReportTextView: View {
    let url: URL

    var body: some View {
        ScrollView {
            Text((try? String(contentsOf: url, encoding: .utf8)) ?? "")
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .toolbar {
            ShareLink(item: url)
        }
    }
}

private struct LogTextView: View {
    var body: some View {
        ScrollView {
            Text(AppLog.read().isEmpty ? "Nothing logged yet." : AppLog.read())
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("Activity log")
    }
}
