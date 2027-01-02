import Foundation

struct ReadingProgress: Codable, Hashable, Identifiable, Sendable {
    let mangaID: String
    let sourceID: String
    let mangaTitle: String
    let mangaCoverURL: URL?
    let contentRating: ContentRating
    let chapterID: String
    let chapterTitle: String
    let chapterNumber: String?
    let volumeNumber: String?
    let publishedAt: Date?
    let pageIndex: Int
    let pageCount: Int
    let updatedAt: Date
    /// How far into the page the screen was (0...1), for webtoon pages taller than the screen.
    var pageOffset: Double?

    var id: String { mangaKey }
    var mangaKey: String { MangaKey.make(sourceID: sourceID, mangaID: mangaID) }

    /// The chapter this was in. A rebuilt site can name its chapters anew; the number then still finds it.
    func place(in chapters: [Chapter]) -> Chapter? {
        chapters.first { $0.id == chapterID } ?? chapterNumber.flatMap { number in
            chapters.first { $0.chapterNumber == number && $0.volumeNumber == volumeNumber } ?? chapters.first { $0.chapterNumber == number }
        }
    }

    var pageText: String { Self.pageText(pageIndex, of: pageCount) }

    static func pageText(_ index: Int, of count: Int) -> String { count > 0 ? "Page \(index + 1)/\(count)" : "Page \(index + 1)" }

    /// 0...1 progress through the current chapter.
    var fraction: Double {
        // Places from other apps come without a page count.
        pageCount < 1 ? 0 : pageCount == 1 ? 1 : Double(pageIndex + 1) / Double(pageCount)
    }

    /// Read to the last page. Positions restored from Android have no page count, so they never count.
    var isChapterFinished: Bool { pageCount > 0 && pageIndex >= pageCount - 1 }

    var manga: Manga {
        Manga(id: mangaID, sourceID: sourceID, title: mangaTitle, coverURL: mangaCoverURL, contentRating: contentRating)
    }

    var chapter: Chapter {
        Chapter(id: chapterID, title: chapterTitle, chapterNumber: chapterNumber, volumeNumber: volumeNumber, publishedAt: publishedAt)
    }

    init(manga: Manga, chapter: Chapter, pageIndex: Int, pageCount: Int, updatedAt: Date) {
        mangaID = manga.id
        sourceID = manga.sourceID
        mangaTitle = manga.title
        mangaCoverURL = manga.coverURL
        contentRating = manga.contentRating
        chapterID = chapter.id
        chapterTitle = chapter.title
        chapterNumber = chapter.chapterNumber
        volumeNumber = chapter.volumeNumber
        publishedAt = chapter.publishedAt
        self.pageIndex = pageIndex
        self.pageCount = pageCount
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case mangaID, sourceID, mangaTitle, mangaCoverURL, contentRating, chapterID, chapterTitle
        case chapterNumber, volumeNumber, publishedAt, pageIndex, pageCount, updatedAt, pageOffset
    }

    // Older iPhone builds stored progress without a source; those were all MangaDex.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mangaID = try c.decode(String.self, forKey: .mangaID)
        sourceID = try c.decodeIfPresent(String.self, forKey: .sourceID) ?? MangaDexRepository.source.id
        mangaTitle = try c.decode(String.self, forKey: .mangaTitle)
        mangaCoverURL = try c.decodeIfPresent(URL.self, forKey: .mangaCoverURL)
        contentRating = try c.decodeIfPresent(ContentRating.self, forKey: .contentRating) ?? .unknown
        chapterID = try c.decode(String.self, forKey: .chapterID)
        chapterTitle = try c.decode(String.self, forKey: .chapterTitle)
        chapterNumber = try c.decodeIfPresent(String.self, forKey: .chapterNumber)
        volumeNumber = try c.decodeIfPresent(String.self, forKey: .volumeNumber)
        publishedAt = try c.decodeIfPresent(Date.self, forKey: .publishedAt)
        pageIndex = try c.decode(Int.self, forKey: .pageIndex)
        pageCount = try c.decode(Int.self, forKey: .pageCount)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        pageOffset = try c.decodeIfPresent(Double.self, forKey: .pageOffset)
    }
}

/// The page in a chapter that was left before its end, when another chapter of the title was opened after it.
struct LeftPlace: Codable, Equatable, Sendable {
    var pageIndex: Int
    var pageCount: Int
    var pageOffset: Double?
    var date: Date
}

extension LeftPlace {
    init(_ progress: ReadingProgress) {
        self.init(pageIndex: progress.pageIndex, pageCount: progress.pageCount, pageOffset: progress.pageOffset, date: progress.updatedAt)
    }
}

/// Reading history: the latest position per manga plus which chapters were finished.
@MainActor
final class ReadingProgressStore: ObservableObject {
    static let shared = ReadingProgressStore(folder: AppPaths.dataDirectory, savers: (BackgroundSaver(label: "history"), BackgroundSaver(label: "read-marks")))

    private(set) var entries: [ReadingProgress] {
        willSet {
            guard !isQuiet else { return }
            hasQuietChanges = false
            objectWillChange.send()
        }
        didSet { places = nil }
    }
    /// A page turn inside a chapter would redraw the library, History and Explore behind the reader every time.
    /// They hear about it when the reader closes.
    private var isQuiet = false
    private var hasQuietChanges = false
    @Published private(set) var readChapters: [String: Set<String>]
    /// Android's incognito mode: nothing is written to history while it is on.
    @Published var incognito: Bool {
        didSet { defaults.set(incognito, forKey: key + ".incognito") }
    }
    /// Titles that are always read as if incognito mode were on.
    @Published private(set) var privateTitles: Set<String> {
        didSet { defaults.set(privateTitles.sorted(), forKey: key + ".private") }
    }

    /// Sites where every title is read that way.
    @Published private(set) var privateSites: Set<String> {
        didSet { defaults.set(privateSites.sorted(), forKey: key + ".private-sites") }
    }

    /// When chapters were marked unread, by title. Another device that still has them as read learns it from this.
    private(set) var unreadMarks: [String: [String: Date]]

    /// By title and chapter. The title's newest place is in `entries`.
    private(set) var leftPlaces: [String: [String: LeftPlace]] {
        didSet { if leftPlaces != oldValue { write(leftPlaces, key: key + ".left", saver: nil) } }
    }
    private static let mostLeftPlaces = 30

    /// Called when chapters are marked read or unread here, but not for marks that come from a backup, sync or a server.
    var marksChanged: ((_ mangaKey: String, _ chapterIDs: [String], _ read: Bool) -> Void)?

    private let defaults: UserDefaults
    private let key: String
    /// Where history is kept. Older builds had it among the settings, which iOS loads and writes as a whole:
    /// with a long history every page turn wrote all of it again.
    private let folder: URL?
    private let savers: (places: BackgroundSaver, marks: BackgroundSaver)?
    /// Where each title is in `entries`. Made when it's needed; lists ask for every title they show.
    private var places: [String: Int]?

    /// Without `savers` everything is written at once, and without a `folder` among the settings (tests).
    init(defaults: UserDefaults = .standard, key: String = "kotatsu.reading-progress.v1", folder: URL? = nil, savers: (places: BackgroundSaver, marks: BackgroundSaver)? = nil) {
        self.savers = savers
        self.defaults = defaults
        self.key = key
        self.folder = folder
        if let folder {
            for name in [key, key + ".read", key + ".unread-marks", key + ".left"] { ReadingProgressStore.moveToFile(name, in: folder, defaults: defaults) }
        }
        func load<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
            guard let folder else { return defaults.data(forKey: name).flatMap { try? JSONDecoder().decode(type, from: $0) } }
            let file = ReadingProgressStore.file(name, in: folder)
            guard let data = try? Data(contentsOf: file) else { return nil }
            let value = try? JSONDecoder().decode(type, from: data)
            if value == nil { AppPaths.keepDamaged(file) }
            return value
        }
        entries = (load([ReadingProgress].self, key) ?? []).sorted { $0.updatedAt > $1.updatedAt }
        readChapters = load([String: Set<String>].self, key + ".read") ?? [:]
        // Every device has synced after half a year.
        let oldest = Date().addingTimeInterval(-180 * 86_400)
        unreadMarks = (load([String: [String: Date]].self, key + ".unread-marks") ?? [:])
            .mapValues { $0.filter { $0.value > oldest } }.filter { !$0.value.isEmpty }
        leftPlaces = load([String: [String: LeftPlace]].self, key + ".left") ?? [:]
        incognito = defaults.bool(forKey: key + ".incognito")
        privateTitles = Set(defaults.stringArray(forKey: key + ".private") ?? [])
        privateSites = Set(defaults.stringArray(forKey: key + ".private-sites") ?? [])
    }

    /// Whether nothing about reading this title is saved.
    func isPrivate(_ mangaKey: String) -> Bool {
        incognito || privateTitles.contains(mangaKey) || isOnPrivateSite(mangaKey)
    }

    func isOnPrivateSite(_ mangaKey: String) -> Bool {
        privateSites.contains { mangaKey.hasPrefix(MangaKey.make(sourceID: $0, mangaID: "")) }
    }

    func setPrivate(_ isOn: Bool, sourceID: String) {
        if isOn { privateSites.insert(sourceID) } else { privateSites.remove(sourceID) }
    }

    /// What was saved before stays; only what is read from now on is left out.
    func setPrivate(_ isOn: Bool, mangaKey: String) {
        if isOn { privateTitles.insert(mangaKey) } else { privateTitles.remove(mangaKey) }
    }

    func progress(for mangaKey: String) -> ReadingProgress? {
        let index: [String: Int]
        if let places {
            index = places
        } else {
            index = Dictionary(entries.enumerated().map { ($0.element.mangaKey, $0.offset) }, uniquingKeysWith: { first, _ in first })
            places = index
        }
        return index[mangaKey].map { entries[$0] }
    }

    func isRead(chapterID: String, mangaKey: String) -> Bool {
        readChapters[mangaKey]?.contains(chapterID) ?? false
    }

    func save(manga: Manga, chapter: Chapter, pageIndex: Int, pageCount: Int, now: Date = Date()) {
        guard !isPrivate(manga.key) else { return }
        let safePageCount = max(0, pageCount)
        let safePageIndex = safePageCount == 0 ? 0 : min(max(0, pageIndex), safePageCount - 1)
        let progress = ReadingProgress(manga: manga, chapter: chapter, pageIndex: safePageIndex, pageCount: safePageCount, updatedAt: now)
        let isLastPage = safePageCount > 0 && safePageIndex == safePageCount - 1
        if let first = entries.first, first.mangaKey == manga.key, first.chapterID == chapter.id, first.pageCount == safePageCount, !isLastPage {
            isQuiet = true
            entries[0] = progress
            isQuiet = false
            hasQuietChanges = true
            persist()
            return
        }
        keepPlaceLeft(for: chapter.id, mangaKey: manga.key, isFinished: isLastPage)
        var changed = entries
        changed.removeAll { $0.mangaKey == manga.key }
        changed.insert(progress, at: 0)
        entries = changed
        if isLastPage {
            let isNew = readChapters[manga.key, default: []].insert(chapter.id).inserted
            persistRead()
            if isNew { marksChanged?(manga.key, [chapter.id], true) }
        }
        persist()
    }

    /// Called before the title's place moves to `chapterID`.
    private func keepPlaceLeft(for chapterID: String, mangaKey: String, isFinished: Bool) {
        var places = leftPlaces[mangaKey] ?? [:]
        places[chapterID] = nil
        if let old = progress(for: mangaKey), old.chapterID != chapterID, old.pageIndex > 0, !old.isChapterFinished,
           !isRead(chapterID: old.chapterID, mangaKey: mangaKey) {
            places[old.chapterID] = LeftPlace(old)
            if places.count > Self.mostLeftPlaces, let oldest = places.min(by: { $0.value.date < $1.value.date })?.key { places[oldest] = nil }
        }
        leftPlaces[mangaKey] = places.isEmpty ? nil : places
    }

    private func forgetPlacesLeft(in chapterIDs: [String], mangaKey: String) {
        guard var places = leftPlaces[mangaKey] else { return }
        for id in chapterIDs { places[id] = nil }
        leftPlaces[mangaKey] = places.isEmpty ? nil : places
    }

    /// After chapters were marked by mistake.
    func putBack(left: [String: [String: LeftPlace]]) {
        leftPlaces.merge(left) { $1 }
    }

    /// The page a chapter was left at, unless it's where the title's place is now.
    func leftPlace(chapterID: String, mangaKey: String) -> LeftPlace? {
        isRead(chapterID: chapterID, mangaKey: mangaKey) ? nil : leftPlaces[mangaKey]?[chapterID]
    }

    /// "Page 5/20" for a chapter that was started but not finished.
    func startedText(chapterID: String, mangaKey: String) -> String? {
        guard !isRead(chapterID: chapterID, mangaKey: mangaKey) else { return nil }
        if let now = progress(for: mangaKey), now.chapterID == chapterID { return now.isChapterFinished ? nil : now.pageText }
        return leftPlace(chapterID: chapterID, mangaKey: mangaKey).map { ReadingProgress.pageText($0.pageIndex, of: $0.pageCount) }
    }

    /// Lets the screens that show history draw the pages turned since the last time.
    func announceQuietChanges() {
        guard hasQuietChanges else { return }
        hasQuietChanges = false
        objectWillChange.send()
    }

    /// Remembers the place inside the page that is saved as the current position. Any other page is ignored.
    func setPageOffset(_ offset: Double?, mangaKey: String, chapterID: String, pageIndex: Int) {
        guard !isPrivate(mangaKey), let index = entries.firstIndex(where: { $0.mangaKey == mangaKey }),
              entries[index].chapterID == chapterID, entries[index].pageIndex == pageIndex,
              entries[index].pageOffset != offset else { return }
        entries[index].pageOffset = offset
        persist()
    }

    func setRead(_ read: Bool, chapterIDs: [String], mangaKey: String) {
        var set = readChapters[mangaKey, default: []]
        let changed = chapterIDs.filter { set.contains($0) != read }
        if read { set.formUnion(chapterIDs) } else { set.subtract(chapterIDs) }
        if !read, !changed.isEmpty {
            // Whole seconds, because that's what sync files keep.
            let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            for id in changed { unreadMarks[mangaKey, default: [:]][id] = now }
            persistUnread()
        }
        forgetPlacesLeft(in: chapterIDs, mangaKey: mangaKey)
        readChapters[mangaKey] = set
        persistRead()
        if !changed.isEmpty, !isPrivate(mangaKey) { marksChanged?(mangaKey, changed, read) }
    }

    /// Marks chapters that were read somewhere else, such as on the reader's own server.
    func addReadElsewhere(_ chapterIDs: [String], mangaKey: String) {
        guard !Set(chapterIDs).isSubset(of: readChapters[mangaKey] ?? []) else { return }
        forgetPlacesLeft(in: chapterIDs, mangaKey: mangaKey)
        readChapters[mangaKey, default: []].formUnion(chapterIDs)
        persistRead()
    }

    /// Takes over what was read on the reader's own server with another app or device.
    func takeOver(_ reading: ServerReading, manga: Manga, chapters: [Chapter]) {
        if !isPrivate(manga.key),
           let place = reading.newerPlace(than: progress(for: manga.key), read: readChapters[manga.key] ?? []),
           let chapter = chapters.first(where: { $0.id == place.chapterID }) {
            mergeBackup(progress: [ReadingProgress(manga: manga, chapter: chapter, pageIndex: place.pageIndex, pageCount: place.pageCount, updatedAt: place.date)], readChapters: [:])
        }
        addReadElsewhere(reading.finished, mangaKey: manga.key)
    }

    /// Adds history from a backup, keeping whichever position is newer for each title.
    /// Returns how many titles were added or moved forward.
    /// `unread` is only given by sync. A backup that is restored by hand brings back everything in it.
    @discardableResult
    func mergeBackup(progress incoming: [ReadingProgress], readChapters incomingRead: [String: Set<String>],
                     unread incomingUnread: [String: [String: Date]]? = nil, left incomingLeft: [String: [String: LeftPlace]] = [:]) -> Int {
        var changed = 0
        var left = incomingLeft
        /// The older of two places of a title is one that was left, when it's in another chapter.
        func keep(_ older: ReadingProgress, newer: ReadingProgress) {
            guard older.chapterID != newer.chapterID, older.pageIndex > 0, older.pageCount > 0, !older.isChapterFinished,
                  older.updatedAt > left[older.mangaKey]?[older.chapterID]?.date ?? .distantPast else { return }
            left[older.mangaKey, default: [:]][older.chapterID] = LeftPlace(older)
        }
        for item in incoming {
            if let index = entries.firstIndex(where: { $0.mangaKey == item.mangaKey }) {
                guard item.updatedAt > entries[index].updatedAt else {
                    keep(item, newer: entries[index])
                    continue
                }
                keep(entries[index], newer: item)
                entries[index] = item
            } else {
                entries.append(item)
            }
            changed += 1
        }
        entries.sort { $0.updatedAt > $1.updatedAt }
        for (key, marks) in incomingUnread ?? [:] {
            for (id, date) in marks where date > unreadMarks[key]?[id] ?? .distantPast {
                unreadMarks[key, default: [:]][id] = date
                readChapters[key]?.remove(id)
            }
        }
        if incomingUnread?.isEmpty == false { persistUnread() }
        for (key, chapters) in incomingRead where !chapters.isEmpty {
            var chapters = chapters
            if let incomingUnread, let mine = unreadMarks[key] {
                // The other device only counts for a chapter once it knows that it was marked unread here.
                chapters = chapters.filter { id in mine[id].map { $0 <= incomingUnread[key]?[id] ?? .distantPast } ?? true }
            }
            readChapters[key, default: []].formUnion(chapters)
        }
        mergeLeft(left, isSync: incomingUnread != nil)
        persist()
        persistRead()
        return changed
    }

    private func mergeLeft(_ incoming: [String: [String: LeftPlace]], isSync: Bool) {
        var all = leftPlaces
        for key in Set(incoming.keys).union(all.keys) {
            // Titles that aren't in history anymore have no places either.
            guard let now = progress(for: key) else { continue }
            var places = (all[key] ?? [:]).merging(incoming[key] ?? [:]) { $1.date > $0.date ? $1 : $0 }
            places = places.filter { id, place in
                if id == now.chapterID || isRead(chapterID: id, mangaKey: key) { return false }
                // Marked as unread since: it starts over.
                if isSync, let mark = unreadMarks[key]?[id], place.date <= mark { return false }
                return true
            }
            if places.count > Self.mostLeftPlaces {
                places = Dictionary(uniqueKeysWithValues: places.sorted { $0.value.date > $1.value.date }.prefix(Self.mostLeftPlaces).map { ($0.key, $0.value) })
            }
            all[key] = places.isEmpty ? nil : places
        }
        leftPlaces = all
    }

    func remove(mangaKey: String) {
        entries.removeAll { $0.mangaKey == mangaKey }
        leftPlaces[mangaKey] = nil
        persist()
    }

    /// Puts a removed title back, unless it was read again since.
    func restore(_ progress: ReadingProgress) {
        guard self.progress(for: progress.mangaKey) == nil else { return }
        entries.append(progress)
        entries.sort { $0.updatedAt > $1.updatedAt }
        persist()
    }

    /// Removes several titles' places and read marks at once (sync).
    func remove(history: Set<String>, readMarks: Set<String>) {
        entries.removeAll { history.contains($0.mangaKey) }
        leftPlaces = leftPlaces.filter { !history.contains($0.key) }
        for key in readMarks { readChapters[key] = nil }
        persist()
        persistRead()
    }

    func clearAll() {
        entries = []
        readChapters = [:]
        leftPlaces = [:]
        persist()
        persistRead()
    }

    private func persist() {
        write(entries, key: key, saver: savers?.places)
    }

    private func persistRead() {
        write(readChapters, key: key + ".read", saver: savers?.marks)
    }

    private func persistUnread() {
        write(unreadMarks, key: key + ".unread-marks", saver: nil)
    }

    private static func file(_ name: String, in folder: URL) -> URL { folder.appendingPathComponent(name + ".json") }

    /// The copy among the settings is only taken away once the file can be read back.
    private static func moveToFile(_ name: String, in folder: URL, defaults: UserDefaults) {
        guard let data = defaults.data(forKey: name) else { return }
        let file = Self.file(name, in: folder)
        if !FileManager.default.fileExists(atPath: file.path) {
            guard (try? data.write(to: file, options: .atomic)) != nil, (try? Data(contentsOf: file)) == data else { return }
        }
        defaults.removeObject(forKey: name)
    }

    private func write<Value: Encodable>(_ value: Value, key: String, saver: BackgroundSaver?) {
        let defaults = defaults, file = folder.map { Self.file(key, in: $0) }
        let work = {
            guard let data = try? JSONEncoder().encode(value) else { return }
            if let file { try? data.write(to: file, options: .atomic) } else { defaults.set(data, forKey: key) }
        }
        if let saver { saver.save(work) } else { work() }
    }
}
