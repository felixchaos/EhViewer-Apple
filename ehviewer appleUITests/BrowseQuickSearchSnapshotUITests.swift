import XCTest

final class BrowseQuickSearchSnapshotUITests: XCTestCase {
    @MainActor func testSaveAppliedSubscriptionSearchThenReplayFromHomeAfterRelaunch() {
        continueAfterFailure = false
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SEARCH_SCOPE"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["订阅"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Synthetic subscription origin"].waitForExistence(timeout: 8))

        let advanced = app.buttons.matching(identifier: "gallery-advanced-options")
            .allElementsBoundByIndex.first(where: \.isHittable) ?? app.buttons["gallery-advanced-options"].firstMatch
        XCTAssertTrue(advanced.waitForExistence(timeout: 6), app.debugDescription)
        advanced.tap()
        let options = app.navigationBars["搜索选项"]
        XCTAssertTrue(options.waitForExistence(timeout: 6), app.debugDescription)
        app.buttons["advanced-search-query-open"].tap()
        let field = app.textFields["advanced-search-query-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), app.debugDescription)
        field.typeText("offlineparity")
        app.buttons["advanced-search-return-to-options"].tap()
        options.buttons["应用"].tap()
        XCTAssertTrue(app.staticTexts["Scoped fixture result"].waitForExistence(timeout: 8))

        openDrawer(in: app)
        let save = app.buttons["quick-search-save-current"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 6))
        XCTAssertTrue(save.isEnabled)
        save.tap()
        let firstSaved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "offlineparity", "订阅")).firstMatch
        XCTAssertTrue(firstSaved.waitForExistence(timeout: 6))

        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        openDrawer(in: app)
        let reopened = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "offlineparity", "订阅")).firstMatch
        XCTAssertTrue(reopened.waitForExistence(timeout: 6))
        reopened.tap()
        XCTAssertTrue(app.staticTexts["Scoped fixture result"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Global fixture result"].exists)
    }

    @MainActor func testManageQuickSearchOrderAndCancelOrConfirmDeletion() {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_QUICK_SEARCH_ORDER"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        openDrawer(in: app)

        let one = app.staticTexts["Order Fixture One"].firstMatch
        let two = app.staticTexts["Order Fixture Two"].firstMatch
        let three = app.staticTexts["Order Fixture Three"].firstMatch
        let manage = app.buttons["quick-search-manage"].firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThan(one.frame.midY, two.frame.midY)
        manage.tap()
        let handle = app.descendants(matching: .any).matching(
            NSPredicate(format: "(label BEGINSWITH %@ OR label ENDSWITH %@ OR identifier BEGINSWITH %@) AND (label CONTAINS %@ OR identifier CONTAINS %@)",
                        "Reorder", "重新排序", "Reorder", "Order Fixture One", "Order Fixture One")
        ).firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5), app.debugDescription)
        let target = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: two.frame.midY - one.frame.midY + 16))
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertLessThan(two.frame.midY, one.frame.midY, app.debugDescription)
        manage.tap()

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "EH_FIXTURE_QUICK_SEARCH_ORDER")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        openDrawer(in: app)
        XCTAssertTrue(one.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThan(two.frame.midY, one.frame.midY)
        manage.tap()
        func requestDeletion() {
            let remove = app.buttons["删除 Order Fixture Two"].firstMatch
            XCTAssertTrue(remove.waitForExistence(timeout: 5), app.debugDescription)
            remove.tap()
            XCTAssertTrue(app.alerts["删除快速搜索？"].waitForExistence(timeout: 5), app.debugDescription)
        }
        requestDeletion()
        app.alerts.firstMatch.buttons["取消"].tap()
        XCTAssertTrue(two.waitForExistence(timeout: 5))
        requestDeletion()
        app.alerts.firstMatch.buttons["删除"].tap()
        XCTAssertTrue(two.waitForNonExistence(timeout: 5))
        XCTAssertTrue(three.exists)
        #endif
    }

    @MainActor private func openDrawer(in app: XCUIApplication) {
        let entry = app.buttons["gallery-right-drawer-open"].firstMatch
        if app.frame.width > 700, entry.isHittable {
            entry.tap()
        } else {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.984, dy: 0.58))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.58))
            start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.15)
        }
        XCTAssertTrue(app.buttons["gallery-right-drawer-close"].firstMatch.waitForExistence(timeout: 6), app.debugDescription)
    }
}
