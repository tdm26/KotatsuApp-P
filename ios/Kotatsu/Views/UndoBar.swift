import SwiftUI

/// A short message with an Undo button after something was removed. Shown above the tab bar.
@MainActor
final class UndoCenter: ObservableObject {
    static let shared = UndoCenter()

    struct Offer: Identifiable {
        let id = UUID()
        let message: String
        let undo: () -> Void
    }

    static let seconds: UInt64 = 7

    @Published private(set) var current: Offer?

    /// A newer removal takes the place of the one before it.
    func offer(_ message: String, undo: @escaping () -> Void) {
        current = Offer(message: message, undo: undo)
    }

    func undo() {
        current?.undo()
        current = nil
    }

    func dismiss(_ id: UUID) {
        if current?.id == id { current = nil }
    }
}

extension UndoCenter {
    /// Removes titles from the library with a way back.
    func remove(_ keys: Set<String>, from library: LibraryStore) {
        let removed = library.entries.enumerated().filter { keys.contains($0.element.id) }.map { (index: $0.offset, entry: $0.element) }
        guard let first = removed.first?.entry else { return }
        library.remove(mangaKeys: keys)
        let name = PersonalLooks.shared.title(for: first.id, original: first.manga.title)
        offer(removed.count == 1 ? "Removed \(name)" : "Removed \(removed.count) titles") {
            library.restore(removed)
        }
    }

    func remove(_ progress: ReadingProgress, from history: ReadingProgressStore) {
        remove([progress.mangaKey], from: history)
    }

    func remove(_ keys: Set<String>, from history: ReadingProgressStore) {
        let removed = history.entries.filter { keys.contains($0.mangaKey) }
        guard let first = removed.first else { return }
        history.remove(history: keys, readMarks: [])
        let name = PersonalLooks.shared.title(for: first.mangaKey, original: first.mangaTitle)
        offer(removed.count == 1 ? "Removed \(name) from History" : "Removed \(removed.count) titles from History") {
            removed.forEach { history.restore($0) }
        }
    }
}

struct UndoBarModifier: ViewModifier {
    @ObservedObject private var center = UndoCenter.shared
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let offer = center.current {
                    HStack(spacing: 12) {
                        Text(offer.message).font(.subheadline).lineLimit(2)
                        Spacer(minLength: 8)
                        Button("Undo") { center.undo() }
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 480)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                    .padding(.horizontal)
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: offer.id) {
                        UIAccessibility.post(notification: .announcement, argument: "\(offer.message). Undo is available.")
                        // Finding the button takes longer with VoiceOver.
                        try? await Task.sleep(nanoseconds: UndoCenter.seconds * (voiceOver ? 4 : 1) * 1_000_000_000)
                        if !Task.isCancelled { center.dismiss(offer.id) }
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: center.current?.id)
    }
}
