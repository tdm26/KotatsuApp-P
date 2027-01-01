import CryptoKit
import Foundation

/// Keeps the last chapter list of each opened title, so its page opens at once and also without a connection.
/// The page is still refreshed from the site every time. The files are in Caches: iOS may remove them when space runs out.
actor DetailsCache {
    static let shared = DetailsCache()

    struct Saved: Sendable {
        let details: MangaDetails
        let date: Date
    }

    private struct Record: Codable {
        let manga: Manga
        let chapters: [Chapter]
        /// Missing in files from before it was kept.
        var locked: [String]?
    }

    private let directory: URL
    private let limit: Int
    private var pruned = false

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Details", isDirectory: true),
         limit: Int = 500) {
        self.directory = directory
        self.limit = limit
    }

    /// The saved page, unless the content setting hides the title now.
    func load(key: String, policy: ContentPolicy = ContentFilterMode.current().policy) -> Saved? {
        let url = file(key)
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder.kotatsu.decode(Record.self, from: data),
              policy.allows(record.manga.contentRating) else { return nil }
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        return Saved(details: MangaDetails(manga: record.manga, chapters: record.chapters, locked: record.locked ?? []), date: date)
    }

    func save(_ details: MangaDetails, key: String) {
        guard !details.chapters.isEmpty, details.manga.sourceID != LocalRepository.source.id,
              let data = try? JSONEncoder.kotatsu.encode(Record(manga: details.manga, chapters: details.chapters, locked: details.locked)) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(key), options: .atomic)
        if !pruned {
            pruned = true
            prune()
        }
    }

    func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Removes the oldest files over the limit. Runs once per launch.
    func prune() {
        let key = URLResourceKey.contentModificationDateKey
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [key]), files.count > limit else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [key]))?.contentModificationDate ?? .distantPast) }
        for (url, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(limit) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func file(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name + ".json")
    }
}
