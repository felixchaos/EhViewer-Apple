import XCTest

final class TabletSidebarUITests: XCTestCase {
    @MainActor func testSidebarClosesAndReopensWithoutReplacingDetailOrSelection() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launch()
        try XCTSkipUnless(app.frame.width >= 696, "Requires the real wide-pane layout of at least 696 points.")
        let sidebar = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        let toggle = app.buttons["adaptive-tab-sidebar-toggle"]
        let gallery = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        XCTAssertTrue(toggle.isHittable)
        XCTAssertTrue(sidebar.exists)
        let originalX = gallery.frame.minX

        toggle.tap()
        XCTAssertTrue(sidebar.waitForNonExistence(timeout: 5))
        XCTAssertTrue(gallery.isHittable)
        XCTAssertLessThan(gallery.frame.minX, originalX - 100, "Closing should return the side column to the page.")

        gallery.tap()
        let detailBack = app.buttons["gallery-detail-back"]
        XCTAssertTrue(detailBack.waitForExistence(timeout: 8))
        XCTAssertTrue(toggle.isHittable)
        toggle.tap()
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
        XCTAssertTrue(detailBack.isHittable, "Reopening must not replace the active navigation stack.")
        detailBack.tap()
        XCTAssertTrue(gallery.waitForExistence(timeout: 5))

        let subscription = app.buttons["adaptive-tab-sidebar-item-subscription"]
        XCTAssertTrue(subscription.waitForExistence(timeout: 5))
        XCTAssertTrue(subscription.isHittable)
        subscription.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"),
                                                  object: subscription)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        toggle.tap()
        XCTAssertTrue(sidebar.waitForNonExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        if app.frame.width < 696 {
            XCTAssertTrue(toggle.waitForNonExistence(timeout: 5))
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.isHittable)
        XCTAssertFalse(sidebar.exists, "A width change must not override a user's collapsed sidebar.")
        toggle.tap()
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
        XCTAssertTrue(subscription.isSelected, "The selected destination survives closing and reopening.")
        #else
        throw XCTSkip("iPad-only navigation UI")
        #endif
    }
}
