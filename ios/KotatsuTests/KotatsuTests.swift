import Foundation
import XCTest
@testable import Kotatsu

final class FixtureURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let fixture = Self.fixture(for: url) else {
            client?.urlProtocol(self, didFailWithError: RepositoryError.invalidResponse)
            return
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: fixture)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func fixture(for url: URL) -> Data? {
        let name: String
        switch url.path {
        case "/manga": name = "search"
        case "/manga/safe-manga-1": name = "manga"
        case "/manga/safe-manga-1/feed": name = "feed"
        case "/at-home/server/chapter-1": name = "at-home"
        default: return nil
        }
        return Bundle(for: FixtureURLProtocol.self).url(forResource: name, withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }
}

final class MangaDexRepositoryTests: XCTestCase {
    func testSearchFiltersUnsafeMangaAndKeepsStableIdentity() async throws {
        let repository = makeRepository()
        let manga = try await repository.searchManga(query: "fixture")

        XCTAssertEqual(manga.map(\.id), ["safe-manga-1"])
        XCTAssertEqual(manga.first?.title, "Fixture Reader")
        XCTAssertEqual(manga.first?.coverURL?.absoluteString, "https://uploads.mangadex.org/covers/safe-manga-1/cover.jpg.512.jpg")
    }

    func testDetailsPreserveChapterIdentityAndOrder() async throws {
        let repository = makeRepository()
        let details = try await repository.mangaDetails(id: "safe-manga-1")

        XCTAssertEqual(details.manga.id, "safe-manga-1")
        XCTAssertEqual(details.chapters.map(\.id), ["chapter-1", "chapter-2"])
        XCTAssertEqual(details.chapters.map(\.chapterNumber), ["1", "2"])
    }

    func testPagesPreserveAtHomeOrder() async throws {
        let repository = makeRepository()
        let pages = try await repository.chapterPages(chapterID: "chapter-1")

        XCTAssertEqual(pages.map(\.index), [0, 1, 2])
        XCTAssertEqual(pages.map(\.url.absoluteString), [
            "https://uploads.example.test/at-home/data/fixture-hash/001.jpg",
            "https://uploads.example.test/at-home/data/fixture-hash/002.jpg",
            "https://uploads.example.test/at-home/data/fixture-hash/003.jpg"
        ])
    }

    private func makeRepository() -> MangaDexRepository {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        return MangaDexRepository(
            session: URLSession(configuration: configuration),
            baseURL: URL(string: "https://api.fixture.test")!,
            policy: .safeOnly
        )
    }
}

@MainActor
final class ReadingFlowTests: XCTestCase {
    func testSearchDetailsReaderDataFlow() async {
        let provider = StubRepository()
        let search = SearchViewModel(repository: provider)
        await search.search()
        XCTAssertEqual(search.results.first?.id, "manga-1")

        let details = MangaDetailsViewModel(mangaID: "manga-1", repository: provider)
        await details.load()
        XCTAssertEqual(details.details?.chapters.map(\.id), ["chapter-1"])

        let reader = ReaderViewModel(chapter: details.details!.chapters[0], repository: provider)
        await reader.load()
        XCTAssertEqual(reader.pages.map(\.index), [0, 1])
    }
}

private struct StubRepository: MangaRepository {
    func searchManga(query: String) async throws -> [Manga] {
        [Manga(id: "manga-1", title: "Flow Fixture", description: "", coverURL: nil, contentRating: .safe)]
    }

    func mangaDetails(id: String) async throws -> MangaDetails {
        MangaDetails(
            manga: Manga(id: id, title: "Flow Fixture", description: "", coverURL: nil, contentRating: .safe),
            chapters: [Chapter(id: "chapter-1", title: "Chapter 1", chapterNumber: "1", volumeNumber: nil, publishedAt: nil)]
        )
    }

    func chapterPages(chapterID: String) async throws -> [Page] {
        [
            Page(index: 0, url: URL(string: "https://example.test/1.jpg")!),
            Page(index: 1, url: URL(string: "https://example.test/2.jpg")!)
        ]
    }
}
