import SwiftUI

/// Downloaded chapters for offline reading plus the active download queue.
struct DownloadsView: View {
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var progress: ReadingProgressStore
    @AppStorage("kotatsu.downloads.sort") private var sort = DownloadSort.title
    @State private var confirmDeleteRead = false
    @State private var confirmCancelAll = false
    @State private var packsForTrip = false
    @State private var exporting: Manga?
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var privacy = PrivateCategories.shared
    @State private var path: [Screen] = []
    @State private var editMode = EditMode.inactive
    @State private var chosen: Set<String> = []
    @State private var confirmDeleteChosen = false

    /// Downloaded chapters already read to the end.
    private var readChapters: [DownloadedChapter] {
        downloads.library.flatMap(\.chapters).filter { progress.isRead(chapterID: $0.chapter.id, mangaKey: $0.manga.key) }
    }

    /// Waiting, and not first in line already.
    private func canGoFirst(_ job: DownloadJob) -> Bool {
        downloads.waitsForWiFi(job) || (job.state == .queued && downloads.queue.first { $0.state == .queued }?.id != job.id)
    }

    var body: some View {
        let read = readChapters
        let hidden = privacy.hidden(in: library.entries)
        let shown = sort.sorted(downloads.library).filter { !hidden.contains($0.id) }
        let picked = shown.filter { chosen.contains($0.id) }
        ScreenStack(path: $path) {
            List(selection: editMode.isEditing ? $chosen : nil) {
                if !downloads.queue.isEmpty {
                    Section {
                        if let url = downloads.queue.first(where: { $0.checkURL != nil })?.checkURL {
                            VerifyInBrowserButton(url: url) { downloads.retryFailed() }
                        }
                        ForEach(downloads.queue.filter { !hidden.contains($0.manga.key) }) { job in
                            DownloadJobRow(job: job, isPaused: downloads.isPaused, waitsForWiFi: downloads.waitsForWiFi(job),
                                           restsUntil: downloads.restsUntil(job))
                                .selectionDisabled()
                                .swipeActions {
                                    Button(role: .destructive) {
                                        downloads.cancel(job.id)
                                    } label: {
                                        Label("Cancel", systemImage: "xmark")
                                    }
                                    if canGoFirst(job) {
                                        Button { downloads.downloadNext(job.id) } label: { Label("Next", systemImage: "arrow.up.to.line") }
                                            .tint(.blue)
                                    }
                                }
                                .contextMenu {
                                    if canGoFirst(job) {
                                        Button(downloads.waitsForWiFi(job) ? "Download without Wi-Fi" : "Download next", systemImage: "arrow.up.to.line") { downloads.downloadNext(job.id) }
                                    }
                                    Button("Cancel", systemImage: "xmark", role: .destructive) { downloads.cancel(job.id) }
                                }
                        }
                    } header: {
                        HStack {
                            Text(downloads.isPaused ? "Paused" : "Downloading")
                            Spacer()
                            Button(downloads.isPaused ? "Resume" : "Pause") {
                                if downloads.isPaused { downloads.resume() } else { downloads.pause() }
                            }
                            .font(.caption)
                            if downloads.queue.contains(where: \.isFailed) {
                                Button("Retry failed") { downloads.retryFailed() }
                                    .font(.caption)
                            }
                            Button("Cancel all", role: .destructive) {
                                if downloads.queue.count > 3 { confirmCancelAll = true } else { downloads.cancelAll() }
                            }
                                .font(.caption)
                        }
                    } footer: {
                        Text(downloads.isWaitingForNetwork
                             ? "No internet connection. Downloads go on by themselves when it's back."
                             : downloads.isPaused
                             ? "Tap Resume to go on. Pages that were already downloaded are kept."
                             : ContinuedWork.downloads.isRunning
                             ? "You can leave the app. Downloads go on, and the Lock Screen shows how far they are."
                             : "iPhone pauses downloads shortly after you leave the app. They go on where they stopped when you open it again.")
                    }
                }

                if downloads.library.isEmpty && downloads.queue.isEmpty {
                    ContentUnavailableView {
                        Label("No downloads", systemImage: "arrow.down.circle")
                    } description: {
                        Text("Open a manga and swipe left on a chapter, or use the ••• menu, to save chapters for reading without internet. Tap the plane to get enough for a trip.")
                    }
                    .listRowBackground(Color.clear)
                } else if !downloads.library.isEmpty {
                    Section {
                        ForEach(shown) { item in
                            NavigationLink(value: Screen.manga(item.manga)) {
                                MangaRow(manga: item.manga, subtitle: "\(item.chapters.count) chapters · \(item.byteCount.byteString)")
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    downloads.deleteManga(item.manga)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                Button { exporting = item.manga } label: { Label("Save as files", systemImage: "square.and.arrow.up") }
                                    .tint(.blue)
                            }
                            .contextMenu {
                                Button("Save as comic files", systemImage: "square.and.arrow.up") { exporting = item.manga }
                                Button("Delete", systemImage: "trash", role: .destructive) { downloads.deleteManga(item.manga) }
                            }
                        }
                    } header: {
                        Text("Saved on this iPhone")
                    } footer: {
                        Text("Total: \(downloads.totalBytes.byteString)")
                    }
                    if !read.isEmpty {
                        Section {
                            Button(role: .destructive) {
                                confirmDeleteRead = true
                            } label: {
                                Label("Delete chapters you've read (\(read.reduce(0) { $0 + $1.byteCount }.byteString))", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .safeAreaInset(edge: .bottom) {
                if editMode.isEditing {
                    Button(role: .destructive) {
                        confirmDeleteChosen = true
                    } label: {
                        Text(picked.isEmpty ? "Choose titles to delete"
                             : "Delete \(counted(picked.count, "title")) (\(picked.reduce(0) { $0 + $1.byteCount }.byteString))")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
                    .disabled(picked.isEmpty)
                    .padding()
                    .confirmationDialog("Delete the downloads of \(counted(picked.count, "title"))?", isPresented: $confirmDeleteChosen, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) {
                            for item in picked { downloads.deleteManga(item.manga) }
                            stopChoosing()
                        }
                    } message: {
                        Text("The titles stay in your library, and so does your reading history. You can download them again.")
                    }
                }
            }
            .navigationTitle("Downloads")
            .sheet(isPresented: $packsForTrip) { TripView() }
            .sheet(item: $exporting) { ComicExportView(manga: $0) }
            .refreshable { downloads.reloadFromDisk() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { packsForTrip = true } label: { Label("Pack for a trip", systemImage: "airplane") }
                }
                if editMode.isEditing {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(picked.count == shown.count ? "Choose none" : "Choose all") {
                            chosen = picked.count == shown.count ? [] : Set(shown.map(\.id))
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { stopChoosing() }
                    }
                } else if shown.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("Choose several", systemImage: "checkmark.circle") {
                                chosen = []
                                withAnimation { editMode = .active }
                            }
                            Picker("Sort by", selection: $sort) {
                                ForEach(DownloadSort.allCases) { Text($0.title).tag($0) }
                            }
                        } label: {
                            Label("More", systemImage: "ellipsis.circle")
                        }
                    }
                }
            }
            .confirmationDialog("Cancel \(counted(downloads.queue.count, "download"))?", isPresented: $confirmCancelAll, titleVisibility: .visible) {
                Button("Cancel downloads", role: .destructive) { downloads.cancelAll() }
                Button("Keep going", role: .cancel) {}
            }
            .confirmationDialog("Delete \(counted(read.count, "read chapter")) from this device?", isPresented: $confirmDeleteRead, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { downloads.delete(read) }
            } message: {
                Text("Your reading history stays. You can download them again.")
            }
        }
    }
}

extension DownloadsView {
    private func stopChoosing() {
        chosen = []
        withAnimation { editMode = .inactive }
    }
}

/// How the Downloads screen orders titles.
enum DownloadSort: String, CaseIterable, Identifiable {
    case title, size, newest

    var id: String { rawValue }
    var title: String {
        switch self {
        case .title: return "Title"
        case .size: return "Largest first"
        case .newest: return "Newest first"
        }
    }

    /// `items` arrive sorted by title.
    func sorted(_ items: [DownloadedManga]) -> [DownloadedManga] {
        switch self {
        case .title: return items
        case .size: return items.sorted { $0.byteCount > $1.byteCount }
        case .newest:
            func latest(_ item: DownloadedManga) -> Date { item.chapters.map(\.downloadedAt).max() ?? .distantPast }
            return items.sorted { latest($0) > latest($1) }
        }
    }
}

private struct DownloadJobRow: View {
    let job: DownloadJob
    let isPaused: Bool
    let waitsForWiFi: Bool
    let restsUntil: Date?

    private var waitingText: String {
        if isPaused { return "Paused" }
        if waitsForWiFi { return "Waiting for Wi-Fi" }
        if let restsUntil { return "The site asks for a break. Goes on at \(restsUntil.formatted(date: .omitted, time: .shortened))" }
        return "Waiting…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(PersonalLooks.shared.title(for: job.manga.key, original: job.manga.title)).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(job.chapter.displayTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            switch job.state {
            case .queued:
                Text(waitingText).font(.caption).foregroundStyle(.secondary)
            case let .running(done, total):
                if total > 0 {
                    ProgressView(value: Double(done), total: Double(total)) {
                        Text("\(done) of \(total) pages").font(.caption)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                }
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
    }
}
