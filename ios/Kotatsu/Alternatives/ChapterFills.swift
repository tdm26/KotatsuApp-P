import Foundation

/// Titles whose missing chapters come from another site's copy. The title keeps its own site, place and tracking.
final class ChapterFills: ObservableObject, @unchecked Sendable {
    static let shared = ChapterFills(filename: "chapter-fills.json")

    struct Fill: Codable, Sendable {
        /// The other site's copy.
        var manga: Manga
        /// What it listed last, for when it can't be reached.
        var chapters: [Chapter]
    }

    /// Update checks read this away from the main thread.
    private let lock = NSLock()
    private var fills: [String: Fill]
    private let store: JSONFileStore<[String: Fill]>?

    /// Nil keeps everything in memory (tests).
    init(filename: String?) {
        store = filename.map { JSONFileStore(filename: $0) }
        fills = store?.load() ?? [:]
    }

    func fill(for mangaKey: String) -> Fill? {
        lock.withLock { fills[mangaKey] }
    }

    @MainActor
    func set(_ fill: Fill?, for mangaKey: String) {
        objectWillChange.send()
        change { $0[mangaKey] = fill }
    }

    /// Takes the other site's chapters along when a title moves, unless it moves to that very site.
    @MainActor
    func move(from oldKey: String, to newKey: String) {
        guard oldKey != newKey, let old = fill(for: oldKey) else { return }
        objectWillChange.send()
        change {
            $0[oldKey] = nil
            if $0[newKey] == nil, old.manga.key != newKey { $0[newKey] = old }
        }
    }

    /// Notes what the other site lists now. Does nothing when the title stopped using it meanwhile.
    func remember(_ chapters: [Chapter], from manga: Manga, for mangaKey: String) {
        guard let old = fill(for: mangaKey), old.manga.key == manga.key, old.chapters != chapters else { return }
        change { if $0[mangaKey]?.manga.key == manga.key { $0[mangaKey]?.chapters = chapters } }
    }

    private func change(_ edit: (inout [String: Fill]) -> Void) {
        lock.withLock {
            edit(&fills)
            store?.save(fills)
        }
    }

    // MARK: Chapters

    private static let prefix = "other-site:"

    /// Says which site a chapter comes from, so it opens and downloads from there.
    static func chapterID(_ id: String, sourceID: String) -> String { "\(prefix)\(sourceID)|\(id)" }

    static func origin(of chapterID: String) -> (sourceID: String, id: String)? {
        guard chapterID.hasPrefix(prefix), let bar = chapterID.firstIndex(of: "|") else { return nil }
        let start = chapterID.index(chapterID.startIndex, offsetBy: prefix.count)
        return (String(chapterID[start..<bar]), String(chapterID[chapterID.index(after: bar)...]))
    }

    /// The chapters in `other` whose number isn't in `own`, one for each number. Without numbers there's no telling.
    static func missing(from own: [Chapter], in other: [Chapter]) -> [Chapter] {
        let numbers = own.compactMap { AlternativesViewModel.number(of: $0) }
        guard own.isEmpty || !numbers.isEmpty else { return [] }
        var have = Set(numbers)
        // Some groups split chapter 12 into 12.1 and 12.2, which is the same story as another site's 12.
        let whole = Set(numbers.map { $0.rounded(.down) })
        return other.filter { chapter in
            guard let number = AlternativesViewModel.number(of: chapter) else { return false }
            let isWhole = number == number.rounded(.down)
            // A half is usually an extra chapter, not a part.
            let isExtra = number - number.rounded(.down) == 0.5
            if isWhole ? hasParts(of: number, in: have) : !isExtra && whole.contains(number.rounded(.down)) { return false }
            return have.insert(number).inserted
        }
    }

    private static func hasParts(of number: Double, in numbers: Set<Double>) -> Bool {
        numbers.contains { $0 > number && $0 < number + 1 && $0 != number + 0.5 }
    }

    /// `own` with the missing chapters of `other` in their places. Both are oldest first.
    static func merge(_ own: [Chapter], with other: [Chapter], sourceID: String, siteName: String) -> [Chapter] {
        let added = missing(from: own, in: other).sorted { number($0) < number($1) }
        guard !added.isEmpty else { return own }
        var result: [Chapter] = []
        var next = added.startIndex
        for chapter in own {
            if let place = AlternativesViewModel.number(of: chapter) {
                while next < added.endIndex, number(added[next]) < place {
                    result.append(marked(added[next], sourceID: sourceID, siteName: siteName))
                    next += 1
                }
            }
            result.append(chapter)
        }
        return result + added[next...].map { marked($0, sourceID: sourceID, siteName: siteName) }
    }

    private static func number(_ chapter: Chapter) -> Double { AlternativesViewModel.number(of: chapter) ?? 0 }

    private static func marked(_ chapter: Chapter, sourceID: String, siteName: String) -> Chapter {
        Chapter(id: chapterID(chapter.id, sourceID: sourceID), title: chapter.title, chapterNumber: chapter.chapterNumber,
                volumeNumber: chapter.volumeNumber, publishedAt: chapter.publishedAt,
                scanlator: [siteName, chapter.scanlator].compactMap { $0 }.joined(separator: " · "))
    }
}

/// A site with the missing chapters of its titles filled in from other sites.
struct FilledRepository: MangaRepository {
    let base: MangaRepository
    let sites: [MangaRepository]
    let fills: ChapterFills
    var groups = HiddenGroups.shared

    var source: MangaSource { base.source }
    var sortOrders: [MangaSortOrder] { base.sortOrders }

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        try await base.listManga(query: query, order: order, page: page)
    }

    func listManga(query: String, order: MangaSortOrder, page: Int, filter: MangaFilter) async throws -> [Manga] {
        try await base.listManga(query: query, order: order, page: page, filter: filter)
    }

    func filterOptions() async throws -> FilterOptions { try await base.filterOptions() }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let key = MangaKey.make(sourceID: source.id, mangaID: id)
        guard let fill = fills.fill(for: key) else { return try await ownDetails(id: id, key: key) }
        async let other = latest(fill)
        let own = try await ownDetails(id: id, key: key)
        let found = await other
        if let found { fills.remember(found, from: fill.manga, for: key) }
        let name = site(fill.manga.sourceID)?.source.name ?? fill.manga.sourceID
        return MangaDetails(manga: own.manga, chapters: ChapterFills.merge(own.chapters, with: found ?? fill.chapters,
                                                                           sourceID: fill.manga.sourceID, siteName: name), locked: own.locked)
    }

    private func ownDetails(id: String, key: String) async throws -> MangaDetails {
        let details = try await base.mangaDetails(id: id)
        return MangaDetails(manga: details.manga, chapters: groups.visible(details.chapters, of: key), locked: details.locked)
    }

    /// Nil when the other site doesn't answer; then its last list is used, so its chapters don't come and go.
    private func latest(_ fill: ChapterFills.Fill) async -> [Chapter]? {
        guard let site = site(fill.manga.sourceID) else { return nil }
        let id = fill.manga.id
        let details = try? await GlobalSearchViewModel.withTimeout(20) { try await site.mangaDetails(id: id) }
        return details.flatMap { $0.chapters.isEmpty ? nil : $0.chapters }
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        guard let origin = ChapterFills.origin(of: chapterID) else { return try await base.chapterPages(chapterID: chapterID) }
        guard let site = site(origin.sourceID) else {
            throw RepositoryError.unavailable("This chapter comes from \(origin.sourceID), which isn't in this app.")
        }
        return try await site.chapterPages(chapterID: origin.id)
    }

    private func site(_ id: String) -> MangaRepository? { sites.first { $0.source.id == id } }
}

extension SourceRegistry {
    /// For opening titles and chapters: like `repository(for:)`, with chapters from other sites filled in.
    func filledRepository(for sourceID: String) -> MangaRepository? {
        repository(for: sourceID).map { FilledRepository(base: $0, sites: repositories, fills: .shared) }
    }
}
