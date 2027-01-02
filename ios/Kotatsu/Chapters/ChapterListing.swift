import Foundation

/// How a title's chapters were listed last: their order and filter.
struct ChapterListing: Equatable, Sendable {
    var newestFirst = true
    var filter = ChapterFilter.all

    static let titlesKey = "kotatsu.chapters.listings.v1"
    static let oldestKey = "kotatsu.chapters.oldest-first.v1"

    /// What was chosen for the title, or the order for all titles.
    static func saved(for mangaKey: String, defaults: UserDefaults = .standard) -> ChapterListing {
        var listing = ChapterListing(newestFirst: !defaults.bool(forKey: oldestKey))
        let parts = (defaults.dictionary(forKey: titlesKey)?[mangaKey] as? String ?? "").split(separator: " ").map(String.init)
        if let order = parts.first { listing.newestFirst = order == "newest" }
        if parts.count > 1, let filter = ChapterFilter(rawValue: parts[1]) { listing.filter = filter }
        return listing
    }

    func save(for mangaKey: String, defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: Self.titlesKey) ?? [:]
        // Only what differs is kept, so the order for all titles goes on counting.
        let usual = ChapterListing(newestFirst: !defaults.bool(forKey: Self.oldestKey))
        all[mangaKey] = self == usual ? nil : "\(newestFirst ? "newest" : "oldest") \(filter.rawValue)"
        defaults.set(all, forKey: Self.titlesKey)
    }

    /// Lists every title this way. The filters that were chosen stay.
    static func useForAll(newestFirst: Bool, defaults: UserDefaults = .standard) {
        let filters = (defaults.dictionary(forKey: titlesKey) ?? [:]).keys.map { ($0, saved(for: $0, defaults: defaults).filter) }
        defaults.set(!newestFirst, forKey: oldestKey)
        defaults.removeObject(forKey: titlesKey)
        for (key, filter) in filters { ChapterListing(newestFirst: newestFirst, filter: filter).save(for: key, defaults: defaults) }
    }

    static func move(from oldKey: String, to newKey: String, defaults: UserDefaults = .standard) {
        guard oldKey != newKey, var all = defaults.dictionary(forKey: titlesKey), let old = all.removeValue(forKey: oldKey) else { return }
        if all[newKey] == nil { all[newKey] = old }
        defaults.set(all, forKey: titlesKey)
    }
}
