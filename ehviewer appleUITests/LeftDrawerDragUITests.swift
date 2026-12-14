import XCTest

/// The left drawer's finger drag (com.hippo.drawerlayout.DrawerLayout under EhDrawerLayout): at a
/// root scene a drag in from the leading edge opens it and settles by DrawerLayout's 10% rule; an
/// open drawer is dragged closed; on a pushed scene the edge stays Back; a scene in choice mode
/// keeps the drawer locked.
final class LeftDrawerDragUITests: XCTestCase {
    @MainActor private func launch(launchPage: Int? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        if let launchPage { app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "\(launchPage)" }
        app.launchArguments += ["-list_mode", "0"]
        app.launch()
        return app
    }

    @MainActor private func drawer(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
    }

    @MainActor private func scrim(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["android-navigation-scrim"].firstMatch
    }

    /// A point `x` pt from the window's leading edge, halfway down.
    @MainActor private func point(_ app: XCUIApplication, x: CGFloat, y: CGFloat = 0.5) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: y)).withOffset(CGVector(dx: x, dy: 0))
    }

    @MainActor private func drag(_ app: XCUIApplication, from x: CGFloat, by dx: CGFloat,
                                 velocity: XCUIGestureVelocity = .slow, hold: TimeInterval = 0.2) {
        point(app, x: x).press(forDuration: 0.05, thenDragTo: point(app, x: x + dx),
                               withVelocity: velocity, thenHoldForDuration: hold)
    }

    /// Waits until the open drawer has slid all the way in.
    @MainActor private func waitForDrawerSettledOpen(_ app: XCUIApplication,
                                                     file: StaticString = #filePath, line: UInt = #line) {
        let panel = drawer(app)
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            panel.exists && abs(panel.frame.minX - app.frame.minX) < 1 && self.scrim(app).isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed, app.debugDescription,
                       file: file, line: line)
    }

    @MainActor private func assertDrawerStaysClosed(_ app: XCUIApplication, _ message: String,
                                                    file: StaticString = #filePath, line: UInt = #line) {
        // Past the 300 ms settle: a drawer that opened would still be there.
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: 1)
        XCTAssertFalse(drawer(app).exists, "\(message)\n\(app.debugDescription)", file: file, line: line)
        XCTAssertFalse(scrim(app).exists, message, file: file, line: line)
    }

    @MainActor func testEdgeDragAtTheRootOpensTheDrawer() {
        let app = launch()
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.sceneBackButton.exists, "The launch scene is the root.")

        drag(app, from: 2, by: 180)
        XCTAssertTrue(scrim(app).waitForExistence(timeout: 5), app.debugDescription)
        waitForDrawerSettledOpen(app)
        XCTAssertTrue(app.buttons["adaptive-tab-sidebar-item-history"].firstMatch.isHittable, app.debugDescription)

        scrim(app).tap()
        XCTAssertTrue(drawer(app).waitForNonExistence(timeout: 5), app.debugDescription)
    }

    @MainActor func testShortEdgeDragSettlesClosed() {
        let app = launch()
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 10), app.debugDescription)
        // Past the 8 pt slop but under 10% of the drawer's width (280 or 320).
        drag(app, from: 2, by: 20, hold: 0.4)
        assertDrawerStaysClosed(app, "A drag released before 10% of the drawer shows settles closed.")
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").isHittable, app.debugDescription)

        // The same edge still opens it with a longer drag.
        drag(app, from: 2, by: 120)
        XCTAssertTrue(scrim(app).waitForExistence(timeout: 5), app.debugDescription)
        waitForDrawerSettledOpen(app)
    }

    @MainActor func testDraggingTheOpenDrawerLeftClosesIt() {
        let app = launch()
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 10), app.debugDescription)
        app.openNavigationDrawer()
        waitForDrawerSettledOpen(app)
        let width = drawer(app).frame.width

        // Under 10% of the drawer back in: it settles open again.
        drag(app, from: width * 0.7, by: -16, hold: 0.4)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: 1)
        waitForDrawerSettledOpen(app)

        // Starting on a row: the drag takes the drawer along and the row does not open.
        let history = app.buttons["adaptive-tab-sidebar-item-history"].firstMatch
        XCTAssertTrue(history.isHittable, app.debugDescription)
        let start = history.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -width * 0.5, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(drawer(app).waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.waitForScene(titled: "历史", timeout: 1), "The drag must not select the row it began on.")
        XCTAssertFalse(app.sceneBackButton.exists, app.debugDescription)

        // From the scrim beside the drawer.
        app.openNavigationDrawer()
        waitForDrawerSettledOpen(app)
        drag(app, from: width + 40, by: -(width * 0.4), velocity: .fast, hold: 0.05)
        XCTAssertTrue(drawer(app).waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").isHittable, app.debugDescription)
    }

    @MainActor func testEdgeOnAPushedSceneGoesBack() {
        let app = launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        app.tapToPushScene(row)
        let back = app.topScene.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)

        drag(app, from: 2, by: app.frame.width * 0.7, velocity: .fast, hold: 0)
        XCTAssertTrue(back.waitForNonExistence(timeout: 6), "The edge goes Back on a pushed scene.")
        app.waitForSceneToSettle()
        assertDrawerStaysClosed(app, "Back owns the edge on a pushed scene.")
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").isHittable, app.debugDescription)
    }

    @MainActor func testChoiceModeLocksTheDrawer() {
        // 下载 as the launch scene (launch page 4): its root, with choice mode.
        let app = launch(launchPage: 4)
        XCTAssertTrue(app.topScene.buttons["fab-primary"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.sceneBackButton.exists, "下载 is the root scene.")

        app.setDownloadSelection(true)
        drag(app, from: 2, by: 180)
        assertDrawerStaysClosed(app, "Choice mode locks the left drawer (DownloadsScene.onIntoCustomChoice).")
        XCTAssertTrue(app.isSelectingDownloads, app.debugDescription)

        app.setDownloadSelection(false)
        drag(app, from: 2, by: 180)
        XCTAssertTrue(scrim(app).waitForExistence(timeout: 5), app.debugDescription)
        waitForDrawerSettledOpen(app)
    }
}
