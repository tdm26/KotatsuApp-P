import SwiftUI

/// Finds the library's titles on a tracking service, so they don't have to be linked one by one.
@MainActor
final class LinkLibraryViewModel: ObservableObject {
    struct Item: Identifiable {
        enum State: Equatable { case waiting, searching, found, notFound, failed(String) }

        let manga: Manga
        /// The highest chapter read here, nil for a title that wasn't started.
        let read: Int?
        var state = State.waiting
        var match: TrackMedia?
        var isChosen = false
        var id: String { manga.key }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var isWorking = false
    @Published private(set) var status: String?
    @Published private(set) var hasSearched = false

    private let tracker: Tracker

    init(tracker: Tracker) { self.tracker = tracker }

    var chosenCount: Int { items.filter(\.isChosen).count }

    /// Lists the titles that aren't linked yet, started ones first.
    func load(library: LibraryStore, progress: ReadingProgressStore) async {
        guard items.isEmpty else { return }
        var list: [Item] = []
        let hidden = PrivateCategories.shared.hidden(in: library.entries)
        for entry in library.entries where !hidden.contains(entry.id) && tracker.links[entry.id] == nil && entry.manga.sourceID != LocalRepository.source.id {
            let read = await Self.highestRead(entry.id, progress: progress)
            list.append(Item(manga: entry.manga, read: read))
        }
        items = list.filter { $0.read != nil } + list.filter { $0.read == nil }
    }

    /// From the read marks when the chapter list was saved before, otherwise from the reading place.
    private static func highestRead(_ key: String, progress: ReadingProgressStore) async -> Int? {
        let place = progress.progress(for: key)
        let marks = progress.readChapters[key] ?? []
        guard place != nil || !marks.isEmpty else { return nil }
        var highest = 0
        if let place, let number = Tracker.chapterProgress(place.chapter) {
            highest = place.isChapterFinished ? number : number - 1
        }
        if !marks.isEmpty, let saved = await DetailsCache.shared.load(key: key) {
            highest = max(highest, saved.details.chapters.filter { marks.contains($0.id) }.compactMap(Tracker.chapterProgress).max() ?? 0)
        }
        return max(highest, 0)
    }

    /// One title at a time: the services limit how often they can be asked.
    func search() async {
        isWorking = true
        defer { isWorking = false; status = nil }
        for (offset, id) in items.filter({ $0.state != .found }).map(\.id).enumerated() {
            guard !Task.isCancelled, tracker.isSignedIn, let index = items.firstIndex(where: { $0.id == id }) else { break }
            status = "Looking up \(offset + 1)…"
            items[index].state = .searching
            let result: Item.State
            var match: TrackMedia?
            do {
                match = Self.bestMatch(for: items[index].manga.title, in: try await tracker.search(items[index].manga.title))
                result = match == nil ? .notFound : .found
            } catch {
                result = Task.isCancelled ? .waiting : .failed(error.userMessage)
            }
            items[index].state = result
            items[index].match = match
            // A title that wasn't started would show up as "Reading" on the user's list, so that's up to them.
            items[index].isChosen = match != nil && items[index].read != nil
            try? await Task.sleep(nanoseconds: tracker.backend.pause)
        }
        hasSearched = !Task.isCancelled
    }

    func toggle(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].match != nil else { return }
        items[index].isChosen.toggle()
    }

    /// Links the chosen titles and takes them off the list. Returns a message for the user.
    func linkChosen() async -> String {
        isWorking = true
        defer { isWorking = false; status = nil }
        let chosen = items.filter(\.isChosen)
        var linked = 0, failed = 0
        for item in chosen {
            guard !Task.isCancelled, tracker.isSignedIn, let match = item.match else { break }
            status = "Linking \(linked + failed + 1) of \(chosen.count)…"
            await tracker.link(mangaKey: item.id, media: match, readChapters: item.read ?? 0)
            if tracker.links[item.id] != nil {
                linked += 1
                items.removeAll { $0.id == item.id }
            } else {
                failed += 1
            }
            try? await Task.sleep(nanoseconds: tracker.backend.pause)
        }
        var message = "Linked \(counted(linked, "title"))."
        if linked < chosen.count { message += " \(chosen.count - linked) could not be linked. \(tracker.lastError ?? "Try again later.")" }
        return message
    }

    /// The entry with (nearly) the same name, also among its other names. Novels don't count: they often share the name.
    nonisolated static func bestMatch(for title: String, in results: [TrackMedia]) -> TrackMedia? {
        var best: (media: TrackMedia, score: Double)?
        for media in results where !media.isNovel {
            let names = [media.title, media.nativeTitle].compactMap { $0 } + media.otherTitles
            let score = names.map { AlternativesViewModel.similarity(title, $0) }.max() ?? 0
            if score >= 0.9, score > (best?.score ?? 0) { best = (media, score) }
        }
        return best?.media
    }
}

struct LinkLibraryView: View {
    @ObservedObject var tracker: Tracker
    @StateObject private var viewModel: LinkLibraryViewModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @State private var work: Task<Void, Never>?
    @State private var message: String?

    init(tracker: Tracker) {
        self.tracker = tracker
        _viewModel = StateObject(wrappedValue: LinkLibraryViewModel(tracker: tracker))
    }

    var body: some View {
        List {
            Section {
                Button(viewModel.hasSearched ? "Search again" : "Find my titles on \(tracker.name)") {
                    work = Task { await viewModel.search() }
                }
                .disabled(viewModel.isWorking || viewModel.items.isEmpty)
                if let status = viewModel.status {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Nothing changes on \(tracker.name) until you tap Link. Titles are then added to your list there with the chapters you've read; a higher number already there stays. Titles you haven't started aren't ticked, because they'd be added as Reading.")
            }
            Section {
                if viewModel.items.isEmpty {
                    Text("Every title in your library is linked.").foregroundStyle(.secondary)
                }
                ForEach(viewModel.items) { item in
                    Button { viewModel.toggle(item.id) } label: { LinkLibraryRow(item: item) }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isWorking || item.match == nil)
                        .accessibilityAddTraits(item.isChosen ? .isSelected : [])
                }
            }
        }
        .navigationTitle("Link library")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Link \(viewModel.chosenCount)") {
                    work = Task { message = await viewModel.linkChosen() }
                }
                .disabled(viewModel.isWorking || viewModel.chosenCount == 0)
            }
        }
        .task { await viewModel.load(library: library, progress: progressStore) }
        .onDisappear { work?.cancel() }
        .alert(tracker.name, isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }
}

private struct LinkLibraryRow: View {
    let item: LinkLibraryViewModel.Item

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: item.manga.coverURL)
                .frame(width: 44, height: 62)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(PersonalLooks.shared.title(for: item.id, original: item.manga.title))
                    .font(.subheadline.weight(.medium)).lineLimit(2)
                Text(readText).font(.caption).foregroundStyle(.secondary)
                stateText.font(.caption).lineLimit(2)
            }
            Spacer(minLength: 0)
            if item.state == .searching {
                ProgressView()
            } else if item.match != nil {
                Image(systemName: item.isChosen ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isChosen ? Color.accentColor : Color.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private var readText: String {
        guard let read = item.read else { return "Not started" }
        return read > 0 ? "Read up to chapter \(read)" : "Started"
    }

    private var stateText: Text {
        switch item.state {
        case .waiting, .searching: return Text("")
        case .found: return Text("Matches \(item.match?.title ?? "")").foregroundStyle(.green)
        case .notFound: return Text("No sure match. Link it from the title's ••• menu.").foregroundStyle(.orange)
        case let .failed(reason): return Text(reason).foregroundStyle(.red)
        }
    }
}
