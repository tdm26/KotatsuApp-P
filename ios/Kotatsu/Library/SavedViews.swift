import Foundation

/// A search and filter of the library kept under a name, such as "Finished, not started".
struct SavedView: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var query = ""
    var show = LibraryFilter.all.rawValue
    var downloadedOnly = false
    var genre: String?
    var category: UUID?

    /// Whether the library shows this right now.
    func isSame(as other: SavedView) -> Bool {
        var copy = other
        (copy.id, copy.name) = (id, name)
        return copy == self
    }
}

struct SavedViews: RawRepresentable, Equatable {
    static let key = "kotatsu.library.saved-views.v1"
    var list: [SavedView] = []

    init() {}

    init?(rawValue: String) {
        guard let list = try? JSONDecoder().decode([SavedView].self, from: Data(rawValue.utf8)) else { return nil }
        self.list = list
    }

    var rawValue: String {
        // Two of these are the same when their texts are, so the names in it need a fixed order.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(list) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// A name that is there already gets the new search.
    mutating func save(_ view: SavedView) {
        var view = view
        view.name = view.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !view.name.isEmpty else { return }
        if let index = list.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(view.name) == .orderedSame }) {
            view.id = list[index].id
            list[index] = view
        } else {
            list.append(view)
        }
    }

    mutating func remove(_ id: UUID) { list.removeAll { $0.id == id } }
}
