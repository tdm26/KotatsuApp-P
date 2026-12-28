import Foundation

/// A folder in the Local folder is one title: every comic file in it is a chapter, and so is every folder of pictures.
/// Its id is the folder's name with a "/" at the end, which no file has.
enum LocalSeries {
    static func isSeries(_ id: String) -> Bool { id.hasSuffix("/") }

    static func title(_ id: String) -> String { isSeries(id) ? String(id.dropLast()) : (id as NSString).deletingPathExtension }

    /// The chapters in a folder, by name. "" stands for pictures that lie in the folder itself.
    static func chapterNames(in folder: URL) -> [String] {
        let items = contents(of: folder)
        var names = items.compactMap { item -> String? in
            if item.hasDirectoryPath { return contents(of: item).contains(where: isPicture) ? item.lastPathComponent + "/" : nil }
            return LocalRepository.fileExtensions.contains(item.pathExtension.lowercased()) ? item.lastPathComponent : nil
        }
        names.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        // A cover beside the chapters isn't a chapter.
        if names.isEmpty, items.contains(where: isPicture) { names = [""] }
        return names
    }

    static func chapters(of id: String, in directory: URL) -> [Chapter] {
        chapterNames(in: directory.appendingPathComponent(id, isDirectory: true)).map { name in
            let title = name.isEmpty ? "All pages" : name.hasSuffix("/") ? String(name.dropLast()) : (name as NSString).deletingPathExtension
            return Chapter(id: id + name + "|", title: title, chapterNumber: name.isEmpty ? nil : SiteClient.chapterNumber(title))
        }
    }

    /// The pictures lying in a folder, in reading order.
    static func pictures(in folder: URL) -> [URL] {
        contents(of: folder).filter(isPicture).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// A picture called cover or folder, or else the first page of a chapter that is a folder.
    static func coverPicture(of folder: URL) -> URL? {
        let pictures = self.pictures(in: folder)
        if let own = pictures.first(where: { ["cover", "folder"].contains($0.deletingPathExtension().lastPathComponent.lowercased()) }) { return own }
        guard let first = chapterNames(in: folder).first else { return nil }
        if first.isEmpty { return pictures.first }
        return first.hasSuffix("/") ? self.pictures(in: folder.appendingPathComponent(first, isDirectory: true)).first : nil
    }

    /// The titles in a folder that was picked: the folder itself, or the folders in it when it's a whole collection.
    static func titles(in picked: URL) -> [URL] {
        if contents(of: picked).contains(where: { !$0.hasDirectoryPath && LocalRepository.fileExtensions.contains($0.pathExtension.lowercased()) }) {
            return [picked]
        }
        let below = contents(of: picked).filter { folder in
            folder.hasDirectoryPath && chapterNames(in: folder).contains { !$0.isEmpty }
        }
        if !below.isEmpty { return below }
        return chapterNames(in: picked).isEmpty ? [] : [picked]
    }

    /// Copies the comics in a folder into the app, and leaves everything else in it out. Returns the titles that were added.
    static func importFolder(at picked: URL, to directory: URL = LocalRepository.directory) throws -> [String] {
        let accessing = picked.startAccessingSecurityScopedResource()
        defer { if accessing { picked.stopAccessingSecurityScopedResource() } }
        let titles = self.titles(in: picked)
        guard !titles.isEmpty else { throw RepositoryError.unavailable("There are no CBZ, CBR, ZIP, EPUB or PDF files or pictures in this folder.") }
        let files = FileManager.default
        return try titles.map { folder in
            var target = directory.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
            var counter = 2
            while files.fileExists(atPath: target.path) {
                target = directory.appendingPathComponent("\(folder.lastPathComponent) \(counter)", isDirectory: true)
                counter += 1
            }
            do {
                try files.createDirectory(at: target, withIntermediateDirectories: true)
                let wanted = chapterNames(in: folder).filter { !$0.isEmpty }
                for name in wanted {
                    try files.copyItem(at: folder.appendingPathComponent(name), to: target.appendingPathComponent(name))
                }
                for picture in pictures(in: folder) {
                    try files.copyItem(at: picture, to: target.appendingPathComponent(picture.lastPathComponent))
                }
            } catch {
                // Half a title would look like a whole one.
                try? files.removeItem(at: target)
                throw RepositoryError.unavailable("\(folder.lastPathComponent) couldn't be copied. There may not be enough free space.")
            }
            return target.lastPathComponent
        }
    }

    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
    }

    private static func isPicture(_ url: URL) -> Bool { !url.hasDirectoryPath && LocalRepository.isImage(url.lastPathComponent) }
}
