import XCTest

/// The scene stack under 减弱动态效果 (Settings → Accessibility → Motion → Reduce Motion), where the
/// shell opens and closes scenes without a slide. Runs only on a simulator that has the setting
/// on (`REDUCE_MOTION=1 wt-test.sh`); other runs skip it.
final class ReduceMotionNavigationUITests: XCTestCase {
    @MainActor private func launch() throws -> XCUIApplication {
        try XCTSkipUnless(UIAccessibility.isReduceMotionEnabled, "The simulator does not reduce motion.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchArguments += ["-list_mode", "0"]
        app.launch()
        return app
    }

    @MainActor func testCardOpensDetailAndBackButtonReturns() throws {
        let app = try launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        let back = app.topScene.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)
        back.tap()
        XCTAssertTrue(app.sceneDrawerButton.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").isHittable, app.debugDescription)
    }

    @MainActor func testEdgeSwipeLeavesDetailAndDrawerVisit() throws {
        let app = try launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        let back = app.topScene.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)
        edgeSwipeBack(app)
        XCTAssertTrue(back.waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.sceneDrawerButton.waitForExistence(timeout: 6), app.debugDescription)

        // A drawer visit (History) is a pushed scene too.
        app.openDrawerDestination("history")
        XCTAssertTrue(app.waitForScene(titled: "历史"), app.debugDescription)
        edgeSwipeBack(app)
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 6), app.debugDescription)
    }

    @MainActor private func edgeSwipeBack(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 2, dy: 0))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.05)
    }
}
