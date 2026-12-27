import CoreSpotlight
import UniformTypeIdentifiers

/// Lets the iPhone's own search find library titles. Adult titles are left out, and with the app lock on there are none.
@MainActor
final class PhoneSearch {
    static let shared = PhoneSearch()
    nonisolated static let isOnKey = "kotatsu.phone-search.on"
    private static let domain = "library"

    private var indexed: [String: String]?
    private var work: Task<Void, Never>?

    /// The names to index, by title key.
    static func names(_ entries: [FavouriteEntry], isOn: Bool, isLocked: Bool, adultSites: Set<String> = [],
                      name: (FavouriteEntry) -> String) -> [String: String] {
        guard isOn, !isLocked else { return [:] }
        let shown = entries.filter {
            $0.manga.contentRating != .erotica && $0.manga.contentRating != .pornographic && !adultSites.contains($0.manga.sourceID)
        }
        return Dictionary(shown.map { ($0.id, name($0)) }, uniquingKeysWith: { first, _ in first })
    }

    func update(library: LibraryStore, registry: SourceRegistry, isLocked: Bool) {
        let isOn = UserDefaults.standard.object(forKey: Self.isOnKey) as? Bool ?? true
        let hidden = PrivateCategories.shared.titles(in: library.entries)
        let adultSites = Set(registry.repositories.map(\.source).filter(\.isAdultOnly).map(\.id))
        let names = Self.names(library.entries.filter { !hidden.contains($0.id) }, isOn: isOn, isLocked: isLocked, adultSites: adultSites) { PersonalLooks.shared.title(for: $0.id, original: $0.manga.title) }
        guard CSSearchableIndex.isIndexingAvailable(), names != indexed else { return }
        indexed = names
        let previous = work
        let items = names.map { key, title in
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = title
            attributes.contentDescription = "In your Kotatsu library"
            let item = CSSearchableItem(uniqueIdentifier: key, domainIdentifier: Self.domain, attributeSet: attributes)
            item.expirationDate = .distantFuture
            return item
        }
        work = Task {
            // One after the other, or an older list could end up on top.
            await previous?.value
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: [Self.domain])
            if !items.isEmpty { try? await index.indexSearchableItems(items) }
        }
    }
}
