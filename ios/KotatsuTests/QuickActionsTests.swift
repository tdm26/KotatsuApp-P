import XCTest
@testable import Kotatsu

final class QuickActionsTests: XCTestCase {
    @MainActor
    func testIconMenu() {
        let recent = (1...4).map { index in
            ReadingProgress(manga: Manga(id: "m\(index)", sourceID: "S", title: "T\(index)"), chapter: Chapter(id: "c", title: "Chapter 1"),
                            pageIndex: 1, pageCount: 4, updatedAt: Date())
        }
        let items = QuickActions.items(recent: recent, newChapters: 2, isLocked: false) { $0.mangaTitle }
        XCTAssertEqual(items.map(\.title), ["T1", "T2", "T3", "New chapters"])
        XCTAssertEqual(QuickActions.route(type: items[0].type, key: items[0].key), .read(recent[0].mangaKey))
        XCTAssertEqual(QuickActions.route(type: items[3].type, key: nil), .updates)

        let locked = QuickActions.items(recent: recent, newChapters: 0, isLocked: true) { $0.mangaTitle }
        XCTAssertEqual(locked, [.init(type: QuickActions.continueReading, title: "Continue reading")])
        XCTAssertTrue(QuickActions.items(recent: [], newChapters: 0, isLocked: true) { $0.mangaTitle }.isEmpty)
    }

    func testGamepadTurnsPages() {
        func move(_ button: GamepadButton, _ mode: ReaderMode) -> ReaderKeyAction.Movement? { button.action(in: mode).movement(in: mode) }
        XCTAssertEqual(move(.a, .rightToLeft), .page(forward: true))
        XCTAssertEqual(move(.rightShoulder, .leftToRight), .page(forward: true))
        XCTAssertEqual(move(.leftShoulder, .rightToLeft), .page(forward: false))
        XCTAssertEqual(move(.left, .rightToLeft), .page(forward: true))
        XCTAssertEqual(move(.leftShoulder, .webtoon), .scroll(-0.85))
        XCTAssertTrue(GamepadButton.down.repeats(in: .webtoon))
        XCTAssertFalse(GamepadButton.down.repeats(in: .leftToRight))
    }
}
