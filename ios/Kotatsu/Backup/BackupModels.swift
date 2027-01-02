import Foundation

/// The Android app's ids: `MangaParser.generateUid(url)` hashes the source name and then the url
/// with Java's 31-multiplier string hash, on 64-bit integers that wrap.
enum AndroidUID {
    static let seed: Int64 = 1_125_899_906_842_597

    static func generate(source: String, url: String) -> Int64 {
        var hash = seed
        for unit in source.utf16 { hash = 31 &* hash &+ Int64(unit) }
        for unit in url.utf16 { hash = 31 &* hash &+ Int64(unit) }
        return hash
    }

    /// Sites that number their titles and chapters are hashed by that number.
    static func generate(source: String, number: Int64) -> Int64 {
        31 &* generate(source: source, url: "") &+ number
    }

    /// Android's `MangaParserSource` name for an iPhone source id. They are the same except MangaDex.
    static func androidSourceName(_ sourceID: String) -> String {
        sourceID == MangaDexRepository.source.id ? "MANGADEX" : sourceID
    }

    static func iosSourceID(_ androidName: String) -> String {
        androidName == "MANGADEX" ? MangaDexRepository.source.id : androidName
    }
}

/// Decodes what it can: one broken item in an Android backup must not stop the whole restore.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// JSON shapes of the Android backup (`org.koitharu.kotatsu.backups.data.model`).
/// Keys are converted to and from snake_case, so `mangaId` is `manga_id` in the file.
enum AndroidBackup {
    static let appID = "org.koitharu.kotatsu"

    struct Index: Codable {
        var appId: String
        var appVersion: Int
        var createdAt: Int64
    }

    struct Tag: Codable {
        var id: Int64
        var title: String
        var key: String
        var source: String
        var pinned: Bool?
    }

    struct Manga: Codable {
        var id: Int64
        var title: String
        var altTitle: String?
        var url: String
        var publicUrl: String
        var rating: Double?
        var nsfw: Bool?
        var contentRating: String?
        var coverUrl: String
        var largeCoverUrl: String?
        var state: String?
        var author: String?
        var source: String
        var tags: [Tag]?
    }

    struct Category: Codable {
        var categoryId: Int64
        var createdAt: Int64
        var sortKey: Int
        var title: String
        var order: String?
        var track: Bool?
        var showInLib: Bool?
    }

    struct Favourite: Codable {
        var mangaId: Int64
        var categoryId: Int64
        var sortKey: Int?
        var pinned: Bool?
        var createdAt: Int64
        var manga: Manga
    }

    struct History: Codable {
        var mangaId: Int64
        var createdAt: Int64
        var updatedAt: Int64
        var chapterId: Int64
        var page: Int
        var scroll: Double
        var percent: Double?
        var chapters: Int?
        var manga: Manga
    }

    struct Bookmark: Codable {
        var mangaId: Int64
        var pageId: Int64
        var chapterId: Int64
        var page: Int
        var scroll: Double
        var imageUrl: String
        var createdAt: Int64
        var percent: Double
    }

    struct BookmarkGroup: Codable {
        var manga: Manga
        var tags: [Tag]
        var bookmarks: [Bookmark]
    }

    struct Source: Codable {
        var source: String
        var sortKey: Int
        var usedAt: Int64
        var addedIn: Int
        var pinned: Bool?
        var enabled: Bool?
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func decodeArray<T: Decodable>(_ type: T.Type, from data: Data) -> [T] {
        ((try? decoder.decode([Lossy<T>].self, from: data)) ?? []).compactMap(\.value)
    }
}

extension AndroidBackup.Manga {
    init(_ manga: Kotatsu.Manga) {
        let source = AndroidUID.androidSourceName(manga.sourceID)
        let address = AndroidAddresses.android(source: source, mangaID: manga.id)
        id = address.id
        title = manga.title
        url = address.url
        publicUrl = manga.webURL?.absoluteString ?? ""
        rating = -1
        nsfw = manga.contentRating == .erotica || manga.contentRating == .pornographic
        switch manga.contentRating {
        case .safe: contentRating = "SAFE"
        case .suggestive: contentRating = "SUGGESTIVE"
        case .erotica, .pornographic: contentRating = "ADULT"
        case .unknown: contentRating = nil
        }
        coverUrl = manga.coverURL?.absoluteString ?? ""
        state = manga.status.map(Self.androidState)
        author = manga.authors.isEmpty ? nil : manga.authors.joined(separator: ", ")
        self.source = source
        tags = manga.tags.map {
            AndroidBackup.Tag(id: AndroidUID.generate(source: source, url: $0.lowercased()), title: $0, key: $0.lowercased(), source: source, pinned: false)
        }
    }

    /// The iPhone manga this Android entry points at.
    var iosManga: Kotatsu.Manga {
        let rating: ContentRating
        switch contentRating?.uppercased() {
        case "SAFE": rating = .safe
        case "SUGGESTIVE": rating = .suggestive
        case "ADULT": rating = .erotica
        default: rating = (nsfw ?? false) ? .erotica : .safe
        }
        let authors = (author ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Kotatsu.Manga(
            id: AndroidAddresses.mangaID(source: source, url: url, androidID: id, publicURL: publicUrl),
            sourceID: AndroidUID.iosSourceID(source),
            title: title,
            coverURL: URL(string: coverUrl),
            contentRating: rating,
            webURL: URL(string: publicUrl),
            tags: (tags ?? []).map(\.title),
            authors: authors,
            status: state.map(Self.iosState)
        )
    }

    static func androidState(_ status: String) -> String {
        switch status.lowercased() {
        case let s where s.contains("ongoing"): return "ONGOING"
        case let s where s.contains("complete") || s.contains("finished"): return "FINISHED"
        case let s where s.contains("hiatus") || s.contains("paused"): return "PAUSED"
        case let s where s.contains("cancel") || s.contains("dropped") || s.contains("abandon"): return "ABANDONED"
        default: return "UPCOMING"
        }
    }

    static func iosState(_ state: String) -> String {
        switch state.uppercased() {
        case "ONGOING": return "Ongoing"
        case "FINISHED": return "Completed"
        case "PAUSED": return "Hiatus"
        case "ABANDONED": return "Cancelled"
        case "UPCOMING": return "Upcoming"
        default: return state.capitalized
        }
    }
}

/// Everything the iPhone app keeps, stored next to the Android sections so an
/// iPhone-to-iPhone restore loses nothing.
struct IOSBackupState: Codable {
    static let entryName = "ios_state"

    var version = 1
    var categories: [FavouriteCategory]
    var entries: [FavouriteEntry]
    var progress: [ReadingProgress]
    var readChapters: [String: Set<String>]
    var bookmarks: [PageBookmark]
    var enabledSources: [String]
    /// Missing in backups made before notes existed.
    var notes: [String: MangaNote]?
    /// Your own names for titles; missing in older backups.
    var names: [String: MangaNote]?
    /// Your own stars; missing in older backups.
    var ratings: [String: MangaNote]? = nil
    /// Words kept while reading; missing in older backups.
    var words: [String: SavedWord]? = nil
    /// The Read next list; missing in older backups.
    var readNext: [String: ReadNextItem]? = nil
    /// Missing in older backups. Sync leaves them alone: a removed one would come back.
    var savedSearches: [SavedSearch]?
    var hidden: HiddenTitles.Rules?
    /// Only in sync files, see `SyncRemovals`.
    var removed: [String: Date]?
    var revived: [String: Date]?
    /// Only in sync files, see `ReadingProgressStore.unreadMarks`.
    var unread: [String: [String: Date]]? = nil
    /// The page of each chapter that was left halfway; missing in older backups.
    var leftPlaces: [String: [String: LeftPlace]]? = nil
    /// Titles pinned to the top of the library; missing in older backups.
    var pinned: [String: MangaNote]? = nil
    /// Reading time and pages; missing in older backups.
    var stats: [ReadingStatRecord]? = nil
    /// Only in sync files, see `ReadingStatsStore.clearedDay`.
    var statsClearedDay: String? = nil
}

struct RestoreSummary: Equatable {
    var categories = 0
    var favourites = 0
    var history = 0
    var bookmarks = 0
    var sources = 0
    /// History or bookmarks whose chapter could not be found on the site.
    var unmatched = 0
    /// Titles whose site didn't answer or isn't in this app, see `WaitingPlaces`.
    var waiting = 0
    /// Titles whose place was worked out from how many chapters were read.
    var estimated = 0
    var fromAndroid = false

    var message: String {
        var parts: [String] = []
        if favourites > 0 { parts.append("\(favourites) in library") }
        if categories > 0 { parts.append("\(categories) categories") }
        if history > 0 { parts.append("\(history) in history") }
        if bookmarks > 0 { parts.append("\(bookmarks) bookmarks") }
        if sources > 0 { parts.append("\(sources) sites turned on") }
        var text = parts.isEmpty ? "Nothing new was found in this backup." : "Restored " + parts.joined(separator: ", ") + "."
        if unmatched > 0 {
            text += " \(counted(unmatched, "history or bookmark item")) could not be matched to a chapter, because the site changed."
        }
        if estimated > 0 {
            text += " For \(counted(estimated, "title")) the site changed its chapters, so your place was worked out from how much you had read. It can be a few chapters off."
        }
        if waiting > 0 {
            text += " The site of \(counted(waiting, "title")) didn't answer or isn't in this app. Your place there is kept, and comes back when the title loads or when you move it to another site."
        }
        return text
    }
}
