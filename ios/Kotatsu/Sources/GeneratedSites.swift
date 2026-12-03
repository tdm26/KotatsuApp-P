import Foundation

/// Sites generated from the Android parser list by ios/scripts/generate_sites.py.
/// They are stored as JSON (Resources/sites.json) because a 500-entry Swift literal
/// makes the compiler very slow.
enum GeneratedSites {
    static let all: [WordPressSite] = {
        guard let url = Bundle.main.url(forResource: "sites", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let sites = try? JSONDecoder().decode([WordPressSite].self, from: data) else {
            assertionFailure("sites.json is missing or invalid")
            return []
        }
        return sites
    }()
}
