import PDFKit
import UIKit
import XCTest
@testable import Kotatsu

final class SystemArchiveTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SystemArchive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Two chapter folders with small pictures, a ComicInfo.xml and a text file, packed with RAR 7 and 7-Zip.
    private let rar5 = "UmFyIRoHAQAJ78hvCwEFBwQGAQGAgIAAfpWwjycCAwvXAASDAKSDAk6huL+AGwEJbm90ZXMudHh0CgMTUWwyaxAEQh/EylQnVGQy9nA00REXRgtaDUi0MrXgEIP8RI60QSMraZCGoQVmhrS2IjSihKWpGxoangK0NDe0PBUQRobZdqG7Qg2LxL77MMzDDOTePHqPWeq8H7i75AjxM/T8KwIDC54ABLEApIMCNs4fMsAbAQ1Db21pY0luZm8ueG1sCgMTUWwyaxAEQh9GBxtSuTC86J+8RVS4Mrw8SrLhZzTmAalL4gcn1ILeUhUsKAIDC7cABMkApIMC1Bp3EcAbAQpjaDEvMDEucG5nCgMTUWwya+RFOh9GKDTPbYXSDNCAAEhWVmUDFR0aPER+/d3T0BLEtVax7HYenIC8nUUHHhM8J0afNDYBWGFt9ZvKRaxXTSgCAwuUAATJAKSDAl+MCm7AGwEKY2gyLzAxLnBuZwoDE1FsMmsjcDwfQAsR/qttuGDMn2Ohp8+6h6tSDAD9Q5rFKAIDC5MABMgApIMCpMAKV8AbAQpjaDEvMDIucG5nCgMTUWwyaylyOx9CCBD8q5Rs+XJURk29TWvvBoMAsP20OhsCAwsAAQDtgwHAAAEDY2gxCgMTUWwya+RFOh/yUPRgGwIDCwABAO2DAcAAAQNjaDIKAxNebDJrDeegFx13VlEDBQQA"
    private let sevenZip = "N3q8ryccAAQMqTqLXAEAAAAAAAAjAAAAAAAAAFMLzNjgAQ0Aml0AHhDJ5tNy/07OoaACEwz59lAM7kyvIzj0+btTQQVEX6xZlftGA4mEGGtPX0mqBZx9ZJEWhLiCsT/BCupcClIe8KZBZWS/1SFLh6Nc+EYY4DHvS5HsjfZxb6NygTzJZlRPt9ULhNlx9P1dh2SF39yDDwRukaW5ID3soCZ/OiX5HGv0HHDsKUK7Zga2zrmDoOk472W8mDFs9WAmgAAAAIEzB64P1TBoUZck0/6zcBiBQB5EFVDLmXQVjyv2S1+XV0KnL4pVyBvsYkp6AEhbjX1yeVlLQRLg+8Z8DdjrPTRBkoY34T7QT58A5heq8uqjT2YEtdki0enB/PWBY9hm5geOXz7X4D9v4FFs4NAWzIQ/eZnUAjkxzmHvsQDvX3rzj1XYtiEuL1JWBuNAh6P8nx6fFnykrkphwvqASt6qYO1yciH2xeqc19ayxC6nye2+SIjweoQAAAAXBoCiAQmAugAHCwEAASMDAQEFXQAQAAAMgTIKAScQAJYAAA=="
    /// The older kind most CBR files are, with one compressed text file (from the tests of Python's rarfile).
    private let rar4 = "UmFyIRoHAM+QcwAADQAAAAAAAADL+3QgkCwAWgAAAAAIAAADoua3xbBmzD4dNQoApIEAAHN0ZXN0MS50eHQAwAzMzP6M3q//7F81dZIHZeJmluVWSCxXRkA8QuGQBq2HQAIIAAIiOl4DNIMB2E6QXhLs26fUgrayidAuucLZIpicfu4AEPeQP+191hXuqbffhRyNvtLQ2+25QMQ9ewBABwA="

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try XCTUnwrap(Data(base64Encoded: text)).write(to: url)
        return url
    }

    func testReadsRARAnd7z() throws {
        for (name, text) in [("a.cbr", rar5), ("a.cb7", sevenZip)] {
            let url = try file(name, text)
            XCTAssertTrue(SystemArchive.isNeeded(for: url))
            let target = root.appendingPathComponent(name + ".cbz")
            try SystemArchive.convert(url, to: target)
            let zip = try ZipReader(url: target)
            XCTAssertEqual(Set(zip.entries.map(\.name)), ["ComicInfo.xml", "ch1/01.png", "ch1/02.png", "ch2/01.png"], name)
            for entry in zip.entries where LocalRepository.isImage(entry.name) {
                XCTAssertEqual(UIImage(data: try zip.contents(of: entry))?.size, CGSize(width: 4, height: 6), entry.name)
            }
        }
    }

    func testReadsOlderRAR() throws {
        var found: [String: Data] = [:]
        try SystemArchive.read(file("old.cbr", rar4), wanted: { _ in true }) { found[$0] = $1 }
        XCTAssertEqual(found["stest1.txt"]?.count, 2048)
        XCTAssertEqual(found["stest1.txt"]?.prefix(8), Data("000\n001\n".utf8))
    }

    func testImportedRARBecomesACBZ() async throws {
        let name = "Rar test \(UUID().uuidString)"
        let manga = try LocalRepository.importFile(at: file(name + ".cbr", rar5))
        defer { LocalRepository.delete(fileName: manga.id) }
        XCTAssertEqual(manga.id, name + ".cbz")
        let details = try await LocalRepository().mangaDetails(id: manga.id)
        XCTAssertEqual(details.manga.title, "Rar Tale")
        XCTAssertEqual(details.chapters.map(\.title), ["ch1", "ch2"])
    }

    func testRARPutInTheFolderOpens() async throws {
        let name = "Rar test \(UUID().uuidString).cbr"
        try FileManager.default.copyItem(at: file("b.cbr", rar5), to: LocalRepository.directory.appendingPathComponent(name))
        defer { LocalRepository.delete(fileName: name) }
        let details = try await LocalRepository().mangaDetails(id: name)
        XCTAssertNotNil(details.manga.coverURL)
        let pages = try await LocalRepository().chapterPages(chapterID: details.chapters[0].id)
        XCTAssertEqual(pages.count, 2)
        XCTAssertNotNil(UIImage(contentsOfFile: pages[1].url.path))
    }

    func testAReplacedFileShowsItsOwnPages() async throws {
        func comic(_ width: Int) throws -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: width, height: 10)
            var zip = ZipWriter()
            zip.add(name: "1.png", data: UIGraphicsImageRenderer(size: size, format: format).pngData { $0.fill(CGRect(origin: .zero, size: size)) })
            return zip.finish()
        }
        let name = "Replaced \(UUID().uuidString).cbz"
        let url = LocalRepository.directory.appendingPathComponent(name)
        defer { LocalRepository.delete(fileName: name) }
        for (width, day) in [(20, 1.0), (30, 2.0)] {
            try comic(width).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: day * 86_400)], ofItemAtPath: url.path)
            let details = try await LocalRepository().mangaDetails(id: name)
            let pages = try await LocalRepository().chapterPages(chapterID: details.chapters[0].id)
            XCTAssertEqual(UIImage(contentsOfFile: try XCTUnwrap(pages.first).url.path)?.size.width, CGFloat(width))
            XCTAssertEqual(UIImage(contentsOfFile: try XCTUnwrap(details.manga.coverURL).path)?.size.width, CGFloat(width))
        }
    }

    func testDamagedZipsDoNotCrash() {
        XCTAssertThrowsError(try ZipReader.inflate(Data(), expectedSize: 10))
        XCTAssertThrowsError(try ZipReader.inflate(Data([1, 2, 3]), expectedSize: 4_000_000_000))
    }

    func testDamagedArchivesGiveAMessage() throws {
        let url = root.appendingPathComponent("bad.cbr")
        try Data("Rar!\u{1A}\u{07}nonsense".utf8).write(to: url)
        XCTAssertThrowsError(try SystemArchive.convert(url, to: root.appendingPathComponent("bad.cbz")))
        let whole = try Data(contentsOf: file("a.cbr", rar5))
        try whole.prefix(300).write(to: url)
        XCTAssertThrowsError(try SystemArchive.convert(url, to: root.appendingPathComponent("bad.cbz")))
    }

    func testACoverBesideChapterFoldersIsNotAChapter() {
        XCTAssertEqual(LocalRepository.chapterFolders(["cover.jpg", "1/a.jpg", "2/a.jpg"]), ["1/", "2/"])
        XCTAssertEqual(LocalRepository.chapterFolders(["cover.jpg", "1/a.jpg"]), ["1/"])
        let names = ["1.jpg", "2.jpg", "3.jpg", "Extra/1.jpg"]
        XCTAssertEqual(LocalRepository.chapterFolders(names), ["", "Extra/"])
        let entries = names.map { ZipEntry(name: $0, method: 0, compressedSize: 0, uncompressedSize: 0, localHeaderOffset: 0) }
        XCTAssertEqual(LocalRepository.pages(in: entries, folder: "").map(\.name), ["1.jpg", "2.jpg", "3.jpg"])
    }

    func testPDFPagesAreDrawnWhenTheyAreNeeded() async throws {
        let name = "Pdf test \(UUID().uuidString).pdf"
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 300)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: LocalRepository.directory.appendingPathComponent(name)) { context in
            for _ in 0..<5 { context.beginPage() }
        }
        defer { LocalRepository.delete(fileName: name) }
        let pages = try await LocalRepository().chapterPages(chapterID: name + "|")
        XCTAssertEqual(pages.map(\.index), [0, 1, 2, 3, 4])
        XCTAssertFalse(FileManager.default.fileExists(atPath: pages[3].url.path))
        let data = try await ImageLoader.shared.data(for: pages[3].url)
        XCTAssertEqual(UIImage(data: data)?.size, CGSize(width: 1600, height: 2400))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pages[4].url.path))
    }
}
