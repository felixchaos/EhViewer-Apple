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
