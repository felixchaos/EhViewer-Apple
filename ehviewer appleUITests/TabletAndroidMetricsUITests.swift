import XCTest

/// Android's tablet layout is the phone's, stretched: the same scenes and drawers, with the
/// dimensions its resource qualifiers change (shots/android-tablet/index.md, EhWindowMetrics).
/// These run on an iPad (smallest width ≥ 600); a split-view-narrow window gets phone metrics.
final class TabletAndroidMetricsUITests: XCTestCase {
    @MainActor private func launch(_ orientation: UIDeviceOrientation, arguments: [String] = [],
                                   environment: [String: String] = [:]) throws -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_PLACEHOLDER_COVERS"] = "1"
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launchArguments = arguments
        app.launch()
        try XCTSkipUnless(min(app.frame.width, app.frame.height) >= 600, "Requires a tablet window (sw600dp).")
        XCTAssertTrue(app.sceneDrawerButton.waitForExistence(timeout: 15), app.debugDescription)
        return app
    }

    /// Landscape iPad (sw720dp-land): SearchBar 76 + 2.6 from the sides, the 320 navigation
    /// drawer, 280 right drawers, 64 Toolbars with the title at 80, stop all on the Downloads
    /// toolbar instead of its overflow, 100-high settings headers and the 548 dialog.
    @MainActor func testLandscapeUsesAndroidTabletMetrics() throws {
        continueAfterFailure = false
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try launch(.landscapeLeft)
        let window = app.frame
        XCTAssertGreaterThan(window.width, window.height)

        // SearchBar card: the menu button starts the card, the + action ends it.
        let menu = app.sceneDrawerButton
        let action = app.topScene.buttons["search-bar-action"].firstMatch
        XCTAssertEqual(menu.frame.minX - window.minX, 78.6, accuracy: 1.5)
        XCTAssertEqual(window.maxX - action.frame.maxX, 78.6, accuracy: 1.5)
        XCTAssertEqual(menu.frame.height, 48, accuracy: 1)

        menu.tap()
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        XCTAssertEqual(drawer.frame.width, 320, accuracy: 1, "design_navigation_max_width at sw600dp")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))

        app.openListRightDrawer()
        let scrim = app.buttons["gallery-right-drawer-scrim"].firstMatch
        XCTAssertTrue(scrim.waitForExistence(timeout: 5))
        let scrimSettled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(window.maxX - scrim.frame.maxX - 280) <= 1.5
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [scrimSettled], timeout: 4), .completed,
                       "The right drawer stays drawer_max_width: scrim \(scrim.frame) in \(window)")
        scrim.tap()

        app.openDrawerDestination("downloads")
        XCTAssertTrue(app.sceneBackButton.waitForExistence(timeout: 8))
        XCTAssertEqual(app.sceneBackButton.frame.height, 64, accuracy: 1, "actionBarSize at sw600dp")
        XCTAssertEqual(app.sceneBackButton.frame.width, 56, accuracy: 1)
        XCTAssertEqual(app.sceneTitle.frame.minX - window.minX, 80, accuracy: 1.5)
        for id in ["downloads-sort-filter", "downloads-start-all", "downloads-stop-all", "downloads-overflow"] {
            XCTAssertTrue(app.topScene.buttons[id].firstMatch.exists, "Missing toolbar action \(id)")
        }
        app.topScene.buttons["downloads-overflow"].firstMatch.tap()
        let overflow = app.descendants(matching: .any)["downloads-overflow-menu"].firstMatch
        XCTAssertTrue(overflow.waitForExistence(timeout: 5))
        XCTAssertTrue(overflow.buttons["downloads-reset-progress"].exists)
        XCTAssertFalse(overflow.buttons["downloads-stop-all"].exists, "Stop all has its own icon on a tablet")
        app.tapOutsideDialog()
        XCTAssertTrue(overflow.waitForNonExistence(timeout: 5))

        app.openDrawerDestination("settings")
        let eh = app.buttons["drawer-settings-eh"].firstMatch
        XCTAssertTrue(eh.waitForExistence(timeout: 5))
        XCTAssertEqual(eh.frame.height, 100, accuracy: 1.5)
        XCTAssertEqual(eh.frame.width, window.width, accuracy: 1, "Settings span the window")
        eh.tap()
        let theme = app.descendants(matching: .any)["settings-picker-theme"].firstMatch
        app.scrollUntilHittable(theme, maxSwipes: 8)
        theme.tap()
        let dark = app.buttons["暗色"].firstMatch
        XCTAssertTrue(dark.waitForExistence(timeout: 5))
        XCTAssertEqual(dark.frame.width, 548, accuracy: 1, "abc_config_prefDialogWidth 580 less the 16 insets")
        XCTAssertEqual(dark.frame.midX, window.midX, accuracy: 1)
        app.tapOutsideDialog()
        XCTAssertTrue(dark.waitForNonExistence(timeout: 5))
    }

    /// GalleryListScene's columns: `gallery_list_column_width_short` (320) columns
    /// (STRATEGY_MIN_SIZE) of the width left by `gallery_list_margin_h`, 3 in landscape
    /// (1180 − 2 × 76 on an 11-inch iPad) and 2 in portrait (820 − 2 × 20); the reached card survives both turns.
    @MainActor func testListColumnsFollowRotationAndKeepTheReachedCard() throws {
        continueAfterFailure = false
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try launch(.landscapeLeft, arguments: ["-list_mode", "0", "-detail_card_width", "1"],
                             environment: ["EH_FIXTURE_DIRECT_COLD": "scrolled-reset"])
        let list = app.scrollViews["gallery-responsive-list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        func card(_ index: Int) -> XCUIElement {
            app.descendants(matching: .any)["gallery-list-card-\(900010000150 + index)"].firstMatch
        }
        func columns() -> Int {
            let top = card(0).frame.minY
            return (0..<4).prefix { abs(card($0).frame.minY - top) < 3 }.count
        }
        XCTAssertTrue(card(3).waitForExistence(timeout: 5))
        XCTAssertEqual(columns(), 3, app.debugDescription)
        XCTAssertEqual(card(0).frame.minX - app.frame.minX, 76, accuracy: 1.5)
        XCTAssertEqual(card(1).frame.minX - card(0).frame.maxX, 4, accuracy: 1, "gallery_list_interval")

        let reached = card(10)
        for _ in 0..<8 where !reached.isHittable { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(reached.isHittable)

        XCUIDevice.shared.orientation = .portrait
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.frame.width < app.frame.height && reached.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 8), .completed,
                       "Rotation lost the reached card: \(app.debugDescription)")
        // The fixture slips one extra gallery into the list, so count column edges rather
        // than pairing neighbouring ids.
        let twoColumns = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let edges = Set((6..<12).map { (card($0).frame.minX - app.frame.minX).rounded() })
            return edges.count == 2 && abs((edges.min() ?? 0) - 20) < 1.5
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [twoColumns], timeout: 5), .completed, app.debugDescription)

        XCUIDevice.shared.orientation = .landscapeLeft
        let back = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.frame.width > app.frame.height && reached.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 8), .completed,
                       "Rotation back lost the reached card: \(app.debugDescription)")
    }

    /// A window narrower than sw600dp (split view) resolves the phone metrics live: the
    /// fixture's pane width stands in for a 375-wide multitasking window.
    @MainActor func testNarrowWindowUsesPhoneMetrics() throws {
        continueAfterFailure = false
        let app = try launch(.portrait, environment: ["EH_FIXTURE_PANE_WIDTH": "375"])
        let pane = app.sceneDrawerButton.frame.minX
        let action = app.topScene.buttons["search-bar-action"].firstMatch
        XCTAssertEqual(action.frame.maxX - pane, 375 - 2 * 8.6, accuracy: 1.5, "gallery_search_bar_margin_h 6 + compat padding")

        app.sceneDrawerButton.tap()
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        XCTAssertEqual(drawer.frame.width, 280, accuracy: 1)
        // The fixture centres the pane in the window; close the drawer by the pane's scrim.
        func tapPane(_ x: CGFloat) {
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: pane - app.frame.minX + x, dy: app.frame.height * 0.6)).tap()
        }
        tapPane(360)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))

        app.openDrawerDestination("downloads")
        XCTAssertTrue(app.sceneBackButton.waitForExistence(timeout: 8))
        XCTAssertEqual(app.sceneBackButton.frame.height, 56, accuracy: 1)
        XCTAssertEqual(app.sceneTitle.frame.minX - app.sceneBackButton.frame.minX, 72, accuracy: 1.5)
        XCTAssertFalse(app.topScene.buttons["downloads-stop-all"].firstMatch.exists,
                       "Three action slots below 500: stop all goes to the overflow")
        app.topScene.buttons["downloads-overflow"].firstMatch.tap()
        let overflow = app.descendants(matching: .any)["downloads-overflow-menu"].firstMatch
        XCTAssertTrue(overflow.waitForExistence(timeout: 5))
        XCTAssertTrue(overflow.buttons["downloads-stop-all"].exists)
        tapPane(20)
        XCTAssertTrue(overflow.waitForNonExistence(timeout: 5))
    }
}
