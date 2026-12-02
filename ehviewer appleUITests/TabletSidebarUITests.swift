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
        let scrim = app.buttons["android-navigation-scrim"]
        let gallery = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        XCTAssertFalse(drawer.exists)
        let anchor = gallery.frame

        menu.tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        let history = app.buttons["adaptive-tab-sidebar-item-history"]
        let downloads = app.buttons["adaptive-tab-sidebar-item-downloads"]
        XCTAssertTrue(history.isHittable, app.debugDescription)
        XCTAssertTrue(downloads.isHittable)
        XCTAssertLessThan(history.frame.minY, downloads.frame.minY)
        XCTAssertFalse(gallery.isHittable)

        XCTAssertTrue(scrim.isHittable)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.50)).tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(gallery.isHittable)
        XCTAssertEqual(gallery.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(gallery.frame.minY, anchor.minY, accuracy: 2)

        gallery.tap()
        let detailBack = app.buttons["gallery-detail-back"]
        XCTAssertTrue(detailBack.waitForExistence(timeout: 8))
        menu.tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.50)).tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(detailBack.isHittable)
        detailBack.tap()
        XCTAssertTrue(gallery.waitForExistence(timeout: 5))

        menu.tap()
        let subscription = app.buttons["adaptive-tab-sidebar-item-subscription"]
        XCTAssertTrue(subscription.waitForExistence(timeout: 5))
        subscription.tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        menu.tap()
        XCTAssertTrue(subscription.waitForExistence(timeout: 5))
        XCTAssertTrue(subscription.isSelected)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }
}
