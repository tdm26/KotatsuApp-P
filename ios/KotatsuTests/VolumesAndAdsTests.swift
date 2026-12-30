import WebKit
import XCTest
@testable import Kotatsu

final class VolumesAndAdsTests: XCTestCase {
    private func chapter(_ number: Int, volume: String? = nil, title: String = "") -> Chapter {
        Chapter(id: "\(number)", title: title, chapterNumber: "\(number)", volumeNumber: volume)
    }

    func testVolumesBecomeGroups() {
        let list = [chapter(1, volume: "1"), chapter(2, volume: "1"), chapter(3, volume: "2"), chapter(4, volume: "2"), chapter(5), chapter(6)]
        let groups = VolumeGroup.make(from: list)
        XCTAssertEqual(groups.map(\.title), ["Volume 1", "Volume 2", "Not in a volume"])
        XCTAssertEqual(groups.flatMap(\.chapters), list)
        XCTAssertEqual(VolumeGroup.make(from: list.reversed()).map(\.volume), [nil, "2", "1"])
    }

    func testNoGroupsWithoutVolumes() {
        XCTAssertTrue(VolumeGroup.make(from: (1...6).map { chapter($0) }).isEmpty)
        XCTAssertTrue(VolumeGroup.make(from: (1...6).map { chapter($0, volume: "1") }).isEmpty)
        XCTAssertTrue(VolumeGroup.make(from: (1...20).map { chapter($0, volume: $0 % 2 == 0 ? "1" : "2") }).isEmpty)
    }

    func testVolumesInNames() {
        XCTAssertEqual(VolumeGroup.volume(of: chapter(12, title: "Vol.03 Chapter 12: Up")), "3")
        XCTAssertEqual(VolumeGroup.volume(of: chapter(12, title: "Volume 10 Chapter 12")), "10")
        XCTAssertEqual(VolumeGroup.volume(of: chapter(1, title: "Vol. 0 Ch. 1")), "0")
        XCTAssertNil(VolumeGroup.volume(of: chapter(12, title: "Revolver 12")))
        XCTAssertNil(VolumeGroup.volume(of: chapter(12, title: "Chapter 12")))
    }

    @MainActor
    func testOnlyNewLinesShowAfterAnUpdate() throws {
        XCTAssertGreaterThan(WhatsNew(defaults: try XCTUnwrap(UserDefaults(suiteName: "news-\(UUID().uuidString)"))).notes.count, 50, "The file is missing in the app")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "news-\(UUID().uuidString)"))
        XCTAssertTrue(WhatsNew(defaults: defaults, notes: ["b", "a"]).added.isEmpty, "A first install")
        let updated = WhatsNew(defaults: defaults, notes: ["d", "c", "b", "a"])
        XCTAssertEqual(updated.added, ["d", "c"])
        updated.hide()
        XCTAssertTrue(WhatsNew(defaults: defaults, notes: ["d", "c", "b", "a"]).added.isEmpty)
        XCTAssertTrue(WhatsNew.lines(in: ["d"], newerThan: ["gone"]).isEmpty)

        defaults.set(try JSONEncoder().encode(AppUpdates.Release(build: 90, notes: ["e", "d"])), forKey: "kotatsu.app-updates.latest")
        XCTAssertEqual(AppUpdates(defaults: defaults, known: ["d", "c"], installedBuild: 80).newer?.notes, ["e"])
    }

    func testOtherSites() throws {
        let page = URL(string: "https://www.site.com/a")
        XCTAssertFalse(AdShield.leaves(page, for: try XCTUnwrap(URL(string: "https://cdn.site.com/b"))))
        XCTAssertTrue(AdShield.leaves(page, for: try XCTUnwrap(URL(string: "https://other.com/"))))
        XCTAssertFalse(AdShield.leaves(page, for: try XCTUnwrap(URL(string: "about:blank"))))
        XCTAssertEqual(AdShield.site("www.site.co.uk"), "site.co.uk")
        XCTAssertTrue(AdShield.isAd(try XCTUnwrap(URL(string: "https://a.popads.net/x"))))
        XCTAssertFalse(AdShield.isAd(try XCTUnwrap(URL(string: "https://notpopads.net/x"))))
    }

    @MainActor
    func testWebKitTakesTheRules() async throws {
        let store = try XCTUnwrap(WKContentRuleListStore.default())
        let list = try await store.compileContentRuleList(forIdentifier: "test", encodedContentRuleList: AdShield.rules(for: AdShield.adHosts))
        XCTAssertNotNil(list)
    }
}
