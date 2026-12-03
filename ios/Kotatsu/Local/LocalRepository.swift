import Foundation
import UniformTypeIdentifiers

/// Comic archives on the phone (CBZ/ZIP), like Android's local manga. Files live in
/// Documents/Local, so they can also be added or removed in the Files app.
struct LocalRepository: MangaRepository {
    static let source = MangaSource(
        id: "LOCAL", name: "On this iPhone", language: "multi",
        coverage: "CBZ and ZIP files you imported", family: "Local"
    )
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic", "bmp"]
    static let archiveExtensions: Set<String> = ["cbz", "zip"]
    static let cbzType = UTType(filenameExtension: "cbz", conformingTo: .zip) ?? .zip

    var source: MangaSource { Self.source }
    var sortOrders: [MangaSortOrder] { [.alphabetical, .newest] }

    static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Local", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("LocalPages", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Import

    /// Copies an archive into the app. Returns the manga for it.
    @discardableResult
    static func importFile(at url: URL) throws -> Manga {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard archiveExtensions.contains(url.pathExtension.lowercased()) else {
            throw RepositoryError.unavailable("Only CBZ and ZIP files can be opened.")
        }
        // Check it is a readable archive with pictures before copying.
        let reader = try ZipReader(url: url)
        guard reader.entries.contains(where: { isImage($0.name) }) else {
            throw RepositoryError.unavailable("This archive has no pictures in it.")
        }
        var target = directory.appendingPathComponent(url.lastPathComponent)
        if target.standardizedFileURL != url.standardizedFileURL {
            var counter = 2
            let stem = url.deletingPathExtension().lastPathComponent
            while FileManager.default.fileExists(atPath: target.path) {
                target = directory.appendingPathComponent("\(stem) \(counter).\(url.pathExtension)")
                counter += 1
            }
            try FileManager.default.copyItem(at: url, to: target)
        }
        return makeManga(fileName: target.lastPathComponent)
    }

    static func delete(fileName: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
        try? FileManager.default.removeItem(at: cacheDirectory.appendingPathComponent(AppPaths.safeName(fileName)))
    }

    // MARK: Repository

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        guard page == 0 else { return [] }
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: keys)) ?? []
        var items = files.filter { Self.archiveExtensions.contains($0.pathExtension.lowercased()) }
        if !query.isEmpty {
            items = items.filter { $0.deletingPathExtension().lastPathComponent.localizedCaseInsensitiveContains(query) }
        }
        if order == .newest {
            func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
            items.sort { date($0) > date($1) }
        } else {
            items.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        return items.map { Self.makeManga(fileName: $0.lastPathComponent, withCover: true) }
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let url = Self.directory.appendingPathComponent(id)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw RepositoryError.unavailable("This file was removed from the phone.")
        }
        let reader = try ZipReader(url: url)
        var manga = Self.makeManga(fileName: id, withCover: true)
        if let info = reader.entries.first(where: { ($0.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }),
           let data = try? reader.contents(of: info), let xml = String(data: data, encoding: .utf8) {
            manga = Self.applyComicInfo(xml, to: manga)
        }
        let chapters = Self.chapterFolders(reader.entries.map(\.name)).map { folder in
            Chapter(
                id: "\(id)|\(folder)",
                title: folder.isEmpty ? "All pages" : (folder.trimmingCharacters(in: CharacterSet(charactersIn: "/")) as NSString).lastPathComponent,
                chapterNumber: folder.isEmpty ? nil : SiteClient.chapterNumber(folder)
            )
        }
        return MangaDetails(manga: manga, chapters: chapters)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        guard let separator = chapterID.firstIndex(of: "|") else { throw RepositoryError.invalidResponse }
        let fileName = String(chapterID[..<separator])
        let folder = String(chapterID[chapterID.index(after: separator)...])
        let reader = try ZipReader(url: Self.directory.appendingPathComponent(fileName))
        let images = Self.pages(in: reader.entries, folder: folder)
        let outDirectory = Self.cacheDirectory
            .appendingPathComponent(AppPaths.safeName(fileName), isDirectory: true)
            .appendingPathComponent(AppPaths.safeName(folder.isEmpty ? "_root" : folder), isDirectory: true)
        try FileManager.default.createDirectory(at: outDirectory, withIntermediateDirectories: true)
        return try images.enumerated().map { index, entry in
            let ext = (entry.name as NSString).pathExtension.lowercased()
            let file = outDirectory.appendingPathComponent(String(format: "%04d.%@", index, ext))
            if !FileManager.default.fileExists(atPath: file.path) {
                try reader.contents(of: entry).write(to: file, options: .atomic)
            }
            return Page(index: index, url: file)
        }
    }

    // MARK: Helpers

    static func isImage(_ name: String) -> Bool {
        let last = (name as NSString).lastPathComponent
        guard !last.hasPrefix("."), !name.contains("__MACOSX") else { return false }
        return imageExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Folders that hold pictures become chapters; an archive with pictures in one place is one chapter.
    static func chapterFolders(_ names: [String]) -> [String] {
        let folders = Set(names.filter(isImage).map { name -> String in
            let parent = (name as NSString).deletingLastPathComponent
            return parent.isEmpty ? "" : parent + "/"
        })
        if folders.count <= 1 { return [folders.first ?? ""] }
        return folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func pages(in entries: [ZipEntry], folder: String) -> [ZipEntry] {
        entries
            .filter { isImage($0.name) }
            .filter { entry in
                let parent = (entry.name as NSString).deletingLastPathComponent
                let normalized = parent.isEmpty ? "" : parent + "/"
                return folder.isEmpty ? true : normalized == folder
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func makeManga(fileName: String, withCover: Bool = false) -> Manga {
        let title = (fileName as NSString).deletingPathExtension
        return Manga(
            id: fileName,
            sourceID: source.id,
            title: title,
            coverURL: withCover ? coverURL(for: fileName) : nil,
            contentRating: .safe
        )
    }

    /// Saves the first picture as the cover, once.
    static func coverURL(for fileName: String) -> URL? {
        let folder = cacheDirectory.appendingPathComponent(AppPaths.safeName(fileName), isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let existing = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first(where: { $0.deletingPathExtension().lastPathComponent == "cover" }) {
            return existing
        }
        guard let reader = try? ZipReader(url: directory.appendingPathComponent(fileName)),
              let first = reader.entries.filter({ isImage($0.name) }).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }).first,
              let data = try? reader.contents(of: first) else { return nil }
        let file = folder.appendingPathComponent("cover." + (first.name as NSString).pathExtension.lowercased())
        try? data.write(to: file, options: .atomic)
        return file
    }

    /// Reads title, summary, writer and genres from a ComicInfo.xml.
    static func applyComicInfo(_ xml: String, to manga: Manga) -> Manga {
        func value(_ tag: String) -> String? {
            guard let open = xml.range(of: "<\(tag)>"), let close = xml.range(of: "</\(tag)>", range: open.upperBound..<xml.endIndex) else { return nil }
            let text = String(xml[open.upperBound..<close.lowerBound])
                .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        let title = value("Series") ?? value("Title") ?? manga.title
        let list = { (text: String?) in (text ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        return Manga(
            id: manga.id, sourceID: manga.sourceID, title: title,
            description: value("Summary") ?? manga.description,
            coverURL: manga.coverURL, contentRating: manga.contentRating,
            tags: list(value("Genre")), authors: list(value("Writer"))
        )
    }
}

enum LocalImport {
    /// Imports picked files and returns a message for the user.
    static func handle(_ result: Result<[URL], Error>) -> String {
        switch result {
        case let .failure(error):
            return error.userMessage
        case let .success(urls):
            var imported: [String] = []
            var failures: [String] = []
            for url in urls {
                do {
                    imported.append(try LocalRepository.importFile(at: url).title)
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.userMessage)")
                }
            }
            var text = imported.isEmpty ? "" : "Added \(imported.joined(separator: ", ")). Find it under Explore › On this iPhone."
            if !failures.isEmpty { text += (text.isEmpty ? "" : "\n") + failures.joined(separator: "\n") }
            return text.isEmpty ? "Nothing was imported." : text
        }
    }
}
