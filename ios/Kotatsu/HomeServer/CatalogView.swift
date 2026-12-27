import SwiftUI

/// A page of a home server's catalog: its folders and comics, or the title itself when the page holds nothing but comics.
struct CatalogView: View {
    let repository: CatalogRepository
    /// The page as a title; nil for the catalog's first page.
    var manga: Manga?

    @State private var folder: CatalogRepository.Folder?
    @State private var problem: String?
    @State private var isLoadingMore = false
    @State private var query = ""
    @State private var results: [Manga]?
    @State private var fetching: String?
    @State private var message: String?

    var body: some View {
        if let manga, folder?.isTitle == true {
            MangaDetailsView(manga: manga)
        } else if manga == nil {
            page.searchable(text: $query, prompt: "Search \(repository.server.name)")
                .onSubmit(of: .search) { Task { await search() } }
                .onChange(of: query) { _, value in if value.isEmpty { results = nil } }
        } else {
            page
        }
    }

    private var page: some View {
        List {
            if let results {
                ForEach(results) { row($0) }
                if results.isEmpty { Text("Nothing found.").foregroundStyle(.secondary) }
            } else if let folder {
                ForEach(folder.items) { item in
                    switch item {
                    case .folder(let manga): row(manga)
                    case .comic(let chapter, let cover, _): row(repository.single(chapter, cover: cover), isComic: true)
                    case .file(let title, let address, let ending, let cover):
                        Button { Task { await fetch(title, address, ending) } } label: {
                            HStack {
                                label(title, cover: cover)
                                Spacer()
                                if fetching == address.absoluteString { ProgressView() } else { Image(systemName: "arrow.down.circle") }
                            }
                        }
                        .disabled(fetching != nil)
                        .accessibilityHint("Copies this comic to your device")
                    }
                }
                if folder.next != nil {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .task(id: folder.items.count) { await loadMore() }
                }
                if folder.items.isEmpty, folder.next == nil { Text("This page is empty.").foregroundStyle(.secondary) }
            }
            if let problem {
                VStack(alignment: .leading, spacing: 8) {
                    Text(problem).foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                }
            }
        }
        .overlay { if folder == nil, problem == nil { ProgressView() } }
        .navigationTitle(manga?.title ?? repository.server.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { if folder == nil { await load() } }
        .alert("Copy to this device", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func row(_ manga: Manga, isComic: Bool = false) -> some View {
        NavigationLink {
            if isComic || manga.id.hasPrefix("book ") {
                MangaDetailsView(manga: manga)
            } else {
                CatalogView(repository: repository, manga: manga)
            }
        } label: {
            label(manga.title, cover: manga.coverURL)
        }
    }

    private func label(_ title: String, cover: URL?) -> some View {
        HStack(spacing: 12) {
            if let cover {
                CoverImage(url: cover).frame(width: 40, height: 56)
            } else {
                Image(systemName: "folder").frame(width: 40).foregroundStyle(.secondary)
            }
            Text(title).foregroundStyle(.primary).lineLimit(3)
        }
    }

    private func load() async {
        problem = nil
        do {
            folder = try await repository.folder(manga?.id ?? repository.rootPlace)
        } catch is CancellationError {
        } catch {
            problem = error.userMessage
        }
    }

    private func loadMore() async {
        guard !isLoadingMore, let next = folder?.next else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let more = try await repository.folder(next)
            let known = Set(folder?.items.map(\.id) ?? [])
            let fresh = more.items.filter { !known.contains($0.id) }
            folder?.items += fresh
            folder?.next = fresh.isEmpty || more.next == next ? nil : more.next
        } catch is CancellationError {
        } catch {
            folder?.next = nil
            problem = error.userMessage
        }
    }

    private func search() async {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        problem = nil
        do {
            results = try await repository.listManga(query: words, order: .updated, page: 0)
        } catch is CancellationError {
        } catch {
            problem = error.userMessage
        }
    }

    private func fetch(_ title: String, _ address: URL, _ ending: String) async {
        fetching = address.absoluteString
        defer { fetching = nil }
        do {
            let manga = try await repository.download(title: title, address: address, ending: ending)
            message = "\(manga.title) is now in Explore › Your own comics › On this iPhone."
        } catch is CancellationError {
        } catch {
            message = error.userMessage
        }
    }
}
