import XCTest
@testable import Kotatsu

/// Opens one title on every real site and prints which step fails, to find sites that closed or changed.
/// Only runs from the workflow's "Check every site" option (TEST_RUNNER_CHECK_SITES). Never part of normal tests.
@MainActor
final class LiveSiteTests: XCTestCase {
    private enum Step: String { case list, details, pages }

    func testEverySite() async throws {
        guard ProcessInfo.processInfo.environment["CHECK_SITES"] == "1" else { throw XCTSkip("CHECK_SITES isn't set") }
        let modeKey = ContentFilterMode.defaultsKey
        let oldMode = UserDefaults.standard.string(forKey: modeKey)
        UserDefaults.standard.set(ContentFilterMode.all.rawValue, forKey: modeKey)
        defer { UserDefaults.standard.set(oldMode, forKey: modeKey) }

        var waiting = SourceRegistry.shared.repositories.filter { $0.source.id != LocalRepository.source.id }
        await withTaskGroup(of: String.self) { group in
            func startNext() {
                guard !waiting.isEmpty else { return }
                let site = waiting.removeFirst()
                group.addTask { await Self.check(site) }
            }
            // Different sites at the same time, but only a few requests to each.
            for _ in 0..<24 { startNext() }
            for await line in group {
                print("SITE\t" + line)
                startNext()
            }
        }
    }

    nonisolated private static func check(_ site: MangaRepository) async -> String {
        func line(_ result: String, _ message: String = "") -> String {
            [site.source.id, site.source.language, result, message.replacingOccurrences(of: "\n", with: " ")].joined(separator: "\t")
        }
        var step = Step.list
        do {
            let list = try await limited { try await site.listManga(query: "", order: site.sortOrders.first ?? .popular, page: 0) }
            guard let first = list.first else { return line("empty-list") }
            step = .details
            let details = try await limited { try await site.mangaDetails(id: first.id) }
            guard let chapter = details.chapters.first else { return line("no-chapters") }
            step = .pages
            let pages = try await limited { try await site.chapterPages(chapterID: chapter.id) }
            return pages.isEmpty ? line("no-pages") : line("ok", "\(list.count) titles, \(details.chapters.count) chapters, \(pages.count) pages")
        } catch {
            if error.verificationURL != nil { return line("robot-check", step.rawValue) }
            return line("error-" + step.rawValue, error.userMessage)
        }
    }

    nonisolated private static func limited<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: 25_000_000_000)
                throw RepositoryError.requestFailed("No answer within 25 seconds")
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw RepositoryError.invalidResponse }
            return first
        }
    }
}
