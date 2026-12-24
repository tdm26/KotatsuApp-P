import Foundation
import SwiftUI

/// Notices when a site in the library has probably closed, so its titles can be moved.
@MainActor
final class SiteOutages: ObservableObject {
    static let shared = SiteOutages()

    struct Outage: Codable, Equatable, Sendable {
        var since: Date
        /// Update checks in a row in which none of the site's titles could be loaded.
        var failedChecks: Int
        var isHidden = false
    }

    /// Both must be reached, so a bad evening or a few quick retries don't count as closed.
    nonisolated static let minimumChecks = 3
    nonisolated static let minimumDays = 3.0

    @Published private(set) var outages: [String: Outage]
    /// Sites hidden by hand that aren't in the app at all.
    @Published private(set) var hiddenMissing: Set<String>
    private let defaults: UserDefaults
    private static let key = "kotatsu.library.site-outages.v1"
    private static let missingKey = "kotatsu.library.hidden-missing-sites.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        outages = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Outage].self, from: $0) } ?? [:]
        hiddenMissing = Set(defaults.stringArray(forKey: Self.missingKey) ?? [])
    }

    /// Takes the result of an update check. If no site answered at all, the phone was offline and nothing counts.
    func record(answered: Set<String>, silent: Set<String>, now: Date = Date()) {
        guard !answered.isEmpty else { return }
        for id in answered { outages[id] = nil }
        for id in silent.subtracting(answered) {
            outages[id, default: Outage(since: now, failedChecks: 0)].failedChecks += 1
        }
        save()
    }

    /// `knownDown` sites also failed the check of every site, so one failed check on this device is enough.
    func seemsClosed(_ sourceID: String, knownDown: Set<String> = [], now: Date = Date()) -> Bool {
        guard let outage = outages[sourceID], !outage.isHidden else { return false }
        if knownDown.contains(sourceID) { return true }
        return outage.failedChecks >= Self.minimumChecks && now.timeIntervalSince(outage.since) >= Self.minimumDays * 86_400
    }

    /// Hides the notice; for a silent site it can come back after the site has worked again.
    func hide(_ sourceID: String, isMissing: Bool) {
        if isMissing {
            hiddenMissing.insert(sourceID)
            defaults.set(Array(hiddenMissing), forKey: Self.missingKey)
        } else {
            outages[sourceID]?.isHidden = true
            save()
        }
    }

    struct Notice: Identifiable, Equatable {
        let sourceID: String
        let titles: Int
        /// The app has no such site (any more), rather than the site not answering.
        let isMissing: Bool
        var id: String { sourceID }
    }

    /// Sites to warn about, the one with the most titles first.
    func notices(for entries: [FavouriteEntry], knownSites: Set<String>, knownDown: Set<String> = [], now: Date = Date()) -> [Notice] {
        Dictionary(entries.map { ($0.manga.sourceID, 1) }, uniquingKeysWith: +)
            .compactMap { id, count -> Notice? in
                if !knownSites.contains(id) {
                    return hiddenMissing.contains(id) ? nil : Notice(sourceID: id, titles: count, isMissing: true)
                }
                return seemsClosed(id, knownDown: knownDown, now: now) ? Notice(sourceID: id, titles: count, isMissing: false) : nil
            }
            .sorted { $0.titles == $1.titles ? $0.sourceID < $1.sourceID : $0.titles > $1.titles }
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(outages), forKey: Self.key)
    }
}

/// "Site hasn't answered for 5 days" with a button that finds its titles elsewhere.
struct SiteOutageBanner: View {
    let notice: SiteOutages.Notice
    let siteName: String
    let since: Date?
    let onMove: () -> Void
    let onHide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline)
            HStack {
                Button(notice.titles == 1 ? "Find it on other sites" : "Find them on other sites", action: onMove)
                    .buttonStyle(.borderedProminent)
                Button("Hide", action: onHide)
                    .buttonStyle(.bordered)
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
    }

    private var message: String {
        let titles = notice.titles == 1 ? "1 title" : "\(notice.titles) titles"
        if notice.isMissing { return "\(siteName) isn't in this app, so \(titles) from it can't be updated." }
        let days = Int(Date().timeIntervalSince(since ?? Date()) / 86_400)
        if days < 2 { return "\(siteName) isn't answering and may have closed. You have \(titles) from it." }
        return "\(siteName) hasn't answered for \(days) days and may have closed. You have \(titles) from it."
    }
}
