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
            // Each row ends with the delete icon of the app's other lists (黑名单, 屏蔽画廊).
            let id = row.identifier.replacingOccurrences(of: "my-tags-row-", with: "")
            let delete = app.buttons["my-tags-delete-\(id)"].firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription)
            delete.tap()
        }
        try deleteRow(failRow)
        XCTAssertTrue(app.descendants(matching: .any)["my-tags-operation-error"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(failRow.exists)
        try deleteRow(otherRow)
        XCTAssertTrue(otherRow.waitForNonExistence(timeout: 5))
        XCTAssertTrue(failRow.exists)

        XCTAssertTrue(app.activityTitle("我的标签").exists, app.debugDescription)
        app.activityBack()
        app.settingsBack()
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
