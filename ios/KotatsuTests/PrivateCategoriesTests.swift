import XCTest
@testable import Kotatsu

@MainActor
final class PrivateCategoriesTests: XCTestCase {
    func testTitlesOfPrivateCategoriesAreHidden() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defaults.removePersistentDomain(forName: #function)
        let library = LibraryStore(filename: nil)
        library.createCategory(title: "Secret")
        let secret = try XCTUnwrap(library.categories.first { $0.title == "Secret" })
        let open = try XCTUnwrap(library.categories.first { $0.title != "Secret" })
        let moon = Manga(id: "1", sourceID: "site", title: "Moon")
        let rook = Manga(id: "2", sourceID: "site", title: "Rook")
        library.add(moon, to: [secret.id, open.id])
        library.add(rook, to: [open.id])

        let privacy = PrivateCategories(defaults: defaults)
        XCTAssertTrue(privacy.hidden(in: library.entries).isEmpty)
        privacy.set(true, secret.id)
        XCTAssertEqual(privacy.hidden(in: library.entries), [moon.key])
        XCTAssertEqual(privacy.visible(library.categories).map(\.id), [open.id])
        // Kept for the next launch.
        XCTAssertEqual(PrivateCategories(defaults: defaults).ids, [secret.id])
        privacy.set(false, secret.id)
        XCTAssertTrue(privacy.titles(in: library.entries).isEmpty)
    }
}
