import Foundation

/// The last things searched for in Explore, newest first. Kept on this device only.
@MainActor
final class RecentSearches: ObservableObject {
    static let shared = RecentSearches()
    static let limit = 12

    @Published private(set) var items: [String]
    private let defaults: UserDefaults
    private static let key = "kotatsu.search.recent.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        items = defaults.stringArray(forKey: Self.key) ?? []
    }

    func add(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        items = Array(([query] + items.filter { $0.localizedCaseInsensitiveCompare(query) != .orderedSame }).prefix(Self.limit))
        defaults.set(items, forKey: Self.key)
    }

    func remove(_ text: String) {
        items.removeAll { $0 == text }
        defaults.set(items, forKey: Self.key)
    }

    func clear() {
        items = []
        defaults.removeObject(forKey: Self.key)
    }
}
