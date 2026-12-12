import XCTest

final class GalleryRightDrawerUITests: XCTestCase {
    @MainActor func testDrawerPagingAnchorAndIndependentSearch() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide gallery")
        let anchor = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(anchor.waitForExistence(timeout: 8))
        let frame = anchor.frame
        let scroll = app.scrollViews["gallery-waterfall-scroll"].firstMatch
        let top = app.coordinate(withNormalizedOffset: .zero)
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            top.withOffset(CGVector(dx: x - app.frame.minX, dy: y - app.frame.minY))
        }

        let quick = app.buttons["gallery-right-quick-search"].firstMatch
        let subscriptions = app.buttons["gallery-right-subscriptions"].firstMatch
        let close = app.buttons["gallery-right-drawer-close"].firstMatch
        let tag = app.buttons["gallery-right-tag-offline"].firstMatch
        let y = scroll.frame.midY
        app.openListRightDrawer()
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(quick.isHittable, app.debugDescription)
        quick.tap()
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        XCTAssertTrue(tag.isHittable, app.debugDescription)
        // Android closes the drawer from the scrim: the close target sits just left of the drawer.
        let x = close.frame.maxX + 170
        at(x - 68, y).press(forDuration: 0.05, thenDragTo: at(x + 88, y),
                           withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertTrue(quick.isHittable, app.debugDescription)
        at(x + 88, y).press(forDuration: 0.05, thenDragTo: at(x - 68, y),
                           withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertTrue(subscriptions.isHittable, app.debugDescription)
        subscriptions.tap()
        XCTAssertTrue(quick.isHittable, app.debugDescription)
        let leftEdge = app.buttons["scene-drawer"].frame.minX + 6
        at(leftEdge, y).press(forDuration: 0.05, thenDragTo: at(leftEdge + 40, y),
                             withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertTrue(close.isHittable, "A short Back swipe must not dismiss the drawer.")
        at(leftEdge, y).press(forDuration: 0.05, thenDragTo: at(leftEdge + 155, y),
                             withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(anchor.isHittable)
        XCTAssertEqual(anchor.frame.minX, frame.minX, accuracy: 2)
        XCTAssertEqual(anchor.frame.minY, frame.minY, accuracy: 2)

        app.openListSearchPanel()
        XCTAssertFalse(close.exists)
        app.exitListSearch()
        XCTAssertTrue(anchor.waitForExistence(timeout: 5))
        XCTAssertTrue(anchor.isHittable)

        app.openListRightDrawer()
        XCTAssertTrue(quick.waitForExistence(timeout: 5))
        quick.tap()
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        tag.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        let result = app.buttons["gallery-grid-900010000499"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(result.isHittable)
        XCTAssertFalse(anchor.exists)
        XCTAssertFalse(app.sceneBackButton.exists,
                       "Selecting an exact tag replaces the current list rather than pushing a new screen.")
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    /// Android opens the right drawer from the screen edge only (gallery-list.md §A):
    /// a horizontal drag over the grid neither opens it nor steals scrolling or taps.
    @MainActor func testLandscapeContentDragLeavesDrawerToTheEdge() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide gallery")
        let waterfall = app.scrollViews["gallery-waterfall-scroll"].firstMatch
        XCTAssertTrue(waterfall.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["gallery-grid-900010000152"].firstMatch.waitForExistence(timeout: 6))
        let drawer = app.buttons["gallery-right-drawer-close"].firstMatch
        let scrim = app.buttons["gallery-right-drawer-scrim"].firstMatch
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            origin.withOffset(CGVector(dx: x - app.frame.minX, dy: y - app.frame.minY))
        }
        func drag(from x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat) {
            at(x, y).press(forDuration: 0.05, thenDragTo: at(x + dx, y + dy),
                          withVelocity: .slow, thenHoldForDuration: 0.06)
        }
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "gallery-grid-"))
        let view = waterfall.frame.insetBy(dx: 0, dy: 20)
        let cell = try XCTUnwrap(cards.allElementsBoundByIndex.filter {
            $0.isHittable && view.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
                && $0.frame.midY > waterfall.frame.minY + 60
        }.max(by: { $0.frame.maxX < $1.frame.maxX }))
        let right = cell.frame.maxX
        // Start inside the card, clear of the 30 pt edge strip that does open the drawer.
        let x = min(cell.frame.midX, app.frame.maxX - 60)
        let y = cell.frame.midY
        drag(from: x, y: y, dx: -155, dy: 0)
        XCTAssertFalse(drawer.exists, "A drag over the grid must not open the right drawer.")
        drag(from: waterfall.frame.midX, y: y, dx: -150, dy: 0)
        XCTAssertFalse(drawer.exists, "A drag over the grid must not open the right drawer.")
        XCTAssertFalse(app.buttons["gallery-detail-read"].exists)
        XCTAssertEqual(cell.frame.midY, y, accuracy: 2)

        app.openListRightDrawer()
        XCTAssertTrue(drawer.waitForExistence(timeout: 5), app.debugDescription)
        scrim.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.5)).tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertEqual(cell.frame.midY, y, accuracy: 2)
        let distance = min(130, y - waterfall.frame.minY - 22)
        XCTAssertGreaterThan(distance, 30)
        drag(from: x, y: y, dx: -6, dy: -distance)
        XCTAssertFalse(drawer.isHittable)
        XCTAssertTrue(!cell.exists || cell.frame.isEmpty || abs(cell.frame.midY - y) > 20,
                      "The same edge-adjacent column must yield to vertical scrolling.")
        let next = try XCTUnwrap(cards.allElementsBoundByIndex.first {
            abs($0.frame.maxX - right) < 5 &&
                // isHittable throws for scrolled-out waterfall cells on iOS 27; the frame decides.
                view.contains(CGPoint(x: x, y: $0.frame.midY))
        })
        at(x, next.frame.midY).tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(drawer.isHittable)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testCompactWaterfallDrawerDoesNotStealSearchInputOrSwitchSource() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launch()
        let waterfall = app.scrollViews["gallery-waterfall-scroll"].firstMatch
        let anchor = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(anchor.waitForExistence(timeout: 8))
        let close = app.buttons["gallery-right-drawer-close"].firstMatch
        let quick = app.buttons["gallery-right-quick-search"].firstMatch
        func pull(_ width: CGFloat, at y: CGFloat) {
            let frame = app.frame
            let x = waterfall.frame.midX - frame.minX
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: x / frame.width, dy: y))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -width, dy: 0)),
                        withVelocity: .slow, thenHoldForDuration: 0.10)
        }

        let search = app.beginListSearch()
        search.typeText("neutral draft")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        // Over the field: the list stays live under the SearchBar while typing (Android's
        // STATE_SIMPLE_SEARCH), so a slow pull over a cover is that cover's click.
        pull(105, at: (search.frame.midY - app.frame.minY) / app.frame.height)
        XCTAssertFalse(close.exists)
        XCTAssertEqual(search.value as? String, "neutral draft")
        XCTAssertTrue(app.keyboards.firstMatch.exists)

        // Switch to the already-applied adjacent source, then come back. A
        // retained editor/viewport must not consume the new drawer gesture.
        app.exitListSearch()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        app.openDrawerDestination("subscription")
        XCTAssertFalse(close.exists)
        app.openDrawerDestination("home")
        XCTAssertTrue(anchor.waitForExistence(timeout: 8))
        // In the list's own gap between the SearchBar and the first row: a slow pull that
        // stays over one cover is that cover's click, on Android as here.
        let bar = app.buttons["search-bar-title"].firstMatch
        XCTAssertGreaterThan(anchor.frame.minY - bar.frame.maxY, 6, app.debugDescription)
        let y = ((bar.frame.maxY + anchor.frame.minY) / 2 - app.frame.minY) / app.frame.height
        let before = anchor.frame
        pull(105, at: y)
        XCTAssertFalse(close.exists, "Only the screen edge opens the right drawer.")
        app.openListRightDrawer()
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(quick.isHittable)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(anchor.isHittable)
        XCTAssertEqual(anchor.frame.midY, before.midY, accuracy: 3)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testLandscapeClassicDrawerUsesListPaneTrailingEdge() throws {
        try verifyClassicDrawerPane(wide: true)
    }

    @MainActor func testCompactClassicDrawerDoesNotOpenFromListInterior() throws {
        try verifyClassicDrawerPane(wide: false)
    }

    @MainActor private func verifyClassicDrawerPane(wide: Bool) throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = wide ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch(listMode: 0)
        try XCTSkipUnless(!wide || app.frame.width >= 800, "Requires wide gallery")
        let drawer = app.buttons["gallery-right-drawer-close"].firstMatch
        let filler = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Resume list filler"))
        XCTAssertTrue(filler.firstMatch.waitForExistence(timeout: 8))
        let tile = try XCTUnwrap(filler.allElementsBoundByIndex.first {
            let y = $0.frame.midY
            return y > 165 && y < app.frame.maxY - 90 && $0.isHittable
        }, app.debugDescription)
        let paneMaxX = min(app.frame.maxX, app.topScene.frame.maxX)
        let insetX = paneMaxX - 12
        let outsideX = app.frame.maxX - 14
        let y = min(tile.frame.midY + 12, app.frame.maxY - 42)
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x - app.frame.minX, dy: y - app.frame.minY))
        }
        func drag(x: CGFloat, dx: CGFloat, dy: CGFloat = 0) {
            at(x, y).press(forDuration: 0.05, thenDragTo: at(x + dx, y + dy),
                           withVelocity: .slow, thenHoldForDuration: 0.08)
        }

        if wide && outsideX > paneMaxX + 10 {
            drag(x: outsideX, dx: -155)
            XCTAssertFalse(drawer.exists, "The area outside the visible pane must not own its drawer.")
        } else {
            drag(x: app.frame.midX + 35, dx: -155)
            XCTAssertFalse(drawer.exists, "The interior of the classic list must not start a drawer swipe.")
        }
        drag(x: insetX, dx: -155)
        XCTAssertTrue(drawer.waitForExistence(timeout: 5),
                      "Horizontal drag must open from the usable list edge. \(app.debugDescription)")
        XCTAssertLessThanOrEqual(drawer.frame.width, 46, "Accessibility must point at the close button, not the whole drawer.")
        drawer.tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        let oldY = tile.frame.midY
        drag(x: insetX, dx: -4, dy: -86)
        XCTAssertFalse(drawer.isHittable)
        XCTAssertTrue(!tile.exists || tile.frame.isEmpty || abs(tile.frame.midY - oldY) > 20)
        // Android's RecyclerView rows: the list is a lazy stack of cards, not a table.
        let cards = app.topScene.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "gallery-list-card-"))
        let tappable = try XCTUnwrap(cards.allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.midY > 155 && $0.frame.midY < app.frame.maxY - 30
        })
        at(tappable.frame.minX + 100, tappable.frame.midY).tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 5), app.debugDescription)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor private func launch(listMode: Int = 2) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchArguments += ["-list_mode", String(listMode), "-thumb_size", "1", "-detail_card_width", "0"]
        app.launch()
        return app
    }
}
