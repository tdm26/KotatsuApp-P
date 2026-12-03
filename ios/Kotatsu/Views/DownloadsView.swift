import SwiftUI

/// Downloaded chapters for offline reading plus the active download queue.
struct DownloadsView: View {
    @EnvironmentObject private var downloads: DownloadManager

    var body: some View {
        NavigationStack {
            List {
                if !downloads.queue.isEmpty {
                    Section {
                        ForEach(downloads.queue) { job in
                            DownloadJobRow(job: job)
                                .swipeActions {
                                    Button(role: .destructive) {
                                        downloads.cancel(job.id)
                                    } label: {
                                        Label("Cancel", systemImage: "xmark")
                                    }
                                }
                        }
                    } header: {
                        HStack {
                            Text("Downloading")
                            Spacer()
                            if downloads.queue.contains(where: { if case .failed = $0.state { return true } else { return false } }) {
                                Button("Retry failed") { downloads.retryFailed() }
                                    .font(.caption)
                            }
                            Button("Cancel all", role: .destructive) { downloads.cancelAll() }
                                .font(.caption)
                        }
                    } footer: {
                        Text("Keep the app open while downloading. iPhone pauses downloads shortly after you leave the app.")
                    }
                }

                if downloads.library.isEmpty && downloads.queue.isEmpty {
                    ContentUnavailableView {
                        Label("No downloads", systemImage: "arrow.down.circle")
                    } description: {
                        Text("Open a manga and swipe left on a chapter, or use the ••• menu, to save chapters for reading without internet.")
                    }
                    .listRowBackground(Color.clear)
                } else if !downloads.library.isEmpty {
                    Section {
                        ForEach(downloads.library) { item in
                            NavigationLink(value: item.manga) {
                                MangaRow(manga: item.manga, subtitle: "\(item.chapters.count) chapters · \(item.byteCount.byteString)")
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    downloads.deleteManga(item.manga)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        Text("Saved on this iPhone")
                    } footer: {
                        Text("Total: \(downloads.totalBytes.byteString)")
                    }
                }
            }
            .navigationTitle("Downloads")
            .navigationDestination(for: Manga.self) { MangaDetailsView(manga: $0) }
            .refreshable { downloads.reloadFromDisk() }
        }
    }
}

private struct DownloadJobRow: View {
    let job: DownloadJob

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(job.manga.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(job.chapter.displayTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            switch job.state {
            case .queued:
                Text("Waiting…").font(.caption).foregroundStyle(.secondary)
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
