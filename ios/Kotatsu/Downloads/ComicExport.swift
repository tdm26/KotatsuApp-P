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
    }

    /// "Moon Ledger - Chapter 012.5.cbz": sorts in reading order in any file list.
    static func fileName(title: String, chapter: Chapter, format: Format = .cbz) -> String {
        var name = chapter.title.isEmpty ? "Chapter" : chapter.title
        if let number = chapter.chapterNumber, let value = Double(number) {
            let whole = String(format: "%03d", Int(value))
            let rest = number.split(separator: ".").dropFirst().first.map { ".\($0)" } ?? ""
            name = "Chapter " + whole + rest
        }
        return clean(title, limit: 80) + " - " + clean(name, limit: 60) + "." + format.rawValue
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
        let lines = fields.map { "  <\($0.0)>\(escape($0.1))</\($0.0)>" }.joined(separator: "\n")
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<ComicInfo>\n\(lines)\n</ComicInfo>\n"
    }

    /// Writes one chapter's file into `folder`.
    static func write(_ item: Item, as format: Format = .cbz, to folder: URL) throws -> URL {
        let name = fileName(title: item.title, chapter: item.chapter, format: format)
        var url = folder.appendingPathComponent(name)
        var copy = 2
        // Two groups can have the same chapter.
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\((name as NSString).deletingPathExtension) (\(copy)).\(format.rawValue)")
            copy += 1
        }
        switch format {
        case .cbz: try comicArchive(item).write(to: url, options: .atomic)
        case .pdf: try writePDF(item, to: url)
        case .epub: try epub(item).write(to: url, options: .atomic)
        }
        return url
    }

    private static func comicArchive(_ item: Item) throws -> Data {
        var zip = ZipWriter()
        for (index, page) in item.pages.enumerated() {
            let type = page.pathExtension.isEmpty ? "jpg" : page.pathExtension
            try autoreleasepool {
                zip.add(name: String(format: "%04d.", index + 1) + type, data: try Data(contentsOf: page))
            }
        }
        zip.add(name: "ComicInfo.xml", data: Data(comicInfo(item).utf8))
        return zip.finish()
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

    private static func writePDF(_ item: Item, to url: URL) throws {
        let details: [CFString: Any] = [kCGPDFContextTitle: "\(item.title) - \(item.chapter.displayTitle)",
                                        kCGPDFContextAuthor: item.manga.authors.joined(separator: ", ")]
        guard let context = CGContext(url as CFURL, mediaBox: nil, details as CFDictionary) else { throw CocoaError(.fileWriteUnknown) }
        defer { context.closePDF() }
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
    }

    /// A fixed-layout EPUB with one picture on each page.
    private static func epub(_ item: Item) throws -> Data {
        var zip = ZipWriter()
        // Readers want this entry first.
        zip.add(name: "mimetype", data: Data("application/epub+zip".utf8))
        func add(_ name: String, _ text: String) { zip.add(name: name, data: Data(("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" + text).utf8)) }
        add("META-INF/container.xml", """
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
        """)
        let title = escape("\(item.title) - \(item.chapter.displayTitle)")
        var manifest = "", spine = ""
        for (index, page) in item.pages.enumerated() {
            try autoreleasepool {
                let picture = try plainPicture(page)
                let number = String(format: "%04d", index + 1)
                let file = "\(number).\(picture.type == "png" ? "png" : "jpg")"
                let width = Int(picture.size.width), height = Int(picture.size.height)
                zip.add(name: "OEBPS/images/\(file)", data: picture.data)
                add("OEBPS/p\(number).xhtml", """
                <html xmlns="http://www.w3.org/1999/xhtml"><head><title>\(index + 1)</title><meta name="viewport" content="width=\(width), height=\(height)"/><style>body{margin:0}img{display:block;width:\(width)px;height:\(height)px}</style></head><body><img src="images/\(file)" alt="Page \(index + 1)"/></body></html>
                """)
                manifest += "<item id=\"i\(number)\" href=\"images/\(file)\" media-type=\"image/\(picture.type)\"\(index == 0 ? " properties=\"cover-image\"" : "")/>"
                manifest += "<item id=\"p\(number)\" href=\"p\(number).xhtml\" media-type=\"application/xhtml+xml\"/>"
                spine += "<itemref idref=\"p\(number)\"/>"
            }
        }
        add("OEBPS/nav.xhtml", """
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>\(title)</title></head><body><nav epub:type="toc"><ol><li><a href="p0001.xhtml">\(escape(item.chapter.displayTitle))</a></li></ol></nav></body></html>
        """)
        let authors = item.manga.authors.map { "<dc:creator>\(escape($0))</dc:creator>" }.joined()
        add("OEBPS/book.opf", """
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">urn:uuid:\(UUID().uuidString)</dc:identifier><dc:title>\(title)</dc:title><dc:language>und</dc:language>\(authors)<meta property="dcterms:modified">\(Date().formatted(.iso8601))</meta><meta property="rendition:layout">pre-paginated</meta></metadata><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>\(manifest)</manifest><spine>\(spine)</spine></package>
        """)
        return zip.finish()
    }
}

@MainActor
final class ComicExporter: ObservableObject {
    @Published private(set) var files: [URL] = []
    @Published private(set) var done = 0
    @Published private(set) var isWorking = false
    @Published var problem: String?
    private var folder: URL?

    func make(_ items: [ComicExport.Item], as format: ComicExport.Format) async {
        cleanUp()
        isWorking = true
        defer { isWorking = false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Comics-\(UUID().uuidString)", isDirectory: true)
        self.folder = folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var made: [URL] = []
            for item in items {
                try Task.checkCancellation()
                made.append(try await Task.detached(priority: .userInitiated) { try ComicExport.write(item, as: format, to: folder) }.value)
                done = made.count
            }
            files = made
        } catch is CancellationError {
            cleanUp()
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
                        Text("Makes one file for each chapter.")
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
                    Text("Making file \(min(exporter.done + 1, chosen.count)) of \(chosen.count)").font(.footnote)
                }
            } else {
                Button {
                    let title = PersonalLooks.shared.title(for: manga.key, original: manga.title)
                    let items = chosen.compactMap { item in
                        downloads.localPages(mangaKey: manga.key, chapterID: item.chapter.id).map {
                            ComicExport.Item(manga: item.manga, title: title, chapter: item.chapter, pages: $0.map(\.url))
                        }
                    }
                    guard !items.isEmpty else {
                        exporter.problem = "The pages of these chapters are missing on this device. Download them again first."
                        return
                    }
                    work = Task { await exporter.make(items, as: format) }
                } label: {
                    Text(chosen.count == 1 ? "Make 1 file" : "Make \(chosen.count) files").frame(maxWidth: .infinity)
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
