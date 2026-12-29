import SwiftUI

/// Translation groups whose chapters a title leaves out, like Mihon's excluded scanlators.
final class HiddenGroups: ObservableObject, @unchecked Sendable {
    static let shared = HiddenGroups(filename: "hidden-groups.json")

    struct Entry: Codable, Equatable, Sendable {
        var hidden: Set<String>
        /// Every group seen at the title, so hidden ones can be brought back.
        var known: Set<String>
    }

    /// Update checks read this away from the main thread.
    private let lock = NSLock()
    private var entries: [String: Entry]
    private let store: JSONFileStore<[String: Entry]>?

    /// Nil keeps everything in memory (tests).
    init(filename: String?) {
        store = filename.map { JSONFileStore(filename: $0) }
        entries = store?.load() ?? [:]
    }

    func hidden(for mangaKey: String) -> Set<String> { lock.withLock { entries[mangaKey]?.hidden ?? [] } }

    /// The groups to choose from, by name.
    func groups(for mangaKey: String, chapters: [Chapter]) -> [String] {
        let known = lock.withLock { entries[mangaKey]?.known ?? [] }
        return known.union(Self.names(in: chapters)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    @MainActor
    func set(_ hidden: Set<String>, known: Set<String>, for mangaKey: String) {
        objectWillChange.send()
        change(mangaKey, to: hidden.isEmpty ? nil : Entry(hidden: hidden, known: known.union(hidden)))
    }

    /// The title's chapters without those of hidden groups. When nothing would be left, all of them.
    func visible(_ chapters: [Chapter], of mangaKey: String) -> [Chapter] {
        guard var entry = lock.withLock({ entries[mangaKey] }) else { return chapters }
        let names = Self.names(in: chapters)
        if !names.isSubset(of: entry.known) {
            entry.known.formUnion(names)
            change(mangaKey, to: entry)
        }
        let kept = chapters.filter { $0.scanlator.map { !entry.hidden.contains($0) } ?? true }
        return kept.isEmpty ? chapters : kept
    }

    /// Chapters filled in from another site carry that site's name; those are chosen elsewhere.
    static func names(in chapters: [Chapter]) -> Set<String> {
        Set(chapters.filter { ChapterFills.origin(of: $0.id) == nil }.compactMap(\.scanlator).filter { !$0.isEmpty })
    }

    private func change(_ mangaKey: String, to entry: Entry?) {
        lock.withLock {
            entries[mangaKey] = entry
            store?.save(entries)
        }
    }
}

/// Switches a title's translation groups on and off.
struct HiddenGroupsSheet: View {
    let mangaKey: String
    let chapters: [Chapter]
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var groups: [String] = []
    @State private var hidden: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(groups, id: \.self) { group in
                        Toggle(isOn: Binding(get: { !hidden.contains(group) }, set: { if $0 { hidden.remove(group) } else { hidden.insert(group) } })) {
                            Text(group)
                            if let detail = detail(group) { Text(detail) }
                        }
                        // One group has to stay.
                        .disabled(!hidden.contains(group) && hidden.count == groups.count - 1)
                    }
                } footer: {
                    Text("Chapters of a group you turn off aren't listed, counted, announced or downloaded for this title. A chapter that only this group translated is gone too.")
                }
            }
            .navigationTitle("Translation groups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if hidden != HiddenGroups.shared.hidden(for: mangaKey) {
                            HiddenGroups.shared.set(hidden, known: Set(groups), for: mangaKey)
                            onChange()
                        }
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            groups = HiddenGroups.shared.groups(for: mangaKey, chapters: chapters)
            hidden = HiddenGroups.shared.hidden(for: mangaKey).intersection(groups)
        }
    }

    /// Only for groups that are listed now; the others' chapters aren't kept.
    private func detail(_ group: String) -> String? {
        let own = chapters.filter { $0.scanlator == group }
        guard let last = own.last else { return nil }
        return "\(counted(own.count, "chapter")), up to \(last.displayTitle)"
    }
}
