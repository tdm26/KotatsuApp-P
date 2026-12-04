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
            case (104, .bytes(let b)): item.history.append(try parseHistory(b))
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
    static func sourceID(forName name: String, among sources: [MangaSource]) -> String? {
        let wanted = normalizedName(name)
        guard !wanted.isEmpty else { return nil }
        return sources.first { normalizedName($0.name) == wanted }?.id
            ?? sources.first { normalizedName($0.id) == wanted }?.id
    }

    /// Ids to try for a Tachiyomi manga url on one of the app's sites.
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
    static func matchChapter(_ item: ChapterItem, in chapters: [Chapter]) -> Chapter? {
        let urls = Set(BackupManager.candidateURLs(for: item.url))
        if let match = chapters.first(where: { chapter in BackupManager.candidateURLs(for: chapter.id).contains { urls.contains($0) } }) {
            return match
        }
        guard item.chapterNumber > 0 else { return nil }
        return chapters.first { Float($0.chapterNumber ?? "") == item.chapterNumber }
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
            let length = Int(try varint())
            guard length >= 0, offset + length <= bytes.count else { throw ZipError.corrupt("protobuf length") }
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
        for (index, item) in wanted.enumerated() {
            status = "Finding titles \(index + 1) of \(wanted.count)…"
            let sourceName = backup.sources[item.source] ?? String(item.source)
            guard let sourceID = TachiyomiBackup.sourceID(forName: sourceName, among: sources),
                  let repository = registry.repository(for: sourceID) else {
                unmatchedSources.insert(sourceName)
                summary.unmatchedTitles += 1
                continue
            }
            var found: MangaDetails?
            for id in TachiyomiBackup.candidateIDs(url: item.url, sourceID: sourceID) {
                if let details = try? await repository.mangaDetails(id: id) {
                    found = details
                    break
                }
            }
            guard let details = found else {
                summary.unmatchedTitles += 1
                continue
            }
            var manga = details.manga
            manga.sourceID = sourceID
            matched.append((item, manga, details.chapters))
            summary.sourceIDs.insert(sourceID)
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

        // Read chapters and the last chapter opened.
        var progressItems: [ReadingProgress] = []
        var readChapters: [String: Set<String>] = [:]
        for (item, manga, chapters) in matched {
            var read = Set<String>()
            for chapter in item.chapters where chapter.read {
                if let match = TachiyomiBackup.matchChapter(chapter, in: chapters) { read.insert(match.id) }
            }
            if !read.isEmpty { readChapters[manga.key] = read }
            guard let last = item.history.max(by: { $0.lastRead < $1.lastRead }) else { continue }
            let chapterItem = item.chapters.first { $0.url == last.url } ?? TachiyomiBackup.ChapterItem(url: last.url)
            if let chapter = TachiyomiBackup.matchChapter(chapterItem, in: chapters) {
                progressItems.append(ReadingProgress(
                    manga: manga, chapter: chapter, pageIndex: Int(max(0, chapterItem.lastPageRead)), pageCount: 0,
                    updatedAt: Date(timeIntervalSince1970: Double(last.lastRead) / 1000)
                ))
            }
        }
        summary.history = progress.mergeBackup(progress: progressItems, readChapters: readChapters)
        return summary
    }
}

struct TachiyomiRestoreSummary: Equatable {
    var favourites = 0
    var categories = 0
    var history = 0
    var unmatchedTitles = 0
    var unmatchedSources: [String] = []
    var sourceIDs = Set<String>()

    var message: String {
        var parts: [String] = []
        if favourites > 0 { parts.append("\(favourites) in library") }
        if categories > 0 { parts.append("\(categories) categories") }
        if history > 0 { parts.append("\(history) reading positions") }
        var text = parts.isEmpty ? "Nothing new was added from the Tachiyomi/Mihon backup." : "Restored from Tachiyomi/Mihon: " + parts.joined(separator: ", ") + "."
        if unmatchedTitles > 0 {
            text += " \(unmatchedTitles) title(s) were left out because their site isn't in this app or couldn't be reached"
            if !unmatchedSources.isEmpty { text += " (" + unmatchedSources.prefix(8).joined(separator: ", ") + (unmatchedSources.count > 8 ? ", …" : "") + ")" }
            text += ". You can find them on other sites with Find alternatives."
        }
        return text
    }
}
