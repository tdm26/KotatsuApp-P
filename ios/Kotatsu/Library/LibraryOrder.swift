import Foundation

/// The genres of the titles in the library, for its filter menu.
struct LibraryGenre: Identifiable, Equatable, Sendable {
    /// The same for "Sci-Fi", "Sci Fi" and "sci fi", because sites spell genres differently.
    let id: String
    let name: String
    let count: Int

    static func key(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// The most common ones, in alphabetical order. A genre is named the way most titles spell it.
    static func common(in entries: [FavouriteEntry], limit: Int = 40) -> [LibraryGenre] {
        var spellings: [String: [String: Int]] = [:]
        var counts: [String: Int] = [:]
        // Titles share most of their genres, so each spelling is only looked at once.
        var keys: [String: String] = [:]
        for entry in entries {
            var seen = Set<String>()
            for tag in entry.manga.tags {
                let key = keys[tag] ?? Self.key(tag)
                keys[tag] = key
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                counts[key, default: 0] += 1
                spellings[key, default: [:]][tag, default: 0] += 1
            }
        }
        return counts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
            .map { item in
                let name = spellings[item.key]?.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key
                return LibraryGenre(id: item.key, name: name ?? item.key, count: item.value)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func has(_ key: String, _ entry: FavouriteEntry) -> Bool {
        entry.manga.tags.contains { Self.key($0) == key }
    }
}

/// Which order each category is in, when they don't all share one. Saved as text, so it fits in the app's settings.
struct CategorySorts: RawRepresentable, Equatable {
    static let everything = "all"
    private(set) var orders: [String: String]

    init(orders: [String: String] = [:]) { self.orders = orders }

    init?(rawValue: String) {
        guard let orders = try? JSONDecoder().decode([String: String].self, from: Data(rawValue.utf8)) else { return nil }
        self.orders = orders
    }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(orders) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Nil when the category has no order of its own. No category is the whole library.
    func sort(for category: UUID?) -> LibrarySort? {
        orders[category?.uuidString ?? Self.everything].flatMap(LibrarySort.init(rawValue:))
    }

    mutating func set(_ sort: LibrarySort, for category: UUID?) {
        orders[category?.uuidString ?? Self.everything] = sort.rawValue
    }
}
