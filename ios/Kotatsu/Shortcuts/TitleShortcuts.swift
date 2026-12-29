import AppIntents

/// A library title, to pick in the Shortcuts app.
struct LibraryTitle: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Library title"
    static let defaultQuery = LibraryTitleQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    /// Private titles stay out, and with the app locked all of them do.
    @MainActor
    static func all(in library: LibraryStore, looks: PersonalLooks = .shared, hidden: Set<String>, isLocked: Bool) -> [LibraryTitle] {
        guard !isLocked else { return [] }
        return library.entries.filter { !hidden.contains($0.id) }
            .map { LibraryTitle(id: $0.id, name: looks.title(for: $0.id, original: $0.manga.title)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @MainActor
    static var current: [LibraryTitle] {
        let library = LibraryStore.shared
        return all(in: library, hidden: PrivateCategories.shared.titles(in: library.entries), isLocked: AppLock.shared.isEnabled)
    }
}

struct LibraryTitleQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [LibraryTitle] {
        let wanted = Set(identifiers)
        return LibraryTitle.current.filter { wanted.contains($0.id) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [LibraryTitle] {
        LibraryTitle.current.filter { $0.name.localizedStandardContains(string) }
    }

    @MainActor
    func suggestedEntities() async throws -> [LibraryTitle] { LibraryTitle.current }
}

struct OpenTitleIntent: AppIntent {
    static let title: LocalizedStringResource = "Open title"
    static let description = IntentDescription("Opens a title from your Kotatsu library.")
    static let openAppWhenRun = true

    @Parameter(title: "Title", requestValueDialog: "Which title?")
    var target: LibraryTitle

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.pending = .title(target.id)
        return .result()
    }
}

struct SetPrivateReadingIntent: AppIntent {
    static let title: LocalizedStringResource = "Set incognito mode"
    static let description = IntentDescription("Turns Kotatsu's incognito mode on or off. While it's on, nothing you read is saved. Use it in an automation, for example when a Focus starts.")
    static let openAppWhenRun = false

    @Parameter(title: "Incognito mode", default: true)
    var isOn: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        ReadingProgressStore.shared.incognito = isOn
        return .result(dialog: IntentDialog(stringLiteral: isOn ? "Incognito mode is on." : "Incognito mode is off."))
    }
}

struct ReadingTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Get reading time today"
    static let description = IntentDescription("How many minutes you read in Kotatsu today.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let minutes = Int(ReadingStatsStore.shared.lastDays(1).last?.minutes ?? 0)
        return .result(value: minutes, dialog: IntentDialog(stringLiteral: "You read for \(counted(minutes, "minute")) today."))
    }
}
