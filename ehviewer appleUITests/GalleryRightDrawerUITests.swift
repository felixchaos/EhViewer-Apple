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
        // DrawerLayout CLOSE_SENSITIVITY 0.9: a drag that leaves 90% of the drawer (280 pt) out
        // lets it settle back open.
        at(leftEdge, y).press(forDuration: 0.05, thenDragTo: at(leftEdge + 20, y),
                             withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertTrue(close.isHittable, "A drag that leaves 90% of the drawer out must not dismiss it.")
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

    /// DrawerLayout moves only the drawer that is out: with the left drawer open, a leftward drag
    /// in from the trailing edge closes the left drawer and leaves the right one shut.
    @MainActor func testTrailingEdgeLeavesTheRightDrawerShutWhileTheLeftIsOut() throws {
        #if os(iOS)
        continueAfterFailure = false
        let app = launch()
        XCTAssertTrue(app.buttons["gallery-grid-900010000152"].firstMatch.waitForExistence(timeout: 8))
        let close = app.buttons["gallery-right-drawer-close"].firstMatch
        let leftScrim = app.buttons["android-navigation-scrim"].firstMatch
        app.buttons["scene-drawer"].firstMatch.tap()
        XCTAssertTrue(leftScrim.waitForExistence(timeout: 5), app.debugDescription)
        app.openListRightDrawer()
        XCTAssertTrue(leftScrim.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(close.exists, "The right drawer stays shut while the left one is out.")
        // With the left drawer gone the same edge opens the right one.
        app.openListRightDrawer()
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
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
        // Above the SearchBar, clear of every cover: a pull that starts on (or a few points
        // from) a cover is that cover's click here, and on Android while it stays inside it.
        let bar = app.buttons["search-bar-title"].firstMatch
        XCTAssertGreaterThan(bar.frame.minY - app.frame.minY, 40, app.debugDescription)
        let y = ((bar.frame.minY - app.frame.minY) / 2) / app.frame.height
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

    /// SubscriptionDraw's drawer_gallery_list menu: + adds the list's keyword as a tag
    /// (标签不可用 without one, the duplicate tip for a subscribed one) through 添加标签 with
    /// 订阅 / 排除; the settings icon opens SubscriptionsScene (标签栏), whose delete asks 删除标签.
    @MainActor func testSubscriptionPageAddsTheListTagAndOpensTheTagScene() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SUBSCRIPTION_TAGS"] = "1"
        app.launchEnvironment["EH_FIXTURE_ACCOUNT_PROFILE"] = "1"
        app.launchArguments += ["-list_mode", "0"]
        app.launch()

        let toSubscriptions = app.buttons["gallery-right-quick-search"].firstMatch
        let add = app.buttons["gallery-right-subscription-add"].firstMatch
        let settings = app.buttons["gallery-right-subscription-settings"].firstMatch
        let close = app.buttons["gallery-right-drawer-close"].firstMatch
        func openSubscriptionPage() {
            app.openListRightDrawer()
            XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
            if !add.isHittable {
                XCTAssertTrue(toSubscriptions.waitForExistence(timeout: 5))
                toSubscriptions.tap()
            }
            XCTAssertTrue(add.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(settings.exists)
            XCTAssertTrue(app.buttons["gallery-right-tag-offline"].firstMatch.waitForExistence(timeout: 5))
        }

        XCTAssertTrue(app.topScene.buttons["search-bar-title"].firstMatch.waitForExistence(timeout: 8))
        // The home list has no keyword: getAddTagName returns null.
        openSubscriptionPage()
        add.tap()
        XCTAssertTrue(app.waitForToast("标签不可用"), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["gallery-right-add-tag-dialog"].exists)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        app.searchList("artist:neutraladded")
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 8), app.debugDescription)
        openSubscriptionPage()
        add.tap()
        let dialog = app.descendants(matching: .any)["gallery-right-add-tag-dialog"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(dialog.staticTexts["添加标签"].exists)
        XCTAssertEqual(app.textFields["gallery-right-add-tag-name"].firstMatch.value as? String, "artist:neutraladded")
        XCTAssertTrue(app.buttons["gallery-right-add-tag-hide"].exists, "排除 is the negative button.")
        app.buttons["gallery-right-add-tag-watch"].firstMatch.tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        let added = app.buttons["gallery-right-tag-created-1"].firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 6), app.debugDescription)
        // UserTag.getName: the namespace may read translated (艺术家) when the tag database is present.
        XCTAssertTrue(added.label.hasSuffix(":neutraladded"), added.label)
        // The same tag again: duplicate_quick_search, no dialog.
        add.tap()
        XCTAssertTrue(app.waitForToast("已存在相同的书签，名称为“artist:neutraladded”。"), app.debugDescription)
        XCTAssertFalse(dialog.exists)

        // 设置: SubscriptionsScene, the Toolbar scene 标签栏 with one row per tag.
        settings.tap()
        let title = app.topScene.staticTexts.matching(
            NSPredicate(format: "identifier == 'scene-title' AND label == '标签栏'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6), app.debugDescription)
        let addedRow = app.topScene.descendants(matching: .any)["subscriptions-row-created-1"].firstMatch
        let hiddenRow = app.topScene.descendants(matching: .any)["subscriptions-row-fixture-denied"].firstMatch
        XCTAssertTrue(addedRow.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.topScene.descendants(matching: .any)["subscriptions-row-offline"].firstMatch.exists)
        XCTAssertTrue(hiddenRow.exists)
        XCTAssertTrue(addedRow.images["订阅"].exists, "A watched tag shows the eye.")
        XCTAssertTrue(hiddenRow.images["排除"].exists, "A hidden tag shows the struck eye.")
        app.topScene.buttons["subscriptions-delete-created-1"].firstMatch.tap()
        let delete = app.descendants(matching: .any)["subscriptions-delete-dialog"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(delete.staticTexts["删除标签"].exists)
        XCTAssertTrue(delete.staticTexts["删除“artist:neutraladded”？"].exists)
        app.buttons["subscriptions-delete-confirm"].firstMatch.tap()
        XCTAssertTrue(addedRow.waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(hiddenRow.exists)
        app.sceneBackButton.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        if !close.exists { openSubscriptionPage() }
        XCTAssertTrue(app.buttons["gallery-right-tag-offline"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(added.exists, "The drawer reads the same tags the scene deleted from.")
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
