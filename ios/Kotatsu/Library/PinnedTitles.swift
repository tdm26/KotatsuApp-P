import SwiftUI

/// Library titles that stay on top, whichever way it's sorted. Kept like notes, so the newest change wins in backups and sync.
@MainActor
final class PinnedTitles: ObservableObject {
    static let shared = PinnedTitles(filename: "pinned.json")

    private let store: NotesStore

    /// Nil keeps them in memory only (tests).
    init(filename: String?) { store = NotesStore(filename: filename) }

    var all: [String: MangaNote] { store.notes }

    func contains(_ mangaKey: String) -> Bool { !store.text(for: mangaKey).isEmpty }

    func set(_ isPinned: Bool, for mangaKeys: some Sequence<String>, now: Date = Date()) {
        objectWillChange.send()
        for key in mangaKeys { store.set(isPinned ? "1" : "", for: key, now: now) }
    }

    func merge(_ incoming: [String: MangaNote]) {
        guard !incoming.isEmpty else { return }
        objectWillChange.send()
        store.merge(incoming)
    }

    /// Stays pinned when a title moves to another site.
    func move(from oldKey: String, to newKey: String) {
        guard oldKey != newKey, contains(oldKey) else { return }
        set(true, for: [newKey])
        set(false, for: [oldKey])
    }

    /// The pinned ones first; both parts keep their order.
    func onTop(_ entries: [FavouriteEntry]) -> [FavouriteEntry] {
        let pinned = Set(all.filter { !$0.value.text.isEmpty }.keys)
        guard !pinned.isEmpty else { return entries }
        return entries.filter { pinned.contains($0.id) } + entries.filter { !pinned.contains($0.id) }
    }
}

/// For a library title's menus.
struct PinButton: View {
    let mangaKey: String
    @ObservedObject private var pins = PinnedTitles.shared

    var body: some View {
        let isPinned = pins.contains(mangaKey)
        Button { withAnimation { pins.set(!isPinned, for: [mangaKey]) } } label: {
            Label(isPinned ? "Unpin" : "Pin to the top", systemImage: isPinned ? "pin.slash" : "pin")
        }
    }
}

/// Pins every selected title, or unpins them when all of them are pinned.
struct PinSelectionButton: View {
    let selection: Set<String>
    let onDone: () -> Void
    @ObservedObject private var pins = PinnedTitles.shared

    private var arePinned: Bool { !selection.isEmpty && selection.allSatisfy { pins.contains($0) } }

    var body: some View {
        Button {
            pins.set(!arePinned, for: selection)
            onDone()
        } label: {
            Label(arePinned ? "Unpin" : "Pin to the top", systemImage: arePinned ? "pin.slash" : "pin")
        }
        .disabled(selection.isEmpty)
    }
}

/// On a pinned title's cover.
struct PinMark: View {
    var body: some View {
        Image(systemName: "pin.fill")
            .font(.caption2)
            .foregroundStyle(.white)
            .padding(4)
            .background(Color.black.opacity(0.65), in: Circle())
            .padding(6)
    }
}
