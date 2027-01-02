import UIKit
import XCTest
@testable import Kotatsu

final class LocalSeriesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("LocalSeries-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ paths: String...) throws {
        for path in paths {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var data = Data([1, 2, 3])
            if url.pathExtension == "cbz" {
                var zip = ZipWriter()
                zip.add(name: "2.jpg", data: Data(path.utf8))
                zip.add(name: "1.jpg", data: Data([9]))
                zip.add(name: "ComicInfo.xml", data: Data("<ComicInfo><Series>Other</Series><Writer>Ann</Writer></ComicInfo>".utf8))
                data = zip.finish()
            }
            try data.write(to: url)
        }
    }

    private func folder(_ name: String) -> URL { root.appendingPathComponent(name, isDirectory: true) }

    func testChaptersOfAFolder() throws {
        try write("Moon/Chapter 10.cbz", "Moon/Chapter 2.cbz", "Moon/Chapter 1/01.jpg", "Moon/cover.png", "Moon/notes.txt", "Moon/Empty/readme.txt")
        let chapters = LocalSeries.chapters(of: "Moon/", in: root)
        XCTAssertEqual(chapters.map(\.id), ["Moon/Chapter 1/|", "Moon/Chapter 2.cbz|", "Moon/Chapter 10.cbz|"])
        XCTAssertEqual(chapters.map(\.title), ["Chapter 1", "Chapter 2", "Chapter 10"])
        XCTAssertEqual(chapters.map(\.chapterNumber), ["1", "2", "10"])
        XCTAssertEqual(LocalSeries.coverPicture(of: folder("Moon"))?.lastPathComponent, "cover.png")

        try write("Loose/2.jpg", "Loose/10.jpg")
        XCTAssertEqual(LocalSeries.chapters(of: "Loose/", in: root).map(\.id), ["Loose/|"])
        XCTAssertEqual(LocalSeries.pictures(in: folder("Loose")).map(\.lastPathComponent), ["2.jpg", "10.jpg"])
    }

    func testAPickedFolderIsOneTitleOrMany() throws {
        try write("Shelf/A/1.cbz", "Shelf/B/Chapter 1/1.jpg", "Shelf/Empty/readme.txt", "Book/Chapter 1/1.jpg", "Book/Chapter 2/1.jpg")
        XCTAssertEqual(Set(LocalSeries.titles(in: folder("Shelf")).map(\.lastPathComponent)), ["A", "B"])
        XCTAssertEqual(LocalSeries.titles(in: folder("Shelf/A")).map(\.lastPathComponent), ["A"])
        XCTAssertEqual(LocalSeries.titles(in: folder("Book")).map(\.lastPathComponent), ["Book"])
        XCTAssertTrue(LocalSeries.titles(in: folder("Shelf/Empty")).isEmpty)
    }

    func testImportedFolderIsReadAndDeleted() async throws {
        // Long names that only differ at the end must not share their unpacked pages.
        let name = "Folder test \(UUID().uuidString)", long = String(repeating: "a long name ", count: 10)
        try write("\(name)/\(long)1.cbz", "\(name)/\(long)2.cbz", "\(name)/notes.txt")
        XCTAssertEqual(try LocalSeries.importFolder(at: folder(name)), [name])
        let id = name + "/"
        defer { LocalRepository.delete(fileName: id) }

        let repository = LocalRepository()
        let listed = try await repository.listManga(query: name, order: .alphabetical, page: 0)
        XCTAssertEqual(listed.map(\.id), [id])
        XCTAssertEqual(listed.first?.title, name)
        XCTAssertNotNil(listed.first?.coverURL)
        let details = try await repository.mangaDetails(id: id)
        XCTAssertEqual(details.manga.title, name)
        XCTAssertEqual(details.manga.authors, ["Ann"])
        XCTAssertEqual(details.chapters.count, 2)
        for (index, chapter) in details.chapters.enumerated() {
            let pages = try await repository.chapterPages(chapterID: chapter.id)
            XCTAssertEqual(pages.count, 2)
            XCTAssertEqual(try Data(contentsOf: pages[1].url), Data("\(name)/\(long)\(index + 1).cbz".utf8))
        }

        LocalRepository.delete(fileName: id)
        let left = try await repository.listManga(query: name, order: .alphabetical, page: 0)
        XCTAssertTrue(left.isEmpty)
        XCTAssertThrowsError(try LocalSeries.importFolder(at: root.appendingPathComponent("missing", isDirectory: true)))
    }
}
