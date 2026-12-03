import XCTest

final class TabletSidebarUITests: XCTestCase {
    @MainActor func testNavigationDrawerOverlaysPageAndDismissesAfterSelection() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launch()
        try XCTSkipUnless(app.frame.width >= 696, "Requires wide navigation.")

        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        let menu = app.buttons["adaptive-tab-sidebar-toggle"]
        let gallery = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        XCTAssertFalse(drawer.exists)
        let anchor = gallery.frame

        menu.tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        let history = app.buttons["adaptive-tab-sidebar-item-history"]
        let downloads = app.buttons["adaptive-tab-sidebar-item-downloads"]
        XCTAssertTrue(history.exists, app.debugDescription)
        XCTAssertTrue(downloads.exists)
        XCTAssertLessThan(history.frame.minY, downloads.frame.minY)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.50)).tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(gallery.isHittable)
        XCTAssertEqual(gallery.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(gallery.frame.minY, anchor.minY, accuracy: 2)

        menu.tap()
        let subscription = app.buttons["adaptive-tab-sidebar-item-subscription"]
        XCTAssertTrue(subscription.waitForExistence(timeout: 5))
        try tapCenter(of: subscription, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        menu.tap()
        XCTAssertTrue(subscription.waitForExistence(timeout: 5))
        XCTAssertTrue(subscription.isSelected)

        try tapCenter(of: subscription, in: app)
        XCTAssertTrue(drawer.exists, "Re-selecting the active destination must leave the drawer open.")
        XCTAssertTrue(subscription.isSelected)

        try tapCenter(of: history, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["阅读历史"].firstMatch.waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }
    @MainActor func testDrawerBackClosesBeforeDetailNavigation() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchEnvironment["EH_FIXTURE_TABLET_GRID"] = "1"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 696, "Requires wide navigation.")

        let card = app.descendants(matching: .any)["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.isHittable)
        let anchor = card.frame
        card.tap()

        let detailBack = app.buttons["gallery-detail-back"]
        XCTAssertTrue(detailBack.waitForExistence(timeout: 7))
        let detailTitle = app.staticTexts["Resume list filler 2"].firstMatch
        XCTAssertTrue(detailTitle.exists)

        let menu = app.buttons["adaptive-tab-sidebar-toggle"]
        let leadingX = menu.frame.minX - app.frame.minX + 8
        menu.tap()
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let y = app.frame.height * 0.47
        let start = origin.withOffset(CGVector(dx: leadingX, dy: y))
        let short = origin.withOffset(CGVector(dx: leadingX + 40, dy: y))
        let long = origin.withOffset(CGVector(dx: leadingX + 180, dy: y))
        start.press(forDuration: 0.05, thenDragTo: short, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertTrue(drawer.exists, "An incomplete Back swipe must not close the drawer.")
        start.press(forDuration: 0.05, thenDragTo: long, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(detailBack.isHittable, "The first Back action must leave the same detail open.")
        XCTAssertTrue(detailTitle.isHittable)

        detailBack.tap()
        XCTAssertTrue(detailBack.waitForNonExistence(timeout: 5))
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(card.frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    #if os(iOS)
    @MainActor private func tapCenter(of element: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        let frame = element.frame
        XCTAssertFalse(frame.isEmpty, "Navigation item has no on-screen geometry")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY))
            .tap()
    }
    #endif
}
