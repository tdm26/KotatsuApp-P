import XCTest
@testable import Kotatsu

/// Opens one title on every real site and prints which step fails, to find sites that closed or changed.
/// Only runs from the workflow's "Check every site" option (TEST_RUNNER_CHECK_SITES). Never part of normal tests.
@MainActor
final class LiveSiteTests: XCTestCase {
    private enum Step: String { case list, details, pages }

    /// Whether the app's connections really go by the chosen provider: with one that doesn't answer, no site is found.
    func testPrivateDNSIsUsed() async throws {
        guard ProcessInfo.processInfo.environment["CHECK_SITES"] == "1" else { throw XCTSkip("CHECK_SITES isn't set") }
        defer { PrivateDNS.off.apply() }
        func opens(_ address: String) async -> Bool {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 20
            let session = URLSession(configuration: configuration)
            guard let url = URL(string: address), let (_, response) = try? await session.data(from: url) else { return false }
            return response is HTTPURLResponse
        }
        // Different addresses, because a known one isn't looked up again.
        let sites = ["https://www.wikipedia.org", "https://www.apple.com", "https://www.mozilla.org", "https://www.python.org"]
        for (provider, site) in zip(PrivateDNS.allCases.dropFirst(), sites) {
            provider.apply()
            let isOpen = await opens(site)
            print("SITE\tDNS-\(provider.rawValue)\ten\t\(isOpen ? "ok" : "no-answer")")
            XCTAssertTrue(isOpen, provider.title)
        }
        PrivateDNS.require(URL(string: "https://dns.invalid/dns-query")!, addresses: ["192.0.2.1"])
        let isOpen = await opens("https://www.swift.org")
        print("SITE\tDNS-broken\ten\t\(isOpen ? "not-used" : "ok")")
        XCTAssertFalse(isOpen, "Sites are still looked up the usual way")
    }

    func testEverySite() async throws {
        guard ProcessInfo.processInfo.environment["CHECK_SITES"] == "1" else { throw XCTSkip("CHECK_SITES isn't set") }
        let modeKey = ContentFilterMode.defaultsKey
        let oldMode = UserDefaults.standard.string(forKey: modeKey)
        UserDefaults.standard.set(ContentFilterMode.all.rawValue, forKey: modeKey)
        defer { UserDefaults.standard.set(oldMode, forKey: modeKey) }

        var waiting = SourceRegistry.shared.repositories.filter { $0.source.id != LocalRepository.source.id }
        // "Only these sites", to try a fix quickly.
        let only = (ProcessInfo.processInfo.environment["ONLY_SITES"] ?? "").split(whereSeparator: { ", ".contains($0) }).map(String.init)
        if !only.isEmpty { waiting = waiting.filter { only.contains($0.source.id) } }
        await withTaskGroup(of: String.self) { group in
            func startNext() {
                guard !waiting.isEmpty else { return }
                let site = waiting.removeFirst()
                group.addTask {
                    let line = await Self.check(site)
                    let result = line.split(separator: "\t", omittingEmptySubsequences: false)[2]
                    guard result != "ok", result != "robot-check" else { return line }
                    return line + "\t" + (await Self.homePage(site.source.domain))
                }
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
            guard !list.isEmpty else { return line("empty-list") }
            step = .details
            // The most popular title is sometimes licensed or paid and has no chapters here.
            var opened: MangaDetails?
            for manga in list.prefix(4) where opened == nil {
                let details = try await limited { try await site.mangaDetails(id: manga.id) }
                if !details.chapters.isEmpty { opened = details }
            }
            guard let details = opened, let chapter = details.chapters.first else { return line("no-chapters") }
            step = .pages
            let pages = try await limited { try await site.chapterPages(chapterID: chapter.id) }
            guard !pages.isEmpty else { return line("no-pages") }
            // A site can work without its search, so this only goes in the note.
            let word = list[0].title.components(separatedBy: CharacterSet.alphanumerics.inverted).max { $0.count < $1.count } ?? ""
            var found: [Manga] = [], trouble = ""
            do {
                found = try await limited { try await site.listManga(query: word, order: site.sortOrders.first ?? .popular, page: 0) }
            } catch { trouble = " (\(error.userMessage.prefix(60)))" }
            let hits = found.filter { $0.title.localizedCaseInsensitiveContains(word) }.count
            let filters = await filterNote(site, list: list, opened: details.manga)
            return line("ok", "\(list.count) titles, \(details.chapters.count) chapters, \(pages.count) pages, search for \"\(word)\" found \(hits) of \(found.count)\(trouble)\(filters)")
        } catch {
            if error.verificationURL != nil, !error.needsSignIn { return line("robot-check", step.rawValue) }
            return line("error-" + step.rawValue, error.userMessage)
        }
    }

    /// Whether the filters do something: with a genre of a listed title it should stay on the list and others go, without it the title should go.
    nonisolated private static func filterNote(_ site: MangaRepository, list: [Manga], opened: Manga) async -> String {
        guard let options = try? await limited({ try await site.filterOptions() }), !options.isEmpty else { return "" }
        let order = site.sortOrders.first ?? .popular
        func titles(_ filter: MangaFilter) async -> [String]? {
            (try? await limited { try await site.listManga(query: "", order: order, page: 0, filter: filter) })?.map(\.id)
        }
        var note = ", \(options.tags.count) genres, can leave out: \(options.allowsExcluding)"
        let genres = Set(opened.tags.map { $0.lowercased() })
        func compared(_ found: [String]?) -> String {
            guard let found else { return "failed" }
            return "\(found.count) titles, \(Set(found).intersection(list.map(\.id)).count) from the list, \(found.contains(opened.id) ? "has" : "lacks") the title"
        }
        // A genre that few titles have tells more than one that all of them have.
        if let tag = options.tags.last(where: { genres.contains($0.title.lowercased()) }) {
            note += ", with \(tag.title) [\(tag.key)]: " + compared(await titles(MangaFilter(tags: [tag.key])))
        } else if let tag = options.tags.first {
            note += ", none of the title's genres (\(opened.tags.prefix(3).joined(separator: "/"))) offered, with \(tag.title) [\(tag.key)]: " + compared(await titles(MangaFilter(tags: [tag.key])))
        }
        if options.statuses.contains(.completed) {
            note += ", completed (title: \(opened.statusTitle ?? "?")): " + compared(await titles(MangaFilter(status: .completed)))
        }
        if options.allowsExcluding {
            for tag in options.tags.filter({ genres.contains($0.title.lowercased()) }).prefix(2) {
                let left = await titles(MangaFilter(excluded: [tag.key]))
                note += ", without \(tag.title) [\(tag.key)]: \(left.map { "\($0.count) titles, \($0.contains(opened.id) ? "STILL THERE" : "gone")" } ?? "failed")"
            }
        }
        for kind in options.kinds {
            let found = await titles(MangaFilter(kind: kind))
            note += ", \(kind.rawValue): \(found.map { "\($0.count) titles, \(Set($0).intersection(list.map(\.id)).count) from the list" } ?? "failed")"
        }
        return note
    }

    /// Where the site's front page ends up and what it calls itself, to spot sites that moved.
    nonisolated private static func homePage(_ domain: String?) async -> String {
        guard let domain, let url = URL(string: "https://\(domain)/") else { return "" }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(SourceHTTP.userAgent(for: url), forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return "home: no answer" }
        let html = String(decoding: data, as: UTF8.self)
        let title = html.range(of: "(?is)<title[^>]*>.*?</title>", options: .regularExpression)
            .map { html[$0].replacingOccurrences(of: "<[^>]+>|\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) } ?? ""
        let signs = ["wp-manga", "ts-breadcrumb", "bixbox", "book-item", "keyoapp", "__NEXT_DATA__", "_next/", "livewire", "blogspot"].filter { html.contains($0) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return "home: \(status) \(response.url?.host ?? "?") [\(title.prefix(80))] \(signs.joined(separator: ","))"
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
