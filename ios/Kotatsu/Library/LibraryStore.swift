import Foundation

/// Equivalent of Android's favourite categories ("Reading", "Plan to read", ...).
struct FavouriteCategory: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var title: String
    var createdAt: Date

    init(id: UUID = UUID(), title: String, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
    }
}

struct FavouriteEntry: Codable, Identifiable, Hashable, Sendable {
    var manga: Manga
    var categoryIDs: Set<UUID>
    var addedAt: Date
    /// Chapter ids seen at the last update check; used to count new chapters like Android's feed.
    var knownChapterIDs: [String]
    var newChapterCount: Int
    var lastCheckedAt: Date?
    /// Parallel to `knownChapterIDs`, see `groupKeys(for:)`. Nil in libraries saved by older builds.
    var chapterKeys: [String]? = nil
    /// When the latest chapters came out, newest first; used to guess the next one.
    var releaseDates: [Date]? = nil
    /// Chapters the site listed once and doesn't now. They aren't new when they come back.
    var goneChapterIDs: [String]? = nil

    var id: String { manga.key }

    /// The chapters in the site's list that weren't there at the last check.
    func newChapters(in chapters: [Chapter]) -> [Chapter] {
        let known = Set(knownChapterIDs)
        let unknown = chapters.filter { !known.contains($0.id) }
        // A site that was rebuilt can name every chapter anew. Then only the ones past the old number are new.
        if known.count >= 3, unknown.count == chapters.count, Set(goneChapterIDs ?? []).isDisjoint(with: chapters.map(\.id)) {
            return Array(chapters.dropFirst(known.count))
        }
        let gone = Set(goneChapterIDs ?? [])
        return unknown.filter { !gone.contains($0.id) }
    }

    /// Takes over the site's list. An empty one is a mistake of the site's when there were chapters before.
    mutating func remember(_ chapters: [Chapter]) {
        guard !chapters.isEmpty || knownChapterIDs.isEmpty else { return }
        let listed = Set(chapters.map(\.id))
        let gone = (knownChapterIDs + (goneChapterIDs ?? [])).filter { !listed.contains($0) }
        goneChapterIDs = gone.isEmpty ? nil : Array(gone.prefix(3000))
        knownChapterIDs = chapters.map(\.id)
        chapterKeys = Self.groupKeys(for: chapters)
        releaseDates = ReleaseForecast.recentDates(in: chapters)
    }

    func forecast(now: Date = Date()) -> ReleaseForecast? {
        guard !manga.isFinished, let releaseDates else { return nil }
        return ReleaseForecast.make(from: releaseDates, now: now)
    }

    /// Whether an automatic check can leave this title out: its next chapter is expected later, and it was checked
    /// in the last three days, so an early chapter is still found soon.
    func canWait(now: Date = Date()) -> Bool {
        guard let lastCheckedAt, now.timeIntervalSince(lastCheckedAt) < 3 * 86_400, let expected = forecast(now: now)?.expected else { return false }
        return expected.timeIntervalSince(now) > 86_400
    }
}

/// How the library grid is ordered (Android's favourites sort orders).
enum LibrarySort: String, CaseIterable, Identifiable, Sendable {
    case recentlyAdded, oldestAdded, title, lastRead, newChapters, newestChapter, fewestLeft, rating, source

    var id: String { rawValue }
    var title: String {
        switch self {
        case .recentlyAdded: return "Recently added"
        case .oldestAdded: return "Oldest added"
        case .title: return "Title (A to Z)"
        case .lastRead: return "Last read"
        case .newChapters: return "Most new chapters"
        case .newestChapter: return "Newest chapter"
        case .fewestLeft: return "Fewest chapters left"
        case .rating: return "My rating"
        case .source: return "Site"
        }
    }

    /// Orders entries; `lastRead` gives the time a title was last opened in the reader.
    /// `title` is the name shown, when it isn't the site's.
    func apply(_ entries: [FavouriteEntry], title: (FavouriteEntry) -> String = { $0.manga.title }, stars: (String) -> Int = { _ in 0 }, left: (FavouriteEntry) -> Int? = { _ in nil }, lastRead: (String) -> Date? = { _ in nil }) -> [FavouriteEntry] {
        func byTitle(_ lhs: FavouriteEntry, _ rhs: FavouriteEntry) -> Bool {
            title(lhs).localizedStandardCompare(title(rhs)) == .orderedAscending
        }
        switch self {
        case .recentlyAdded: return entries.sorted { $0.addedAt > $1.addedAt }
        case .oldestAdded: return entries.sorted { $0.addedAt < $1.addedAt }
        case .title: return entries.sorted(by: byTitle)
        case .lastRead:
            return entries.sorted {
                let a = lastRead($0.id) ?? .distantPast, b = lastRead($1.id) ?? .distantPast
                return a == b ? $0.addedAt > $1.addedAt : a > b
            }
        case .newChapters:
            return entries.sorted { $0.newChapterCount == $1.newChapterCount ? byTitle($0, $1) : $0.newChapterCount > $1.newChapterCount }
        case .newestChapter:
            // Titles whose site gives no dates come last.
            return entries.sorted {
                let a = $0.releaseDates?.first ?? .distantPast, b = $1.releaseDates?.first ?? .distantPast
                return a == b ? byTitle($0, $1) : a > b
            }
        case .fewestLeft:
            // Nothing left to read, or not known yet: after the ones that can be finished.
            var counts: [String: Int] = [:]
            for entry in entries {
                if let count = left(entry), count > 0 { counts[entry.id] = count }
            }
            return entries.sorted {
                let a = counts[$0.id] ?? Int.max, b = counts[$1.id] ?? Int.max
                return a == b ? byTitle($0, $1) : a < b
            }
        case .rating:
            return entries.sorted {
                let a = stars($0.id), b = stars($1.id)
                return a == b ? byTitle($0, $1) : a > b
            }
        case .source:
            return entries.sorted { $0.manga.sourceID == $1.manga.sourceID ? byTitle($0, $1) : $0.manga.sourceID < $1.manga.sourceID }
        }
    }
}

private struct LibrarySnapshot: Codable {
    var categories: [FavouriteCategory]
    var entries: [FavouriteEntry]
}

@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var categories: [FavouriteCategory]
    private(set) var entries: [FavouriteEntry] {
        willSet { if !isQuiet { objectWillChange.send() } }
        didSet { places = nil }
    }
    /// Where each title is in `entries`, made when it's needed.
    private var places: [String: Int]?
    @Published private(set) var isCheckingUpdates = false
    @Published private(set) var lastUpdateError: String?
    /// The titles behind `lastUpdateError`.
    @Published private(set) var updateProblems: [UpdateProblem] = []
    /// Titles checked so far during an update check.
    private(set) var updateProgress: (done: Int, total: Int) = (0, 0) {
        willSet { if !isQuiet { objectWillChange.send() } }
    }
    private var isQuiet = false
    private var announcement: Task<Void, Never>?

    private let file: JSONFileStore<LibrarySnapshot>?
    private let saver = BackgroundSaver(label: "library")

    /// Pass `persist: false` for tests.
    init(filename: String? = "library.json") {
        file = filename.map { JSONFileStore<LibrarySnapshot>(filename: $0) }
        if let snapshot = file?.load() {
            categories = snapshot.categories
            entries = snapshot.entries
        } else {
            categories = [FavouriteCategory(title: "Reading")]
            entries = []
        }
    }

    func entry(for mangaKey: String) -> FavouriteEntry? {
        let index: [String: Int]
        if let places {
            index = places
        } else {
            index = Dictionary(entries.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
            places = index
        }
        return index[mangaKey].map { entries[$0] }
    }

    func count(in categoryID: UUID) -> Int {
        entries.reduce(0) { $0 + ($1.categoryIDs.contains(categoryID) ? 1 : 0) }
    }

    func isFavourite(_ manga: Manga) -> Bool {
        entry(for: manga.key) != nil
    }

    func entries(in categoryID: UUID?) -> [FavouriteEntry] {
        let list = categoryID.map { id in entries.filter { $0.categoryIDs.contains(id) } } ?? entries
        return list.sorted { $0.addedAt > $1.addedAt }
    }

    /// Library titles from other sites that look like the same series (same title, ignoring case,
    /// punctuation and words like "the"), so the app can warn before adding a duplicate.
    func duplicates(of manga: Manga) -> [FavouriteEntry] {
        let key = Self.titleKey(manga.title)
        guard !key.isEmpty else { return [] }
        return entries.filter { $0.id != manga.key && Self.titleKey($0.manga.title) == key }
    }

    /// Titles that are in the library more than once, by name or because they're linked to the same entry
    /// of a tracking service, whatever they're called. The copy that was added first leads.
    func duplicateGroups(tracked: (String) -> [String] = { _ in [] }) -> [[FavouriteEntry]] {
        var groups: [[FavouriteEntry]] = []
        var groupOf: [String: Int] = [:]
        for entry in entries.sorted(by: { $0.addedAt < $1.addedAt }) {
            let name = Self.titleKey(entry.manga.title)
            let marks = (name.isEmpty ? [] : ["name:" + name]) + tracked(entry.id)
            let known = Set(marks.compactMap { groupOf[$0] }).sorted()
            let home = known.first ?? groups.count
            if known.isEmpty { groups.append([]) }
            groups[home].append(entry)
            // This one can be what two groups have in common.
            for other in known.dropFirst() {
                groups[home] += groups[other]
                groups[other] = []
                for (mark, index) in groupOf where index == other { groupOf[mark] = home }
            }
            for mark in marks { groupOf[mark] = home }
        }
        return groups.filter { $0.count > 1 }
            .map { $0.sorted { $0.addedAt < $1.addedAt } }
            .sorted { Self.titleKey($0[0].manga.title) < Self.titleKey($1[0].manga.title) }
    }

    /// "The Beginning After the End!" and "beginning after the end" give the same key.
    nonisolated static func titleKey(_ title: String) -> String {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let words = folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let skipped: Set<String> = ["the", "a", "an", "manga", "manhwa", "manhua", "webtoon", "comic", "raw"]
        let kept = words.filter { !skipped.contains($0) }
        return (kept.isEmpty ? words : kept).joined(separator: " ")
    }

    /// For badges, so without the titles in private categories.
    var totalNewChapters: Int {
        let hidden = PrivateCategories.shared.titles(in: entries)
        return entries.reduce(0) { hidden.contains($1.id) ? $0 : $0 + $1.newChapterCount }
    }

    func add(_ manga: Manga, to categoryIDs: Set<UUID>? = nil, chapters: [Chapter] = []) {
        let target = categoryIDs ?? Set(categories.first.map { [$0.id] } ?? [])
        if let index = entries.firstIndex(where: { $0.id == manga.key }) {
            entries[index].categoryIDs = target
            entries[index].manga = manga
        } else {
            entries.append(FavouriteEntry(
                manga: manga,
                categoryIDs: target,
                addedAt: Date(),
                knownChapterIDs: chapters.map(\.id),
                newChapterCount: 0,
                lastCheckedAt: chapters.isEmpty ? nil : Date(),
                chapterKeys: FavouriteEntry.groupKeys(for: chapters),
                releaseDates: ReleaseForecast.recentDates(in: chapters)
            ))
        }
        save()
    }

    /// Moves an entry to another site's copy of the title, keeping its categories and date.
    func replace(oldKey: String, with manga: Manga, chapters: [Chapter]) {
        guard let index = entries.firstIndex(where: { $0.id == oldKey }) else {
            add(manga, chapters: chapters)
            return
        }
        let old = entries.remove(at: index)
        entries.removeAll { $0.id == manga.key }
        entries.insert(FavouriteEntry(
            manga: manga,
            categoryIDs: old.categoryIDs,
            addedAt: old.addedAt,
            knownChapterIDs: chapters.map(\.id),
            newChapterCount: 0,
            lastCheckedAt: Date(),
            chapterKeys: FavouriteEntry.groupKeys(for: chapters),
            releaseDates: ReleaseForecast.recentDates(in: chapters)
        ), at: min(index, entries.count))
        save()
    }

    func remove(mangaKey: String) {
        entries.removeAll { $0.id == mangaKey }
        save()
    }

    /// Puts removed titles back where they were, with their categories and new-chapter counts.
    func restore(_ removed: [(index: Int, entry: FavouriteEntry)]) {
        for item in removed where !entries.contains(where: { $0.id == item.entry.id }) {
            entries.insert(item.entry, at: min(item.index, entries.count))
        }
        save()
    }

    /// Removes several titles at once (bulk action).
    func remove(mangaKeys: Set<String>) {
        entries.removeAll { mangaKeys.contains($0.id) }
        save()
    }

    /// Adds several titles to a category, or with `exclusive`, moves them so it is their only category.
    func assign(mangaKeys: Set<String>, to categoryID: UUID, exclusive: Bool) {
        guard categories.contains(where: { $0.id == categoryID }) else { return }
        for index in entries.indices where mangaKeys.contains(entries[index].id) {
            if exclusive {
                entries[index].categoryIDs = [categoryID]
            } else {
                entries[index].categoryIDs.insert(categoryID)
            }
        }
        save()
    }

    /// Takes titles out of a category. One that is in no other category stays where it is, so it isn't lost.
    func takeOut(mangaKeys: Set<String>, of categoryID: UUID) {
        for index in entries.indices where mangaKeys.contains(entries[index].id) && entries[index].categoryIDs != [categoryID] {
            entries[index].categoryIDs.remove(categoryID)
        }
        save()
    }

    /// Chapters that were read since no longer count as new, whichever way they were opened.
    func trimNewChapters(read: [String: Set<String>]) {
        var changed = entries
        for index in changed.indices where changed[index].newChapterCount > 0 {
            guard let unread = UnreadCounts.shared.count(changed[index], read: read[changed[index].id] ?? []) else { continue }
            changed[index].newChapterCount = min(changed[index].newChapterCount, unread)
        }
        guard changed != entries else { return }
        entries = changed
        save()
    }

    /// Clears the new-chapter badge of several titles.
    func clearNewChapters(mangaKeys: Set<String>) {
        for index in entries.indices where mangaKeys.contains(entries[index].id) {
            entries[index].newChapterCount = 0
        }
        save()
    }

    func newChapterCounts(of mangaKeys: Set<String>) -> [String: Int] {
        entries.reduce(into: [:]) { if mangaKeys.contains($1.id) { $0[$1.id] = $1.newChapterCount } }
    }

    func setNewChapterCounts(_ counts: [String: Int]) {
        var changed = entries
        for index in changed.indices {
            if let count = counts[changed[index].id] { changed[index].newChapterCount = count }
        }
        guard changed != entries else { return }
        entries = changed
        save()
    }

    func setCategories(_ ids: Set<UUID>, for mangaKey: String) {
        guard let index = entries.firstIndex(where: { $0.id == mangaKey }) else { return }
        if ids.isEmpty {
            entries.remove(at: index)
        } else {
            entries[index].categoryIDs = ids
        }
        save()
    }

    @discardableResult
    func createCategory(title: String) -> FavouriteCategory {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = FavouriteCategory(title: trimmed.isEmpty ? "New category" : trimmed)
        categories.append(category)
        save()
        return category
    }

    func renameCategory(_ id: UUID, to title: String) {
        guard let index = categories.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        categories[index].title = trimmed
        save()
    }

    /// Deletes a category. Manga that were only in that category stay in the library under the first category.
    func deleteCategory(_ id: UUID) {
        guard categories.count > 1 else { return }
        categories.removeAll { $0.id == id }
        let fallback = categories[0].id
        for index in entries.indices {
            entries[index].categoryIDs.remove(id)
            if entries[index].categoryIDs.isEmpty {
                entries[index].categoryIDs = [fallback]
            }
        }
        save()
    }

    /// Puts a category's titles into another one and removes it.
    func mergeCategory(_ id: UUID, into target: UUID) {
        guard id != target, categories.contains(where: { $0.id == id }), categories.contains(where: { $0.id == target }) else { return }
        categories.removeAll { $0.id == id }
        var changed = entries
        for index in changed.indices where changed[index].categoryIDs.remove(id) != nil {
            changed[index].categoryIDs.insert(target)
        }
        entries = changed
        save()
    }

    func moveCategories(from source: IndexSet, to destination: Int) {
        categories.move(fromOffsets: source, toOffset: destination)
        save()
    }

    /// Records the chapters the user has just seen on the details screen.
    func markSeen(mangaKey: String, chapters: [Chapter]) {
        guard let index = entries.firstIndex(where: { $0.id == mangaKey }) else { return }
        entries[index].remember(chapters)
        entries[index].newChapterCount = 0
        entries[index].lastCheckedAt = Date()
        save()
    }

    /// Checks every favourite for new chapters, like Android's "Check for new chapters".
    /// Returns the titles that got new chapters in this check and how many.
    /// `only`: just these titles, also ones a full check leaves out because they're finished.
    /// `since`: leaves out titles that were checked after this, for example by a check that iOS ended early.
    @discardableResult
    func checkForUpdates(using registry: SourceRegistry, isAutomatic: Bool = false, only: Set<String>? = nil,
                         since: Date? = nil) async -> [(manga: Manga, newChapters: Int, chapters: [Chapter])] {
        guard !isCheckingUpdates else { return [] }
        isCheckingUpdates = true
        lastUpdateError = nil

        // One lane per site: different sites are checked at the same time, but each site still gets
        // one request at a time. A slow site only holds up its own titles.
        let skipFinished = UserDefaults.standard.bool(forKey: Self.skipFinishedKey)
        let onlyExpected = isAutomatic && UserDefaults.standard.bool(forKey: Self.onlyExpectedKey)
        var toCheck = entries.filter { only?.contains($0.id) ?? true }.filter { !(only == nil && skipFinished && $0.manga.isFinished) && !(onlyExpected && $0.canWait()) }
        if let since { toCheck.removeAll { ($0.lastCheckedAt ?? .distantPast) > since } }
        // In the background there's often no time for all of them. The ones that waited longest go first, or the same few would always win.
        if isAutomatic { toCheck.sort { ($0.lastCheckedAt ?? .distantPast) < ($1.lastCheckedAt ?? .distantPast) } }
        let order = Dictionary(entries.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        var lanes = Dictionary(grouping: toCheck, by: \.manga.sourceID)
            .compactMap { sourceID, titles in registry.filledRepository(for: sourceID).map { (repository: $0, titles: titles) } }
            .sorted { $0.titles.count > $1.titles.count }
        let count = lanes.reduce(0) { $0 + $1.titles.count }
        updateProgress = (0, count)
        stopsCheck = false
        // A short check is done before iOS stops the app anyway.
        if !isAutomatic, count >= 20 {
            ContinuedWork.updates.onStop = { [weak self] in self?.stopsCheck = true }
            ContinuedWork.updates.request(title: "Checking for new chapters", subtitle: counted(count, "title"))
        }

        var results: [LaneResult] = []
        await withTaskGroup(of: LaneResult.self) { group in
            func startNextLane() {
                guard !lanes.isEmpty else { return }
                let lane = lanes.removeFirst()
                group.addTask { await self.checkLane(lane.titles, repository: lane.repository) }
            }
            for _ in 0..<Self.sitesCheckedAtOnce { startNextLane() }
            for await result in group {
                results.append(result)
                startNextLane()
            }
        }

        // A check of a few titles says nothing about the others.
        let earlier = only.map { only in updateProblems.filter { !only.contains($0.id) } } ?? []
        updateProblems = earlier + results.flatMap(\.problems)
        if !updateProblems.isEmpty {
            lastUpdateError = "\(counted(updateProblems.count, "title")) could not be checked."
        }
        if !Task.isCancelled, !stopsCheck {
            SiteOutages.shared.record(answered: Set(results.filter(\.answered).map(\.sourceID)),
                                      // A server at home doesn't answer while you're out.
                                      silent: Set(results.filter(\.isSilent).map(\.sourceID)).subtracting([LocalRepository.source.id])
                                          .filter { !HomeServer.isServer($0) })
        }
        isCheckingUpdates = false
        ContinuedWork.updates.finish(success: !stopsCheck)
        let position: (Manga) -> Int = { order[$0.key] ?? .max }
        let fresh = results.flatMap(\.fresh).sorted { position($0.manga) < position($1.manga) }
            .map { (manga: $0.manga, chapters: $0.chapters) }
        SmartDownloads.shared.handleNewChapters(fresh, downloads: DownloadManager.shared)
        UpdatesFeed.shared.record(fresh)
        return results.flatMap(\.found).sorted { position($0.manga) < position($1.manga) }
            .map { (manga: $0.manga, newChapters: $0.newChapters, chapters: $0.chapters) }
    }

    private static let sitesCheckedAtOnce = 6
    /// The check was stopped from the Lock Screen, or iOS ended it.
    private var stopsCheck = false
    static let onlyExpectedKey = "kotatsu.chapter-alerts.only-expected"
    static let skipFinishedKey = "kotatsu.chapter-alerts.skip-finished"

    private struct LaneResult: Sendable {
        struct Found: Sendable { let manga: Manga; let newChapters: Int; let chapters: [Chapter] }
        struct Fresh: Sendable { let manga: Manga; let chapters: [Chapter] }
        var found: [Found] = []
        var fresh: [Fresh] = []
        var problems: [UpdateProblem] = []
        var sourceID = ""
        /// At least one title loaded, or the site asked for its browser check, so it's still there.
        var answered = false
        var isSilent: Bool { !problems.isEmpty && !answered }
    }

    /// Checks one site's titles in turn.
    private func checkLane(_ titles: [FavouriteEntry], repository: MangaRepository) async -> LaneResult {
        var result = LaneResult()
        result.sourceID = repository.source.id
        var refusals = 0
        for entry in titles {
            // iOS can end a background check early; stop asking the site then.
            if Task.isCancelled || stopsCheck { break }
            do {
                let details = try await patientDetails(of: entry.manga.id, from: repository, refusals: &refusals)
                result.answered = true
                guard !details.chapters.isEmpty || entry.knownChapterIDs.isEmpty else {
                    throw RepositoryError.unavailable("The site lists no chapters for this title right now.")
                }
                await DetailsCache.shared.save(details, key: entry.id)
                WaitingPlaces.shared.settle(details, key: entry.id)
                let known = Set(entry.knownChapterIDs)
                let isFirstCheck = entry.lastCheckedAt == nil && known.isEmpty
                let count = quietly { applyUpdate(mangaKey: entry.id, chapters: details.chapters, info: details.manga, saveNow: false) }
                if count > 0 {
                    let chapters = entry.newChapters(in: details.chapters)
                    result.found.append(.init(manga: entry.manga, newChapters: count, chapters: chapters))
                    if !isFirstCheck { result.fresh.append(.init(manga: entry.manga, chapters: chapters)) }
                }
            } catch {
                if Task.isCancelled || stopsCheck { break }
                result.problems.append(.init(manga: entry.manga, reason: error.userMessage))
                if error.verificationURL != nil || refusals > 0 { result.answered = true }
            }
            quietly { updateProgress.done += 1 }
            ContinuedWork.updates.update(title: "Checking for new chapters", subtitle: "\(updateProgress.done) of \(counted(updateProgress.total, "title"))",
                                         done: Int64(updateProgress.done), total: Int64(updateProgress.total))
        }
        save()
        return result
    }

    /// Waits when the site says it gets too many requests. After the third time its other titles aren't asked for:
    /// that would only make it stricter.
    private func patientDetails(of mangaID: String, from repository: MangaRepository, refusals: inout Int) async throws -> MangaDetails {
        while true {
            guard refusals <= 2 else {
                throw RepositoryError.unavailable("\(repository.source.name) got too many requests. Check again in a few minutes.")
            }
            do {
                let details = try await repository.mangaDetails(id: mangaID)
                refusals = 0
                return details
            } catch let RepositoryError.busy(_, wait) {
                refusals += 1
                guard refusals <= 2 else { continue }
                let end = Date().addingTimeInterval(min(max(wait ?? 20, 0), 60))
                while !stopsCheck, end > Date() {
                    try await Task.sleep(for: .seconds(min(max(end.timeIntervalSinceNow, 0), 1)))
                }
                if stopsCheck { throw CancellationError() }
            }
        }
    }

    /// For the changes of an update check. With a big library there are several every second, and drawing
    /// the whole library for each made it stutter, so the screens hear about them once a second.
    private func quietly<Result>(_ change: () -> Result) -> Result {
        isQuiet = true
        defer { isQuiet = false }
        if announcement == nil {
            announcement = Task {
                try? await Task.sleep(for: .seconds(1))
                announcement = nil
                objectWillChange.send()
            }
        }
        return change()
    }

    /// Records the chapters a site lists now and returns how many are new since the last check.
    @discardableResult
    func applyUpdate(mangaKey: String, chapters: [Chapter], info: Manga? = nil, saveNow: Bool = true) -> Int {
        guard let index = entries.firstIndex(where: { $0.id == mangaKey }) else { return 0 }
        // Changed on a copy, so the screens hear about one change instead of five.
        var entry = entries[index]
        if let info { entry.manga = entry.manga.refreshed(from: info) }
        var fresh = 0
        // The first list says nothing about what's new.
        if entry.lastCheckedAt != nil || !entry.knownChapterIDs.isEmpty {
            fresh = entry.newChapters(in: chapters).count
            entry.newChapterCount += fresh
        }
        entry.remember(chapters)
        entry.lastCheckedAt = Date()
        entries[index] = entry
        if saveNow { save() }
        return fresh
    }

    /// Adds categories and entries from a backup. Categories with the same title are merged,
    /// and a title already in the library keeps its place and gains the backup's categories.
    /// Returns the number of new entries and new categories.
    @discardableResult
    func mergeBackup(categories incoming: [FavouriteCategory], entries incomingEntries: [FavouriteEntry]) -> (entries: Int, categories: Int) {
        var idMap: [UUID: UUID] = [:]
        var newCategories = 0
        for category in incoming {
            if let existing = categories.first(where: { $0.id == category.id || $0.title.caseInsensitiveCompare(category.title) == .orderedSame }) {
                idMap[category.id] = existing.id
            } else {
                categories.append(category)
                idMap[category.id] = category.id
                newCategories += 1
            }
        }
        let fallback = categories.first.map { Set([$0.id]) } ?? []
        var newEntries = 0
        for var entry in incomingEntries {
            let existingIDs = Set(categories.map(\.id))
            var mapped = Set(entry.categoryIDs.compactMap { id in idMap[id] ?? (existingIDs.contains(id) ? id : nil) })
            if let index = entries.firstIndex(where: { $0.id == entry.id }) {
                entries[index].categoryIDs.formUnion(mapped)
            } else {
                if mapped.isEmpty { mapped = fallback }
                entry.categoryIDs = mapped
                entries.append(entry)
                newEntries += 1
            }
        }
        save()
        return (newEntries, newCategories)
    }

    private func save() {
        guard let file else { return }
        let snapshot = LibrarySnapshot(categories: categories, entries: entries)
        saver.save { file.save(snapshot) }
    }
}
