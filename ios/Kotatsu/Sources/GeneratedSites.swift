import Foundation

/// Sites generated from the Android parser list by ios/scripts/generate_sites.py.
/// They are stored as JSON (Resources/sites.json) because a 500-entry Swift literal
/// makes the compiler very slow. A newer list downloaded by `SiteListUpdater` wins over
/// the one built into the app, so sites can be fixed or added without a new build.
enum GeneratedSites {
    static var all: [WordPressSite] {
        SiteListUpdater.cachedSites() ?? bundled
    }

    static let bundled: [WordPressSite] = {
        guard let url = Bundle.main.url(forResource: "sites", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let sites = SiteListUpdater.decodeSites(data) else {
            assertionFailure("sites.json is missing or invalid")
            return []
        }
        return sites
    }()
}
