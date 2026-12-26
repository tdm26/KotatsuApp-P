import SwiftUI

/// Opens a title from its address on a site, pasted into the search or sent by a shortcut.
enum TitleLink {
    /// The address when the text is nothing but one, with or without "https://".
    static func url(in text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let full = text.range(of: "://") == nil ? "https://" + text : text
        guard let url = URL(string: full), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host,
              host.contains("."), !host.hasSuffix("."),
              // "Dr.Stone" and "Re:Zero" are titles.
              url.path.count > 1 else { return nil }
        return url
    }

    static func plainHost(_ host: String?) -> String {
        let host = (host ?? "").lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The title's own address first, then the ones above it: a chapter is usually below its title.
    static func paths(of link: URL, endingInSlash: Bool? = nil) -> [String] {
        let parts = link.path.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return [] }
        let slash = endingInSlash ?? link.absoluteString.hasSuffix("/")
        let lengths = [parts.count] + [parts.count - 1, parts.count - 2].filter { $0 >= 2 }
        return lengths.map { "/" + parts.prefix($0).joined(separator: "/") + (slash ? "/" : "") }
    }

    enum Problem: LocalizedError, Equatable {
        case unknownSite(String), notATitle(String)

        var errorDescription: String? {
            switch self {
            case let .unknownSite(host): return "The app has no site at \(host). You may be able to add it in Settings › Sites and content."
            case let .notATitle(name): return "No title with chapters was found at this address on \(name). Try the address of the title's own page."
            }
        }
    }

    static func sites(for link: URL, in repositories: [MangaRepository]) -> [MangaRepository] {
        let host = plainHost(link.host)
        return repositories.filter { $0.source.domain != nil && plainHost($0.source.domain) == host }
    }

    /// Looks the title up on its site. `known` are the titles you have, to open those rather than a second copy.
    static func find(_ link: URL, in repositories: [MangaRepository], known: [Manga] = []) async throws -> Manga {
        let sites = sites(for: link, in: repositories)
        guard let first = sites.first else { throw Problem.unknownSite(plainHost(link.host)) }
        var failure: Error?
        for site in sites {
            for id in site.titleIDs(for: link) {
                func same(_ manga: Manga) -> Bool {
                    manga.sourceID == site.source.id && manga.id.trimmingCharacters(in: ["/"]) == id.trimmingCharacters(in: ["/"])
                }
                if let own = known.first(where: same) { return own }
                do {
                    let details = try await site.mangaDetails(id: id)
                    if !details.chapters.isEmpty { return details.manga }
                } catch {
                    try Task.checkCancellation()
                    // A robot check or no connection says more than a missing page further up.
                    if failure == nil { failure = error }
                }
            }
        }
        throw failure ?? Problem.notATitle(first.source.name)
    }
}

/// Finds the title, then shows its page in the same place.
struct TitleLinkView: View {
    let link: URL
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.openURL) private var openURL
    @State private var manga: Manga?
    @State private var problem: String?

    var body: some View {
        if let manga {
            MangaDetailsView(manga: manga)
        } else if let problem {
            ContentUnavailableView {
                Label("Couldn't open this link", systemImage: "link")
            } description: {
                Text(problem)
            } actions: {
                Button("Try again") { self.problem = nil }
                    .buttonStyle(.borderedProminent)
                Button("Open in the browser") { openURL(link) }
            }
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Opening the title on \(TitleLink.plainHost(link.host))…").foregroundStyle(.secondary)
            }
            .task {
                do {
                    manga = try await TitleLink.find(link, in: registry.repositories, known: library.entries.map(\.manga))
                } catch {
                    guard !Task.isCancelled else { return }
                    problem = (error as? TitleLink.Problem)?.errorDescription ?? error.userMessage
                }
            }
        }
    }
}
