import XCTest
@testable import Kotatsu

@MainActor
final class PageSearchTests: XCTestCase {
    func testFindsWordsWithoutMindingCapitalsOrMarks() {
        let pages = [["I'M THE KING", "Café, now!"], [], ["on the road", "私は 学校に行きます。"]]
        func found(_ query: String) -> [String] {
            PageSearch.matches(for: query, chapterID: "c", pages: pages).map { "\($0.pageIndex).\($0.bubble)" }
        }
        XCTAssertEqual(found("i’m the  king"), ["0.0"])
        XCTAssertEqual(found("cafe now"), ["0.1"])
        XCTAssertEqual(found("the"), ["0.0", "2.0"])
        XCTAssertEqual(found("hero"), [])
        XCTAssertEqual(found("は学校"), ["2.1"])
        XCTAssertEqual(found("k"), [])
        XCTAssertEqual(found(" "), [])
    }

    func testReadsEachPageOnlyOnce() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pages = (0..<3).map { Page(index: $0, url: folder.appendingPathComponent("\($0).jpg")) }
        PageSearch.save([["first"]], in: folder)
        var read: [String] = []
        let model = PageSearchModel { url in
            read.append(url.lastPathComponent)
            return [url.lastPathComponent]
        }
        model.find("jpg")
        await model.prepare([(id: "c", pages: pages)])
        XCTAssertEqual(model.matches["c"]?.map(\.pageIndex), [1, 2])
        XCTAssertEqual(read, ["1.jpg", "2.jpg"])
        XCTAssertEqual(model.text["c"], [["first"], ["1.jpg"], ["2.jpg"]])
        XCTAssertEqual(model.pagesRead, 3)
        XCTAssertTrue(model.isDone)
        XCTAssertEqual(PageSearch.savedText(in: folder).count, 3)
        await model.prepare([(id: "c", pages: pages)])
        XCTAssertEqual(read.count, 2)
    }
}
