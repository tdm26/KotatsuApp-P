import XCTest

/// Uses the real app in the simulator: the tour, every Settings page, and reading a comic file from the phone.
/// The build puts "Sample Story.cbz" in the app's Local folder first (scripts/make_sample_comic.py),
/// so nothing here depends on a website. Runs from the KotatsuUITests scheme.
final class AppWalkthroughTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // Xcode copies everything the system logs to the test's output, which takes most of a slow machine's time.
        app.launchEnvironment["OS_ACTIVITY_DT_MODE"] = "NO"
    }

    override func tearDown() {
        if let run = testRun, run.totalFailureCount > 0 {
            picture("49-failed-\(name.filter(\.isLetter).suffix(20))")
            // Only what can be read or pressed; the full tree is mostly unnamed containers.
            let named = app.debugDescription.split(separator: "\n").filter { $0.contains("label:") }
            print("UI TREE\n" + named.prefix(110).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n"))
        }
    }

    /// Named so it runs first: the tour only shows on a fresh install.
    func test1TourLeadsToTheLibrary() {
        app.launch()
        let next = app.buttons["Next"]
        XCTAssertTrue(next.waitForExistence(timeout: 30))
        picture("40-tour")
        for _ in 0..<4 {
            next.tap()
            Thread.sleep(forTimeInterval: 0.6)
        }
        app.buttons["Start reading"].tap()
        XCTAssertTrue(app.staticTexts["Your library is empty"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Your library is empty"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Next"].exists, "The tour only shows once")
    }

    func test2EverySettingsPageOpens() {
        launch()
        tab("Settings")
        for page in ["Appearance", "Reader", "Sites and content", "New chapters", "Downloads and storage", "Privacy", "Tracking", "Sync and backup", "Updates, help and about"] {
            let row = app.staticTexts[page].firstMatch
            if !row.waitForExistence(timeout: 20) || !row.isHittable { app.swipeUp() }
            row.tap()
            XCTAssertTrue(app.navigationBars[page].waitForExistence(timeout: 20), page)
            back()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 20), "Back from \(page)")
        }
    }

    func test3ReadAComicAndContinueIt() {
        launch()
        tab("Explore")
        app.staticTexts["Your own comics"].firstMatch.tap()
        let device = app.staticTexts["On this iPhone"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 15))
        device.tap()
        // A second try finds it renamed when the first one got that far.
        let title = app.staticTexts.matching(NSPredicate(format: "label IN {'Sample Story', 'Renamed Tale'}")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        title.tap()
        let add = app.buttons["Add to library"].firstMatch
        // A second try of this test finds the title added and started already.
        let added = app.buttons["Edit library categories"].firstMatch
        let isNew = add.waitForExistence(timeout: 15)
        XCTAssertTrue(isNew || added.exists)
        XCTAssertTrue(shows("Chapter 2"))
        picture("41-title")

        if isNew, app.buttons["Start reading"].firstMatch.exists {
            app.buttons["Start reading"].firstMatch.tap()
        } else {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Chapter 1")).firstMatch.tap()
        }
        let close = app.buttons["Close reader"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1.5)
        picture("42-reader")

        press("Page 1 of 5")
        XCTAssertTrue(app.navigationBars["Pages"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1.5)
        picture("47-pages")
        press("Page 4")
        XCTAssertTrue(app.buttons["Back to page 1"].waitForExistence(timeout: 20))
        picture("48-back-to-page")
        press("Back to page 1")
        XCTAssertTrue(app.buttons["Page 1 of 5"].waitForExistence(timeout: 20))

        press("Next chapter")
        // A second try finds the title renamed.
        XCTAssertTrue(shows(isNew ? "Sample Story, Chapter 2" : ", Chapter 2"))
        // Pulling the first page down goes to the end of the chapter before.
        Thread.sleep(forTimeInterval: 1.5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(shows(", Chapter 1"))
        XCTAssertTrue(app.buttons["Page 5 of 5"].waitForExistence(timeout: 20))
        picture("49-chapter-before")
        press("Next chapter")
        XCTAssertTrue(shows(", Chapter 2"))
        press("Reader settings")
        Thread.sleep(forTimeInterval: 1)
        picture("43-reader-settings")
        app.buttons["Done"].tap()
        XCTAssertTrue(close.waitForExistence(timeout: 20))
        press("Close reader")
        XCTAssertTrue(app.buttons["Continue"].firstMatch.waitForExistence(timeout: 10), "The place was saved")

        if isNew { add.tap() }
        XCTAssertTrue(added.waitForExistence(timeout: 20), "The heart adds it right away")

        app.buttons["More"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit details"].waitForExistence(timeout: 10))
        // A tap while the menu is still opening is lost on a slow build machine.
        Thread.sleep(forTimeInterval: 1.5)
        app.buttons["Edit details"].tap()
        XCTAssertTrue(app.navigationBars["Edit details"].waitForExistence(timeout: 60))
        let name = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
        // A tap while the sheet is still moving up is lost too, and the first keyboard of a simulator takes long to load.
        Thread.sleep(forTimeInterval: 2)
        name.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 30) {
            name.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 45))
        }
        // A second try finds the name from the first one, and would add to it.
        if (name.value as? String)?.hasPrefix("Renamed Tale") == true {
            app.buttons["Clear name"].tap()
        }
        name.typeText("Renamed Tale")
        // What is typed while the keyboard still loads can get lost.
        Thread.sleep(forTimeInterval: 3)
        if name.value as? String == "Sample Story" { name.typeText("Renamed Tale") }
        // On a slow machine the letters still come in one by one.
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Renamed Tale'"), object: name)], timeout: 20)
        picture("46-name-and-cover")
        XCTAssertEqual(name.value as? String, "Renamed Tale")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Renamed Tale"].waitForExistence(timeout: 20))

        tab("Library")
        XCTAssertTrue(shows("Renamed Tale"))
        picture("44-library")
        tab("History")
        XCTAssertTrue(shows("Renamed Tale"))
        picture("45-history")
    }

    func test4PagesCurl() {
        launch(["-kotatsu.reader.mode.v1", "leftToRight", "-kotatsu.reader.page-turn.v1", "curl", "-kotatsu.reader.adaptive-layout.v1", "<false/>"])
        openSample(chapter: 1)
        XCTAssertTrue(app.buttons["Page 1 of 5"].waitForExistence(timeout: 20))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        right.tap()
        XCTAssertTrue(app.buttons["Page 2 of 5"].waitForExistence(timeout: 20), "A tap turns the page")
        right.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
        XCTAssertTrue(app.buttons["Page 3 of 5"].waitForExistence(timeout: 20), "A swipe turns the page")
        picture("48-curl")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Page 2 of 5"].waitForExistence(timeout: 20), "And back")
    }

    func test5PanelByPanel() {
        launch(["-kotatsu.reader.mode.v1", "leftToRight", "-kotatsu.reader.panel-view.v1", "YES"])
        openSample(chapter: 4)
        XCTAssertTrue(app.buttons["Page 1 of 2"].waitForExistence(timeout: 20))
        // Finding the panels and zooming to the first.
        Thread.sleep(forTimeInterval: 2)
        picture("48-panel-1")
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        for panel in 2...4 {
            right.tap()
            Thread.sleep(forTimeInterval: 1.5)
            if panel == 4 { picture("48-panel-4") }
            XCTAssertTrue(app.buttons["Page 1 of 2"].exists, "Panel \(panel) is on the same page")
        }
        right.tap()
        XCTAssertTrue(app.buttons["Page 2 of 2"].waitForExistence(timeout: 20), "The page turns after its last panel")
    }

    func test7PinchAWebtoon() {
        launch(["-kotatsu.reader.mode.v1", "webtoon"])
        openSample(chapter: 1)
        // Another test may have left the chapter further on.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page ' AND label ENDSWITH ' of 5'")).firstMatch.waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1.5)
        app.windows.firstMatch.pinch(withScale: 2, velocity: 2)
        Thread.sleep(forTimeInterval: 1)
        picture("50-pinch")
        // To the right side of the strip, then up to its first line.
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
        Thread.sleep(forTimeInterval: 1)
        picture("50-pinch-side")
        for _ in 0..<3 { app.swipeDown(velocity: .fast) }
        Thread.sleep(forTimeInterval: 1.5)
        picture("50-pinch-top")
        // The fingers of a pinch start far apart, where the bars would be in the way.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)
        app.windows.firstMatch.pinch(withScale: 0.3, velocity: -2)
        Thread.sleep(forTimeInterval: 1)
        picture("50-pinch-out")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Close reader"].firstMatch.waitForExistence(timeout: 20))
    }

    /// The strip has to take the new width when the phone is turned while reading, and stay in the middle when it's narrower.
    func test8TurnThePhone() {
        launch(["-kotatsu.reader.mode.v1", "webtoon", "-kotatsu.reader.adaptive-layout.v1", "<false/>", "-kotatsu.reader.webtoon-width.v1", "<real>0.6</real>"])
        openSample(chapter: 1)
        let counter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page ' AND label ENDSWITH ' of 5'")).firstMatch
        XCTAssertTrue(counter.waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1.5)
        let page = counter.label
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 3)
        picture("52-turned")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 3)
        picture("52-turned-back")
        XCTAssertEqual(counter.label, page, "Turning the phone is not reading on")
        XCTAssertTrue(app.buttons["Close reader"].firstMatch.waitForExistence(timeout: 20))
    }

    /// Turning the phone and back leaves the reader on the same page, whichever way it reads.
    func testA1TurnInTheMiddle() {
        let steady = ["-kotatsu.reader.adaptive-layout.v1", "<false/>"]
        let ways: [(name: String, settings: [String], down: Bool)] = [
            ("strip", ["-kotatsu.reader.mode.v1", "webtoon"], true),
            // Manga: a strip upright, a book sideways.
            ("strip-and-book", ["-kotatsu.reader.mode.v1", "rightToLeft"], true),
            ("sideways-pages", ["-kotatsu.reader.mode.v1", "leftToRight"] + steady, false),
            ("downward-pages", ["-kotatsu.reader.mode.v1", "vertical"] + steady, true)
        ]
        defer { XCUIDevice.shared.orientation = .portrait }
        for way in ways {
            app.terminate()
            launch(way.settings)
            openSample(chapter: 2)
            let counter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page ' AND label CONTAINS ' of '")).firstMatch
            XCTAssertTrue(counter.waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 1.5)
            let from = app.coordinate(withNormalizedOffset: way.down ? CGVector(dx: 0.5, dy: 0.7) : CGVector(dx: 0.9, dy: 0.5))
            let to = app.coordinate(withNormalizedOffset: way.down ? CGVector(dx: 0.5, dy: 0.25) : CGVector(dx: 0.1, dy: 0.5))
            // At two places: a second try starts where the first one stopped, so one place could pass by luck.
            for go in 1...2 {
                from.press(forDuration: 0.05, thenDragTo: to)
                Thread.sleep(forTimeInterval: 2)
                let page = counter.label
                if go == 1 { picture("55-\(way.name)-1") }
                XCUIDevice.shared.orientation = .landscapeLeft
                Thread.sleep(forTimeInterval: 3)
                if go == 1 { picture("55-\(way.name)-2") }
                XCUIDevice.shared.orientation = .portrait
                Thread.sleep(forTimeInterval: 3)
                if go == 1 { picture("55-\(way.name)-3") }
                // Goes on, to see all of them.
                continueAfterFailure = true
                XCTAssertEqual(counter.label, page, "\(way.name), go \(go)")
                continueAfterFailure = false
            }
        }
    }

    func testA2ChooseTabs() {
        launch(["-kotatsu.theme.tabs", "explore,-history,library"])
        let bar = app.tabBars
        XCTAssertTrue(bar.buttons["Explore"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(bar.buttons["History"].exists)
        XCTAssertLessThan(bar.buttons["Explore"].firstMatch.frame.minX, bar.buttons["Library"].firstMatch.frame.minX)
        tab("Settings")
        app.staticTexts["Appearance"].firstMatch.tap()
        let tabs = app.buttons["Tabs"].firstMatch
        for _ in 0..<3 where !tabs.waitForExistence(timeout: 5) || !tabs.isHittable { app.swipeUp() }
        tabs.tap()
        XCTAssertTrue(app.navigationBars["Tabs"].waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1)
        picture("56-tabs")
    }

    func testA3NoPageBetweenChapters() {
        launch(["-kotatsu.reader.mode.v1", "leftToRight", "-kotatsu.reader.adaptive-layout.v1", "<false/>", "-kotatsu.reader.chapter-end.v1", "<false/>"])
        openSample(chapter: 1)
        XCTAssertTrue(app.buttons["Page 1 of 5"].waitForExistence(timeout: 20))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        for page in 2...5 {
            right.tap()
            XCTAssertTrue(app.buttons["Page \(page) of 5"].waitForExistence(timeout: 20))
        }
        right.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
        XCTAssertTrue(shows(", Chapter 2"), "A swipe on the last page opens the next chapter")
        Thread.sleep(forTimeInterval: 1.5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Page 5 of 5"].waitForExistence(timeout: 20), "And back to the last page")
    }

    func test9ChooseChapters() {
        launch()
        openSampleTitle()
        func row(_ chapter: Int) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS 'Chapter \(chapter)'")).firstMatch }
        XCTAssertTrue(row(2).waitForExistence(timeout: 15))
        row(2).press(forDuration: 1.2)
        let several = app.buttons["Choose several"].firstMatch
        XCTAssertTrue(several.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1)
        several.tap()
        XCTAssertTrue(app.staticTexts["1 chapter"].waitForExistence(timeout: 15))
        app.buttons["Choose all"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Choose none"].waitForExistence(timeout: 15))
        picture("54-choose-chapters")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Choose none"].waitForNonExistence(timeout: 15))
    }

    /// Pages that lead on to other pages: what is opened from them has to end up on top.
    func test6InnerPagesLeadOn() {
        launch()
        tab("History")
        app.buttons["Statistics"].firstMatch.tap()
        follow("Popular in your genres", to: "Popular in your genres")
        tab("Library")
        app.buttons["Updates"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Updates"].waitForExistence(timeout: 20))
        app.buttons["Upcoming"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Upcoming"].waitForExistence(timeout: 20))
        back()
        XCTAssertTrue(app.navigationBars["Updates"].waitForExistence(timeout: 20))
        back()

        openSampleTitle()
        app.buttons["More"].firstMatch.tap()
        let add = app.buttons["Add to Read next"]
        // A second try finds it lined up already.
        let isLinedUp = !add.waitForExistence(timeout: 10) && app.buttons["Remove from Read next"].exists
        // A tap while the menu is still opening is lost on a slow build machine.
        Thread.sleep(forTimeInterval: 1.5)
        if isLinedUp {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.7)).tap()
        } else {
            add.tap()
        }
        tab("Library")
        XCTAssertTrue(shows("Read next"))
        picture("48-read-next")
    }

    // MARK: Helpers

    private func follow(_ link: String, to title: String) {
        let row = app.staticTexts[link].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), link)
        row.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 20), title)
    }

    private func openSampleTitle() {
        tab("Explore")
        app.staticTexts["Your own comics"].firstMatch.tap()
        let device = app.staticTexts["On this iPhone"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 15))
        device.tap()
        // The title may have been renamed by test3.
        let title = app.staticTexts.matching(NSPredicate(format: "label == 'Sample Story' OR label == 'Renamed Tale'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        title.tap()
    }

    private func openSample(chapter: Int) {
        openSampleTitle()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Chapter \(chapter)'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
        XCTAssertTrue(app.buttons["Close reader"].firstMatch.waitForExistence(timeout: 15))
    }

    /// Without the tour, also when test1 didn't run.
    private func launch(_ settings: [String] = []) {
        // Each test ends the app while it's open, which would count as a crash in the next one.
        app.launchArguments = ["-kotatsu.onboarding.done.v1", "YES", "-kotatsu.crash.open.v2", "<dict/>"] + settings
        if let log = ProcessInfo.processInfo.environment["ANIMATION_LOG"] { app.launchEnvironment["ANIMATION_LOG"] = log }
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
    }

    private func tab(_ name: String) {
        let button = app.tabBars.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "Tab \(name)")
        button.tap()
    }

    /// Rows and cards are read out as one element, so the text can be part of a longer label on any kind of element.
    private func shows(_ text: String) -> Bool {
        let named = NSPredicate(format: "label CONTAINS %@", text)
        let deadline = Date(timeIntervalSinceNow: 20)
        repeat {
            // One kind at a time: going through everything on the screen at once is too much for a slow build machine.
            for kind in [app.staticTexts, app.buttons, app.otherElements] where kind.matching(named).firstMatch.exists { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return false
    }

    /// The reader also has invisible buttons with the same names, for keyboard shortcuts.
    private func press(_ name: String) {
        let named = app.buttons.matching(NSPredicate(format: "label == %@", name))
        let deadline = Date(timeIntervalSinceNow: 20)
        var button = named.allElementsBoundByIndex.first(where: \.isHittable)
        while button == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 1)
            button = named.allElementsBoundByIndex.first(where: \.isHittable)
        }
        XCTAssertNotNil(button, "Button \(name)")
        button?.tap()
    }

    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    private func picture(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"],
              let data = XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.4) else { return }
        try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".jpg"))
    }
}
