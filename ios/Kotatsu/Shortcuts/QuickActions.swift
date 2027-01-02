import UIKit

/// The menu that opens when you hold the app's icon on the Home Screen.
@MainActor
enum QuickActions {
    struct Item: Equatable {
        let type: String
        let title: String
        var subtitle: String?
        var key: String?
    }

    static let read = "com.kotatsu.reader.read"
    static let continueReading = "com.kotatsu.reader.continue"
    static let updates = "com.kotatsu.reader.updates"

    /// The last titles read, newest first, and new chapters. Adult titles are left out. With the app lock on, no titles are named.
    static func items(recent: [ReadingProgress], newChapters: Int, isLocked: Bool, title: (ReadingProgress) -> String) -> [Item] {
        var items: [Item] = []
        if isLocked {
            if !recent.isEmpty { items.append(Item(type: continueReading, title: "Continue reading")) }
        } else {
            items = recent.prefix(3).map { Item(type: read, title: title($0), subtitle: $0.chapter.displayTitle, key: $0.mangaKey) }
        }
        if newChapters > 0 {
            items.append(Item(type: updates, title: "New chapters", subtitle: isLocked ? nil : "\(newChapters) in your library"))
        }
        return items
    }

    static func route(type: String, key: String?) -> AppRoute? {
        switch type {
        case read: return key.map { .read($0) }
        case continueReading: return .continueReading
        case updates: return .updates
        default: return nil
        }
    }

    static func update(progress: ReadingProgressStore, library: LibraryStore, isLocked: Bool) {
        let hidden = PrivateCategories.shared.titles(in: library.entries)
        let recent = progress.entries.filter {
            !hidden.contains($0.mangaKey) && $0.contentRating != .erotica && $0.contentRating != .pornographic
        }.sorted { $0.updatedAt > $1.updatedAt }
        let items = Self.items(recent: recent, newChapters: library.totalNewChapters, isLocked: isLocked) {
            PersonalLooks.shared.title(for: $0.mangaKey, original: $0.mangaTitle)
        }
        UIApplication.shared.shortcutItems = items.map { item in
            var info: [String: NSSecureCoding] = [:]
            if let key = item.key { info["key"] = key as NSString }
            return UIApplicationShortcutItem(
                type: item.type, localizedTitle: item.title, localizedSubtitle: item.subtitle,
                icon: UIApplicationShortcutIcon(systemImageName: item.type == updates ? "sparkles" : "book"),
                userInfo: info
            )
        }
    }

    static func open(_ item: UIApplicationShortcutItem) {
        guard let route = Self.route(type: item.type, key: item.userInfo?["key"] as? String) else { return }
        AppRouter.shared.pending = route
    }
}

/// SwiftUI has no way to hear about the icon's menu, so this listens while the app is open.
final class QuickActionScene: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem) async -> Bool {
        QuickActions.open(shortcutItem)
        return true
    }
}
