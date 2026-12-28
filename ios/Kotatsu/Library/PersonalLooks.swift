import PhotosUI
import SwiftUI

/// Your own names and covers for titles. Only what's shown changes: searching other sites, moving and
/// tracking keep using the site's name.
@MainActor
final class PersonalLooks: ObservableObject {
    static let shared = PersonalLooks()

    /// Names are kept like notes, so the newest one wins in backups and sync.
    private let nameStore: NotesStore
    /// Picture file names by title. Covers stay on this device.
    @Published private(set) var covers: [String: String]
    private let coverFile: JSONFileStore<[String: String]>?
    private let folder: URL

    /// Pass `inMemory` to keep names and the list of covers off the disk (tests).
    init(inMemory: Bool = false, folder: URL? = nil) {
        nameStore = NotesStore(filename: inMemory ? nil : "custom-titles.json")
        coverFile = inMemory ? nil : JSONFileStore(filename: "custom-covers.json")
        covers = coverFile?.load() ?? [:]
        self.folder = folder ?? AppPaths.dataDirectory.appendingPathComponent("Covers", isDirectory: true)
    }

    var names: [String: MangaNote] { nameStore.notes }

    /// Empty when the site's name is used.
    func name(for mangaKey: String) -> String { nameStore.text(for: mangaKey) }

    func title(for mangaKey: String, original: String) -> String {
        let name = name(for: mangaKey)
        return name.isEmpty ? original : name
    }

    func coverURL(for mangaKey: String) -> URL? {
        covers[mangaKey].map { folder.appendingPathComponent($0) }
    }

    /// The title as it's shown: with your name and cover, if it has them.
    func apply(_ manga: Manga) -> Manga {
        let name = name(for: manga.key), cover = coverURL(for: manga.key)
        guard !name.isEmpty || cover != nil else { return manga }
        return Manga(
            id: manga.id, sourceID: manga.sourceID, title: name.isEmpty ? manga.title : name, description: manga.description,
            coverURL: cover ?? manga.coverURL, contentRating: manga.contentRating, webURL: manga.webURL,
            tags: manga.tags, authors: manga.authors, status: manga.status
        )
    }

    func setName(_ name: String, for mangaKey: String, now: Date = Date()) {
        objectWillChange.send()
        nameStore.set(name, for: mangaKey, now: now)
    }

    func mergeNames(_ incoming: [String: MangaNote]) {
        objectWillChange.send()
        nameStore.merge(incoming)
    }

    /// Nil goes back to the site's cover. Returns false when the picture couldn't be saved.
    @discardableResult
    func setCover(_ image: UIImage?, for mangaKey: String) -> Bool {
        var fileName: String?
        if let image {
            // A new name each time, because pictures are cached by address.
            let name = UUID().uuidString + ".jpg"
            guard let data = Self.coverSized(image).jpegData(compressionQuality: 0.85) else { return false }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            } catch {
                return false
            }
            fileName = name
        }
        let old = coverURL(for: mangaKey)
        covers[mangaKey] = fileName
        coverFile?.save(covers)
        if let old { try? FileManager.default.removeItem(at: old) }
        return true
    }

    /// Takes your name and cover along when a title moves to another site.
    func move(from oldKey: String, to newKey: String) {
        guard oldKey != newKey else { return }
        let name = name(for: oldKey)
        if !name.isEmpty, self.name(for: newKey).isEmpty {
            setName(name, for: newKey)
            setName("", for: oldKey)
        }
        if let cover = covers[oldKey], covers[newKey] == nil {
            covers[newKey] = cover
            covers[oldKey] = nil
            coverFile?.save(covers)
        }
    }

    /// The top of a long webtoon page, and never bigger than a cover needs to be.
    nonisolated static func coverRect(for size: CGSize) -> CGRect {
        CGRect(x: 0, y: 0, width: size.width, height: size.height > size.width * 1.7 ? size.width * 1.4 : size.height)
    }

    private static func coverSized(_ image: UIImage) -> UIImage {
        let part = coverRect(for: image.size)
        guard part.width > 0, part.height > 0 else { return image }
        let scale = min(1, 800 / part.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: part.width * scale, height: part.height * scale), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale))
        }
    }
}

struct EditLooksSheet: View {
    let manga: Manga
    @State private var name: String
    @State private var picked: PhotosPickerItem?
    @State private var newCover: UIImage?
    @State private var usesOriginalCover = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    private let looks = PersonalLooks.shared

    init(manga: Manga) {
        self.manga = manga
        _name = State(initialValue: PersonalLooks.shared.name(for: manga.key))
    }

    private var hasOwnCover: Bool { newCover != nil || (looks.covers[manga.key] != nil && !usesOriginalCover) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField(manga.title, text: $name, axis: .vertical)
                        if !name.isEmpty {
                            Button { name = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Clear name")
                        }
                    }
                } header: {
                    Text("Name")
                } footer: {
                    Text("Leave it empty for the site's name: \(manga.title)")
                }
                Section {
                    HStack(spacing: 16) {
                        cover
                            .frame(width: 84, height: 118)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 14) {
                            PhotosPicker(selection: $picked, matching: .images) {
                                Text("Choose from Photos")
                            }
                            if hasOwnCover {
                                Button("Use the site's cover") {
                                    newCover = nil
                                    picked = nil
                                    usesOriginalCover = true
                                }
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                    if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
                } header: {
                    Text("Cover")
                } footer: {
                    Text("To use a page, open it in the reader and pick Use as cover in its page tools. Names are included in backups and sync. Covers stay on this device.")
                }
            }
            .navigationTitle("Name and cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .task(id: picked) {
                guard let picked else { return }
                problem = nil
                if let data = try? await picked.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    newCover = image
                    usesOriginalCover = false
                } else if !Task.isCancelled {
                    problem = "This picture couldn't be opened."
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var cover: some View {
        if let newCover {
            Color.clear.overlay { Image(uiImage: newCover).resizable().scaledToFill() }
        } else {
            let own = usesOriginalCover ? nil : looks.coverURL(for: manga.key)
            CoverImage(url: own ?? manga.coverURL).id(usesOriginalCover)
        }
    }

    private func save() {
        // The site's own name typed in again isn't a name of your own.
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        looks.setName(trimmed == manga.title ? "" : trimmed, for: manga.key)
        if let newCover {
            guard looks.setCover(newCover, for: manga.key) else {
                problem = "The cover couldn't be saved."
                return
            }
        } else if usesOriginalCover {
            looks.setCover(nil, for: manga.key)
        }
        dismiss()
    }
}
