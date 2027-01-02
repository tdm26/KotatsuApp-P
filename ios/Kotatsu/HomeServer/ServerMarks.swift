import Foundation

/// Read marks on their way to a Komga server. They wait here while the server can't be reached, for example for chapters
/// that were downloaded and read away from home.
@MainActor
final class ServerMarks {
    typealias Send = @MainActor (_ mangaKey: String, _ chapterID: String, _ read: Bool) async throws -> Void

    static let shared = ServerMarks(send: KomgaRepository.sendMark)
    private static let key = "kotatsu.home-server.marks.v1"

    /// By title and chapter; true is read, false is unread again.
    private(set) var waiting: [String: [String: Bool]]
    private let defaults: UserDefaults
    private let send: Send
    private var isSending = false

    init(defaults: UserDefaults = .standard, send: @escaping Send) {
        self.defaults = defaults
        self.send = send
        waiting = defaults.dictionary(forKey: Self.key) as? [String: [String: Bool]] ?? [:]
    }

    func add(mangaKey: String, chapterIDs: [String], read: Bool) {
        for id in chapterIDs { waiting[mangaKey, default: [:]][id] = read }
        save()
    }

    func isWaiting(mangaKey: String, chapterID: String) -> Bool { waiting[mangaKey]?[chapterID] != nil }

    /// Sends everything that waits. A server that doesn't answer keeps its marks for the next time.
    func sendAll() async {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }
        var unreachable = Set<String>()
        while let title = waiting.keys.sorted().first(where: { !unreachable.contains(Self.server(of: $0)) }),
              let mark = waiting[title]?.min(by: { $0.key < $1.key }) {
            do {
                try await send(title, mark.key, mark.value)
            } catch {
                AppLog.record("A read mark didn't reach the home server: \(error.userMessage)")
                guard Self.isRefused(error) else {
                    unreachable.insert(Self.server(of: title))
                    continue
                }
            }
            // It may have been changed again meanwhile; then the new one goes next.
            if waiting[title]?[mark.key] == mark.value { remove(title, mark.key) }
        }
    }

    private func remove(_ title: String, _ chapter: String) {
        waiting[title]?[chapter] = nil
        if waiting[title]?.isEmpty == true { waiting[title] = nil }
        save()
    }

    private func save() { defaults.set(waiting.isEmpty ? nil : waiting, forKey: Self.key) }

    nonisolated static func server(of mangaKey: String) -> String {
        mangaKey.lastIndex(of: ":").map { String(mangaKey[..<$0]) } ?? mangaKey
    }

    /// The book or the server is gone, so sending it again won't help.
    nonisolated static func isRefused(_ error: Error) -> Bool {
        switch error as? RepositoryError {
        case .unavailable?: return true
        case let .requestFailed(message)?: return message.contains("returned HTTP 404") || message.contains("returned HTTP 400")
        default: return false
        }
    }
}
