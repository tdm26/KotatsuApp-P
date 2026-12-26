import SwiftUI

/// Turns downloaded chapters into comic files (CBZ) that other reading apps and e-readers open.
enum ComicExport {
    struct Item: Sendable {
        let manga: Manga
        let title: String
        let chapter: Chapter
        let pages: [URL]
    }

    /// "Moon Ledger - Chapter 012.5.cbz": sorts in reading order in any file list.
    static func fileName(title: String, chapter: Chapter) -> String {
        var name = chapter.title.isEmpty ? "Chapter" : chapter.title
        if let number = chapter.chapterNumber, let value = Double(number) {
            let whole = String(format: "%03d", Int(value))
            let rest = number.split(separator: ".").dropFirst().first.map { ".\($0)" } ?? ""
            name = "Chapter " + whole + rest
        }
        return clean(title, limit: 80) + " - " + clean(name, limit: 60) + ".cbz"
    }

    private static func clean(_ text: String, limit: Int) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let words = text.components(separatedBy: bad).joined(separator: " ").split(separator: " ").joined(separator: " ")
        let short = String(words.prefix(limit)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return short.isEmpty ? "Comic" : short
    }

    /// The details other apps show, in the ComicInfo.xml they all read.
    static func comicInfo(_ item: Item) -> String {
        func escape(_ text: String) -> String {
            let allowed = text.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" }
            return String(String.UnicodeScalarView(allowed))
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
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
    static func write(_ item: Item, to folder: URL) throws -> URL {
        var zip = ZipWriter()
        for (index, page) in item.pages.enumerated() {
            let type = page.pathExtension.isEmpty ? "jpg" : page.pathExtension
            try autoreleasepool {
                zip.add(name: String(format: "%04d.", index + 1) + type, data: try Data(contentsOf: page))
            }
        }
        zip.add(name: "ComicInfo.xml", data: Data(comicInfo(item).utf8))
        var url = folder.appendingPathComponent(fileName(title: item.title, chapter: item.chapter))
        var copy = 2
        // Two groups can have the same chapter.
        while FileManager.default.fileExists(atPath: url.path) {
            let stem = String(fileName(title: item.title, chapter: item.chapter).dropLast(4))
            url = folder.appendingPathComponent("\(stem) (\(copy)).cbz")
            copy += 1
        }
        try zip.finish().write(to: url, options: .atomic)
        return url
    }
}

@MainActor
final class ComicExporter: ObservableObject {
    @Published private(set) var files: [URL] = []
    @Published private(set) var done = 0
    @Published private(set) var isWorking = false
    @Published var problem: String?
    private var folder: URL?

    func make(_ items: [ComicExport.Item]) async {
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
                made.append(try await Task.detached(priority: .userInitiated) { try ComicExport.write(item, to: folder) }.value)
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
    @State private var showMover = false
    @State private var work: Task<Void, Never>?

    var body: some View {
        let chapters = downloads.downloadedChapters(mangaKey: manga.key)
        let chosen = chapters.filter { !left.contains($0.id) }
        NavigationStack {
            List {
                if exporter.files.isEmpty {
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
                        Text("Makes one CBZ file for each chapter. Most comic apps and many e-readers open them.")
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
                    work = Task { await exporter.make(items) }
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
