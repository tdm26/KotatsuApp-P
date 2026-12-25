import SwiftUI

/// The user's own note about a title. An empty text marks a removed note, so removing syncs too.
struct MangaNote: Codable, Equatable, Sendable {
    var text: String
    var updatedAt: Date
}

@MainActor
final class NotesStore: ObservableObject {
    static let shared = NotesStore()

    @Published private(set) var notes: [String: MangaNote]
    private let file: JSONFileStore<[String: MangaNote]>?

    /// Pass nil to keep notes in memory only (tests).
    init(filename: String? = "notes.json") {
        file = filename.map { JSONFileStore(filename: $0) }
        notes = file?.load() ?? [:]
    }

    func text(for mangaKey: String) -> String { notes[mangaKey]?.text ?? "" }

    func set(_ text: String, for mangaKey: String, now: Date = Date()) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != self.text(for: mangaKey) else { return }
        notes[mangaKey] = MangaNote(text: trimmed, updatedAt: now)
        file?.save(notes)
    }

    /// Takes notes from a backup or another device; the newest version of each note wins.
    func merge(_ incoming: [String: MangaNote]) {
        var changed = false
        for (key, note) in incoming where note.updatedAt > (notes[key]?.updatedAt ?? .distantPast) {
            notes[key] = note
            changed = true
        }
        if changed { file?.save(notes) }
    }
}

struct NoteEditorSheet: View {
    let mangaKey: String
    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(mangaKey: String) {
        self.mangaKey = mangaKey
        _text = State(initialValue: NotesStore.shared.text(for: mangaKey))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Where you left off, who recommended it, …", text: $text, axis: .vertical)
                        .lineLimit(5...14)
                } footer: {
                    Text("Only you see this. It's included in iPhone backups and sync.")
                }
            }
            .navigationTitle("My note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        NotesStore.shared.set(text, for: mangaKey)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
