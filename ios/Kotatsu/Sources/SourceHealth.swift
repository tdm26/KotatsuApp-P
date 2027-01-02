import Foundation
import SwiftUI

/// How a site did in the last health check.
enum SiteHealthStatus: String, Codable, CaseIterable, Sendable {
    case working, slow, needsVerification, broken

    var title: String {
        switch self {
        case .working: return "Working"
        case .slow: return "Slow"
        case .needsVerification: return "Needs a browser check"
        case .broken: return "Not working"
        }
    }

    var color: Color {
        switch self {
        case .working: return .green
        case .slow: return .orange
        case .needsVerification: return .yellow
        case .broken: return .red
        }
    }

    var systemImage: String {
        switch self {
        case .working: return "checkmark.circle.fill"
        case .slow: return "tortoise.fill"
        case .needsVerification: return "hand.raised.fill"
        case .broken: return "xmark.octagon.fill"
        }
    }

    /// Lower is better, for picking the best source in search.
    var rank: Int {
        switch self {
        case .working: return 0
        case .slow: return 1
        case .needsVerification: return 2
        case .broken: return 3
        }
    }
}

struct SiteHealthResult: Codable, Identifiable, Sendable {
    let sourceID: String
    let status: SiteHealthStatus
    let seconds: Double
    let message: String?
    let checkedAt: Date

    var id: String { sourceID }
}

private struct HealthTimeout: Error {}

/// Checks that sites answer, and how fast: loads the first page of each site's list.
@MainActor
final class SourceHealthChecker: ObservableObject {
    static let shared = SourceHealthChecker()

    /// Seconds after which a site counts as slow.
    nonisolated static let slowAfter: Double = 6
    nonisolated static let timeout: Double = 25

    @Published private(set) var results: [String: SiteHealthResult]
    @Published private(set) var isChecking = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    /// Not one site answered, so it was the connection and nothing counts.
    @Published private(set) var wasOffline = false

    private let store: JSONFileStore<[String: SiteHealthResult]>?
    private var runningTask: Task<Void, Never>?

    init(filename: String? = "site-health.json") {
        store = filename.map { JSONFileStore(filename: $0) }
        results = store?.load() ?? [:]
    }

    func result(for sourceID: String) -> SiteHealthResult? { results[sourceID] }

    nonisolated static func classify(seconds: Double, itemCount: Int, error: Error?) -> (SiteHealthStatus, String?) {
        if let error {
            if error.verificationURL != nil { return (.needsVerification, "Open the site once in the app to pass its robot check.") }
            // It's there, it only wants a break.
            if case .busy? = error as? RepositoryError { return (.slow, error.userMessage) }
            if error is HealthTimeout { return (.broken, "Didn't answer within \(Int(timeout)) seconds.") }
            return (.broken, error.userMessage)
        }
        if itemCount == 0 { return (.broken, "The site answered but its list was empty. It may have changed its layout.") }
        if seconds >= slowAfter { return (.slow, nil) }
        return (.working, nil)
    }

    nonisolated static func probe(_ repository: MangaRepository) async -> SiteHealthResult {
        let start = Date()
        var count = 0
        var failure: Error?
        do {
            count = try await withTimeout { try await repository.listManga(query: "", order: repository.sortOrders.first ?? .popular, page: 0).count }
        } catch {
            failure = error
        }
        let seconds = Date().timeIntervalSince(start)
        let verdict = classify(seconds: seconds, itemCount: count, error: failure)
        return SiteHealthResult(sourceID: repository.source.id, status: verdict.0, seconds: seconds, message: verdict.1, checkedAt: Date())
    }

    nonisolated private static func withTimeout(_ work: @escaping @Sendable () async throws -> Int) async throws -> Int {
        try await withThrowingTaskGroup(of: Int.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw HealthTimeout()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw HealthTimeout() }
            return first
        }
    }

    func start(_ repositories: [MangaRepository]) {
        guard !isChecking else { return }
        runningTask = Task { await check(repositories) }
    }

    func cancel() {
        runningTask?.cancel()
    }

    /// Checks a few sites at a time so the phone and the sites aren't flooded.
    func check(_ repositories: [MangaRepository]) async {
        let list = repositories.filter { $0.source.id != LocalRepository.source.id }
        guard !isChecking, !list.isEmpty else { return }
        isChecking = true
        wasOffline = false
        let before = results
        var answered = false
        done = 0
        total = list.count
        var pending = list[...]
        await withTaskGroup(of: SiteHealthResult.self) { group in
            for _ in 0..<6 {
                guard let next = pending.popFirst() else { break }
                group.addTask { await Self.probe(next) }
            }
            while let result = await group.next() {
                // Stopping cuts short the sites that are being checked. That says nothing about them.
                if Task.isCancelled { continue }
                results[result.sourceID] = result
                if result.status != .broken { answered = true }
                done += 1
                if let next = pending.popFirst() {
                    group.addTask { await Self.probe(next) }
                }
            }
        }
        if !answered, done >= 3 {
            results = before
            wasOffline = true
        }
        store?.save(results)
        isChecking = false
        let broken = results.values.filter { $0.status == .broken }.count
        AppLog.record("Site health check: \(done) sites checked, \(broken) not working")
    }
}

/// A small coloured dot for a site's last health check.
struct HealthDot: View {
    let result: SiteHealthResult?

    var body: some View {
        if let result {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(result.status.color)
                .accessibilityLabel(result.status.title)
        }
    }
}

/// Settings › Sources › Check which sites are working.
struct SourceHealthView: View {
    @EnvironmentObject private var registry: SourceRegistry
    @ObservedObject private var checker = SourceHealthChecker.shared
    @State private var confirmDisable = false

    private var checkedEnabled: [SiteHealthResult] {
        registry.enabled.compactMap { checker.result(for: $0.source.id) }
    }

    private func results(_ status: SiteHealthStatus) -> [SiteHealthResult] {
        let list = checkedEnabled.filter { $0.status == status }
        return list.sorted { registry.sourceName($0.sourceID) < registry.sourceName($1.sourceID) }
    }

    private var brokenIDs: [String] {
        results(.broken).map(\.sourceID)
    }

    var body: some View {
        List {
            Section {
                if checker.isChecking {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: Double(checker.done), total: Double(max(checker.total, 1)))
                        Text("Checked \(checker.done) of \(checker.total) sites")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("Stop", role: .cancel) { checker.cancel() }
                } else {
                    Button {
                        checker.start(registry.enabled)
                    } label: {
                        Label("Check my \(registry.enabled.count) sites", systemImage: "stethoscope")
                    }
                    if checker.wasOffline {
                        Label("None of your sites answered. Check your internet connection and try again.", systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Loads the first page of each turned-on site and times it. Sites taking more than \(Int(SourceHealthChecker.slowAfter)) seconds count as slow.")
            }
            ForEach(SiteHealthStatus.allCases, id: \.self) { status in
                let list = results(status)
                if !list.isEmpty {
                    Section {
                        ForEach(list) { result in
                            HealthRow(result: result, name: registry.sourceName(result.sourceID))
                        }
                    } header: {
                        Label("\(status.title) (\(list.count))", systemImage: status.systemImage)
                            .foregroundStyle(status.color)
                    }
                }
            }
            if !brokenIDs.isEmpty && !checker.isChecking {
                Section {
                    Button("Turn off sites that aren't working", role: .destructive) { confirmDisable = true }
                } footer: {
                    Text("Titles from those sites stay in your library. You can turn the sites back on any time.")
                }
            }
        }
        .navigationTitle("Site health")
        .confirmationDialog("Turn off \(brokenIDs.count) sites?", isPresented: $confirmDisable, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) { registry.disable(brokenIDs) }
        }
    }
}

private struct HealthRow: View {
    let result: SiteHealthResult
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name)
                Spacer()
                Text(String(format: "%.1f s", result.seconds))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let message = result.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("Checked \(result.checkedAt.formatted(.relative(presentation: .named)))")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}
