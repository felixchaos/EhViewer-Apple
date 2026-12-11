import XCTest

final class SubscriptionTagOwnerUITests: XCTestCase {
    @MainActor func testConfirmedDeleteAndFailedDeleteReachTheBrowseDrawer() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SUBSCRIPTION_TAGS"] = "1"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()

        let title = app.topScene.buttons["search-bar-title"].firstMatch
        let sub = app.buttons["gallery-right-quick-search"].firstMatch
        let close = app.buttons["gallery-right-drawer-close"].firstMatch
        let removed = app.buttons["gallery-right-tag-offline"].firstMatch
        let retained = app.buttons["gallery-right-tag-fixture-denied"].firstMatch

        XCTAssertTrue(title.waitForExistence(timeout: 8))
        app.openListRightDrawer()
        XCTAssertTrue(sub.waitForExistence(timeout: 5))
        sub.tap()
        XCTAssertTrue(removed.waitForExistence(timeout: 5))
        XCTAssertTrue(retained.exists)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        // Settings > EH > 我的标签 is the profile page's former 订阅标签 entry (MyTagsView).
        app.openSettingsPage("eh")
        let settings = app.buttons["我的标签"].firstMatch
        app.scrollUntilHittable(settings)
        settings.tap()
        let failRow = app.descendants(matching: .any).matching(identifier: "my-tags-row-fixture-denied").firstMatch
        let otherRow = app.descendants(matching: .any).matching(identifier: "my-tags-row-offline").firstMatch
        XCTAssertTrue(failRow.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(otherRow.exists)
        func deleteRow(_ row: XCUIElement) throws {
            // The identifier may resolve to a label inside the native row.
            // Drag through its full-width row, not beyond that label's bounds.
            let window = app.frame
            let y = (row.frame.midY - window.minY) / window.height
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: y))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: y))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.08)
            let delete = app.buttons.matching(NSPredicate(format: "label IN %@", ["Delete", "删除"])).firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription)
            delete.tap()
        }
        try deleteRow(failRow)
        XCTAssertTrue(app.descendants(matching: .any)["my-tags-operation-error"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(failRow.exists)
        try deleteRow(otherRow)
        XCTAssertTrue(otherRow.waitForNonExistence(timeout: 5))
        XCTAssertTrue(failRow.exists)

        app.navigationBars["我的标签"].firstMatch.buttons.firstMatch.tap()
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        // Settings covered the mounted Browse list.
        app.closeSettings()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(title.isHittable, app.debugDescription)
        app.openListRightDrawer()
        XCTAssertTrue(sub.waitForExistence(timeout: 5))
        sub.tap()
        XCTAssertTrue(retained.waitForExistence(timeout: 5))
        XCTAssertFalse(removed.exists, "Both entry points must read the same confirmed tag snapshot.")
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }
}
