import Foundation
import PDFKit
import UIKit
import UniformTypeIdentifiers

/// Comic archives, EPUB comics and PDFs on the phone (CBZ/CBR/CB7/ZIP/EPUB/PDF), like Android's local manga. Files live in
/// Documents/Local, so they can also be added or removed in the Files app. A folder there is one title (`LocalSeries`).
struct LocalRepository: MangaRepository {
    static let source = MangaSource(
        id: "LOCAL", name: "On this iPhone", language: "multi",
        coverage: "CBZ, CBR, EPUB and PDF files you imported", family: "Local"
    )
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic", "bmp"]
    /// Many files named CBR are ZIP archives. Real RAR and 7z ones go through `SystemArchive`.
    static let archiveExtensions: Set<String> = ["cbz", "zip", "cbt", "tar", "cbr", "rar", "cb7", "7z", EpubComic.fileExtension]
    static let pdfExtensions: Set<String> = ["pdf"]
    /// Every kind of file the app can open from the phone.
    static let fileExtensions = archiveExtensions.union(pdfExtensions)
    static let importTypes: [UTType] = [cbzType, .zip, .epub, .pdf, cbtType, cbrType, cb7Type]
        + [UTType("public.tar-archive"), UTType(filenameExtension: "rar"), UTType(filenameExtension: "7z")].compactMap { $0 }
    /// PDF pages are drawn at this width in pixels (sharp on any iPhone, still small on disk).
    static let pdfRenderWidth: CGFloat = 1600

    static func isPDF(_ fileName: String) -> Bool { pdfExtensions.contains((fileName as NSString).pathExtension.lowercased()) }
    static let cbzType = UTType(filenameExtension: "cbz", conformingTo: .zip) ?? .zip
    static let cbtType = UTType(filenameExtension: "cbt") ?? .data
    static let cbrType = UTType(filenameExtension: "cbr") ?? .data
    static let cb7Type = UTType(filenameExtension: "cb7") ?? .data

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
        guard fileExtensions.contains(url.pathExtension.lowercased()) else {
            throw RepositoryError.unavailable("Only CBZ, CBR, CB7, CBT, ZIP, EPUB and PDF files can be opened.")
        }
        var source = url
        // A RAR or 7z archive is kept as a CBZ, so it isn't on the phone twice.
        let unpacked = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).cbz")
        defer { try? FileManager.default.removeItem(at: unpacked) }
        if isPDF(url.lastPathComponent) {
            guard let document = PDFDocument(url: url), document.pageCount > 0 else {
                throw RepositoryError.unavailable("This PDF could not be opened.")
            }
            guard !document.isLocked else {
                throw RepositoryError.unavailable("This PDF is password protected.")
            }
        } else if EpubComic.isEpub(url.lastPathComponent) {
            _ = try EpubComic(ZipReader(url: url))
        } else if SystemArchive.isNeeded(for: url) {
            try SystemArchive.convert(url, to: unpacked)
            // One that is in the app's folder already stays as it is.
            if url.deletingLastPathComponent().standardizedFileURL != directory.standardizedFileURL { source = unpacked }
        } else {
            // Check it is a readable archive with pictures before copying.
            let reader = try ZipReader(url: url)
            guard reader.entries.contains(where: { isImage($0.name) }) else {
                throw RepositoryError.unavailable("This archive has no pictures in it.")
            }
        }
        let stem = url.deletingPathExtension().lastPathComponent
        let ending = source == url ? url.pathExtension : "cbz"
        var target = directory.appendingPathComponent("\(stem).\(ending)")
        if target.standardizedFileURL != url.standardizedFileURL {
            var counter = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = directory.appendingPathComponent("\(stem) \(counter).\(ending)")
                counter += 1
            }
            try FileManager.default.copyItem(at: source, to: target)
        }
        return makeManga(fileName: target.lastPathComponent)
    }

    /// Sent after a comic was added or deleted, so lists that show it load again.
    static let didChange = Notification.Name("kotatsu.local.changed")

    static func delete(fileName: String) {
        defer { NotificationCenter.default.post(name: didChange, object: nil) }
        ComicDirection.note(nil, for: makeManga(fileName: fileName).key)
        if LocalSeries.isSeries(fileName) {
            for chapter in LocalSeries.chapters(of: fileName, in: directory) {
                try? FileManager.default.removeItem(at: cacheFolder(for: String(chapter.id.dropLast())))
            }
        }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
        try? FileManager.default.removeItem(at: cacheFolder(for: fileName))
    }

    /// Where the pages and cover of a file are unpacked. Names in folders are long and alike, so those get a checksum too.
    static func cacheFolder(for fileName: String) -> URL {
        var name = AppPaths.safeName(fileName)
        if fileName.contains("/") { name = String(name.prefix(80)) + String(format: "-%08x", CRC32.checksum(Data(fileName.utf8))) }
        return cacheDirectory.appendingPathComponent(name, isDirectory: true)
    }

    private static let freshening = NSLock()

    /// Throws away the unpacked pages and the cover when another file was put there under the same name,
    /// for example in the Files app. They would be the old comic's.
    static func forgetReplaced(_ fileName: String) {
        guard let facts = try? directory.appendingPathComponent(fileName).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        let stamp = Data("\(facts.fileSize ?? 0)-\(Int(facts.contentModificationDate?.timeIntervalSince1970 ?? 0))".utf8)
        let folder = cacheFolder(for: fileName)
        let note = folder.appendingPathComponent("file.stamp")
        freshening.withLock {
            let known = try? Data(contentsOf: note)
            guard known != stamp else { return }
            if known != nil { try? FileManager.default.removeItem(at: folder) }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? stamp.write(to: note, options: .atomic)
        }
    }

    // MARK: Repository

    func listManga(query: String, order: MangaSortOrder, page: Int) async throws -> [Manga] {
        guard page == 0 else { return [] }
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: keys)) ?? []
        var items = files.filter { file in
            file.hasDirectoryPath ? !LocalSeries.chapterNames(in: file).isEmpty : Self.fileExtensions.contains(file.pathExtension.lowercased())
        }
        if !query.isEmpty {
            items = items.filter { LocalSeries.title(Self.id(of: $0)).localizedCaseInsensitiveContains(query) }
        }
        if order == .newest {
            func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
            items.sort { date($0) > date($1) }
        } else {
            items.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        return items.map { Self.makeManga(fileName: Self.id(of: $0), withCover: true) }
    }

    private static func id(of item: URL) -> String { item.lastPathComponent + (item.hasDirectoryPath ? "/" : "") }

    func mangaDetails(id: String) async throws -> MangaDetails {
        let url = Self.directory.appendingPathComponent(id)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw RepositoryError.unavailable("This file was removed from the phone.")
        }
        if LocalSeries.isSeries(id) { return Self.seriesDetails(id: id) }
        Self.forgetReplaced(id)
        if Self.isPDF(id) {
            guard let document = PDFDocument(url: url) else { throw RepositoryError.unavailable("This PDF could not be opened.") }
            var manga = Self.makeManga(fileName: id, withCover: true)
            ComicDirection.note(ComicDirection.inPDF(document), for: manga.key)
            if let title = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String,
               !title.trimmingCharacters(in: .whitespaces).isEmpty {
                manga = Manga(id: manga.id, sourceID: manga.sourceID, title: title, coverURL: manga.coverURL, contentRating: .safe,
                              authors: (document.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String).map { [$0] } ?? [])
            }
            return MangaDetails(manga: manga, chapters: await Self.chapters(of: id, pageCount: document.pageCount, entries: ComicContents.entries(of: document)))
        }
        let reader = try SystemArchive.reader(for: url, fileName: id)
        if EpubComic.isEpub(id) {
            let book = try EpubComic(reader), plain = Self.makeManga(fileName: id, withCover: true)
            ComicDirection.note(book.isRightToLeft ? true : nil, for: plain.key)
            let manga = Manga(id: id, sourceID: plain.sourceID, title: book.title ?? plain.title, description: book.summary,
                              coverURL: plain.coverURL, contentRating: .safe, authors: book.authors)
            return MangaDetails(manga: manga, chapters: await Self.chapters(of: id, pageCount: book.images.count, entries: book.contents))
        }
        var manga = Self.makeManga(fileName: id, withCover: true)
        // Each chapter folder can have one of its own.
        var infos: [String: String] = [:]
        for entry in reader.entries where (entry.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" {
            guard let data = try? reader.contents(of: entry), let xml = String(data: data, encoding: .utf8) else { continue }
            infos[String(entry.name.dropLast("comicinfo.xml".count))] = xml
        }
        if let first = infos.min(by: { ($0.key.count, $0.key) < ($1.key.count, $1.key) }) {
            manga = Self.applyComicInfo(first.value, to: manga, isOneIssue: infos.count == 1)
        }
        ComicDirection.note(Self.comicInfoDirection(infos.values), for: manga.key)
        let folders = Self.chapterFolders(reader.entries.map(\.name))
        let chapters = folders.map { folder in
            // One at the top describes the whole file, so it only speaks for the only chapter.
            let info = infos[folder] ?? (folders.count == 1 ? infos[""] : nil)
            return Chapter(
                id: "\(id)|\(folder)",
                title: folder.isEmpty ? (folders.count == 1 ? "All pages" : "Other pages") : (folder.trimmingCharacters(in: CharacterSet(charactersIn: "/")) as NSString).lastPathComponent,
                chapterNumber: folder.isEmpty ? nil : SiteClient.chapterNumber(folder),
                publishedAt: info.flatMap(Self.comicInfoDate)
            )
        }
        return MangaDetails(manga: manga, chapters: chapters)
    }

    /// A file that someone began reading as one long chapter stays that way, so their place isn't lost.
    @MainActor
    private static func chapters(of id: String, pageCount: Int, entries: [ComicContents.Entry]) -> [Chapter] {
        let isStarted = ReadingProgressStore.shared.progress(for: makeManga(fileName: id).key)?.chapterID == "\(id)|"
        return ComicContents.chapters(of: id, pageCount: pageCount, entries: isStarted ? [] : entries)
    }

    /// The folder's name is the title; the rest comes from the first file that says something about itself.
    private static func seriesDetails(id: String) -> MangaDetails {
        var manga = makeManga(fileName: id, withCover: true)
        let chapters = LocalSeries.chapters(of: id, in: directory)
        if let first = chapters.first?.id.dropLast(), !isPDF(String(first)), !EpubComic.isEpub(String(first)),
           let reader = try? SystemArchive.reader(for: directory.appendingPathComponent(String(first)), fileName: String(first)),
           let entry = reader.entries.first(where: { ($0.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }),
           let xml = (try? reader.contents(of: entry)).flatMap({ String(data: $0, encoding: .utf8) }) {
            let info = applyComicInfo(xml, to: manga)
            ComicDirection.note(comicInfoDirection([xml]), for: manga.key)
            manga = Manga(id: id, sourceID: manga.sourceID, title: manga.title, description: info.description, coverURL: manga.coverURL,
                          contentRating: .safe, tags: info.tags, authors: info.authors)
        }
        return MangaDetails(manga: manga, chapters: chapters)
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        guard let separator = chapterID.firstIndex(of: "|") else { throw RepositoryError.invalidResponse }
        let fileName = String(chapterID[..<separator])
        let folder = String(chapterID[chapterID.index(after: separator)...])
        if LocalSeries.isSeries(fileName) {
            return LocalSeries.pictures(in: Self.directory.appendingPathComponent(fileName, isDirectory: true)).enumerated()
                .map { Page(index: $0.offset, url: $0.element) }
        }
        Self.forgetReplaced(fileName)
        if Self.isPDF(fileName) {
            return try await Task.detached(priority: .userInitiated) { try Self.pdfPages(fileName: fileName, part: folder) }.value
        }
        let reader = try SystemArchive.reader(for: Self.directory.appendingPathComponent(fileName), fileName: fileName)
        let isBook = EpubComic.isEpub(fileName)
        let images = isBook ? try EpubComic(reader).images : Self.pages(in: reader.entries, folder: folder)
        // Older builds unpacked every picture to "_root", under other numbers.
        let isPart = folder.isEmpty && !isBook && images.count < reader.entries.filter { Self.isImage($0.name) }.count
        let wanted = isBook ? ComicContents.pages(folder, of: images.count) : 0..<images.count
        let outDirectory = Self.cacheFolder(for: fileName)
            .appendingPathComponent(AppPaths.safeName(isPart ? "_loose" : folder.isEmpty || isBook ? "_root" : folder), isDirectory: true)
        try FileManager.default.createDirectory(at: outDirectory, withIntermediateDirectories: true)
        return try wanted.map { index in
            let entry = images[index]
            let ext = (entry.name as NSString).pathExtension.lowercased()
            let file = outDirectory.appendingPathComponent(String(format: "%04d.%@", index, ext))
            if !FileManager.default.fileExists(atPath: file.path) {
                try reader.contents(of: entry).write(to: file, options: .atomic)
            }
            return Page(index: index - wanted.lowerBound, url: file)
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
        let hasLoose = hasLoosePages(names)
        return folders.filter { !$0.isEmpty || hasLoose }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Whether there are pages outside of any folder. A cover or two beside the chapter folders isn't a chapter.
    private static func hasLoosePages(_ names: [String]) -> Bool {
        names.filter { isImage($0) && !$0.contains("/") }.count > 2
    }

    static func pages(in entries: [ZipEntry], folder: String) -> [ZipEntry] {
        // Without a folder it's the pictures outside of any, or all of them when there are none like that.
        let hasLoose = hasLoosePages(entries.map(\.name))
        return entries
            .filter { isImage($0.name) }
            .filter { entry in
                let parent = (entry.name as NSString).deletingLastPathComponent
                let normalized = parent.isEmpty ? "" : parent + "/"
                return folder.isEmpty && !hasLoose ? true : normalized == folder
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func makeManga(fileName: String, withCover: Bool = false) -> Manga {
        let title = LocalSeries.title(fileName)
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
        if LocalSeries.isSeries(fileName) {
            let series = directory.appendingPathComponent(fileName, isDirectory: true)
            if let picture = LocalSeries.coverPicture(of: series) { return picture }
            return LocalSeries.chapterNames(in: series).first { !$0.isEmpty && !LocalSeries.isSeries($0) }.flatMap { coverURL(for: fileName + $0) }
        }
        forgetReplaced(fileName)
        let folder = cacheFolder(for: fileName)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let existing = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first(where: { $0.deletingPathExtension().lastPathComponent == "cover" }) {
            return existing
        }
        if isPDF(fileName) {
            guard let document = PDFDocument(url: directory.appendingPathComponent(fileName)), let page = document.page(at: 0),
                  let data = renderPDFPage(page, width: 600) else { return nil }
            let file = folder.appendingPathComponent("cover.jpg")
            try? data.write(to: file, options: .atomic)
            return file
        }
        guard let reader = try? SystemArchive.reader(for: directory.appendingPathComponent(fileName), fileName: fileName),
              let first = EpubComic.isEpub(fileName) ? (try? EpubComic(reader))?.images.first : reader.entries.filter({ isImage($0.name) }).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }).first,
              let data = try? reader.contents(of: first) else { return nil }
        let file = folder.appendingPathComponent("cover." + (first.name as NSString).pathExtension.lowercased())
        try? data.write(to: file, options: .atomic)
        return file
    }

    /// The pages of a PDF, or of one chapter in it. Each is drawn to a JPEG in the cache when it's first asked for (`PDFPageFiles`).
    static func pdfPages(fileName: String, part: String = "") throws -> [Page] {
        guard let document = PDFDocument(url: directory.appendingPathComponent(fileName)) else {
            throw RepositoryError.unavailable("This PDF could not be opened.")
        }
        let outDirectory = cacheFolder(for: fileName)
            .appendingPathComponent("_pdf", isDirectory: true)
        guard document.pageCount > 0 else { throw RepositoryError.unavailable("This PDF has no pages that could be drawn.") }
        PDFPageFiles.register(outDirectory, fileName: fileName)
        return ComicContents.pages(part, of: document.pageCount).enumerated().map { place, index in
            Page(index: place, url: outDirectory.appendingPathComponent(String(format: "%04d.jpg", index)))
        }
    }

    /// The pixel size a PDF page is drawn at for a given width, keeping its shape.
    static func pdfRenderSize(for bounds: CGSize, width: CGFloat) -> CGSize {
        guard bounds.width > 0, bounds.height > 0 else { return CGSize(width: width, height: width * 1.4) }
        return CGSize(width: width, height: (bounds.height * width / bounds.width).rounded())
    }

    static func renderPDFPage(_ page: PDFPage, width: CGFloat) -> Data? {
        let bounds = page.bounds(for: .mediaBox)
        let rotated = page.rotation % 180 != 0 ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        let size = pdfRenderSize(for: rotated, width: width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.saveGState()
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.scaleBy(x: size.width / rotated.width, y: -size.height / rotated.height)
            // Turns the page by its rotation and moves the box's origin to the corner.
            page.transform(context.cgContext, for: .mediaBox)
            page.draw(with: .mediaBox, to: context.cgContext)
            context.cgContext.restoreGState()
        }
        return image.jpegData(compressionQuality: 0.85)
    }

    private static func comicInfoValue(_ tag: String, in xml: String) -> String? {
        guard let open = xml.range(of: "<\(tag)>"), let close = xml.range(of: "</\(tag)>", range: open.upperBound..<xml.endIndex) else { return nil }
        let text = String(xml[open.upperBound..<close.lowerBound])
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The first of the files that says which way it's read.
    static func comicInfoDirection(_ files: some Sequence<String>) -> Bool? {
        for file in files {
            if let direction = ComicDirection.inComicInfo(comicInfoValue("Manga", in: file)) { return direction }
        }
        return nil
    }

    /// The day the chapter came out. A year alone says too little.
    static func comicInfoDate(_ xml: String) -> Date? {
        let part = { (tag: String) in comicInfoValue(tag, in: xml).flatMap { Int($0) } }
        guard let year = part("Year"), let month = part("Month"), (1...12).contains(month) else { return nil }
        let day = part("Day") ?? 1
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: (1...31).contains(day) ? day : 1))
    }

    /// Reads title, summary, writer and genres from a ComicInfo.xml.
    /// `isOneIssue`: the number belongs to the name then, or every issue of a series would be called the same.
    static func applyComicInfo(_ xml: String, to manga: Manga, isOneIssue: Bool = false) -> Manga {
        func value(_ tag: String) -> String? { comicInfoValue(tag, in: xml) }
        let number = isOneIssue ? value("Number").map { " " + $0 } ?? "" : ""
        let title = value("Series").map { $0 + number } ?? value("Title") ?? manga.title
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
                    if url.hasDirectoryPath {
                        imported += try LocalSeries.importFolder(at: url)
                        continue
                    }
                    imported.append(try LocalRepository.importFile(at: url).title)
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.userMessage)")
                }
            }
            var text = imported.isEmpty ? "" : "Added \(imported.joined(separator: ", ")). Find it under Explore › Your own comics › On this iPhone."
            if !failures.isEmpty { text += (text.isEmpty ? "" : "\n") + failures.joined(separator: "\n") }
            return text.isEmpty ? "Nothing was imported." : text
        }
    }
}
