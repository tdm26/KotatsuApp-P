import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Creates and restores backups in the Android app's format (a ZIP of JSON sections),
/// so a backup made on Android can be restored on the iPhone and the other way round.
@MainActor
final class BackupManager: ObservableObject {
    static let shared = BackupManager()

    @Published var isWorking = false
    @Published var status: String?

    // MARK: - Create

    static func fileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "kotatsu_\(formatter.string(from: date)).bk.zip"
    }

    static func makeBackup(
        library: LibraryStore,
        progress: ReadingProgressStore,
        bookmarks: BookmarksStore,
        registry: SourceRegistry,
        notes: NotesStore? = nil,
        removals: SyncRemovals? = nil,
        now: Date = Date()
    ) throws -> Data {
        try file(of: snapshot(library: library, progress: progress, bookmarks: bookmarks, registry: registry, notes: notes, removals: removals), now: now)
    }

    /// Everything that goes into a backup, as it is right now.
    static func snapshot(
        library: LibraryStore,
        progress: ReadingProgressStore,
        bookmarks: BookmarksStore,
        registry: SourceRegistry,
        notes: NotesStore? = nil,
        removals: SyncRemovals? = nil
    ) -> IOSBackupState {
        let notes = notes ?? .shared
        return IOSBackupState(
            categories: library.categories,
            entries: library.entries,
            progress: progress.entries,
            readChapters: progress.readChapters,
            bookmarks: bookmarks.bookmarks,
            enabledSources: registry.enabledIDs.sorted(),
            notes: notes.notes,
            names: PersonalLooks.shared.names,
            ratings: PersonalRatings.shared.all,
            words: SavedWords.shared.all,
            readNext: ReadNextList.shared.all,
            savedSearches: SavedSearches.shared.items,
            hidden: HiddenTitles.shared.rules,
            removed: removals?.removed,
            revived: removals?.revived,
            unread: removals == nil ? nil : progress.unreadMarks,
            leftPlaces: progress.leftPlaces,
            pinned: PinnedTitles.shared.all,
            stats: ReadingStatsStore.shared.export(device: FolderSync.shared.deviceID),
            statsClearedDay: removals == nil ? nil : ReadingStatsStore.shared.clearedDay
        )
    }

    /// The backup file. With a big library this takes a while, so call it away from the main thread where possible.
    nonisolated static func file(of state: IOSBackupState, now: Date = Date()) throws -> Data {
        let encoder = AndroidBackup.encoder
        let createdAt = Int64(now.timeIntervalSince1970 * 1000)
        var zip = ZipWriter()

        let index = [AndroidBackup.Index(appId: AndroidBackup.appID, appVersion: 1033, createdAt: createdAt)]
        zip.add(name: "index", data: try encoder.encode(index), date: now)

        // Android category ids are numbers; number them in library order.
        var categoryNumbers: [UUID: Int64] = [:]
        let categories = state.categories.enumerated().map { offset, category -> AndroidBackup.Category in
            let number = Int64(offset + 1)
            categoryNumbers[category.id] = number
            return AndroidBackup.Category(
                categoryId: number, createdAt: millis(category.createdAt), sortKey: offset, title: category.title,
                order: "NEWEST", track: true, showInLib: true
            )
        }
        zip.add(name: "categories", data: try encoder.encode(categories), date: now)

        var favourites: [AndroidBackup.Favourite] = []
        for (offset, entry) in state.entries.enumerated() {
            let manga = AndroidBackup.Manga(entry.manga)
            for categoryID in entry.categoryIDs {
                guard let number = categoryNumbers[categoryID] else { continue }
                favourites.append(AndroidBackup.Favourite(
                    mangaId: manga.id, categoryId: number, sortKey: offset, pinned: false,
                    createdAt: millis(entry.addedAt), manga: manga
                ))
            }
        }
        zip.add(name: "favourites", data: try encoder.encode(favourites), date: now)

        let history = state.progress.map { item -> AndroidBackup.History in
            let manga = AndroidBackup.Manga(item.manga)
            return AndroidBackup.History(
                mangaId: manga.id, createdAt: millis(item.updatedAt), updatedAt: millis(item.updatedAt),
                chapterId: AndroidAddresses.chapterCodes(source: manga.source, chapterID: item.chapterID, host: item.manga.webURL?.host)[0],
                page: item.pageIndex, scroll: 0, percent: -1, chapters: 0, manga: manga
            )
        }
        zip.add(name: "history", data: try encoder.encode(history), date: now)

        let groups = Dictionary(grouping: state.bookmarks, by: \.manga.key)
        let bookmarkGroups = groups.values.compactMap { items -> AndroidBackup.BookmarkGroup? in
            guard let first = items.first else { return nil }
            let manga = AndroidBackup.Manga(first.manga)
            let list = items.map { item -> AndroidBackup.Bookmark in
                let chapterID = AndroidAddresses.chapterCodes(source: manga.source, chapterID: item.chapter.id, host: item.manga.webURL?.host)[0]
                return AndroidBackup.Bookmark(
                    mangaId: manga.id, pageId: AndroidUID.generate(source: manga.source, url: "\(item.chapter.id)/\(item.pageIndex)"),
                    chapterId: chapterID, page: item.pageIndex, scroll: 0,
                    imageUrl: item.imageURL?.absoluteString ?? "", createdAt: millis(item.createdAt), percent: 0
                )
            }
            return AndroidBackup.BookmarkGroup(manga: manga, tags: manga.tags ?? [], bookmarks: list)
        }
        zip.add(name: "bookmarks", data: try encoder.encode(bookmarkGroups), date: now)

        let sources = state.enabledSources.enumerated().map { offset, id in
            AndroidBackup.Source(source: AndroidUID.androidSourceName(id), sortKey: offset, usedAt: 0, addedIn: 0, pinned: false, enabled: true)
        }
        zip.add(name: "sources", data: try encoder.encode(sources), date: now)

        zip.add(name: IOSBackupState.entryName, data: try JSONEncoder.kotatsu.encode(state), date: now)
        return zip.finish()
    }

    nonisolated private static func millis(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

    // MARK: - Restore

    /// Restores any supported backup file and returns the message to show:
    /// Kotatsu (Android or iPhone) ZIP backups, or Tachiyomi/Mihon .tachibk backups.
    func restoreFile(
        from url: URL,
        library: LibraryStore,
        progress: ReadingProgressStore,
        bookmarks: BookmarksStore,
        registry: SourceRegistry
    ) async throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let head = try FileHandle(forReadingFrom: url).read(upToCount: 2) ?? Data()
        guard head.count == 2, head[head.startIndex] == 0x1f, head[head.startIndex + 1] == 0x8b else {
            return try await restore(from: url, library: library, progress: progress, bookmarks: bookmarks, registry: registry).message
        }
        isWorking = true
        status = "Reading Tachiyomi/Mihon backup…"
        defer { isWorking = false; status = nil }
        let data = try Data(contentsOf: url)
        return try await restoreTachiyomi(data: data, library: library, progress: progress, bookmarks: bookmarks, registry: registry).message
    }

    func restore(
        from url: URL,
        library: LibraryStore,
        progress: ReadingProgressStore,
        bookmarks: BookmarksStore,
        registry: SourceRegistry
    ) async throws -> RestoreSummary {
        isWorking = true
        status = "Reading backup…"
        defer { isWorking = false; status = nil }

        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let zip = try ZipReader(url: url)
        return try await restore(zip: zip, library: library, progress: progress, bookmarks: bookmarks, registry: registry)
    }

    /// `prepare` can change an iPhone backup's contents before they're added (sync leaves out removed titles).
    func restore(
        zip: ZipReader,
        library: LibraryStore,
        progress: ReadingProgressStore,
        bookmarks: BookmarksStore,
        registry: SourceRegistry,
        waiting: WaitingPlaces? = nil,
        prepare: ((inout IOSBackupState) -> Void)? = nil
    ) async throws -> RestoreSummary {
        let waiting = waiting ?? WaitingPlaces.shared
        if let state = Self.state(in: zip) {
            return merge(state, library: library, progress: progress, bookmarks: bookmarks, registry: registry, prepare: prepare)
        }

        let known = ["index", "history", "categories", "favourites", "bookmarks", "sources"]
        guard known.contains(where: { zip.entry(named: $0) != nil }) else {
            throw RepositoryError.unavailable("This file isn't a Kotatsu backup.")
        }
        func section<T: Decodable>(_ name: String, _ type: T.Type) -> [T] {
            guard let entry = zip.entry(named: name), let data = try? zip.contents(of: entry) else { return [] }
            return AndroidBackup.decodeArray(type, from: data)
        }

        var summary = RestoreSummary(fromAndroid: true)
        let sources = section("sources", AndroidBackup.Source.self)
        let favourites = section("favourites", AndroidBackup.Favourite.self)
        let history = section("history", AndroidBackup.History.self)
        let bookmarkGroups = section("bookmarks", AndroidBackup.BookmarkGroup.self)

        // Sites: the ones turned on in Android, plus every site something in the backup comes from.
        var siteIDs = sources.filter { $0.enabled ?? true }.map { AndroidUID.iosSourceID($0.source) }
        siteIDs += favourites.map { AndroidUID.iosSourceID($0.manga.source) }
        siteIDs += history.map { AndroidUID.iosSourceID($0.manga.source) }
        summary.sources = registry.enable(siteIDs)

        // Categories and library.
        let androidCategories = section("categories", AndroidBackup.Category.self).sorted { $0.sortKey < $1.sortKey }
        var categoryMap: [Int64: UUID] = [:]
        let categories = androidCategories.map { item -> FavouriteCategory in
            let category = FavouriteCategory(title: item.title, createdAt: Date(timeIntervalSince1970: Double(item.createdAt) / 1000))
            categoryMap[item.categoryId] = category.id
            return category
        }
        var entries: [String: FavouriteEntry] = [:]
        var order: [String] = []
        for favourite in favourites {
            let manga = favourite.manga.iosManga
            let categoryID = categoryMap[favourite.categoryId]
            if entries[manga.key] == nil {
                order.append(manga.key)
                entries[manga.key] = FavouriteEntry(
                    manga: manga, categoryIDs: [], addedAt: Date(timeIntervalSince1970: Double(favourite.createdAt) / 1000),
                    knownChapterIDs: [], newChapterCount: 0, lastCheckedAt: nil
                )
            }
            if let categoryID { entries[manga.key]?.categoryIDs.insert(categoryID) }
        }
        let merged = library.mergeBackup(categories: categories, entries: order.compactMap { entries[$0] })
        summary.favourites = merged.entries
        summary.categories = merged.categories

        // History and bookmarks store chapter ids as hashes, so each title's chapters are
        // fetched from its site and hashed the same way to find the chapter.
        var wanted: [String: Manga] = [:]
        var places: [String: WaitingPlace] = [:]
        for item in history {
            let manga = item.manga.iosManga
            wanted[manga.key] = manga
            places[manga.key, default: WaitingPlace(source: item.manga.source)].take(item)
        }
        for group in bookmarkGroups {
            let manga = group.manga.iosManga
            wanted[manga.key] = manga
            for bookmark in group.bookmarks { places[manga.key, default: WaitingPlace(source: group.manga.source)].take(bookmark) }
        }
        let chapters = await fetchChapters(for: Array(wanted.values), registry: registry)

        var progressItems: [ReadingProgress] = []
        var readChapters: [String: Set<String>] = [:]
        var pageBookmarks: [PageBookmark] = []
        var later: [String: WaitingPlace] = [:]
        for (key, place) in places {
            guard let manga = wanted[key] else { continue }
            // A site that has trouble sometimes answers with an empty list.
            guard let list = chapters[key], !list.isEmpty else {
                later[key] = place
                continue
            }
            let found = place.find(in: list, of: manga)
            if let item = found.progress { progressItems.append(item) }
            if !found.read.isEmpty { readChapters[key] = found.read }
            pageBookmarks += found.bookmarks
            summary.unmatched += found.missedMarks
            if found.isPlaceMissing {
                let hadPlace = progress.progress(for: key) != nil
                if place.estimate(in: MangaDetails(manga: manga, chapters: list), progress: progress) != nil {
                    summary.estimated += 1
                } else if !hadPlace {
                    summary.unmatched += 1
                }
            }
        }
        summary.history = progress.mergeBackup(progress: progressItems, readChapters: readChapters) + summary.estimated
        summary.bookmarks = bookmarks.mergeBackup(pageBookmarks)
        waiting.remove(places.keys.filter { later[$0] == nil })
        waiting.add(later)
        summary.waiting = later.count
        return summary
    }

    /// What the iPhone app wrote, or nil for an Android backup.
    nonisolated static func state(in zip: ZipReader) -> IOSBackupState? {
        guard let entry = zip.entry(named: IOSBackupState.entryName) else { return nil }
        return try? JSONDecoder.kotatsu.decode(IOSBackupState.self, from: zip.contents(of: entry))
    }

    /// Adds an iPhone backup's contents. With `prepare` it's a sync, which leaves some things out.
    func merge(
        _ state: IOSBackupState,
        library: LibraryStore,
        progress: ReadingProgressStore,
        bookmarks: BookmarksStore,
        registry: SourceRegistry,
        prepare: ((inout IOSBackupState) -> Void)? = nil
    ) -> RestoreSummary {
        var state = state
        prepare?(&state)
        var summary = RestoreSummary()
        summary.sources = registry.enable(state.enabledSources)
        let merged = library.mergeBackup(categories: state.categories, entries: state.entries)
        summary.favourites = merged.entries
        summary.categories = merged.categories
        summary.history = progress.mergeBackup(progress: state.progress, readChapters: state.readChapters,
                                                unread: prepare == nil ? nil : state.unread ?? [:], left: state.leftPlaces ?? [:])
        summary.bookmarks = bookmarks.mergeBackup(state.bookmarks)
        NotesStore.shared.merge(state.notes ?? [:])
        PersonalLooks.shared.mergeNames(state.names ?? [:])
        PersonalRatings.shared.merge(state.ratings ?? [:])
        PinnedTitles.shared.merge(state.pinned ?? [:])
        let device = FolderSync.shared.deviceID
        if prepare == nil {
            ReadingStatsStore.shared.merge(state.stats ?? [], device: device)
        } else {
            ReadingStatsStore.shared.merge(state.stats ?? [], device: device, clearedDay: .some(state.statsClearedDay))
        }
        SavedWords.shared.merge(state.words ?? [:])
        ReadNextList.shared.merge(state.readNext ?? [:])
        if prepare == nil {
            SavedSearches.shared.merge(state.savedSearches ?? [])
            HiddenTitles.shared.merge(state.hidden ?? .init())
        }
        return summary
    }

    /// Finds the chapter whose Android id (a hash of source and chapter url) matches.
    static func chapterIndex(in chapters: [Chapter], androidID: Int64, source: String, host: String? = nil) -> Int? {
        chapters.firstIndex { chapter in
            AndroidAddresses.chapterCodes(source: source, chapterID: chapter.id, host: host).contains(androidID)
        }
    }

    /// The same chapter url as Android may write it: with or without the trailing slash or host.
    nonisolated static func candidateURLs(for id: String) -> [String] {
        var list = [id]
        if id.hasSuffix("/") { list.append(String(id.dropLast())) } else { list.append(id + "/") }
        if let url = URL(string: id), url.host != nil {
            var path = url.path
            if let query = url.query { path += "?" + query }
            list.append(path)
            list.append(path.hasSuffix("/") ? String(path.dropLast()) : path + "/")
        }
        if !id.hasPrefix("/") && URL(string: id)?.host == nil { list.append("/" + id) }
        return list
    }

    private func fetchChapters(for mangas: [Manga], registry: SourceRegistry) async -> [String: [Chapter]] {
        var result: [String: [Chapter]] = [:]
        let jobs = mangas.compactMap { manga -> (Manga, MangaRepository)? in
            registry.repository(for: manga.sourceID).map { (manga, $0) }
        }
        var done = 0
        let batchSize = 4
        for start in stride(from: 0, to: jobs.count, by: batchSize) {
            status = "Matching chapters \(done + 1)–\(min(done + batchSize, jobs.count)) of \(jobs.count)…"
            let batch = Array(jobs[start..<min(start + batchSize, jobs.count)])
            await withTaskGroup(of: (String, [Chapter]?).self) { group in
                for (manga, repository) in batch {
                    group.addTask {
                        let details = try? await repository.mangaDetails(id: manga.id)
                        return (manga.key, details?.chapters)
                    }
                }
                for await (key, chapters) in group {
                    if let chapters { result[key] = chapters }
                }
            }
            done += batch.count
        }
        return result
    }
}

/// Wraps backup bytes for SwiftUI's file exporter.
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.zip] }

    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
