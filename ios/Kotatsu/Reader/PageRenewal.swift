import Foundation

/// Gets new addresses for a chapter's pages. On many sites they only work for a while, so after a break with the
/// chapter open, the pages that weren't loaded yet would all fail, however often they're tried.
@MainActor
final class PageRenewal {
    /// Addresses younger than this aren't what's wrong.
    static let youngest: TimeInterval = 60

    private var pages: [Page] = []
    private var fetch: (() async throws -> [Page])?
    private var listedAt = Date.distantPast
    private var renewed: [URL: Page] = [:]
    private var running: Task<Bool, Never>?
    /// Goes up with every chapter, so an answer for the one before is left out.
    private var chapterCount = 0

    /// A chapter was opened. `fetch` is nil for one on this device.
    func begin(_ pages: [Page], listedAt: Date = Date(), fetch: (() async throws -> [Page])?) {
        self.pages = pages
        self.fetch = fetch
        self.listedAt = listedAt
        renewed = [:]
        running = nil
        chapterCount += 1
    }

    /// The page with the newest address known for it.
    func newest(_ page: Page) -> Page { renewed[page.url] ?? page }

    /// Another address for a page that didn't load from `failed`, or nil when there is none.
    func renew(_ page: Page, failed: URL, now: Date = Date()) async -> Page? {
        if newest(page).url != failed { return newest(page) }
        guard let fetch, !NetworkStatus.shared.isOffline, now.timeIntervalSince(listedAt) >= Self.youngest || running != nil else { return nil }
        // Several pages on the screen fail together; the site is asked once.
        let task = running ?? Task { [chapterCount] in
            let fresh = try? await fetch()
            guard chapterCount == self.chapterCount else { return false }
            running = nil
            guard let fresh else { return false }
            listedAt = Date()
            // With another number of pages it's unclear which is which.
            guard fresh.count == pages.count else { return false }
            renewed = Dictionary(zip(pages, fresh).map { ($0.url, $1) }, uniquingKeysWith: { first, _ in first })
            return true
        }
        running = task
        guard await task.value else { return nil }
        let found = newest(page)
        return found.url == failed ? nil : found
    }
}
