import Foundation

/// Sites generated from the Android parser list by ios/scripts/generate_sites.py.
/// They are stored as JSON (Resources/sites.json) because a 500-entry Swift literal
/// makes the compiler very slow. A newer list downloaded by `SiteListUpdater` wins over
/// the one built into the app, so sites can be fixed or added without a new build.
enum GeneratedSites {
    static var all: [WordPressSite] {
        SiteListUpdater.cachedSites(notOlderThan: bundledVersion) ?? bundled
    }

    /// Sites where a chapter opened in the last check of every site.
    static var workingIDs: Set<String> {
        let data = SiteListUpdater.cachedData(notOlderThan: bundledVersion) ?? bundledData
        return data.map(SiteListUpdater.workingIDs) ?? []
    }

    private static let bundledData = Bundle.main.url(forResource: "sites", withExtension: "json").flatMap { try? Data(contentsOf: $0) }

    /// A new build can carry a newer list than the one downloaded or published.
    static let bundledVersion = bundledData.map { SiteListUpdater.version(of: $0) } ?? 0

    static let bundled: [WordPressSite] = {
        guard let data = bundledData,
              let sites = SiteListUpdater.decodeSites(data) else {
            assertionFailure("sites.json is missing or invalid")
            return []
        }
        return sites
    }()
}
