import XCTest

final class CompactHomeReselectUITests: XCTestCase {
    @MainActor func testShortBrowseListAndSearchEditorKeepChromeReachable() throws {
        try checkShortBrowseListAndSearchEditorKeepChromeReachable(legacy: false)
    }

    @MainActor func testLegacyChromeShortListAndSearchEditorRemainReachable() throws {
        try checkShortBrowseListAndSearchEditorKeepChromeReachable(legacy: true)
    }

    @MainActor private func checkShortBrowseListAndSearchEditorKeepChromeReachable(legacy: Bool) throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        if legacy { app.launchEnvironment["EH_FIXTURE_LEGACY_CHROME_SCROLL"] = "1" }
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        if app.descendants(matching: .any)["adaptive-tab-sidebar"].exists {
            throw XCTSkip("This verifies the compact Browse controls.")
        }
        let menu = app.buttons.matching(identifier: "scene-drawer")
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "搜索标签或标题")).firstMatch
        // A bounce at either boundary of an effectively non-scrollable list
        // must not strand the header in its hidden state.
        app.swipeUp()
        waitUntilAny(menu, isHittable: true, description: "Browse drawer button")
        app.swipeDown()
        waitUntilAny(menu, isHittable: true, description: "Browse drawer button")
        waitUntil(search, isHittable: true)
        search.tap()
        search.typeText("fixture")
        XCTAssertEqual(search.value as? String, "fixture")
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.34))
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.47))
        lower.press(forDuration: 0.05, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0)
        waitUntil(search, isHittable: true)
        XCTAssertEqual(search.value as? String, "fixture", "Scrolling the active editor must not clear focus or text.")
    }

    @MainActor func testLegacyWideBrowseRevealsSearchAndMenu() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_HOME_RESELECT"] = "1"
        app.launchEnvironment["EH_FIXTURE_LEGACY_CHROME_SCROLL"] = "1"
        app.launch()

        let menu = app.buttons.matching(identifier: "scene-drawer")
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "搜索标签或标题")).firstMatch
        waitUntilAny(menu, isHittable: true, description: "Wide navigation menu")
        waitUntil(search, isHittable: true)
        search.tap()
        search.typeText("offlineretap\n")
        let first = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Reselect result 1, request ")).firstMatch
        let applied = app.textFields.matching(NSPredicate(format: "value == %@", "offlineretap"))
        waitUntil(first, isHittable: true)
        func verticalDrag(from: CGFloat, to: CGFloat) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: from))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: to))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
        // XCUIApplication.swipeUp() can be interpreted as a horizontal
        // category gesture by the landscape simulator. Keep both points
        // inside the gallery viewport and assert scroll content survived.
        verticalDrag(from: 0.78, to: 0.31)
        verticalDrag(from: 0.78, to: 0.31)
        waitUntil(first, isHittable: false)
        let rows = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Reselect result "))
        waitUntilAny(rows, isHittable: true, description: "Scrolled results still in the same source")
        waitUntilAny(menu, isHittable: false, description: "Collapsed wide menu")
        waitUntilAny(applied, isHittable: false, description: "Collapsed wide search")
        verticalDrag(from: 0.43, to: 0.62)
        waitUntilAny(menu, isHittable: true, description: "Wide menu after a short reverse drag")
        waitUntilAny(applied, isHittable: true, description: "Same search after reverse")
        waitUntil(first, isHittable: false)
        menu.allElementsBoundByIndex.first(where: \.isHittable)?.tap()
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        app.buttons["Close Navigation Menu"].firstMatch.tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 6))
        waitUntilAny(applied, isHittable: true, description: "Same search after drawer dismissal")
    }

    @MainActor func testReaderFromDetailCoversSceneChromeAndBackReturnsToBrowse() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launch()
        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        if app.descendants(matching: .any)["adaptive-tab-sidebar"].exists {
            throw XCTSkip("This verifies the compact scene chrome, not sidebar visibility.")
        }

        // Every scene's header (detail's floating chrome included) has a drawer
        // button; the reader must cover all of them.
        let menu = app.buttons.matching(identifier: "scene-drawer")
        waitUntilAny(menu, isHittable: true, description: "Browse drawer button")
        app.tapToPushScene(gallery)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()

        let close = app.buttons["reader-close"]
        let pages = app.buttons["reader-pages"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        waitUntil(pages, isHittable: true)
        waitUntilAny(menu, isHittable: false, description: "Drawer button under the reader")
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        center.tap()
        waitUntil(pages, isHittable: false)
        waitUntilAny(menu, isHittable: false, description: "Drawer button under the chromeless reader")
        center.tap()
        waitUntil(close, isHittable: true)
        close.tap()
        XCTAssertTrue(read.waitForExistence(timeout: 8))

        let back = app.sceneBackButton
        waitUntil(back, isHittable: true)
        app.popScene()
        waitUntil(gallery, isHittable: true)
        waitUntilAny(menu, isHittable: true, description: "Browse drawer button after leaving detail")
    }

    @MainActor private func waitUntilAny(_ query: XCUIElementQuery, isHittable: Bool, description: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            query.allElementsBoundByIndex.contains(where: \.isHittable) == isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 6), .completed,
                       "Expected \(description) hittable=\(isHittable)", file: file, line: line)
    }

    @MainActor private func waitUntil(_ element: XCUIElement, isHittable: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let condition = NSPredicate(format: "hittable == %@", NSNumber(value: isHittable))
        let wait = XCTNSPredicateExpectation(predicate: condition, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 6), .completed,
                       "Expected hittable=\(isHittable): \(element)", file: file, line: line)
    }
}
