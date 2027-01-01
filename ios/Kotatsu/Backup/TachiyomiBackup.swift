import Foundation

/// Reads Tachiyomi and Mihon backups (.tachibk / .proto.gz): gzip around a protobuf message.
/// Field numbers follow Mihon's backup models (eu.kanade.tachiyomi.data.backup.models).
enum TachiyomiBackup {
    struct Backup: Equatable {
        var manga: [MangaItem] = []
        var categories: [Category] = []
        var sources: [Int64: String] = [:]
    }

    struct MangaItem: Equatable {
        var source: Int64 = 0
        var url = ""
        var title = ""
        var artist: String?
        var author: String?
        var description: String?
        var genres: [String] = []
        var status = 0
        var thumbnailURL: String?
        var dateAdded: Int64 = 0
        var chapters: [ChapterItem] = []
        /// The `order` values of the categories this title is in.
        var categories: [Int64] = []
        var favorite = true
        var history: [HistoryItem] = []
        var tracking: [TrackingItem] = []
        var notes = ""
    }

    /// A title's entry on a tracking service.
    struct TrackingItem: Equatable {
        var service = 0
        var mediaID = 0
        var url = ""
        var title = ""
        var lastRead: Float = 0
        var total = 0
        var status = 0
        var isPrivate = false
    }

    struct ChapterItem: Equatable {
        var url = ""
        var name = ""
        var read = false
        var bookmark = false
        var lastPageRead: Int64 = 0
        var chapterNumber: Float = 0
    }

    struct Category: Equatable {
        var name = ""
        var order: Int64 = 0
    }

    struct HistoryItem: Equatable {
        var url = ""
        var lastRead: Int64 = 0
    }

    // MARK: Parsing

    static func isGzip(_ data: Data) -> Bool { data.count > 18 && data[data.startIndex] == 0x1f && data[data.startIndex + 1] == 0x8b }

    static func parse(_ data: Data) throws -> Backup {
        let raw = isGzip(data) ? try gunzip(data) : data
        var backup = Backup()
        var reader = ProtoReader(Array(raw))
        while let (field, value) = try reader.next() {
            switch (field, value) {
            case (1, .bytes(let bytes)): backup.manga.append(try parseManga(bytes))
            case (2, .bytes(let bytes)): backup.categories.append(try parseCategory(bytes))
            case (101, .bytes(let bytes)):
                let (id, name) = try parseSource(bytes)
                backup.sources[id] = name
            default: break
            }
        }
        guard !backup.manga.isEmpty || !backup.categories.isEmpty else {
            throw RepositoryError.unavailable("This file isn't a Tachiyomi or Mihon backup.")
        }
        return backup
    }

    static func parseManga(_ bytes: [UInt8]) throws -> MangaItem {
        var item = MangaItem()
        var reader = ProtoReader(bytes)
        while let (field, value) = try reader.next() {
            switch (field, value) {
            case (1, .varint(let v)): item.source = Int64(bitPattern: v)
            case (2, .bytes(let b)): item.url = string(b)
            case (3, .bytes(let b)): item.title = string(b)
            case (4, .bytes(let b)): item.artist = string(b)
            case (5, .bytes(let b)): item.author = string(b)
            case (6, .bytes(let b)): item.description = string(b)
            case (7, .bytes(let b)): item.genres.append(string(b))
            case (8, .varint(let v)): item.status = Int(truncatingIfNeeded: v)
            case (9, .bytes(let b)): item.thumbnailURL = string(b)
            case (13, .varint(let v)): item.dateAdded = Int64(bitPattern: v)
            case (16, .bytes(let b)): item.chapters.append(try parseChapter(b))
            case (17, .varint(let v)): item.categories.append(Int64(bitPattern: v))
            case (17, .bytes(let b)):
                // Packed repeated field.
                var packed = ProtoReader(b)
                while !packed.isAtEnd { item.categories.append(Int64(bitPattern: try packed.varint())) }
            case (100, .varint(let v)): item.favorite = v != 0
            case (18, .bytes(let b)): item.tracking.append(try parseTracking(b))
            case (104, .bytes(let b)): item.history.append(try parseHistory(b))
            case (110, .bytes(let b)): item.notes = string(b)
            default: break
            }
        }
        return item
    }

    static func parseChapter(_ bytes: [UInt8]) throws -> ChapterItem {
        var item = ChapterItem()
        var reader = ProtoReader(bytes)
        while let (field, value) = try reader.next() {
            switch (field, value) {
            case (1, .bytes(let b)): item.url = string(b)
            case (2, .bytes(let b)): item.name = string(b)
            case (4, .varint(let v)): item.read = v != 0
            case (5, .varint(let v)): item.bookmark = v != 0
            case (6, .varint(let v)): item.lastPageRead = Int64(bitPattern: v)
            case (9, .fixed32(let v)): item.chapterNumber = Float(bitPattern: v)
            default: break
            }
        }
        return item
    }

    static func parseCategory(_ bytes: [UInt8]) throws -> Category {
        var item = Category()
        var reader = ProtoReader(bytes)
        while let (field, value) = try reader.next() {
            switch (field, value) {
            case (1, .bytes(let b)): item.name = string(b)
            case (2, .varint(let v)): item.order = Int64(bitPattern: v)
            default: break
            }
        }
        return item
    }

    static func parseSource(_ bytes: [UInt8]) throws -> (Int64, String) {
        var name = "", id: Int64 = 0
        var reader = ProtoReader(bytes)
        while let (field, value) = try reader.next() {
            switch (field, value) {
            case (1, .bytes(let b)): name = string(b)
            case (2, .varint(let v)): id = Int64(bitPattern: v)
            default: break
            }
        }
        return (id, name)
    }

    static func parseHistory(_ bytes: [UInt8]) throws -> HistoryItem {
        var item = HistoryItem()
        var reader = ProtoReader(bytes)
        while let (field, value) = try reader.next() {
            switch (field, value) {
            case (1, .bytes(let b)): item.url = string(b)
            case (2, .varint(let v)): item.lastRead = Int64(bitPattern: v)
            default: break
            }
        }
        return item
    }

    static func parseTracking(_ bytes: [UInt8]) throws -> TrackingItem {
        var item = TrackingItem()
        var reader = ProtoReader(bytes)
        while let (field, value) = try reader.next() {
            switch (field, value) {
            case (1, .varint(let v)): item.service = Int(truncatingIfNeeded: v)
            // Older backups have the number in field 3, newer ones in 100.
            case (3, .varint(let v)), (100, .varint(let v)): if v != 0 { item.mediaID = Int(truncatingIfNeeded: v) }
            case (4, .bytes(let b)): item.url = string(b)
            case (5, .bytes(let b)): item.title = string(b)
            case (6, .fixed32(let v)): item.lastRead = Float(bitPattern: v)
            case (7, .varint(let v)): item.total = Int(truncatingIfNeeded: v)
            case (9, .varint(let v)): item.status = Int(truncatingIfNeeded: v)
            case (12, .varint(let v)): item.isPrivate = v != 0
            default: break
            }
        }
        return item
    }

    /// The entries on services this app knows too, by the service's id here. Each service has its own status numbers.
    static func links(_ items: [TrackingItem]) -> [String: TrackLink] {
        let services: [Int: (id: String, statuses: [Int: TrackStatus])] = [
            1: ("mal", [1: .current, 2: .completed, 3: .paused, 4: .dropped, 6: .planning, 7: .repeating]),
            2: ("anilist", [1: .current, 2: .completed, 3: .paused, 4: .dropped, 5: .planning, 6: .repeating]),
            3: ("kitsu", [1: .current, 2: .completed, 3: .paused, 4: .dropped, 5: .planning]),
            7: ("mangaupdates", [0: .current, 1: .planning, 2: .completed, 3: .dropped, 4: .paused])
        ]
        var found: [String: TrackLink] = [:]
        for item in items where item.mediaID > 0 {
            guard let service = services[item.service] else { continue }
            let read = item.lastRead.isFinite ? min(max(Int(min(max(item.lastRead, 0), 1_000_000)), 0), 1_000_000) : 0
            found[service.id] = TrackLink(mediaID: item.mediaID, entryID: nil, title: item.title, coverURL: nil, siteURL: URL(string: item.url),
                                          status: service.statuses[item.status] ?? .current, progress: read,
                                          totalChapters: item.total > 0 ? item.total : nil, isPrivate: item.isPrivate ? true : nil)
        }
        return found
    }

    private static func string(_ bytes: [UInt8]) -> String { String(decoding: bytes, as: UTF8.self) }

    /// Strips the gzip header and trailer and inflates the deflate body.
    static func gunzip(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else {
            throw RepositoryError.unavailable("This backup is not a gzip file.")
        }
        let flags = bytes[3]
        var offset = 10
        if flags & 0x04 != 0 {
            guard offset + 2 <= bytes.count else { throw ZipError.corrupt("gzip header") }
            offset += 2 + Int(bytes[offset]) + Int(bytes[offset + 1]) << 8
        }
        if flags & 0x08 != 0 { while offset < bytes.count, bytes[offset] != 0 { offset += 1 }; offset += 1 }
        if flags & 0x10 != 0 { while offset < bytes.count, bytes[offset] != 0 { offset += 1 }; offset += 1 }
        if flags & 0x02 != 0 { offset += 2 }
        guard offset < bytes.count - 8 else { throw ZipError.corrupt("gzip header") }
        let n = bytes.count
        let size = Int(bytes[n - 4]) | Int(bytes[n - 3]) << 8 | Int(bytes[n - 2]) << 16 | Int(bytes[n - 1]) << 24
        return try ZipReader.inflate(Data(bytes[offset..<(n - 8)]), expectedSize: size)
    }

    // MARK: Matching

    /// Lowercased letters and digits only, so "Asura Scans" matches "AsuraScans".
    static func normalizedName(_ name: String) -> String {
        String(name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// The app's site for a Tachiyomi source name, if there is one with the same name.
    static func sourceID(forName name: String, url: String = "", among sources: [MangaSource]) -> String? {
        let wanted = normalizedName(name)
        guard !wanted.isEmpty else { return nil }
        if wanted == "webtoonscom" {
            // One name for all languages there; the address starts with the language.
            let language = url.split(separator: "/").first.map { $0.prefix(2).uppercased() } ?? "EN"
            return sources.first { $0.id == "WEBTOONS_" + language }?.id
        }
        return sources.first { normalizedName($0.name) == wanted }?.id
            ?? sources.first { normalizedName($0.id) == wanted }?.id
    }

    /// Ids to try for a Tachiyomi manga url on one of the app's sites.
    static func candidateIDs(url: String, repository: MangaRepository) -> [String] {
        let source = repository.source
        // Sites whose titles don't go by their path know themselves what an address means.
        let base = URL(string: "https://" + (source.domain ?? "localhost"))
        if let link = URL(string: url.hasPrefix("/") || url.contains("://") ? url : "/" + url, relativeTo: base)?.absoluteURL,
           let id = repository.titleIDs(for: link).first, !id.hasPrefix("/") {
            return [id]
        }
        return candidateIDs(url: url, sourceID: source.id)
    }

    static func candidateIDs(url: String, sourceID: String) -> [String] {
        if sourceID == MangaDexRepository.source.id {
            return [url.split(separator: "/").last.map(String.init) ?? url]
        }
        var list = [url]
        if url.hasSuffix("/") { list.append(String(url.dropLast())) } else { list.append(url + "/") }
        if let parsed = URL(string: url), parsed.host != nil {
            var path = parsed.path
            if let query = parsed.query { path += "?" + query }
            list.append(path)
        }
        var seen = Set<String>()
        return list.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The chapter in the site's list that a Tachiyomi chapter is: by url, then by number.
    static func matchChapter(_ item: ChapterItem, in chapters: [Chapter]) -> Chapter? { ChapterFinder(chapters).match(item) }

    /// Looks up chapters by url and number. Going through the whole list for each one takes far too long on titles with a thousand.
    struct ChapterFinder {
        private var byURL: [String: Chapter] = [:]
        private var byNumber: [Float: Chapter] = [:]

        init(_ chapters: [Chapter]) {
            for chapter in chapters {
                for url in BackupManager.candidateURLs(for: chapter.id) where byURL[url] == nil { byURL[url] = chapter }
                if let number = Float(chapter.chapterNumber ?? ""), byNumber[number] == nil { byNumber[number] = chapter }
            }
        }

        func match(_ item: ChapterItem) -> Chapter? {
            for url in BackupManager.candidateURLs(for: item.url) {
                if let chapter = byURL[url] { return chapter }
            }
            return item.chapterNumber > 0 ? byNumber[item.chapterNumber] : nil
        }
    }

    static func status(_ value: Int) -> String? {
        switch value {
        case 1: return "Ongoing"
        case 2, 4: return "Completed"
        case 5: return "Cancelled"
        case 6: return "On hiatus"
        default: return nil
        }
    }
}

/// A minimal protobuf wire-format reader.
struct ProtoReader {
    enum Value: Equatable {
        case varint(UInt64)
        case fixed64(UInt64)
        case bytes([UInt8])
        case fixed32(UInt32)
    }

    private let bytes: [UInt8]
    private var offset = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var isAtEnd: Bool { offset >= bytes.count }

    mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            guard offset < bytes.count, shift < 64 else { throw ZipError.corrupt("protobuf varint") }
            let byte = bytes[offset]
            offset += 1
            result |= UInt64(byte & 0x7f) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
    }

    /// The next field number and value, or nil at the end.
    mutating func next() throws -> (Int, Value)? {
        guard !isAtEnd else { return nil }
        let key = try varint()
        let field = Int(key >> 3)
        switch key & 7 {
        case 0: return (field, .varint(try varint()))
        case 1:
            guard offset + 8 <= bytes.count else { throw ZipError.corrupt("protobuf fixed64") }
            var value: UInt64 = 0
            for i in 0..<8 { value |= UInt64(bytes[offset + i]) << (8 * UInt64(i)) }
            offset += 8
            return (field, .fixed64(value))
        case 2:
            guard let length = Int(exactly: try varint()), length <= bytes.count - offset else { throw ZipError.corrupt("protobuf length") }
            let slice = Array(bytes[offset..<(offset + length)])
            offset += length
            return (field, .bytes(slice))
        case 5:
            guard offset + 4 <= bytes.count else { throw ZipError.corrupt("protobuf fixed32") }
            var value: UInt32 = 0
            for i in 0..<4 { value |= UInt32(bytes[offset + i]) << (8 * UInt32(i)) }
            offset += 4
            return (field, .fixed32(value))
        default:
            throw ZipError.corrupt("protobuf wire type")
        }
    }
}

extension BackupManager {
    /// Restores a Tachiyomi or Mihon backup: titles from sites the app also has go into the
    /// library with their categories, and read chapters and the last-read chapter come across.
    func restoreTachiyomi(
        data: Data,
        library: LibraryStore,
        progress: ReadingProgressStore,
        bookmarks: BookmarksStore,
        registry: SourceRegistry
    ) async throws -> TachiyomiRestoreSummary {
        let backup = try TachiyomiBackup.parse(data)
        var summary = TachiyomiRestoreSummary()
        let sources = registry.repositories.map(\.source)

        // Categories, ordered like in Tachiyomi.
        var categoryMap: [Int64: UUID] = [:]
        let categories = backup.categories.sorted { $0.order < $1.order }.map { item -> FavouriteCategory in
            let category = FavouriteCategory(title: item.name)
            categoryMap[item.order] = category.id
            return category
        }

        // Find each title on the app's sites; the site's own page confirms the match.
        var unmatchedSources = Set<String>()
        var matched: [(TachiyomiBackup.MangaItem, Manga, [Chapter])] = []
        let wanted = backup.manga.filter { $0.favorite || !$0.history.isEmpty }
        let categoryNames = Dictionary(backup.categories.map { ($0.order, $0.name) }, uniquingKeysWith: { first, _ in first })
        var leftOut: [LeftOutTitle] = []
        func leaveOut(_ item: TachiyomiBackup.MangaItem, site: String) {
            summary.unmatchedTitles += 1
            guard item.favorite, !item.title.isEmpty else { return }
            let read = item.chapters.filter { $0.read && $0.chapterNumber.isFinite }.map(\.chapterNumber).max() ?? 0
            leftOut.append(LeftOutTitle(id: "\(item.source) \(item.url)", title: item.title, site: site, coverURL: item.thumbnailURL.flatMap { URL(string: $0) },
                                        read: Int(min(max(read, 0), 100_000)), categories: item.categories.compactMap { categoryNames[$0] },
                                        note: item.notes, links: TachiyomiBackup.links(item.tracking)))
        }
        var jobs: [(item: TachiyomiBackup.MangaItem, sourceID: String, repository: MangaRepository)] = []
        for item in wanted {
            let sourceName = backup.sources[item.source] ?? String(item.source)
            guard let sourceID = TachiyomiBackup.sourceID(forName: sourceName, url: item.url, among: sources),
                  let repository = registry.repository(for: sourceID) else {
                unmatchedSources.insert(sourceName)
                leaveOut(item, site: sourceName)
                continue
            }
            jobs.append((item, sourceID, repository))
        }
        let batchSize = 4
        for start in stride(from: 0, to: jobs.count, by: batchSize) {
            let batch = Array(jobs[start..<min(start + batchSize, jobs.count)])
            status = "Finding titles \(start + 1)–\(start + batch.count) of \(jobs.count)…"
            var found: [Int: MangaDetails] = [:]
            await withTaskGroup(of: (Int, MangaDetails?).self) { group in
                for (index, job) in batch.enumerated() {
                    let ids = TachiyomiBackup.candidateIDs(url: job.item.url, repository: job.repository)
                    let repository = job.repository
                    group.addTask {
                        for id in ids {
                            if let details = try? await repository.mangaDetails(id: id) { return (index, details) }
                        }
                        return (index, nil)
                    }
                }
                for await (index, details) in group { found[index] = details }
            }
            for (index, job) in batch.enumerated() {
                guard let details = found[index] else {
                    leaveOut(job.item, site: job.repository.source.name)
                    continue
                }
                var manga = details.manga
                manga.sourceID = job.sourceID
                matched.append((job.item, manga, details.chapters))
                summary.sourceIDs.insert(job.sourceID)
            }
        }
        summary.unmatchedSources = unmatchedSources.sorted()

        // Library.
        let entries = matched.filter { $0.0.favorite }.map { item, manga, chapters in
            FavouriteEntry(
                manga: manga,
                categoryIDs: Set(item.categories.compactMap { categoryMap[$0] }),
                addedAt: item.dateAdded > 0 ? Date(timeIntervalSince1970: Double(item.dateAdded) / 1000) : Date(),
                knownChapterIDs: chapters.map(\.id), newChapterCount: 0, lastCheckedAt: Date()
            )
        }
        let merged = library.mergeBackup(categories: categories, entries: entries)
        summary.favourites = merged.entries
        summary.categories = merged.categories
        _ = registry.enable(Array(summary.sourceIDs))
        LeftOutTitles.shared.set(leftOut, library: library.entries)
        summary.leftOut = LeftOutTitles.shared.titles.count

        // Read chapters and the last chapter opened.
        var progressItems: [ReadingProgress] = []
        var readChapters: [String: Set<String>] = [:]
        var marked: [PageBookmark] = []
        for (item, manga, chapters) in matched {
            let finder = TachiyomiBackup.ChapterFinder(chapters)
            let read = Set(item.chapters.filter(\.read).compactMap { finder.match($0)?.id })
            if !read.isEmpty { readChapters[manga.key, default: []].formUnion(read) }
            // Whole chapters are bookmarked there, and pages here.
            marked += item.chapters.filter(\.bookmark).compactMap { finder.match($0) }
                .map { PageBookmark(manga: manga, chapter: $0, pageIndex: 0, createdAt: Date(), imageURL: nil) }
            TachiyomiBackup.addExtras(note: item.notes, links: TachiyomiBackup.links(item.tracking), to: manga.key)
            guard let last = item.history.max(by: { $0.lastRead < $1.lastRead }) else { continue }
            let chapterItem = item.chapters.first { $0.url == last.url } ?? TachiyomiBackup.ChapterItem(url: last.url)
            if let chapter = finder.match(chapterItem) {
                progressItems.append(ReadingProgress(
                    manga: manga, chapter: chapter, pageIndex: chapterItem.read ? 0 : Int(min(max(0, chapterItem.lastPageRead), 100_000)),
                    // One page, already seen: "Continue" then goes to the chapter after a finished one.
                    pageCount: chapterItem.read ? 1 : 0,
                    updatedAt: Date(timeIntervalSince1970: Double(last.lastRead) / 1000)
                ))
            }
        }
        summary.bookmarks = marked.isEmpty ? 0 : bookmarks.mergeBackup(marked)
        summary.history = progress.mergeBackup(progress: progressItems, readChapters: readChapters)
        return summary
    }
}

struct TachiyomiRestoreSummary: Equatable {
    var favourites = 0
    var categories = 0
    var history = 0
    var bookmarks = 0
    var unmatchedTitles = 0
    /// Those that can be looked for on other sites.
    var leftOut = 0
    var unmatchedSources: [String] = []
    var sourceIDs = Set<String>()

    var message: String {
        var parts: [String] = []
        if favourites > 0 { parts.append("\(favourites) in library") }
        if categories > 0 { parts.append("\(categories) categories") }
        if history > 0 { parts.append("\(history) reading positions") }
        if bookmarks > 0 { parts.append(counted(bookmarks, "bookmark")) }
        var text = parts.isEmpty ? "Nothing new was added from the Tachiyomi/Mihon backup." : "Restored from Tachiyomi/Mihon: " + parts.joined(separator: ", ") + "."
        if unmatchedTitles > 0 {
            text += " Left out \(counted(unmatchedTitles, "title")) whose site isn't in this app or couldn't be reached"
            if !unmatchedSources.isEmpty { text += " (" + unmatchedSources.prefix(8).joined(separator: ", ") + (unmatchedSources.count > 8 ? ", …" : "") + ")" }
            text += "."
            if leftOut > 0 { text += " To look for them on your sites, tap \u{201C}Titles left out of your backup\u{201D}." }
        }
        return text
    }
}
