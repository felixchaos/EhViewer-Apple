import XCTest

final class GalleryRightDrawerUITests: XCTestCase {
    @MainActor func testDrawerPagingAnchorAndIndependentSearch() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide gallery")
        let anchor = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(anchor.waitForExistence(timeout: 8))
        let frame = anchor.frame
        let scroll = app.scrollViews["gallery-waterfall-scroll"].firstMatch
        let top = app.coordinate(withNormalizedOffset: .zero)
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            top.withOffset(CGVector(dx: x - app.frame.minX, dy: y - app.frame.minY))
        }

        let open = app.buttons["gallery-right-drawer-open"].firstMatch
        let quick = app.buttons["gallery-right-quick-search"].firstMatch
        let subscriptions = app.buttons["gallery-right-subscriptions"].firstMatch
        let close = app.buttons["gallery-right-drawer-close"].firstMatch
        let tag = app.buttons["gallery-right-tag-offline"].firstMatch
        XCTAssertTrue(open.isHittable, app.debugDescription)
        let y = scroll.frame.midY
        open.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(quick.isHittable, app.debugDescription)
        quick.tap()
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        XCTAssertTrue(tag.isHittable, app.debugDescription)
        let x = close.frame.midX - 140
        at(x - 68, y).press(forDuration: 0.05, thenDragTo: at(x + 88, y),
                           withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertTrue(quick.isHittable, app.debugDescription)
        at(x + 88, y).press(forDuration: 0.05, thenDragTo: at(x - 68, y),
                           withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertTrue(subscriptions.isHittable, app.debugDescription)
        subscriptions.tap()
        XCTAssertTrue(quick.isHittable, app.debugDescription)
        let leftEdge = app.buttons["adaptive-tab-sidebar-toggle"].frame.minX + 6
        at(leftEdge, y).press(forDuration: 0.05, thenDragTo: at(leftEdge + 40, y),
                             withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertTrue(close.isHittable, "A short Back swipe must not dismiss the drawer.")
        at(leftEdge, y).press(forDuration: 0.05, thenDragTo: at(leftEdge + 155, y),
                             withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(anchor.isHittable)
        XCTAssertEqual(anchor.frame.minX, frame.minX, accuracy: 2)
        XCTAssertEqual(anchor.frame.minY, frame.minY, accuracy: 2)

        let advanced = app.buttons["gallery-advanced-options"].firstMatch
        XCTAssertTrue(advanced.isHittable)
        advanced.tap()
        XCTAssertTrue(app.navigationBars["搜索选项"].waitForExistence(timeout: 5))
        XCTAssertFalse(close.exists)
        app.buttons["取消"].tap()
        XCTAssertTrue(anchor.isHittable)

        open.tap()
        XCTAssertTrue(quick.waitForExistence(timeout: 5))
        quick.tap()
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        tag.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        let result = app.buttons["gallery-grid-900010000499"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(result.isHittable)
        XCTAssertFalse(anchor.exists)
        XCTAssertTrue(open.isHittable, "Selecting an exact tag replaces the current list rather than pushing a new screen.")
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchEnvironment["EH_FIXTURE_TABLET_GRID"] = "1"
        app.launchArguments += ["-list_mode", "2", "-thumb_size", "1"]
        app.launch()
        return app
    }
}
