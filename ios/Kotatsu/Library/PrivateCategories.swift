import LocalAuthentication
import SwiftUI

/// Library categories kept out of sight until they're opened with Face ID or the passcode. A title in one of them is
/// hidden everywhere the app lists titles, also when it's in another category too. Kept on this device only.
@MainActor
final class PrivateCategories: ObservableObject {
    static let shared = PrivateCategories()
    private static let key = "kotatsu.library.private-categories.v1"

    @Published private(set) var ids: Set<UUID>
    /// Shown until the app goes to the background.
    @Published private(set) var isOpen = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ids = Set((defaults.stringArray(forKey: Self.key) ?? []).compactMap(UUID.init))
    }

    func set(_ isPrivate: Bool, _ id: UUID) {
        if isPrivate { ids.insert(id) } else { ids.remove(id) }
        defaults.set(ids.map(\.uuidString).sorted(), forKey: Self.key)
    }

    /// Titles that never show outside the app: widgets, notifications, the iPhone's search.
    func titles(in entries: [FavouriteEntry]) -> Set<String> {
        guard !ids.isEmpty else { return [] }
        return Set(entries.filter { !ids.isDisjoint(with: $0.categoryIDs) }.map(\.id))
    }

    /// Titles to leave out of the app's own lists right now.
    func hidden(in entries: [FavouriteEntry]) -> Set<String> { isOpen ? [] : titles(in: entries) }

    func visible(_ categories: [FavouriteCategory]) -> [FavouriteCategory] {
        isOpen ? categories : categories.filter { !ids.contains($0.id) }
    }

    func open() async {
        let context = LAContext()
        // Without a passcode on the device there is nothing to ask for.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { isOpen = true; return }
        isOpen = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Show your private categories")) == true
    }

    func close() { isOpen = false }
}
