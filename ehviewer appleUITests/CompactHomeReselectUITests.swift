import XCTest

final class CompactHomeReselectUITests: XCTestCase {
    @MainActor func testRetappingHomeScrollsTheCurrentSearchWithoutReloading() throws {
        try checkRetappingHomeScrollsTheCurrentSearchWithoutReloading(legacy: false)
    }

    @MainActor func testLegacyChromeRetappingHomeScrollsTheCurrentSearchWithoutReloading() throws {
        try checkRetappingHomeScrollsTheCurrentSearchWithoutReloading(legacy: true)
    }

    @MainActor private func checkRetappingHomeScrollsTheCurrentSearchWithoutReloading(legacy: Bool) throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        if legacy { app.launchEnvironment["EH_FIXTURE_LEGACY_CHROME_SCROLL"] = "1" }
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_HOME_RESELECT"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        if app.descendants(matching: .any)["adaptive-tab-sidebar"].exists {
            throw XCTSkip("Reselect belongs to the compact floating tab bar.")
        }

        let search = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "搜索标签或标题")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("offlineretap\n")

        let first = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Reselect result 1, request ")).firstMatch
        waitUntil(first, isHittable: true)
        let startingTitle = first.label

        let profileTab = app.buttons["我的"].firstMatch
        waitUntil(profileTab, isHittable: true)
        let sources = app.buttons.matching(NSPredicate(format: "label == %@", "热门"))
        let resultSearch = app.textFields.matching(NSPredicate(format: "value == %@", "offlineretap"))
        waitUntilAny(sources, isHittable: true, description: "Browse categories")
        waitUntilAny(resultSearch, isHittable: true, description: "active search")

        app.swipeUp()
        app.swipeUp()
        waitUntil(first, isHittable: false)
        waitUntil(profileTab, isHittable: false)
        waitUntilAny(sources, isHittable: false, description: "Browse categories")
        waitUntilAny(resultSearch, isHittable: false, description: "active search")

        let viewport = app.collectionViews.allElementsBoundByIndex.first { $0.isHittable && $0.frame.height > app.frame.height / 2 }
        XCTAssertNotNil(viewport, "The collapsed Browse list must retain the native scroll viewport.")
        if let viewport {
            XCTAssertEqual(viewport.frame.minY, app.frame.minY, accuracy: 4)
            XCTAssertEqual(viewport.frame.maxY, app.frame.maxY, accuracy: 4)
        }

        let witness = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Reselect result "))
            .allElementsBoundByIndex.first { $0.isHittable && (0.3...0.55).contains($0.frame.midY / app.frame.height) }
        XCTAssertNotNil(witness)
        let beforeReverse = witness?.frame.midY
        let witnessTitle = witness?.label
        // Reverse a short distance without reaching the first result.
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.44))
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.56))
        upper.press(forDuration: 0.05, thenDragTo: lower, withVelocity: .slow, thenHoldForDuration: 0)
        if let witnessTitle, let beforeReverse {
            let row = app.staticTexts.matching(NSPredicate(format: "label == %@", witnessTitle)).firstMatch
            XCTAssertTrue(row.isHittable)
            XCTAssertGreaterThan(row.frame.midY - beforeReverse, 6, "The downward drag must move the list, not hit a retained layer.")
        }
        waitUntil(first, isHittable: false)
        waitUntil(profileTab, isHittable: true)
        waitUntilAny(sources, isHittable: true, description: "Browse categories")
        waitUntilAny(resultSearch, isHittable: true, description: "active search")

        let homeTab = app.buttons.matching(NSPredicate(format: "label == %@ AND selected == YES", "首页")).firstMatch
        waitUntil(homeTab, isHittable: true)
        homeTab.tap()

        waitUntil(first, isHittable: true)
        XCTAssertEqual(first.label, startingTitle, "The search results should not be refetched.")
        // The previous Browse origin is retained with an empty native text
        // field; assert the visible results editor rather than the first AX match.
        let applied = app.textFields.matching(NSPredicate(format: "value == %@", "offlineretap"))
        XCTAssertTrue(applied.allElementsBoundByIndex.contains(where: \.isHittable))
    }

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
        let profile = app.buttons["我的"].firstMatch
        let source = app.buttons.matching(NSPredicate(format: "label == %@", "热门")).firstMatch
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "搜索标签或标题")).firstMatch
        // A bounce at either boundary of an effectively non-scrollable list
        // must not strand either bar in its hidden state.
        app.swipeUp()
        waitUntil(profile, isHittable: true)
        waitUntil(source, isHittable: true)
        app.swipeDown()
        waitUntil(profile, isHittable: true)
        waitUntil(source, isHittable: true)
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

    @MainActor func testLegacyWideBrowseRevealsSearchAndMenuWithoutAddingTabs() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_HOME_RESELECT"] = "1"
        app.launchEnvironment["EH_FIXTURE_LEGACY_CHROME_SCROLL"] = "1"
        app.launch()

        let menu = app.buttons.matching(identifier: "adaptive-tab-sidebar-toggle")
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "搜索标签或标题")).firstMatch
        let bar = app.descendants(matching: .any).matching(identifier: "workspace-floating-tabs")
        let categories = app.buttons.matching(NSPredicate(format: "label == %@", "热门"))
        waitUntilAny(menu, isHittable: true, description: "Wide navigation menu")
        XCTAssertFalse(bar.firstMatch.exists)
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
        waitUntilAny(categories, isHittable: false, description: "Collapsed wide categories")
        waitUntilAny(applied, isHittable: false, description: "Collapsed wide search")
        verticalDrag(from: 0.43, to: 0.62)
        waitUntilAny(menu, isHittable: true, description: "Wide menu after a short reverse drag")
        waitUntilAny(categories, isHittable: true, description: "Wide categories after reverse")
        waitUntilAny(applied, isHittable: true, description: "Same search after reverse")
        waitUntil(first, isHittable: false)
        XCTAssertFalse(bar.firstMatch.exists)
        menu.allElementsBoundByIndex.first(where: \.isHittable)?.tap()
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        app.buttons["Close Navigation Menu"].firstMatch.tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 6))
        waitUntilAny(applied, isHittable: true, description: "Same search after drawer dismissal")
    }

    @MainActor func testDetailAndReaderStillKeepApplicationTabsOutOfTheWay() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launch()
        let gallery = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        if app.descendants(matching: .any)["adaptive-tab-sidebar"].exists {
            throw XCTSkip("This verifies the compact tab bar, not sidebar visibility.")
        }

        // Use a unique top-level button, not 下载/收藏 controls also found inside detail.
        let profileTab = app.buttons["我的"].firstMatch
        waitUntil(profileTab, isHittable: true)
        gallery.tap()
        let read = app.buttons["阅读"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        waitUntil(profileTab, isHittable: false)
        read.tap()

        let close = app.buttons["reader-close"]
        let pages = app.buttons["reader-pages"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        waitUntil(pages, isHittable: true)
        waitUntil(profileTab, isHittable: false)
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        center.tap()
        waitUntil(pages, isHittable: false)
        waitUntil(profileTab, isHittable: false)
        center.tap()
        waitUntil(close, isHittable: true)
        close.tap()
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        waitUntil(profileTab, isHittable: false)

        let labeledBack = app.buttons["返回"].firstMatch
        let back = labeledBack.exists ? labeledBack : app.navigationBars.buttons.firstMatch
        waitUntil(back, isHittable: true)
        back.tap()
        waitUntil(profileTab, isHittable: true)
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
