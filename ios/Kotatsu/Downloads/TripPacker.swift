import SwiftUI

/// Picks enough chapters to read for a while without internet.
enum TripPacker {
    struct Title: Equatable {
        let key: String
        /// Unread chapters in reading order.
        let chapters: [String]
        let secondsPerChapter: Double
    }

    /// Goes round the titles and takes the next chapter of each until there's enough to read, so no title gets all the space.
    static func pick(_ titles: [Title], seconds goal: Double) -> (counts: [String: Int], seconds: Double) {
        var counts: [String: Int] = [:]
        var total = 0.0
        var round = 0
        while total < goal {
            let left = titles.filter { $0.chapters.count > round }
            if left.isEmpty { break }
            for title in left where total < goal {
                counts[title.key, default: 0] += 1
                total += title.secondsPerChapter
            }
            round += 1
        }
        return (counts, total)
    }

    /// The chapters from where the reader is, starting with the one they're in the middle of.
    static func chapters(of all: [Chapter], from place: ReadingProgress?, skipDuplicates: Bool, limit: Int = 200, isRead: (String) -> Bool) -> [Chapter] {
        let current = place.flatMap { place in all.first { $0.id == place.chapterID } }
        guard let start = current ?? all.first(where: { !isRead($0.id) }) else { return [] }
        let isStarted = !isRead(start.id) && place.map { $0.chapterID != start.id || !$0.isChapterFinished } ?? true
        return (isStarted ? [start] : [])
            + SmartDownloads.chaptersAhead(of: start, in: all, count: limit, skipDuplicates: skipDuplicates, isRead: isRead)
    }

    /// Going by the reader's own pace and the length of the last chapter. Five minutes when nothing is known.
    static func secondsPerChapter(pace: Double?, pages: Int?) -> Double {
        guard let pace else { return 300 }
        return min(max(pace * Double(pages.map { max($0, 5) } ?? 20), 60), 3_600)
    }
}

/// "Pack for a trip": downloads as many hours of reading as asked, from the titles picked.
struct TripView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progress: ReadingProgressStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var stats: ReadingStatsStore
    @EnvironmentObject private var settings: ReaderSettingsStore
    @ObservedObject private var privacy = PrivateCategories.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("kotatsu.downloads.trip-hours") private var hours = 3
    @State private var picked: Set<String>?
    @State private var status: String?
    @State private var result: String?
    @State private var work: Task<Void, Never>?

    /// Titles with something left to read, the ones read last first.
    private var candidates: [FavouriteEntry] {
        let places = Dictionary(progress.entries.map { ($0.mangaKey, $0.updatedAt) }) { max($0, $1) }
        let hidden = privacy.hidden(in: library.entries)
        return library.entries
            .filter { !hidden.contains($0.id) && $0.manga.sourceID != LocalRepository.source.id && ($0.unreadCount(read: progress.readChapters[$0.id] ?? []) ?? 1) > 0 }
            .sorted { (places[$0.id] ?? .distantPast, $0.addedAt) > (places[$1.id] ?? .distantPast, $1.addedAt) }
    }

    var body: some View {
        let titles = candidates
        let chosen = picked ?? Set(titles.prefix(5).map(\.id))
        NavigationStack {
            List {
                Section {
                    Stepper(value: $hours, in: 1...24) {
                        LabeledContent("Reading time", value: counted(hours, "hour"))
                    }
                } footer: {
                    Text("Downloads the next unread chapters of the titles below, a few of each, going by how fast you read. Chapters you've already downloaded count too.")
                }
                Section("Titles") {
                    if titles.isEmpty { Text("Nothing in your library is left to read.").foregroundStyle(.secondary) }
                    ForEach(titles) { entry in
                        Button {
                            picked = chosen.symmetricDifference([entry.id])
                        } label: {
                            HStack {
                                MangaRow(manga: entry.manga, subtitle: entry.unreadCount(read: progress.readChapters[entry.id] ?? []).map { "\($0) left" })
                                Spacer()
                                Image(systemName: chosen.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(chosen.contains(entry.id) ? Color.accentColor : .secondary)
                            }
                        }
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(chosen.contains(entry.id) ? .isSelected : [])
                    }
                }
                .disabled(status != nil)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    work = Task { await pack(titles.filter { chosen.contains($0.id) }) }
                } label: {
                    HStack {
                        if status != nil { ProgressView() }
                        Text(status ?? "Download \(counted(hours, "hour")) of reading").frame(maxWidth: .infinity)
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(status != nil || chosen.isEmpty || titles.isEmpty)
                .padding()
            }
            .navigationTitle("Pack for a trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .alert("Pack for a trip", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
                Button("OK") { dismiss() }
            } message: {
                Text(result ?? "")
            }
            .onDisappear { work?.cancel() }
        }
    }

    private func pack(_ entries: [FavouriteEntry]) async {
        var found: [(entry: FavouriteEntry, chapters: [Chapter])] = []
        var titles: [TripPacker.Title] = []
        var failures = 0
        for (index, entry) in entries.enumerated() {
            status = "Looking at title \(index + 1) of \(entries.count)"
            let details = try? await registry.filledRepository(for: entry.manga.sourceID)?.mangaDetails(id: entry.manga.id)
            if Task.isCancelled { return }
            guard let details else {
                failures += 1
                continue
            }
            let place = progress.progress(for: entry.id)
            let chapters = TripPacker.chapters(of: details.chapters, from: place, skipDuplicates: settings.skipDuplicates) {
                progress.isRead(chapterID: $0, mangaKey: entry.id)
            }
            found.append((entry, chapters))
            titles.append(.init(key: entry.id, chapters: chapters.map(\.id),
                                secondsPerChapter: TripPacker.secondsPerChapter(pace: stats.secondsPerPage(mangaKey: entry.id), pages: place?.pageCount)))
        }
        status = nil
        let pick = TripPacker.pick(titles, seconds: Double(hours) * 3_600)
        var queued = 0
        for (entry, chapters) in found {
            let wanted = chapters.prefix(pick.counts[entry.id] ?? 0).filter { !downloads.isDownloaded(mangaKey: entry.id, chapterID: $0.id) }
            guard !wanted.isEmpty else { continue }
            downloads.enqueue(manga: entry.manga, chapters: wanted)
            queued += wanted.count
        }
        let time = ReadingStatsStore.durationText(pick.seconds)
        if pick.seconds == 0 {
            result = "There was nothing left to download."
        } else if queued == 0 {
            result = "You're ready: about \(time) of reading is already on this device."
        } else {
            result = "\(counted(queued, "chapter")) added to your downloads, for about \(time) of reading. Keep the app open until they're done."
        }
        if pick.seconds > 0, pick.seconds < Double(hours) * 3_600 { result? += " That's all there is; pick more titles for more." }
        if failures > 0 { result? += " \(counted(failures, "title")) couldn't be reached." }
    }
}
