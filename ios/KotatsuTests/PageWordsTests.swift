import XCTest
@testable import Kotatsu

final class PageWordsTests: XCTestCase {
    func testSplittingIntoWords() {
        let english = PageWords.split("Wait, don't go!")
        XCTAssertEqual(english.filter(\.isWord).map(\.text), ["Wait", "don't", "go"])
        XCTAssertEqual(english.map(\.id), Array(english.indices))
        XCTAssertFalse(english.last?.isWord ?? true)

        let japanese = PageWords.split("私は学校に行きます。")
        XCTAssertEqual(japanese.map(\.text).joined(), "私は学校に行きます。")
        XCTAssertTrue(japanese.contains { $0.isWord && $0.text == "学校" }, "\(japanese)")
        XCTAssertTrue(PageWords.split("").isEmpty)
    }

    func testReadings() {
        XCTAssertEqual(PageWords.reading(of: "学校", in: "学校に行く"), "がっこう")
        XCTAssertNil(PageWords.reading(of: "する", in: "する"))
        XCTAssertNil(PageWords.reading(of: "school", in: "school"))
    }

    @MainActor
    func testKeepingWords() {
        let store = SavedWords(filename: nil)
        let day = Date(timeIntervalSince1970: 1_000)
        store.add("猫", reading: "ねこ", sentence: "猫だ", title: "Moon", now: day)
        store.add("犬", reading: nil, sentence: "a\tb\nc \"d\"", title: "Moon", now: day + 1)
        XCTAssertEqual(store.words.map(\.word), ["犬", "猫"])
        XCTAssertEqual(SavedWords.table(store.words), "犬\t\ta b c  d\tMoon\n猫\tねこ\t猫だ\tMoon\n")

        // Removed here, so an older copy from another device doesn't bring it back.
        let old = store.all
        store.remove("猫", now: day + 2)
        store.merge(old)
        XCTAssertFalse(store.contains("猫"))
        XCTAssertEqual(store.words.map(\.word), ["犬"])
        let other = SavedWords(filename: nil)
        other.merge(old)
        other.merge(store.all)
        XCTAssertEqual(other.words.map(\.word), ["犬"])
    }

    func testWrappingLines() {
        let sizes = [CGSize(width: 40, height: 10), CGSize(width: 40, height: 20), CGSize(width: 30, height: 10)]
        let (places, size) = WrappingLayout.arrange(sizes, width: 90, spacing: 4)
        XCTAssertEqual(places, [CGPoint(x: 0, y: 0), CGPoint(x: 44, y: 0), CGPoint(x: 0, y: 24)])
        XCTAssertEqual(size, CGSize(width: 84, height: 34))
    }
}
