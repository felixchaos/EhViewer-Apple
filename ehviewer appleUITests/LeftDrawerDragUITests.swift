import XCTest

/// The window's rightward drag (`WorkspaceNavigationSession.leadingSwipeAction`). From the leading
/// edge it is the left drawer's finger drag (com.hippo.drawerlayout.DrawerLayout under
/// EhDrawerLayout) on every scene that leaves the drawer unlocked, pushed or not: it opens it and
/// settles by DrawerLayout's 10% rule; an open drawer is dragged closed; a scene in choice mode keeps
/// the drawer locked. Begun anywhere else in a pushed scene it goes Back; at the root it does
/// nothing; it leaves a sideways scroller, a vertical scroll and a dialog alone.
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

    /// Opens Synthetic Gallery's detail and returns its back arrow.
    @MainActor private func openDetail(_ app: XCUIApplication) -> XCUIElement {
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        app.tapToPushScene(row)
        let back = app.topScene.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)
        return back
    }

    /// A rightward drag begun inside the scene, clear of the edge strip.
    @MainActor private func contentSwipe(_ app: XCUIApplication, from x: CGFloat = 0.3, by dx: CGFloat = 0.6,
                                         y: CGFloat = 0.3, velocity: XCUIGestureVelocity = .fast,
                                         hold: TimeInterval = 0) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: app.frame.width * dx, dy: 0)),
                    withVelocity: velocity, thenHoldForDuration: hold)
    }

    @MainActor func testEdgeOnAPushedSceneOpensTheDrawer() {
        let app = launch()
        let back = openDetail(app)

        drag(app, from: 2, by: 180)
        XCTAssertTrue(scrim(app).waitForExistence(timeout: 5), "The edge opens the drawer on detail.\n\(app.debugDescription)")
        waitForDrawerSettledOpen(app)
        scrim(app).tap()
        XCTAssertTrue(drawer(app).waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(back.isHittable, "Opening the drawer left detail where it was.")

        // A drawer visit (历史) is a pushed scene too.
        app.openDrawerDestination("history")
        XCTAssertTrue(app.waitForScene(titled: "历史"), app.debugDescription)
        app.waitForSceneToSettle()
        drag(app, from: 2, by: 180)
        XCTAssertTrue(scrim(app).waitForExistence(timeout: 5), "The edge opens the drawer on 历史.\n\(app.debugDescription)")
        waitForDrawerSettledOpen(app)
        scrim(app).tap()
        XCTAssertTrue(drawer(app).waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.waitForScene(titled: "历史", timeout: 2), app.debugDescription)
    }

    @MainActor func testContentSwipeOnAPushedSceneGoesBack() {
        let app = launch()
        let back = openDetail(app)

        contentSwipe(app)
        XCTAssertTrue(back.waitForNonExistence(timeout: 6), "A swipe inside detail goes Back.\n\(app.debugDescription)")
        app.waitForSceneToSettle()
        assertDrawerStaysClosed(app, "A swipe inside the scene never opens the drawer.")
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").isHittable, app.debugDescription)

        app.openDrawerDestination("history")
        XCTAssertTrue(app.waitForScene(titled: "历史"), app.debugDescription)
        app.waitForSceneToSettle()
        contentSwipe(app)
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 6),
                      "A swipe inside 历史 goes Back.\n\(app.debugDescription)")
        app.waitForSceneToSettle()
        XCTAssertFalse(app.sceneBackButton.exists, app.debugDescription)
        assertDrawerStaysClosed(app, "A swipe inside the scene never opens the drawer.")
    }

    @MainActor func testContentSwipeAtTheRootDoesNothing() {
        let app = launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.sceneBackButton.exists, "The launch scene is the root.")
        let title = app.sceneTitle.exists ? app.sceneTitle.label : nil

        contentSwipe(app)
        assertDrawerStaysClosed(app, "A swipe inside the root scene does not open the drawer.")
        XCTAssertFalse(app.sceneBackButton.exists, app.debugDescription)
        XCTAssertTrue(row.isHittable, app.debugDescription)
        if let title { XCTAssertEqual(app.sceneTitle.label, title, app.debugDescription) }
    }

    @MainActor func testShortHeldContentSwipeDoesNotGoBack() {
        let app = launch()
        let back = openDetail(app)

        // Past the 8 pt slop, under 80 pt, slow, and held still before the release.
        contentSwipe(app, by: 50 / app.frame.width, velocity: .slow, hold: 0.4)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: 1)
        XCTAssertTrue(back.isHittable, "A short, held swipe settles back on detail.\n\(app.debugDescription)")
        assertDrawerStaysClosed(app, "A swipe inside the scene never opens the drawer.")

        // The same swipe, long and fast, goes Back.
        contentSwipe(app)
        XCTAssertTrue(back.waitForNonExistence(timeout: 6), app.debugDescription)
    }

    /// A drag that starts after a hold is a long press's, not Back's (0.3 s limit).
    @MainActor func testContentDragAfterAHoldDoesNotGoBack() {
        let app = launch()
        let back = openDetail(app)
        // On the cover, under the back arrow and clear of the edge strip: a held press on a
        // button would be the button's.
        let start = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 48, dy: back.frame.maxY + 60 - app.frame.minY))
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: app.frame.width * 0.5, dy: 0)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: 1)
        // Detail is still in the stack (whatever the press itself opened over it).
        XCTAssertTrue(app.descendants(matching: .any)["gallery-detail-back"].firstMatch.exists,
                      "A held drag does not go Back.\n\(app.debugDescription)")
        assertDrawerStaysClosed(app, "A held drag does not open the drawer.")
    }

    @MainActor func testRightwardDragOnASidewaysStripScrollsIt() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        // GalleryDetailActionsBlock's HorizontalScrollView, which overflows on a phone in portrait.
        app.launchEnvironment["EH_FIXTURE_GALLERY_INFO"] = "resource-signed"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8), app.debugDescription)
        app.tapToPushScene(home)
        let back = app.topScene.buttons["gallery-detail-back"].firstMatch
        let actions = app.scrollViews["gallery-detail-actions"].firstMatch
        let hath = app.buttons["gallery-detail-hath"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(hath.waitForExistence(timeout: 8), app.debugDescription)
        try XCTSkipUnless(hath.frame.maxX > app.frame.maxX,
                          "The detail action row fits this window: no sideways strip to drag.")
        for _ in 0..<3 where hath.frame.maxX > app.frame.maxX { actions.swipeLeft() }
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "scroll settles")], timeout: 1)
        let scrolled = hath.frame.minX

        let start = actions.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: app.frame.width * 0.6, dy: 0)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: 1)
        XCTAssertTrue(back.isHittable, "A drag on the sideways strip does not go Back.\n\(app.debugDescription)")
        XCTAssertGreaterThan(hath.frame.minX, scrolled + 40, "The drag scrolls the strip back.")
        assertDrawerStaysClosed(app, "A drag on the strip does not open the drawer.")
    }

    @MainActor func testVerticalScrollWithARightwardLeanStillScrolls() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        // A 历史 long enough to scroll, pushed as a drawer visit.
        app.launchEnvironment["EH_FIXTURE_FAST_LIBRARY"] = "1"
        app.launchArguments += ["-list_mode", "0"]
        app.launch()
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 10), app.debugDescription)
        app.openDrawerDestination("history")
        XCTAssertTrue(app.waitForScene(titled: "历史"), app.debugDescription)
        app.waitForSceneToSettle()
        let card = app.topScene.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'history-card-'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 12), app.debugDescription)
        let before = card.frame.minY

        // Up the screen, leaning 24 pt to the right.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.8))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 24, dy: -app.frame.height * 0.45)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        let moved = NSPredicate { _, _ in !card.exists || card.frame.minY < before - 20 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 5),
                       .completed, "The leaning drag scrolls 历史.\n\(app.debugDescription)")
        app.waitForSceneToSettle()
        XCTAssertTrue(app.waitForScene(titled: "历史", timeout: 2), "A vertical scroll does not go Back.")
        assertDrawerStaysClosed(app, "A vertical scroll does not open the drawer.")
    }

    @MainActor func testContentSwipeUnderAPopupMenuDoesNothing() {
        let app = launch()
        let back = openDetail(app)
        let menu = app.topScene.buttons["gallery-detail-menu-compact"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8), app.debugDescription)
        menu.tap()
        let refresh = app.buttons["gallery-detail-refresh"].firstMatch
        XCTAssertTrue(refresh.waitForExistence(timeout: 8), app.debugDescription)

        contentSwipe(app, y: 0.75)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: 1)
        XCTAssertTrue(back.exists, "A swipe under a popup menu does not go Back.\n\(app.debugDescription)")
        assertDrawerStaysClosed(app, "A swipe under a popup menu does not open the drawer.")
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
