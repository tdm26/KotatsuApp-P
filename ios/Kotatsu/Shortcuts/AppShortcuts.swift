import AppIntents
import Combine
import Foundation

/// Where a shortcut, Siri or a link asked the app to go.
enum AppRoute: Equatable {
    case continueReading
    case search(String)
    case library
    /// The list of new chapters.
    case updates
    /// A title's page, from a new-chapter notification.
    case title(String)
    /// Straight to where a title was left, from the widget or a notification's Read button.
    case read(String)
    /// A title's address on a site.
    case link(URL)

    /// "kotatsu://read?key=…" from the widget.
    init?(url: URL) {
        guard url.scheme == "kotatsu" else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        // "kotatsu://open?url=…"
        if url.host == "open", let text = items?.first(where: { $0.name == "url" })?.value, let link = TitleLink.url(in: text) {
            self = .link(link)
            return
        }
        if url.host == "updates" {
            self = .updates
            return
        }
        let key = items?.first { $0.name == "key" }?.value
        switch (url.host, key) {
        case let ("read", key?) where !key.isEmpty: self = .read(key)
        case let ("title", key?) where !key.isEmpty: self = .title(key)
        default: return nil
        }
    }
}

/// Hands a route from a shortcut to the screens that handle it.
@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()
    @Published var pending: AppRoute?
    /// Asked for with the keyboard or the Mac's menu bar.
    let tabs = PassthroughSubject<MainView.MainTab, Never>()
}

struct ContinueReadingIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue reading"
    static let description = IntentDescription("Opens Kotatsu at the chapter you were last reading.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.pending = .continueReading
        return .result()
    }
}

struct SearchMangaIntent: AppIntent {
    static let title: LocalizedStringResource = "Search manga"
    static let description = IntentDescription("Searches every site you have turned on in Kotatsu.")
    static let openAppWhenRun = true

    @Parameter(title: "Title", requestValueDialog: "What do you want to read?")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.pending = .search(query)
        return .result()
    }
}

struct OpenLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open link"
    static let description = IntentDescription("Opens a title in Kotatsu from its address on a site. In a shortcut that shows in the share sheet, it opens the page you're looking at in Safari.")
    static let openAppWhenRun = true

    @Parameter(title: "Link")
    var link: URL

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.pending = .link(link)
        return .result()
    }
}

struct CheckForNewChaptersIntent: AppIntent {
    static let title: LocalizedStringResource = "Check for new chapters"
    static let description = IntentDescription("Checks the titles in your Kotatsu library for new chapters.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let library = LibraryStore.shared
        if library.entries.isEmpty {
            return .result(dialog: "Your library is empty.")
        }
        let found = await library.checkForUpdates(using: SourceRegistry.shared)
        let text = CheckForNewChaptersIntent.summary(found.map(\.newChapters), total: library.totalNewChapters)
        return .result(dialog: IntentDialog(stringLiteral: text))
    }

    static func summary(_ newCounts: [Int], total: Int) -> String {
        let fresh = newCounts.reduce(0, +)
        if fresh == 0 {
            return total == 0 ? "No new chapters." : "No new chapters since the last check. You have \(total) unread."
        }
        let titles = newCounts.count == 1 ? "1 title" : "\(newCounts.count) titles"
        let chapters = fresh == 1 ? "1 new chapter" : "\(fresh) new chapters"
        return "\(chapters) in \(titles)."
    }
}

struct OpenLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Open library"
    static let description = IntentDescription("Opens your Kotatsu library.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.pending = .library
        return .result()
    }
}

struct KotatsuShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueReadingIntent(),
            phrases: ["Continue reading in \(.applicationName)", "Resume \(.applicationName)"],
            shortTitle: "Continue reading",
            systemImageName: "book"
        )
        AppShortcut(
            intent: CheckForNewChaptersIntent(),
            phrases: ["Check \(.applicationName) for new chapters", "Any new chapters in \(.applicationName)"],
            shortTitle: "New chapters",
            systemImageName: "bell.badge"
        )
        AppShortcut(
            intent: SearchMangaIntent(),
            phrases: ["Search \(.applicationName)", "Find manga in \(.applicationName)"],
            shortTitle: "Search",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: OpenLibraryIntent(),
            phrases: ["Open my \(.applicationName) library"],
            shortTitle: "Library",
            systemImageName: "books.vertical"
        )
    }
}
