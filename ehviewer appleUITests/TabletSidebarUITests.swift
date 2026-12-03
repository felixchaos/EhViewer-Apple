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
        let gallery = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        XCTAssertFalse(drawer.exists)
        let anchor = gallery.frame

        menu.tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        let history = app.buttons["adaptive-tab-sidebar-item-history"]
        let downloads = app.buttons["adaptive-tab-sidebar-item-downloads"]
        XCTAssertTrue(history.exists, app.debugDescription)
        XCTAssertTrue(downloads.exists)
        XCTAssertLessThan(history.frame.minY, downloads.frame.minY)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.50)).tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(gallery.isHittable)
        XCTAssertEqual(gallery.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(gallery.frame.minY, anchor.minY, accuracy: 2)

        menu.tap()
        let subscription = app.buttons["adaptive-tab-sidebar-item-subscription"]
        XCTAssertTrue(subscription.waitForExistence(timeout: 5))
        try tapCenter(of: subscription, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        menu.tap()
        XCTAssertTrue(subscription.waitForExistence(timeout: 5))
        XCTAssertTrue(subscription.isSelected)

        try tapCenter(of: subscription, in: app)
        XCTAssertTrue(drawer.exists, "Re-selecting the active destination must leave the drawer open.")
        XCTAssertTrue(subscription.isSelected)

        try tapCenter(of: history, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["阅读历史"].firstMatch.waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }
    @MainActor func testDrawerBackClosesBeforeDetailNavigation() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchEnvironment["EH_FIXTURE_TABLET_GRID"] = "1"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 696, "Requires wide navigation.")

        let card = app.descendants(matching: .any)["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.isHittable)
        let anchor = card.frame
        card.tap()

        let detailBack = app.buttons["gallery-detail-back"]
        XCTAssertTrue(detailBack.waitForExistence(timeout: 7))
        let detailTitle = app.staticTexts["Resume list filler 2"].firstMatch
        XCTAssertTrue(detailTitle.exists)

        let menu = app.buttons["adaptive-tab-sidebar-toggle"]
        let leadingX = menu.frame.minX - app.frame.minX + 8
        menu.tap()
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let y = app.frame.height * 0.47
        let start = origin.withOffset(CGVector(dx: leadingX, dy: y))
        let short = origin.withOffset(CGVector(dx: leadingX + 40, dy: y))
        let long = origin.withOffset(CGVector(dx: leadingX + 180, dy: y))
        start.press(forDuration: 0.05, thenDragTo: short, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertTrue(drawer.exists, "An incomplete Back swipe must not close the drawer.")
        start.press(forDuration: 0.05, thenDragTo: long, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(detailBack.isHittable, "The first Back action must leave the same detail open.")
        XCTAssertTrue(detailTitle.isHittable)

        detailBack.tap()
        XCTAssertTrue(detailBack.waitForNonExistence(timeout: 5))
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(card.frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    @MainActor func testExplicitRootFromDetailDoesNotKeepOldBackStack() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchEnvironment["EH_FIXTURE_TABLET_GRID"] = "1"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")

        let gallery = app.buttons["gallery-grid-900010000152"].firstMatch
        let detailBack = app.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        gallery.tap()
        XCTAssertTrue(detailBack.waitForExistence(timeout: 7))
        try selectDrawerDestination("popular", in: app)
        let popular = app.buttons["gallery-grid-900010000004"].firstMatch
        XCTAssertTrue(popular.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(popular.isHittable)
        XCTAssertFalse(detailBack.exists)
        XCTAssertFalse(app.buttons["workspace-back"].exists)
        try selectDrawerDestination("home", in: app)
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        XCTAssertTrue(gallery.isHittable, "Reopening Home must show its list, not the old detail.")
        XCTAssertFalse(detailBack.exists)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    @MainActor func testExplicitRootClosesTagWorkspaceButHistoryVisitKeepsIt() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_HISTORY_TAG"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")

        let origin = app.staticTexts["Synthetic tag history item"].firstMatch
        XCTAssertTrue(origin.waitForExistence(timeout: 8), app.debugDescription)
        origin.tap()
        let tag = app.buttons["route fixture"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 8), app.debugDescription)
        tag.tap()
        let workspaceBack = app.buttons["workspace-back"].firstMatch
        let tags = app.staticTexts["workspace-tags"].firstMatch
        XCTAssertTrue(workspaceBack.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(tags.exists)
        let originalTags = tags.label
        try selectDrawerDestination("downloads", in: app)
        XCTAssertFalse(tags.isHittable)
        try popDrawerVisit(in: app)
        XCTAssertTrue(tags.isHittable, "Returning from an ordinary destination must retain the tag workspace.")
        XCTAssertEqual(tags.label, originalTags)
        XCTAssertTrue(workspaceBack.isHittable)
        try selectDrawerDestination("toplist", in: app)
        XCTAssertTrue(app.staticTexts["Synthetic ranking launch"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(workspaceBack.exists)
        XCTAssertFalse(tags.exists)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    @MainActor func testDrawerReusesEarlierFavoritesAndPreservesHomeAnchor() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        let card = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.isHittable)
        let anchor = card.frame

        try selectDrawerDestination("favorites", in: app)
        try selectDrawerDestination("history", in: app)
        try selectDrawerDestination("favorites", in: app)
        try popDrawerVisit(in: app)
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(card.frame.minY, anchor.minY, accuracy: 2)
        XCTAssertFalse(app.buttons["drawer-visit-back"].exists)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    @MainActor func testDrawerHistoryPushesAgainWhileDownloadsReusesEarlierVisit() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        let card = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))

        try selectDrawerDestination("history", in: app)
        try selectDrawerDestination("downloads", in: app)
        try selectDrawerDestination("history", in: app)
        try popDrawerVisit(in: app)

        // If History had reused a lower scene, this would already be Home.
        try assertCheckedDrawerDestination("downloads", in: app)
        try popDrawerVisit(in: app)
        try assertCheckedDrawerDestination("history", in: app)
        try popDrawerVisit(in: app)
        XCTAssertTrue(card.isHittable)

        try selectDrawerDestination("downloads", in: app)
        try selectDrawerDestination("history", in: app)
        try selectDrawerDestination("downloads", in: app)
        try popDrawerVisit(in: app)
        XCTAssertTrue(card.isHittable, "Reopening an earlier Downloads must trim the overlying History.")
        XCTAssertFalse(app.buttons["drawer-visit-back"].exists)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    #if os(iOS)
    @MainActor private func launchDrawerStackFixture() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchEnvironment["EH_FIXTURE_TABLET_GRID"] = "1"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        return app
    }

    @MainActor private func popDrawerVisit(in app: XCUIApplication) throws {
        try tapCenter(of: app.buttons["drawer-visit-back"].firstMatch, in: app)
    }

    @MainActor private func assertCheckedDrawerDestination(_ destination: String, in app: XCUIApplication) throws {
        try tapCenter(of: app.buttons["adaptive-tab-sidebar-toggle"].firstMatch, in: app)
        let item = app.buttons["adaptive-tab-sidebar-item-\(destination)"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        XCTAssertTrue(item.isSelected)
        try tapCenter(of: app.buttons["android-navigation-scrim"].firstMatch, in: app)
    }

    @MainActor private func selectDrawerDestination(_ destination: String, in app: XCUIApplication) throws {
        let menus = app.buttons.matching(identifier: "adaptive-tab-sidebar-toggle")
        XCTAssertTrue(menus.firstMatch.waitForExistence(timeout: 6), app.debugDescription)
        // A retained root can still appear in XCTest's hierarchy. The top
        // workspace's header puts its menu below the root's menu.
        let shown = menus.allElementsBoundByIndex.filter { !$0.frame.isEmpty && app.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        let menu = try XCTUnwrap(shown.max { $0.frame.minY < $1.frame.minY })
        try tapCenter(of: menu, in: app)
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 5), app.debugDescription)
        let item = app.buttons["adaptive-tab-sidebar-item-\(destination)"].firstMatch
        if item.exists && item.frame.midY > min(drawer.frame.maxY, app.frame.maxY) - 8 {
            drawer.swipeUp()
        }
        try tapCenter(of: item, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5), app.debugDescription)
    }
    #endif

    #if os(iOS)
    @MainActor private func tapCenter(of element: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        let frame = element.frame
        XCTAssertFalse(frame.isEmpty, "Navigation item has no on-screen geometry")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY))
            .tap()
    }
    #endif
}
