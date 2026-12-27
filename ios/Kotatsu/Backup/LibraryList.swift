import SwiftUI

/// The library as a table for Numbers, Excel or Google Sheets.
enum LibraryList {
    struct Row {
        let manga: Manga
        let site: String
        let lastChapter: String
        let unread: Int?
        let stars: Int
        let addedAt: Date
    }

    static func csv(_ rows: [Row]) -> String {
        let header = ["Title", "Author", "Site", "Status", "Last chapter read", "Unread chapters", "Stars", "Added", "Address"]
        let lines = rows.map { row in
            [row.manga.title, row.manga.authors.joined(separator: ", "), row.site, row.manga.status ?? "", row.lastChapter,
             row.unread.map(String.init) ?? "", row.stars > 0 ? String(row.stars) : "",
             row.addedAt.formatted(.iso8601.year().month().day()), row.manga.webURL?.absoluteString ?? ""]
        }
        // The mark at the start tells Excel that the text is UTF-8.
        return "\u{FEFF}" + ([header] + lines).map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// Spreadsheets take text that starts with one of these for a formula, and titles come from websites.
    private static func field(_ text: String) -> String {
        let safe = text.first.map { "=+-@\t\r".contains($0) } == true ? "'" + text : text
        guard safe.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return safe }
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    @MainActor
    static func write(library: LibraryStore, progress: ReadingProgressStore, registry: SourceRegistry) throws -> URL {
        let hidden = PrivateCategories.shared.hidden(in: library.entries)
        let rows = library.entries.filter { !hidden.contains($0.id) }
            .map { entry in
                Row(manga: PersonalLooks.shared.apply(entry.manga), site: registry.sourceName(entry.manga.sourceID),
                    lastChapter: progress.progress(for: entry.id)?.chapter.displayTitle ?? "",
                    unread: UnreadCounts.shared.count(entry, read: progress.readChapters[entry.id] ?? []),
                    stars: PersonalRatings.shared.stars(for: entry.id), addedAt: entry.addedAt)
            }
            .sorted { $0.manga.title.localizedStandardCompare($1.manga.title) == .orderedAscending }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Kotatsu library.csv")
        try Data(csv(rows).utf8).write(to: file, options: .atomic)
        return file
    }
}

struct LibraryListButton: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var registry: SourceRegistry
    @State private var file: SharedFile?
    @State private var errorMessage: String?

    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        Button("Share my library as a spreadsheet") {
            do {
                file = SharedFile(url: try LibraryList.write(library: library, progress: progressStore, registry: registry))
            } catch {
                errorMessage = error.userMessage
            }
        }
        .disabled(library.entries.isEmpty)
        .sheet(item: $file) { ShareSheet(items: [$0.url]).presentationDetents([.medium, .large]) }
        .alert("The list couldn't be made", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}
