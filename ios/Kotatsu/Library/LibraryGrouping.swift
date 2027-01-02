import SwiftUI

/// Splits the library into headed groups, without having to make categories for it.
enum LibraryGrouping: String, CaseIterable, Identifiable, Sendable {
    case none, site, reading, series, author

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "No groups"
        case .site: return "Site"
        case .reading: return "What you've read"
        case .series: return "Ongoing or finished"
        case .author: return "Author"
        }
    }

    struct Group: Identifiable, Equatable {
        let title: String
        var entries: [FavouriteEntry]
        var id: String { title }
    }

    /// Keeps the order of `entries` inside each group. `unread` is nil until a title's chapters are known.
    func groups(_ entries: [FavouriteEntry], authors: (FavouriteEntry) -> [String] = { $0.manga.authors }, siteName: (String) -> String,
                unread: (FavouriteEntry) -> Int?, started: (FavouriteEntry) -> Bool) -> [Group] {
        func grouped(_ title: (FavouriteEntry) -> String) -> [Group] {
            var groups: [Group] = []
            var places: [String: Int] = [:]
            for entry in entries {
                let name = title(entry)
                if let place = places[name] {
                    groups[place].entries.append(entry)
                } else {
                    places[name] = groups.count
                    groups.append(Group(title: name, entries: [entry]))
                }
            }
            return groups
        }
        func ordered(_ groups: [Group], _ titles: [String]) -> [Group] {
            titles.compactMap { title in groups.first { $0.title == title } }
        }

        switch self {
        case .none:
            return [Group(title: "", entries: entries)]
        case .site:
            return grouped { siteName($0.manga.sourceID) }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .author:
            // The same person can be written "ODA Eiichiro" on one site and "Oda Eiichiro" on another.
            var names: [String: String] = [:]
            let groups = grouped { entry in
                let name = authors(entry).first?.trimmingCharacters(in: .whitespaces) ?? ""
                guard !name.isEmpty else { return "" }
                let key = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                if names[key] == nil { names[key] = name }
                return names[key] ?? name
            }
            return groups.filter { !$0.title.isEmpty }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                + groups.filter(\.title.isEmpty).map { Group(title: "Author not known", entries: $0.entries) }
        case .reading:
            return ordered(grouped { entry in
                if !started(entry) { return "Not started" }
                return unread(entry) == 0 ? "Caught up" : "Reading"
            }, ["Reading", "Not started", "Caught up"])
        case .series:
            return ordered(grouped { $0.manga.isFinished ? "Finished" : "Ongoing or not known" }, ["Ongoing or not known", "Finished"])
        }
    }
}

/// A group's name, which opens and closes it.
struct LibraryGroupHeader: View {
    let title: String
    let count: Int
    let isOpen: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Text(title).font(.headline)
                Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count) titles")
        .accessibilityValue(isOpen ? "Open" : "Closed")
        .accessibilityAddTraits(.isHeader)
    }
}
