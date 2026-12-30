import SwiftUI

/// Your own stars for titles, 1 to 5. Kept like notes, so the newest one wins in backups and sync.
@MainActor
final class PersonalRatings: ObservableObject {
    static let shared = PersonalRatings(filename: "ratings.json")
    nonisolated static let most = 5

    private let store: NotesStore

    /// Nil keeps them in memory only (tests).
    init(filename: String?) { store = NotesStore(filename: filename) }

    var all: [String: MangaNote] { store.notes }

    /// 0 when the title isn't rated.
    func stars(for mangaKey: String) -> Int {
        min(max(Int(store.text(for: mangaKey)) ?? 0, 0), Self.most)
    }

    func set(_ stars: Int, for mangaKey: String, now: Date = Date()) {
        objectWillChange.send()
        store.set(stars > 0 ? String(min(stars, Self.most)) : "", for: mangaKey, now: now)
    }

    func merge(_ incoming: [String: MangaNote]) {
        objectWillChange.send()
        store.merge(incoming)
    }

    /// Takes the stars along when a title moves to another site.
    func move(from oldKey: String, to newKey: String) {
        let stars = stars(for: oldKey)
        guard oldKey != newKey, stars > 0 else { return }
        if self.stars(for: newKey) == 0 { set(stars, for: newKey) }
        set(0, for: oldKey)
    }
}

/// Five stars to tap. Tapping the same star again takes the rating away.
struct RatingStars: View {
    let mangaKey: String
    @ObservedObject private var ratings = PersonalRatings.shared

    private func rate(_ stars: Int) {
        ratings.set(stars, for: mangaKey)
        let key = mangaKey
        Task { await Tracker.starsChanged(stars, mangaKey: key) }
    }

    var body: some View {
        let stars = ratings.stars(for: mangaKey)
        HStack(spacing: 2) {
            ForEach(1...PersonalRatings.most, id: \.self) { star in
                Button {
                    rate(star == stars ? 0 : star)
                } label: {
                    Image(systemName: star <= stars ? "star.fill" : "star")
                        .foregroundStyle(star <= stars ? Color.yellow : Color.secondary)
                        .frame(minWidth: 30, minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("My rating")
        .accessibilityValue(stars == 0 ? "Not rated" : "\(stars) of \(PersonalRatings.most) stars")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: rate(min(stars + 1, PersonalRatings.most))
            case .decrement: rate(max(stars - 1, 0))
            @unknown default: break
            }
        }
    }
}
