import SwiftUI
import ImageIO
import UIKit

/// Turns downloaded chapters into files that other reading apps and e-readers open.
enum ComicExport {
    enum Format: String, CaseIterable, Identifiable, Sendable {
        case cbz, pdf, epub
        var id: String { rawValue }
        var title: String { rawValue.uppercased() }
        var explanation: String {
            switch self {
            case .cbz: "For comic apps and many e-readers. Keeps the pictures exactly as they are."
            case .pdf: "Opens on nearly every device, and prints."
            case .epub: "For Apple Books, Kobo and Kindle (through Send to Kindle)."
            }
        }
    }

    struct Item: Sendable {
        let manga: Manga
        let title: String
        let chapter: Chapter
        let pages: [URL]
        /// Other apps then turn the pages the same way.
        var isRightToLeft = false
    }

    /// "Moon Ledger - Chapter 012.5.cbz": sorts in reading order in any file list.
    static func fileName(title: String, chapter: Chapter, format: Format = .cbz) -> String {
        let name = paddedNumber(chapter).map { "Chapter " + $0 } ?? (chapter.title.isEmpty ? "Chapter" : chapter.title)
        return clean(title, limit: 80) + " - " + clean(name, limit: 60) + "." + format.rawValue
    }

    /// "Moon Ledger - Chapters 001-010.cbz" for several chapters in one file.
    static func fileName(_ items: [Item], format: Format) -> String {
        guard let first = items.first, let last = items.last else { return "Comic." + format.rawValue }
        guard items.count > 1 else { return fileName(title: first.title, chapter: first.chapter, format: format) }
        let range = paddedNumber(first.chapter).flatMap { from in paddedNumber(last.chapter).map { "Chapters \(from)-\($0)" } }
        return clean(first.title, limit: 80) + " - " + (range ?? "\(items.count) chapters") + "." + format.rawValue
    }

    /// "12.5" is "012.5".
    private static func paddedNumber(_ chapter: Chapter) -> String? {
        guard let number = chapter.chapterNumber, let value = Double(number) else { return nil }
        return String(format: "%03d", Int(value)) + (number.split(separator: ".").dropFirst().first.map { ".\($0)" } ?? "")
    }

    private static func clean(_ text: String, limit: Int) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let words = text.components(separatedBy: bad).joined(separator: " ").split(separator: " ").joined(separator: " ")
        let short = String(words.prefix(limit)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return short.isEmpty ? "Comic" : short
    }

    private static func escape(_ text: String) -> String {
        let allowed = text.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" }
        return String(String.UnicodeScalarView(allowed))
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// The details other apps show, in the ComicInfo.xml they all read.
    static func comicInfo(_ item: Item) -> String {
        var fields: [(String, String)] = [("Title", item.chapter.displayTitle), ("Series", item.title)]
        if let number = item.chapter.chapterNumber { fields.append(("Number", number)) }
        if let volume = item.chapter.volumeNumber, Int(volume) != nil { fields.append(("Volume", volume)) }
        if let date = item.chapter.publishedAt {
            let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
            for (name, value) in [("Year", day.year), ("Month", day.month), ("Day", day.day)] {
                if let value { fields.append((name, String(value))) }
            }
        }
        if !item.manga.description.isEmpty { fields.append(("Summary", item.manga.description)) }
        if !item.manga.authors.isEmpty { fields.append(("Writer", item.manga.authors.joined(separator: ", "))) }
        if !item.manga.tags.isEmpty { fields.append(("Genre", item.manga.tags.joined(separator: ", "))) }
        if let url = item.manga.webURL { fields.append(("Web", url.absoluteString)) }
        fields.append(("PageCount", String(item.pages.count)))
        if item.isRightToLeft { fields.append(("Manga", "YesAndRightToLeft")) }
        let lines = fields.map { "  <\($0.0)>\(escape($0.1))</\($0.0)>" }.joined(separator: "\n")
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<ComicInfo>\n\(lines)\n</ComicInfo>\n"
    }

    /// Writes one chapter's file into `folder`.
    static func write(_ item: Item, as format: Format = .cbz, to folder: URL) throws -> URL {
        try write([item], as: format, to: folder)
    }

    /// Writes the chapters into one file. `progress` is told after each of them.
    static func write(_ items: [Item], as format: Format, to folder: URL, progress: (Int) -> Void = { _ in }) throws -> URL {
        let name = fileName(items, format: format)
        var url = folder.appendingPathComponent(name)
        var copy = 2
        // Two groups can have the same chapter.
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\((name as NSString).deletingPathExtension) (\(copy)).\(format.rawValue)")
            copy += 1
        }
        switch format {
        case .cbz: try writeArchive(items, to: url, progress: progress)
        case .pdf: try writePDF(items, to: url, progress: progress)
        case .epub: try writeEPUB(items, to: url, progress: progress)
        }
        return url
    }

    /// One chapter's pages lie in the file itself; several chapters get a folder each.
    private static func writeArchive(_ items: [Item], to url: URL, progress: (Int) -> Void) throws {
        let zip = try ZipFileWriter(url: url)
        for (place, item) in items.enumerated() {
            try Task.checkCancellation()
            let folder = items.count == 1 ? "" : String(format: "%04d ", place + 1) + clean(item.chapter.displayTitle, limit: 60) + "/"
            for (index, page) in item.pages.enumerated() {
                let type = page.pathExtension.isEmpty ? "jpg" : page.pathExtension
                try autoreleasepool {
                    try zip.add(name: folder + String(format: "%04d.", index + 1) + type, data: try Data(contentsOf: page))
                }
            }
            try zip.add(name: folder + "ComicInfo.xml", data: Data(comicInfo(item).utf8))
            progress(place + 1)
        }
        if items.count > 1, let first = items.first {
            let whole = Item(manga: first.manga, title: first.title, chapter: Chapter(id: "", title: "\(items.count) chapters"), pages: items.flatMap(\.pages), isRightToLeft: first.isRightToLeft)
            try zip.add(name: "ComicInfo.xml", data: Data(comicInfo(whole).utf8))
        }
        try zip.finish()
    }

    private static func bookTitle(_ items: [Item]) -> String {
        (fileName(items, format: .cbz) as NSString).deletingPathExtension
    }

    /// A picture that every e-reader shows: JPEG and PNG stay as they are, WebP and others become JPEG.
    private static func plainPicture(_ url: URL) throws -> (data: Data, type: String, size: CGSize) {
        let data = try Data(contentsOf: url)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? CGFloat, let height = facts[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let size = CGSize(width: width, height: height)
        switch CGImageSourceGetType(source) as String? {
        case "public.jpeg": return (data, "jpeg", size)
        case "public.png": return (data, "png", size)
        default:
            guard let picture = UIImage(data: data)?.jpegData(compressionQuality: 0.9) else { throw CocoaError(.fileReadCorruptFile) }
            return (picture, "jpeg", size)
        }
    }

    private static func writePDF(_ items: [Item], to url: URL, progress: (Int) -> Void) throws {
        let details: [CFString: Any] = [kCGPDFContextTitle: bookTitle(items),
                                        kCGPDFContextAuthor: (items.first?.manga.authors ?? []).joined(separator: ", ")]
        guard let context = CGContext(url as CFURL, mediaBox: nil, details as CFDictionary) else { throw CocoaError(.fileWriteUnknown) }
        defer { context.closePDF() }
        for (place, item) in items.enumerated() {
            try Task.checkCancellation()
            for page in item.pages {
                try autoreleasepool {
                    let picture = try plainPicture(page)
                    guard let source = CGImageSourceCreateWithData(picture.data as CFData, nil),
                          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
                    // PDF pages can't be longer than 14,400 points, and webtoon strips can.
                    let scale = min(1, 595 / picture.size.width, 14_400 / picture.size.height)
                    var box = CGRect(x: 0, y: 0, width: picture.size.width * scale, height: picture.size.height * scale)
                    context.beginPage(mediaBox: &box)
                    context.draw(image, in: box)
                    context.endPage()
                }
            }
            progress(place + 1)
        }
    }

    /// A fixed-layout EPUB with one picture on each page.
    private static func writeEPUB(_ items: [Item], to url: URL, progress: (Int) -> Void) throws {
        let zip = try ZipFileWriter(url: url)
        // Readers want this entry first.
        try zip.add(name: "mimetype", data: Data("application/epub+zip".utf8))
        func add(_ name: String, _ text: String) throws { try zip.add(name: name, data: Data(("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" + text).utf8)) }
        try add("META-INF/container.xml", """
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
        """)
        let title = escape(bookTitle(items))
        var manifest = "", spine = "", contents = "", index = 0
        for (place, item) in items.enumerated() {
            try Task.checkCancellation()
            contents += "<li><a href=\"p\(String(format: "%04d", index + 1)).xhtml\">\(escape(item.chapter.displayTitle))</a></li>"
            for page in item.pages { try autoreleasepool {
                let picture = try plainPicture(page)
                let number = String(format: "%04d", index + 1)
                let file = "\(number).\(picture.type == "png" ? "png" : "jpg")"
                let width = Int(picture.size.width), height = Int(picture.size.height)
                try zip.add(name: "OEBPS/images/\(file)", data: picture.data)
                try add("OEBPS/p\(number).xhtml", """
                <html xmlns="http://www.w3.org/1999/xhtml"><head><title>\(index + 1)</title><meta name="viewport" content="width=\(width), height=\(height)"/><style>body{margin:0}img{display:block;width:\(width)px;height:\(height)px}</style></head><body><img src="images/\(file)" alt="Page \(index + 1)"/></body></html>
                """)
                manifest += "<item id=\"i\(number)\" href=\"images/\(file)\" media-type=\"image/\(picture.type)\"\(index == 0 ? " properties=\"cover-image\"" : "")/>"
                manifest += "<item id=\"p\(number)\" href=\"p\(number).xhtml\" media-type=\"application/xhtml+xml\"/>"
                spine += "<itemref idref=\"p\(number)\"/>"
                index += 1
            } }
            progress(place + 1)
        }
        try add("OEBPS/nav.xhtml", """
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>\(title)</title></head><body><nav epub:type="toc"><ol>\(contents)</ol></nav></body></html>
        """)
        let authors = (items.first?.manga.authors ?? []).map { "<dc:creator>\(escape($0))</dc:creator>" }.joined()
        try add("OEBPS/book.opf", """
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">urn:uuid:\(UUID().uuidString)</dc:identifier><dc:title>\(title)</dc:title><dc:language>und</dc:language>\(authors)<meta property="dcterms:modified">\(Date().formatted(.iso8601))</meta><meta property="rendition:layout">pre-paginated</meta></metadata><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>\(manifest)</manifest><spine\(items.first?.isRightToLeft == true ? " page-progression-direction=\"rtl\"" : "")>\(spine)</spine></package>
        """)
        try zip.finish()
    }
}

@MainActor
final class ComicExporter: ObservableObject {
    @Published private(set) var files: [URL] = []
    @Published private(set) var done = 0
    @Published private(set) var isWorking = false
    @Published var problem: String?
    private var folder: URL?

    func make(_ items: [ComicExport.Item], as format: ComicExport.Format, together: Bool) async {
        cleanUp()
        isWorking = true
        defer { isWorking = false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Comics-\(UUID().uuidString)", isDirectory: true)
        self.folder = folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var made: [URL] = []
            if together, items.count > 1 {
                let task = Task.detached(priority: .userInitiated) { [weak self] in
                    try ComicExport.write(items, as: format, to: folder) { count in
                        Task { @MainActor in self?.done = count }
                    }
                }
                made = [try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }]
            } else { for item in items {
                try Task.checkCancellation()
                made.append(try await Task.detached(priority: .userInitiated) { try ComicExport.write(item, as: format, to: folder) }.value)
                done = made.count
            } }
            files = made
        } catch is CancellationError {
            cleanUp()
        } catch let error as ZipError {
            cleanUp()
            problem = error.userMessage
        } catch let error as CocoaError where error.code == .fileReadCorruptFile || error.code == .fileReadNoSuchFile {
            cleanUp()
            problem = "A page of these chapters is damaged or missing. Delete the chapter and download it again, or save it as CBZ, which keeps pages as they are."
        } catch {
            cleanUp()
            problem = "The files couldn't be made. There may not be enough free space on this device."
        }
    }

    /// Removes the copies; the downloads stay.
    func cleanUp() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
        files = []
        done = 0
    }
}

/// Picks downloaded chapters of a title, makes the files, then saves or shares them.
struct ComicExportView: View {
    let manga: Manga
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var exporter = ComicExporter()
    @State private var left: Set<String> = []
    @AppStorage("kotatsu.export.format") private var format = ComicExport.Format.cbz
    @AppStorage("kotatsu.export.together") private var together = false
    @State private var showMover = false
    @State private var work: Task<Void, Never>?

    var body: some View {
        let chapters = downloads.downloadedChapters(mangaKey: manga.key)
        let chosen = chapters.filter { !left.contains($0.id) }
        NavigationStack {
            List {
                if exporter.files.isEmpty {
                    Section {
                        Picker("Kind of file", selection: $format) {
                            ForEach(ComicExport.Format.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if chapters.count > 1 { Toggle("Put all chapters in one file", isOn: $together) }
                    } header: {
                        Text("Kind of file")
                    } footer: {
                        Text(format.explanation)
                    }
                    .disabled(exporter.isWorking)
                    Section {
                        ForEach(chapters) { item in
                            Button {
                                if left.remove(item.id) == nil { left.insert(item.id) }
                            } label: {
                                HStack {
                                    Image(systemName: left.contains(item.id) ? "circle" : "checkmark.circle.fill")
                                        .foregroundStyle(left.contains(item.id) ? Color.secondary : Color.accentColor)
                                    Text(item.chapter.displayTitle).foregroundStyle(Color.primary)
                                    Spacer()
                                    Text(item.byteCount.byteString).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityAddTraits(left.contains(item.id) ? [] : .isSelected)
                        }
                    } header: {
                        HStack {
                            Text("Downloaded chapters")
                            Spacer()
                            Button(chosen.isEmpty ? "Select all" : "Select none") { left = chosen.isEmpty ? [] : Set(chapters.map(\.id)) }
                                .font(.caption)
                        }
                    } footer: {
                        Text("Picked chapters go into the files in reading order.")
                    }
                    .disabled(exporter.isWorking)
                } else {
                    Section {
                        Button { showMover = true } label: { Label("Save to Files", systemImage: "folder") }
                        ShareLink(items: exporter.files) { Label("Share", systemImage: "square.and.arrow.up") }
                    } footer: {
                        Text(exporter.files.count == 1 ? "1 file is ready." : "\(exporter.files.count) files are ready.")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if exporter.files.isEmpty { bottomBar(chosen) }
            }
            .navigationTitle("Save as comic files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .fileMover(isPresented: $showMover, files: exporter.files) { result in
                switch result {
                case .success: dismiss()
                case .failure: exporter.problem = "The files couldn't be saved there."
                }
            }
            .alert("Save as comic files", isPresented: Binding(get: { exporter.problem != nil }, set: { if !$0 { exporter.problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exporter.problem ?? "")
            }
        }
        .onDisappear {
            work?.cancel()
            exporter.cleanUp()
        }
    }

    private func bottomBar(_ chosen: [DownloadedChapter]) -> some View {
        Group {
            if exporter.isWorking {
                ProgressView(value: Double(exporter.done), total: Double(max(chosen.count, 1))) {
                    Text("Chapter \(min(exporter.done + 1, chosen.count)) of \(chosen.count)").font(.footnote)
                }
            } else {
                Button {
                    let title = PersonalLooks.shared.title(for: manga.key, original: manga.title)
                    let entry = LibraryStore.shared.entry(for: manga.key)
                    let categories = LibraryStore.shared.categories.map(\.id).filter { entry?.categoryIDs.contains($0) == true }
                    let isRightToLeft = ReaderSettingsStore.shared.mode(for: manga.key, tags: manga.tags, categories: categories) == .rightToLeft
                    let items = chosen.compactMap { item in
                        downloads.localPages(mangaKey: manga.key, chapterID: item.chapter.id).map {
                            ComicExport.Item(manga: item.manga, title: title, chapter: item.chapter, pages: $0.map(\.url), isRightToLeft: isRightToLeft)
                        }
                    }
                    guard !items.isEmpty else {
                        exporter.problem = "The pages of these chapters are missing on this device. Download them again first."
                        return
                    }
                    work = Task { await exporter.make(items, as: format, together: together) }
                } label: {
                    Text(chosen.count == 1 || together ? "Make 1 file" : "Make \(chosen.count) files").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(chosen.isEmpty)
            }
        }
        .padding()
        .background(.bar)
    }
}
