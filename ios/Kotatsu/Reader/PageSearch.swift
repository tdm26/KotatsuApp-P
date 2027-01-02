import SwiftUI
import UIKit

/// Finds words on the pages of downloaded chapters. The text comes from on-device recognition and is kept
/// next to the pages, so each chapter only has to be read once and its text goes away with it.
enum PageSearch {
    struct Match: Identifiable, Equatable, Sendable {
        let chapterID: String
        let pageIndex: Int
        let bubble: Int
        let text: String
        var id: String { "\(chapterID)/\(pageIndex)/\(bubble)" }
    }

    /// The bubbles of a chapter's pages, from the first page on. Shorter than the chapter when it wasn't read to the end.
    static func savedText(in folder: URL) -> [[String]] {
        store(in: folder).load() ?? []
    }

    static func save(_ pages: [[String]], in folder: URL) {
        store(in: folder).save(pages)
    }

    private static func store(in folder: URL) -> JSONFileStore<[[String]]> {
        JSONFileStore(filename: "page-text.json", directory: folder)
    }

    static func matches(for query: String, chapterID: String, pages: [[String]]) -> [Match] {
        let joinsWords = isWrittenWithoutSpaces(query)
        let wanted = simplified(query, joinsWords: joinsWords)
        guard wanted.count > 1 || joinsWords && !wanted.isEmpty else { return [] }
        return pages.enumerated().flatMap { index, bubbles in
            bubbles.enumerated().compactMap { number, text in
                simplified(text, joinsWords: joinsWords).contains(wanted)
                    ? Match(chapterID: chapterID, pageIndex: index, bubble: number, text: text) : nil
            }
        }
    }

    /// Capitals, accents and punctuation don't count: comics are mostly in capitals, and small marks are easily misread.
    private static func simplified(_ text: String, joinsWords: Bool) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .map { $0.filter { $0.isLetter || $0.isNumber } }
            .filter { !$0.isEmpty }
            .joined(separator: joinsWords ? "" : " ")
    }

    private static func isWrittenWithoutSpaces(_ text: String) -> Bool {
        text.range(of: #"[\p{Han}\p{Hiragana}\p{Katakana}]"#, options: .regularExpression) != nil
    }
}

@MainActor
final class PageSearchModel: ObservableObject {
    /// By chapter.
    private(set) var text: [String: [[String]]] = [:]
    /// By chapter. Kept, because looking through hundreds of chapters again for every page that's read would be slow.
    @Published private(set) var matches: [String: [PageSearch.Match]] = [:]
    private var query = ""
    @Published private(set) var pagesRead = 0
    @Published private(set) var pageCount = 0
    @Published private(set) var isDone = false

    typealias Reader = (URL) async -> [String]
    private let read: Reader

    init(read: @escaping Reader = PageSearchModel.recognize) {
        self.read = read
    }

    nonisolated static func recognize(_ url: URL) async -> [String] {
        // The order of the bubbles doesn't matter for finding them.
        guard let image = UIImage(contentsOfFile: url.path),
              let bubbles = try? await PageTextRecognizer.bubbles(in: image, rightToLeft: true) else { return [] }
        return bubbles.map(\.text)
    }

    func find(_ query: String) {
        self.query = query
        matches = text.reduce(into: [:]) { $0[$1.key] = PageSearch.matches(for: query, chapterID: $1.key, pages: $1.value) }
    }

    private func setText(_ pages: [[String]], of chapterID: String) {
        text[chapterID] = pages
        guard !query.isEmpty else { return }
        matches[chapterID] = PageSearch.matches(for: query, chapterID: chapterID, pages: pages)
    }

    /// Reads the pages that weren't read before. Stopping in between keeps what was read.
    func prepare(_ chapters: [(id: String, pages: [Page])]) async {
        isDone = false
        pageCount = chapters.reduce(0) { $0 + $1.pages.count }
        pagesRead = 0
        for chapter in chapters {
            guard let folder = chapter.pages.first?.url.deletingLastPathComponent() else { continue }
            var known = text[chapter.id] ?? PageSearch.savedText(in: folder)
            // Text of a longer chapter belongs to pages that are no longer here.
            if known.count > chapter.pages.count { known = [] }
            pagesRead += known.count
            setText(known, of: chapter.id)
            guard known.count < chapter.pages.count else { continue }
            for page in chapter.pages[known.count...] {
                let bubbles = await read(page.url)
                // A page that was cut short by closing the screen isn't an empty page.
                if Task.isCancelled { break }
                known.append(bubbles)
                pagesRead += 1
                setText(known, of: chapter.id)
            }
            PageSearch.save(known, in: folder)
            if Task.isCancelled { return }
        }
        isDone = true
    }
}

struct PageSearchView: View {
    let manga: Manga
    /// Called just before this closes.
    let onOpen: (Chapter, Int) -> Void

    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var progress: ReadingProgressStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PageSearchModel()
    @State private var query: String
    @State private var includesUnread = false

    init(manga: Manga, query: String = "", onOpen: @escaping (Chapter, Int) -> Void) {
        self.manga = manga
        self.onOpen = onOpen
        _query = State(initialValue: query)
    }

    var body: some View {
        let saved = downloads.downloadedChapters(mangaKey: manga.key)
        let unread = Set(saved.map(\.id).filter { !isStarted($0) })
        let shown = saved.filter { includesUnread || !unread.contains($0.id) }
        let found = shown.map { Found(chapter: $0.chapter, matches: model.matches[$0.id] ?? []) }.filter { !$0.matches.isEmpty }
        NavigationStack {
            List {
                Section {
                    if !unread.isEmpty { Toggle("Also in chapters you haven't read", isOn: $includesUnread) }
                    if !model.isDone, !shown.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: Double(model.pagesRead), total: Double(max(model.pageCount, 1)))
                            Text("Reading page \(min(model.pagesRead + 1, model.pageCount)) of \(model.pageCount). Each chapter only has to be read once, and you can search already.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                ForEach(found) { part in
                    Section(part.chapter.displayTitle) {
                        ForEach(part.matches) { match in
                            Button {
                                onOpen(part.chapter, match.pageIndex)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(match.text).lineLimit(4)
                                    Text("Page \(match.pageIndex + 1)").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
            }
            .overlay {
                if shown.isEmpty {
                    ContentUnavailableView("No chapters to search", systemImage: "text.magnifyingglass",
                                           description: Text("You haven't read any of the downloaded chapters yet."))
                } else if found.isEmpty, model.isDone || query.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView("Find a line", systemImage: "text.magnifyingglass",
                                               description: Text("Type a name or a few words someone said, to find the page in your downloaded chapters."))
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Words on the page")
            .autocorrectionDisabled()
            .onChange(of: query) { model.find(query) }
            .navigationTitle("Find text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task(id: includesUnread) {
                model.find(query)
                await model.prepare(shown.compactMap { chapter in
                    downloads.localPages(mangaKey: manga.key, chapterID: chapter.id).map { (id: chapter.id, pages: $0) }
                })
            }
        }
    }

    private struct Found: Identifiable {
        let chapter: Chapter
        let matches: [PageSearch.Match]
        var id: String { chapter.id }
    }

    /// Read, or the one being read.
    private func isStarted(_ chapterID: String) -> Bool {
        progress.isRead(chapterID: chapterID, mangaKey: manga.key) || progress.progress(for: manga.key)?.chapter.id == chapterID
    }
}
