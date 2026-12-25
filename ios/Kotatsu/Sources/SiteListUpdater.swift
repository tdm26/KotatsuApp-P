import Foundation
import SwiftUI

/// Keeps the list of sites up to date without a new app build.
/// The list lives in the repository (ios/Kotatsu/Resources/sites.json); when a site moves to a
/// new address or a new site is added there, every copy of the app picks it up within a day.
@MainActor
final class SiteListUpdater: ObservableObject {
    static let shared = SiteListUpdater()

    static let remoteURL = URL(string: "https://raw.githubusercontent.com/tdm26/KotatsuApp-P/personal-development/ios/Kotatsu/Resources/sites.json")!

    @Published private(set) var isChecking = false
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastCheck: Date?

    private let defaults: UserDefaults
    private let session: URLSession
    private let lastCheckKey = "kotatsu.site-list.last-check"

    init(defaults: UserDefaults = .standard, session: URLSession = .shared) {
        self.defaults = defaults
        self.session = session
        let value = defaults.double(forKey: lastCheckKey)
        lastCheck = value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    nonisolated static var cacheURL: URL {
        AppPaths.dataDirectory.appendingPathComponent("sites-updated.json")
    }

    /// The downloaded list, if there is one, it is still valid and it isn't older than the app's own.
    nonisolated static func cachedSites(notOlderThan bundledVersion: Int) -> [WordPressSite]? {
        cachedData(notOlderThan: bundledVersion).flatMap(decodeSites)
    }

    nonisolated static func cachedData(notOlderThan bundledVersion: Int) -> Data? {
        guard let data = try? Data(contentsOf: cacheURL), version(of: data) >= bundledVersion else { return nil }
        return data
    }

    /// The list's `listVersion`, an entry of its own that older builds skip. Lists from before it existed count as 0.
    nonisolated static func version(of data: Data) -> Int {
        struct Entry: Decodable { let listVersion: Int? }
        return (try? JSONDecoder().decode([Entry].self, from: data))?.compactMap(\.listVersion).max() ?? 0
    }

    /// The ids of the sites where a chapter opened in the last check of every site, hand-written sites included.
    nonisolated static func workingIDs(in data: Data) -> Set<String> {
        struct Entry: Decodable { let working: [String]? }
        let entries = (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
        return Set(entries.compactMap(\.working).joined())
    }

    /// Decodes a site list, skipping entries this version of the app can't read
    /// (for example a site engine added in a later build).
    nonisolated static func decodeSites(_ data: Data) -> [WordPressSite]? {
        guard let entries = try? JSONDecoder().decode([LenientSite].self, from: data) else { return nil }
        let sites = entries.compactMap(\.site)
        return sites.isEmpty ? nil : sites
    }

    /// A downloaded list is only used if it looks complete, so a broken file can't empty the app.
    nonisolated static func isAcceptable(_ sites: [WordPressSite], bundledCount: Int) -> Bool {
        let ids = Set(sites.map(\.id))
        guard ids.count == sites.count else { return false }
        return sites.count * 2 >= bundledCount
    }

    /// What changed between two lists, in words.
    nonisolated static func summary(old: [WordPressSite], new: [WordPressSite]) -> String {
        var oldByID: [String: WordPressSite] = [:]
        for site in old { oldByID[site.id] = site }
        var added = 0
        var changed = 0
        for site in new {
            if let previous = oldByID[site.id] {
                if previous != site { changed += 1 }
            } else {
                added += 1
            }
        }
        let newIDs = Set(new.map(\.id))
        let removed = old.filter { !newIDs.contains($0.id) }.count
        if added == 0 && changed == 0 && removed == 0 { return "The site list is up to date." }
        var parts: [String] = []
        if added > 0 { parts.append(added == 1 ? "1 new site" : "\(added) new sites") }
        if changed > 0 { parts.append(changed == 1 ? "1 site fixed" : "\(changed) sites fixed") }
        if removed > 0 { parts.append(removed == 1 ? "1 site retired" : "\(removed) sites retired") }
        return "Site list updated: " + parts.joined(separator: ", ") + "."
    }

    /// Checks at most once a day, when the app opens.
    func checkIfDue(registry: SourceRegistry) async {
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 20 * 3600 { return }
        await check(registry: registry)
    }

    func check(registry: SourceRegistry) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        var request = URLRequest(url: Self.remoteURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 30
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            guard status == 200 else { throw RepositoryError.requestFailed("The site list couldn't be downloaded (HTTP \(status)).") }
            guard let sites = Self.decodeSites(data), Self.isAcceptable(sites, bundledCount: GeneratedSites.bundled.count) else {
                throw RepositoryError.requestFailed("The downloaded site list looked incomplete, so the app kept its current list.")
            }
            if Self.version(of: data) >= GeneratedSites.bundledVersion {
                let current = GeneratedSites.all
                lastMessage = Self.summary(old: current, new: sites)
                try data.write(to: Self.cacheURL, options: .atomic)
                if current != sites {
                    registry.replaceRepositories(SourceCatalog.all())
                }
                registry.workingIDs = GeneratedSites.workingIDs
            } else {
                // This build came with a newer list than the published one.
                try? FileManager.default.removeItem(at: Self.cacheURL)
                lastMessage = "The site list is up to date."
            }
            let now = Date()
            lastCheck = now
            defaults.set(now.timeIntervalSince1970, forKey: lastCheckKey)
            AppLog.record("Site list check: \(lastMessage ?? "")")
        } catch {
            lastMessage = error.userMessage
            AppLog.record("Site list check failed: \(error.userMessage)")
        }
    }

    /// Goes back to the list built into the app.
    func reset(registry: SourceRegistry) {
        try? FileManager.default.removeItem(at: Self.cacheURL)
        registry.replaceRepositories(SourceCatalog.all())
        lastMessage = "Using the site list built into this version of the app."
    }

    var isUsingDownloadedList: Bool {
        FileManager.default.fileExists(atPath: Self.cacheURL.path)
    }
}

private struct LenientSite: Decodable {
    let site: WordPressSite?

    init(from decoder: Decoder) throws {
        site = try? WordPressSite(from: decoder)
    }
}

/// Settings › Sources › Site list.
struct SiteListSection: View {
    @ObservedObject private var updater = SiteListUpdater.shared
    @EnvironmentObject private var registry: SourceRegistry

    var body: some View {
        Section {
            Button {
                Task { await updater.check(registry: registry) }
            } label: {
                HStack {
                    Text("Check for site updates")
                    if updater.isChecking {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(updater.isChecking)
            if let last = updater.lastCheck {
                LabeledContent("Last checked", value: last.formatted(.relative(presentation: .named)))
            }
            if updater.isUsingDownloadedList {
                Button("Use the built-in list instead") { updater.reset(registry: registry) }
            }
        } header: {
            Text("Site list")
        } footer: {
            Text(updater.lastMessage ?? "When a site changes its address or a new site is added, the app downloads the fix by itself once a day. No new app build needed.")
        }
    }
}
