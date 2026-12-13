#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
import CoreGraphics
import UIKit
import XCTest

final class FavoritesOfflineUITests: XCTestCase {
    @MainActor private func launch(cloud: String, importID: String? = nil, nativePicker: Bool = false, launchPage: Int? = nil, localReader: Bool = false, historyTag: Bool = false, clearFinished: Bool = false, downloadSort: Bool = false, workspaces: Bool = false, reimportResume: Bool = false, archiveSharing: Bool = false, archiveDelay: Bool = false, favOrder: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = cloud
        if let importID { app.launchEnvironment["EH_FIXTURE_IMPORT"] = importID }
        if nativePicker { app.launchEnvironment["EH_FIXTURE_NATIVE_FILE_PICKER"] = "1" }
        if reimportResume { app.launchEnvironment["EH_FIXTURE_REIMPORT_CLEARED_RESUME"] = "1" }
        if let launchPage { app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = String(launchPage) }
        if localReader { app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1" }
        if historyTag { app.launchEnvironment["EH_FIXTURE_HISTORY_TAG"] = "1" }
        if clearFinished { app.launchEnvironment["EH_FIXTURE_CLEAR_FINISHED"] = "1" }
        if downloadSort { app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SORT"] = "1" }
        if workspaces { app.launchEnvironment["EH_FIXTURE_WORKSPACES"] = "1" }
        if archiveSharing { app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SHARE_ID"] = UUID().uuidString }
        if archiveDelay { app.launchEnvironment["EH_FIXTURE_ARCHIVE_DELAY"] = "1" }
        if let favOrder { app.launchEnvironment["EH_FIXTURE_FAV_ORDER"] = favOrder }
        app.launch()
        return app
    }

    @MainActor private func launchDownloadNotificationFixture(_ delivery: String) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_NOTIFICATION"] = delivery
        app.launchArguments = ["-download_list_pagination", "YES", "-download_page_size", "50"]
        app.launch()
        return app
    }

    @MainActor private func waitForPage(_ element: XCUIElement, _ value: String, timeout: TimeInterval) -> Bool {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == YES AND value == %@", value), object: element)
        return XCTWaiter.wait(for: [match], timeout: timeout) == .completed
    }

    @MainActor func testColdDownloadNotificationOpensRequestedPageAndTask() {
        let app = launchDownloadNotificationFixture("cold")
        let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
        let back = app.sceneBackButton
        XCTAssertTrue(back.waitForExistence(timeout: 16), app.debugDescription)
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 7), app.debugDescription)
        let target = app.downloadsGrid.staticTexts["Pagination fixture 255"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 7))
        XCTAssertTrue(target.isHittable, app.debugDescription)
        app.popScene()
        XCTAssertTrue(waitForPage(indicator, "第 1 / 11 页", timeout: 5))
    }

    @MainActor func testWarmDownloadNotificationKeepsPreviousPageOnBack() {
        checkWarmDownloadNotification("warm")
    }

    @MainActor func testTargetedDownloadNotificationKeepsPreviousPageOnBack() {
        checkWarmDownloadNotification("targeted-warm")
    }

    @MainActor private func checkWarmDownloadNotification(_ scenario: String) {
        let app = launchDownloadNotificationFixture(scenario)
        let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 16))
        app.topScene.buttons["downloads-page-number-2"].firstMatch.tap()
        XCTAssertEqual(indicator.value as? String, "第 2 / 11 页")
        app.buttons["offline-download-notification-trigger"].firstMatch.tap()
        let back = app.sceneBackButton
        XCTAssertTrue(back.waitForExistence(timeout: 7))
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 7), app.debugDescription)
        let target = app.downloadsGrid.staticTexts["Pagination fixture 294"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 7))
        XCTAssertTrue(target.isHittable)
        app.popScene()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 5))
        XCTAssertTrue(app.downloadsGrid.staticTexts["Pagination fixture 51"].firstMatch.isHittable)
    }

    /// Back closes the 下载标签 drawer, then leaves selection, then pops (DownloadsScene.onBackPressed).
    @MainActor func testDownloadVisitBackClosesDrawerThenSelectionBeforePopping() {
        continueAfterFailure = false
        let app = launchDownloadNotificationFixture("warm")
        let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 16))
        app.topScene.buttons["downloads-page-number-2"].firstMatch.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))
        app.buttons["offline-download-notification-trigger"].firstMatch.tap()
        let back = app.sceneBackButton
        XCTAssertTrue(back.waitForExistence(timeout: 7))
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 7))
        let drawerRow = app.buttons["downloads-label-default"].firstMatch
        app.openDownloadLabels()
        app.popScene()
        XCTAssertTrue(drawerRow.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 5))

        app.setDownloadSelection(true)
        let target = app.downloadsGrid.staticTexts["Pagination fixture 294"].firstMatch
        XCTAssertTrue(target.isHittable)
        target.tap()
        XCTAssertTrue(app.downloadCard(titled: "Pagination fixture 294").isSelected)
        app.popScene()
        XCTAssertFalse(app.isSelectingDownloads, "Back leaves selection before it pops.")
        XCTAssertTrue(target.isHittable)
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 5))
        app.popScene()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 5))
    }

    @MainActor func testCompletedAndStaleDownloadNotificationsOpenList() {
        for delivery in ["completed", "removed"] {
            let app = launchDownloadNotificationFixture(delivery)
            let back = app.sceneBackButton
            XCTAssertTrue(back.waitForExistence(timeout: 12), app.debugDescription)
            let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
            XCTAssertTrue(indicator.waitForExistence(timeout: 7))
            XCTAssertEqual(indicator.value as? String, "第 1 / 11 页")
            let first = app.downloadsGrid.staticTexts["Pagination fixture 1"].firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 5), delivery)
            XCTAssertTrue(first.isHittable, delivery)
            app.terminate()
        }
    }

    /// History is one card grid at every width (HistoryScene's AutoStaggered RecyclerView):
    /// rotating reflows it around the reached cards. Opening a detail records history, so on
    /// Back that gallery is first while the list stays where it was.
    @MainActor func testHistoryRotationKeepsScrolledCardsAndDetail() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_FAST_LIBRARY"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launchArguments = ["-detail_card_width", "1"]
        app.launch()
        // The 24 fixture records are the newest history, item 0 first.
        let grid = app.topScene.scrollViews["history-grid"].firstMatch
        let first = historyCard(900010020000, in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 8), app.debugDescription)
        // By position: in landscape XCTest reports cards scrolled above the grid as hittable.
        func firstIsShown() -> Bool { first.exists && first.frame.intersects(grid.frame) }
        for _ in 0..<6 where firstIsShown() { grid.swipeUp(velocity: .slow) }
        XCTAssertFalse(firstIsShown())
        guard let anchorID = visibleHistoryRouteCards(in: app, grid: grid).first?.identifier else {
            return XCTFail(app.debugDescription)
        }
        let anchor = app.topScene.descendants(matching: .any)[anchorID].firstMatch

        func rotate(to orientation: UIDeviceOrientation, landscape: Bool) {
            XCUIDevice.shared.orientation = orientation
            let rotated = NSPredicate { _, _ in (app.frame.width > app.frame.height) == landscape }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: rotated, object: nil)],
                                          timeout: 8), .completed)
        }
        func assertKept(_ phase: String, file: StaticString = #filePath, line: UInt = #line) {
            let kept = NSPredicate { _, _ in anchor.exists && anchor.isHittable }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: kept, object: nil)],
                                         timeout: 6), .completed, phase, file: file, line: line)
            XCTAssertFalse(firstIsShown(), phase, file: file, line: line)
        }
        rotate(to: .landscapeLeft, landscape: true)
        assertKept("The wider grid must keep the reached cards")

        // Open a card below the top one, so the top card still marks the place.
        let below = visibleHistoryRouteCards(in: app, grid: grid).last(where: { $0.identifier != anchorID })
        guard let openedID = below?.identifier,
              let gid = Int64(openedID.dropFirst("history-card-".count)) else { return XCTFail(app.debugDescription) }
        let opened = app.topScene.descendants(matching: .any)[openedID].firstMatch
        let name = "History route item \(gid - 900010020000)"
        app.tapToPushScene(opened)
        let title = app.topScene.buttons["gallery-detail-copy-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertTrue(title.label.contains(name))
        rotate(to: .portrait, landscape: false)
        XCTAssertTrue(app.sceneBackButton.waitForExistence(timeout: 8))
        XCTAssertTrue(title.label.contains(name), "Rotation keeps the open detail.")
        app.popScene()
        assertKept("Back from the rotated detail must keep the list position")
        rotate(to: .landscapeLeft, landscape: true)
        assertKept("Widening a second time must not reset the list")
        rotate(to: .portrait, landscape: false)
        assertKept("Narrowing again must keep the list position")

        for _ in 0..<8 where !first.isHittable { grid.swipeDown(velocity: .fast) }
        XCTAssertTrue(first.isHittable)
        XCTAssertTrue(precedes(opened.frame, first.frame), "The opened gallery is now the newest record.")
    }

    @MainActor func testDownloadedReaderRotationKeepsLogicalPageAndBack() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = "empty"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launch()
        openSynthetic(app)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        XCTAssertTrue(app.waitForReaderPage("1/3", timeout: 8), app.debugDescription)
        // The seek bar jumps on release; the middle of three is page 2 in any direction.
        app.seekReader(to: 0.5)
        XCTAssertTrue(app.waitForReaderPage("2/3"), app.debugDescription)

        // Android recreates the reader on rotation and keeps the page.
        func rotate(to orientation: UIDeviceOrientation, landscape: Bool) {
            XCUIDevice.shared.orientation = orientation
            let rotated = NSPredicate { _, _ in (app.frame.width > app.frame.height) == landscape }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: rotated, object: nil)],
                                          timeout: 8), .completed)
            XCTAssertTrue(app.waitForReaderPage("2/3"), app.debugDescription)
            XCTAssertTrue(app.readerImage(2).waitForExistence(timeout: 5))
        }
        rotate(to: .landscapeLeft, landscape: true)
        rotate(to: .portrait, landscape: false)
        app.closeReader()
        let resume = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        XCTAssertTrue(app.waitForReaderPage("2/3", timeout: 8), "Detail's 阅读 resumes on the saved page.")
        app.closeReader()
    }

    /// Android HistoryScene requeries when it comes back, and opening a detail records history,
    /// so the opened gallery is first on Back while the list keeps its place.
    @MainActor func testWideHistoryFastScrollAndBackKeepTheListPosition() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchFastHistoryOnly()
        let first = historyCard(900010020000, in: app)
        let last = historyCard(900010020023, in: app)
        let thumb = app.descendants(matching: .any)["history-fast-scroll-thumb"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(thumb.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(first.isHittable)
        XCTAssertFalse(last.isHittable)

        dragFastScroll(thumb, in: app, to: 0.96)
        waitForHittable(last, in: app)
        XCTAssertFalse(first.isHittable)
        app.tapToPushScene(last)
        XCTAssertTrue(app.sceneBackButton.waitForExistence(timeout: 8), app.debugDescription)
        let title = app.topScene.buttons["gallery-detail-copy-title"].firstMatch
        XCTAssertTrue(title.label.contains("History route item 23"), app.debugDescription)
        app.popScene()
        // The scroller belongs to the page on top: it re-attaches once the list is uncovered.
        waitForHittable(thumb, in: app)
        XCTAssertFalse(first.isHittable, "Back must retain the list position.")
        dragFastScroll(thumb, in: app, to: 0.10)
        waitForHittable(first, in: app)
        waitForHittable(last, in: app)
        XCTAssertTrue(precedes(last.frame, first.frame), "The opened gallery is now the newest record.")
    }

    @MainActor func testCompactLocalFavoritesFastScrollAndBackKeepTheReachedItem() {
        checkFavoritesFastScroll(source: "Local Favorite", slot: -2, wide: false)
    }

    @MainActor func testWideCloudFavoritesFastScrollAndBackKeepTheReachedCard() {
        checkFavoritesFastScroll(source: "Cloud Favorite", slot: 0, wide: true)
    }

    /// Favorites keep their order when a detail opens, so Back finds the reached card in place.
    @MainActor private func checkFavoritesFastScroll(source: String, slot: Int, wide: Bool) {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = wide ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_FAST_LIBRARY"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "3"
        app.launchArguments = ["-detail_card_width", "1"]
        app.launch()
        chooseCategory(slot, in: app)

        let prefix = "\(source) route item "
        let first = app.topScene.staticTexts[prefix + "0"].firstMatch
        let last = app.topScene.staticTexts[prefix + "23"].firstMatch
        let thumb = app.descendants(matching: .any)["favorites-fast-scroll-thumb"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(thumb.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(first.isHittable)
        XCTAssertFalse(last.isHittable)

        dragFastScroll(thumb, in: app, to: 0.96)
        waitForHittable(last, in: app)
        XCTAssertFalse(first.isHittable)
        assertCardsInWindow(app)
        let anchor = last.frame
        app.tapToPushScene(last)
        XCTAssertTrue(app.sceneBackButton.waitForExistence(timeout: 8), app.debugDescription)
        let title = app.topScene.buttons["gallery-detail-copy-title"].firstMatch
        XCTAssertTrue(title.label.contains(prefix + "23"), app.debugDescription)
        app.popScene()
        waitForHittable(last, in: app)
        XCTAssertEqual(last.frame.minY, anchor.minY, accuracy: 5, "Back must retain the list position.")
        // The scroller belongs to the page on top: it re-attaches once the list is uncovered.
        waitForHittable(thumb, in: app)
        dragFastScroll(thumb, in: app, to: 0.10)
        waitForHittable(first, in: app)
    }

    /// A two-column phone grid scrolled to its end and rotated keeps its end on screen
    /// (EhReflowAnchor restores the last card, in the second column) without moving sideways.
    @MainActor func testFavoritesGridEndRotatedToLandscapeStaysInWindow() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_FAST_LIBRARY"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "3"
        app.launchArguments = ["-detail_card_width", "1"]
        app.launch()
        chooseCategory(0, in: app)

        let prefix = "Cloud Favorite route item "
        let last = app.topScene.staticTexts[prefix + "23"].firstMatch
        let thumb = app.descendants(matching: .any)["favorites-fast-scroll-thumb"].firstMatch
        XCTAssertTrue(app.topScene.staticTexts[prefix + "0"].firstMatch.waitForExistence(timeout: 12),
                      app.debugDescription)
        XCTAssertTrue(thumb.waitForExistence(timeout: 5), app.debugDescription)
        dragFastScroll(thumb, in: app, to: 0.96)
        waitForHittable(last, in: app)

        XCUIDevice.shared.orientation = .landscapeLeft
        let card22 = app.topScene.descendants(matching: .any)["favorites-card-900010022022"].firstMatch
        let card23 = app.topScene.descendants(matching: .any)["favorites-card-900010022023"].firstMatch
        let sideBySide = NSPredicate { _, _ in
            card22.exists && card23.exists && abs(card22.frame.minY - card23.frame.minY) < 3
                && card22.frame.maxX <= card23.frame.minX + 1
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: sideBySide, object: nil)],
                                     timeout: 7), .completed, "The landscape grid has two columns.\n\(app.debugDescription)")
        waitForHittable(last, in: app)
        assertCardsInWindow(app)
        waitForHittable(thumb, in: app)
    }

    /// Every Favorites card on screen lies whole within the window's width: a grid scrolled
    /// sideways cuts its last column at the window's edge.
    @MainActor private func assertCardsInWindow(_ app: XCUIApplication,
                                                file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch.frame
        let cards = app.topScene.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'favorites-card-'")).allElementsBoundByIndex
        XCTAssertFalse(cards.isEmpty, app.debugDescription, file: file, line: line)
        for card in cards where card.frame.intersects(window) {
            XCTAssertGreaterThanOrEqual(card.frame.minX, window.minX, card.identifier, file: file, line: line)
            XCTAssertLessThanOrEqual(card.frame.maxX, window.maxX, card.identifier, file: file, line: line)
        }
    }

    /// Drags a fast-scroll thumb to a height of the window (0 top, 1 bottom).
    @MainActor private func dragFastScroll(_ thumb: XCUIElement, in app: XCUIApplication, to y: CGFloat) {
        let x = (thumb.frame.midX - app.frame.minX) / app.frame.width
        thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)),
                   withVelocity: .slow, thenHoldForDuration: 0.25)
    }

    @MainActor private func waitForHittable(_ item: XCUIElement, in app: XCUIApplication,
                                            file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate { _, _ in item.exists && item.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)],
                                     timeout: 7), .completed, app.debugDescription, file: file, line: line)
    }

    /// `a` comes before `b` in a card grid: an earlier row, or further left in the same row.
    private func precedes(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minY - b.minY) < 3 ? a.minX < b.minX : a.minY < b.minY
    }

    /// A History card (`history-card-<gid>`) of the scene on top.
    @MainActor private func historyCard(_ gid: Int64, in app: XCUIApplication) -> XCUIElement {
        app.topScene.descendants(matching: .any)["history-card-\(gid)"].firstMatch
    }

    /// The fast-library History cards (gids 900010020000-023) fully inside `grid`, top row first.
    @MainActor private func visibleHistoryRouteCards(in app: XCUIApplication, grid: XCUIElement) -> [XCUIElement] {
        let viewport = grid.frame
        return app.topScene.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "history-card-9000100200"))
            .allElementsBoundByIndex
            .filter { $0.exists && $0.isHittable && viewport.contains($0.frame) }
            .sorted { precedes($0.frame, $1.frame) }
    }

    /// History holding only the 24 fast-library records, item 0 newest: 全部清除 drops what
    /// earlier tests left, and the relaunch seeds the fixture again.
    @MainActor private func launchFastHistoryOnly() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_FAST_LIBRARY"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launchArguments = ["-detail_card_width", "1"]
        app.launch()
        clearHistory(in: app)
        app.terminate()
        app.launch()
        return app
    }

    /// HistoryScene.showClearAllDialog: 清除所有阅读历史？ → 全部清除, then the empty tip.
    @MainActor private func clearHistory(in app: XCUIApplication) {
        let clear = app.topScene.buttons["history-clear-all"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 8), app.debugDescription)
        clear.tap()
        let confirm = app.buttons["history-clear-confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        XCTAssertTrue(app.topScene.staticTexts["这里是阅读历史"].waitForExistence(timeout: 6), app.debugDescription)
    }

    @MainActor func testFavoriteGridWidthChangeKeepsCategoryAndReachedCard() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_FAST_LIBRARY"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "3"
        app.launchArguments = ["-list_mode", "2", "-thumb_size", "1"]
        app.launch()

        chooseCategory(0, in: app)
        // Settings.getListMode grid: FavoritesAdapter draws the covers in the waterfall.
        let scroll = app.topScene.scrollViews["favorites-waterfall"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 8))
        func card(_ offset: Int) -> XCUIElement {
            app.topScene.buttons["favorites-card-\(900010022000 + offset)"].firstMatch
        }
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.88))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.40))
        for _ in 0..<7 {
            if card(16).isHittable { break }
            start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(card(16).isHittable)
        let viewport = scroll.frame
        let candidates = app.topScene.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "favorites-card-900010022"))
        let visible = try XCTUnwrap(candidates.allElementsBoundByIndex.compactMap { item -> (String, CGRect)? in
            let frame = item.frame
            guard frame.minY >= viewport.minY + 1, frame.minY < viewport.maxY - 40 else { return nil }
            return (item.identifier, frame)
        }.min { lhs, rhs in
            abs(lhs.1.minY - rhs.1.minY) < 1 ? lhs.0 < rhs.0 : lhs.1.minY < rhs.1.minY
        })
        let anchor = app.topScene.buttons[visible.0].firstMatch
        let wide = visible.1.width
        func assertSame(_ narrower: Bool) {
            let ready = NSPredicate { _, _ in
                guard anchor.exists, scroll.exists else { return false }
                let frame = anchor.frame, viewport = scroll.frame
                guard frame.midY > viewport.minY, frame.minY < viewport.maxY - 25 else { return false }
                return anchor.isHittable && (narrower || abs(frame.width - wide) < 4)
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)],
                                         timeout: 8), .completed, "The same favorite must still be visible after width reflow")
        }
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.frame.width < 600)
        assertSame(true)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.frame.width >= 800)
        assertSame(false)
        app.tapToPushScene(anchor)
        XCTAssertTrue(app.sceneBackButton.waitForExistence(timeout: 8))
        app.popScene()
        assertSame(false)
        // The scrolled list has moved the SearchBar card away; the drawer still marks 收藏夹 0.
        app.openListRightDrawer()
        let slot = app.topScene.buttons["favorites-slot-0"].firstMatch
        XCTAssertTrue(slot.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(slot.isSelected)
    }

    @MainActor func testDownloadsWidthChangeKeepsPageAndReachedCard() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOADS_WIDE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-detail_card_width", "1", "-download_list_pagination", "YES", "-download_page_size", "50"]
        app.launch()

        let page = app.staticTexts["downloads-page-indicator"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 16))
        XCTAssertTrue(waitForPage(page, "第 1 / 11 页", timeout: 7))
        app.topScene.buttons["downloads-page-number-2"].firstMatch.tap()
        // One RecyclerView at every width: the columns follow the width, the list stays.
        let grid = app.downloadsGrid
        let thumb = app.descendants(matching: .any)["download-fast-scroll-thumb"].firstMatch
        XCTAssertTrue(thumb.waitForExistence(timeout: 5))
        thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1, thenDragTo: grid.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.98)),
            withVelocity: .slow, thenHoldForDuration: 0.25
        )

        func assertReachedEnd(_ phase: String) {
            XCTAssertTrue(grid.waitForExistence(timeout: 8))
            let last = grid.staticTexts["Pagination fixture 100"].firstMatch
            let visible = NSPredicate { _, _ in last.exists && last.isHittable }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: visible, object: nil)],
                                         timeout: 7), .completed, phase)
            XCTAssertTrue(waitForPage(page, "第 2 / 11 页", timeout: 5))
            XCTAssertEqual(app.sceneTitle.label, "默认(501)", phase)
        }
        assertReachedEnd("Narrow page before the reflow")
        XCUIDevice.shared.orientation = .landscapeLeft
        assertReachedEnd("Wide columns keep the page and the reached card")
        XCUIDevice.shared.orientation = .portrait
        assertReachedEnd("Narrow again after the return")
    }

    @MainActor func testDownloadFastScrollStaysOnCompactPage() {
        checkFastScroll(wide: false)
    }

    @MainActor func testDownloadFastScrollStaysOnWidePage() {
        checkFastScroll(wide: true)
    }

    @MainActor private func checkFastScroll(wide: Bool) {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = wide ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        if wide { app.launchEnvironment["EH_FIXTURE_DOWNLOADS_WIDE"] = "1" }
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-detail_card_width", "1", "-download_list_pagination", "YES", "-download_page_size", "50"]
        app.launch()

        let page = app.staticTexts["downloads-page-indicator"].firstMatch
        let thumb = app.descendants(matching: .any)["download-fast-scroll-thumb"].firstMatch
        let list = app.downloadsGrid
        XCTAssertTrue(page.waitForExistence(timeout: 16))
        let second = app.topScene.buttons["downloads-page-number-2"].firstMatch
        XCTAssertTrue(second.isHittable)
        second.tap()

        let first = list.staticTexts["Pagination fixture 51"].firstMatch
        let last = list.staticTexts["Pagination fixture 100"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertTrue(thumb.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(first.isHittable)
        XCTAssertFalse(last.isHittable)
        XCTAssertEqual(thumb.value as? String, "0%")

        let from = thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.50))
        let trackTop = list.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.01))
        let trackBottom = list.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.98))
        from.press(forDuration: 0.1, thenDragTo: trackBottom, withVelocity: .slow, thenHoldForDuration: 0.25)
        let bottom = NSPredicate { _, _ in last.exists && last.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: bottom, object: nil)],
                                     timeout: 7), .completed, app.debugDescription)
        XCTAssertEqual(page.value as? String, "第 2 / 11 页")
        XCTAssertFalse(first.isHittable)

        from.press(forDuration: 0.1, thenDragTo: trackTop, withVelocity: .slow, thenHoldForDuration: 0.25)
        let top = NSPredicate { _, _ in first.exists && first.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: top, object: nil)],
                                     timeout: 7), .completed, app.debugDescription)
        XCTAssertEqual(page.value as? String, "第 2 / 11 页")

        // A card's own button stays outside the handle's hit region.
        XCTAssertTrue(app.buttons["download-cover-900030000051"].firstMatch.isHittable)
        let fifth = app.topScene.buttons["downloads-page-number-5"].firstMatch
        if fifth.isHittable { fifth.tap() }
        let nextPage = app.topScene.buttons["downloads-page-next"].firstMatch
        for _ in 0..<10 {
            if !nextPage.isEnabled { break }
            nextPage.tap()
        }
        XCTAssertTrue(waitForPage(page, "第 11 / 11 页", timeout: 5))
        XCTAssertTrue(thumb.waitForNonExistence(timeout: 5), "A list that fits does not need a fast-scroll target.")
    }

    /// Drag is the FAB column's 开启拖拽 (DownloadsScene.onClickSecondaryFab, position 6); a long
    /// press on a cover then drags it among the shown cards (onCheckCanStartDrag).
    @MainActor func testCoverDragReordersOnlyTheFilteredPageAndPersists() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOADS_WIDE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_REORDER"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-detail_card_width", "1", "-download_list_pagination", "YES", "-download_page_size", "50"]
        app.launch()
        let grid = app.downloadsGrid
        let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
        let dragToggle = app.topScene.buttons["fab-drag"].firstMatch
        let cover = app.buttons["download-cover-900030000051"].firstMatch
        let a = grid.staticTexts["Pagination fixture 51"].firstMatch
        let hidden = grid.staticTexts["Pagination fixture 52"].firstMatch
        let b = grid.staticTexts["Pagination fixture 53"].firstMatch
        func chooseSecondPage() {
            let second = app.topScene.buttons["downloads-page-number-2"].firstMatch
            XCTAssertTrue(second.waitForExistence(timeout: 12))
            second.tap()
            XCTAssertTrue(a.waitForExistence(timeout: 6))
        }
        // onCheckCanStartDrag: a move from the thumb drags at once, without a long press.
        func drag(_ start: XCUICoordinate, to end: XCUICoordinate) {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        func thumb(_ gid: Int64) -> XCUICoordinate {
            app.topScene.descendants(matching: .any)["download-card-\(gid)"].firstMatch
                .coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        }
        func center(_ element: XCUIElement) -> XCUICoordinate {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        }
        func waitUntil(_ message: String, _ condition: @escaping () -> Bool) {
            let predicate = NSPredicate { _, _ in condition() }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)],
                                         timeout: 7), .completed, message)
        }
        XCTAssertTrue(indicator.waitForExistence(timeout: 14))
        app.pickDownloadsMenu("downloads-sort-filter", [("downloads-filter-status", "根据状态过滤"), ("", "已下载")])
        chooseSecondPage()
        XCTAssertTrue(b.isHittable)
        XCTAssertFalse(hidden.exists)
        XCTAssertLessThan(a.frame.minX, b.frame.minX)
        app.setDownloadSelection(true)
        XCTAssertEqual(dragToggle.label, "开启拖拽")
        dragToggle.tap()
        XCTAssertEqual(dragToggle.label, "关闭拖拽")
        app.setDownloadSelection(false)
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        drag(center(cover), to: center(app.sceneTitle))
        XCTAssertLessThan(a.frame.minX, b.frame.minX, "Leaving the list without passing a card moves nothing.")
        drag(center(cover), to: center(b))
        waitUntil(app.debugDescription) { a.exists && b.exists && b.frame.minX < a.frame.minX }
        XCTAssertFalse(hidden.exists)
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 5))
        XCTAssertFalse(app.readerProgress.exists)
        XCTAssertFalse(app.buttons["gallery-detail-read"].exists, "A drop is not a thumb tap.")
        XCTAssertFalse(app.isSelectingDownloads, "A cover drag does not start selection.")

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_KEEP_DISPLAY_ORDER"] = "1"
        app.launch()
        // The status filter is not kept; the times are: 53 took 51's, 51 took 53's and 52,
        // hidden by the filter, kept its own (EhDB.moveDownloadInfo).
        chooseSecondPage()
        XCTAssertTrue(hidden.isHittable)
        let order = "51 \(a.frame) 52 \(hidden.frame) 53 \(b.frame)"
        XCTAssertLessThan(b.frame.minX, hidden.frame.minX, order)
        XCTAssertEqual(b.frame.minY, hidden.frame.minY, accuracy: 3, order)
        XCTAssertTrue(a.frame.minX > hidden.frame.minX || a.frame.minY > hidden.frame.minY + 3, order)
        XCTAssertEqual(app.buttons["download-card-action-900030000052"].firstMatch.label, "停止")
        // The switch is kept, and the thumb drags in selection too without checking the card.
        app.setDownloadSelection(true)
        XCTAssertEqual(dragToggle.label, "关闭拖拽")
        drag(thumb(900030000053), to: center(hidden))
        waitUntil(app.debugDescription) { hidden.frame.minX < b.frame.minX }
        XCTAssertTrue(app.isSelectingDownloads)
        XCTAssertFalse(app.downloadCard(titled: "Pagination fixture 53").isSelected)
        app.setDownloadSelection(false)
    }

    @MainActor func testWideDownloadsCoversUseIndependentRoutes() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        checkDownloadCoverRoutes(wide: true)
    }

    @MainActor func testCompactDownloadsCoversUseIndependentRoutes() {
        XCUIDevice.shared.orientation = .portrait
        checkDownloadCoverRoutes(wide: false)
    }

    @MainActor private func checkDownloadCoverRoutes(wide: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOADS_WIDE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_COVER_ROUTE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-detail_card_width", "1", "-download_list_pagination", "YES", "-download_page_size", "50"]
        app.launch()
        let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 16), app.debugDescription)
        app.topScene.buttons["downloads-page-number-2"].firstMatch.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 7))
        let plain = app.downloadsGrid.staticTexts["Pagination fixture 51"].firstMatch
        let cover = app.buttons["download-cover-900030000051"].firstMatch
        let local = app.buttons["download-cover--900030000052"].firstMatch
        // The reader's N/M header shows whenever a reader is open.
        let reader = app.readerProgress
        let detailRead = app.topScene.buttons["gallery-detail-read"].firstMatch
        func tapPosition(of element: XCUIElement) {
            XCTAssertTrue(element.isHittable)
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: element.frame.midX - app.frame.minX,
                                     dy: element.frame.midY - app.frame.minY)).tap()
        }
        XCTAssertTrue(cover.waitForExistence(timeout: 6))
        let anchor = plain.frame
        let coverFrame = cover.frame
        tapPosition(of: cover)
        XCTAssertTrue(detailRead.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertFalse(reader.exists)
        app.popScene()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))
        XCTAssertEqual(plain.frame.minY, anchor.minY, accuracy: 3)
        XCTAssertEqual(plain.frame.minX, anchor.minX, accuracy: 3)

        tapPosition(of: local)
        let info = app.descendants(matching: .any)["downloads-import-info"].firstMatch
        XCTAssertTrue(info.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(info.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Local cover fixture")).firstMatch.exists)
        XCTAssertFalse(detailRead.exists)
        XCTAssertFalse(reader.exists)
        XCTAssertTrue(info.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "这是从本地存储中导入的项目")).firstMatch.exists)
        info.buttons["确定"].firstMatch.tap()

        tapPosition(of: plain)
        XCTAssertTrue(app.waitForReader(timeout: 6), app.debugDescription)
        app.closeReader()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))
        XCTAssertEqual(plain.frame.minY, anchor.minY, accuracy: 3)

        app.setDownloadSelection(true)
        XCTAssertFalse(cover.exists, "In selection the cover is part of the card.")
        // In selection the thumb's own click listener does nothing (DownloadAdapter.onClick
        // returns while isInCustomChoice), so the card is not checked either.
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: coverFrame.midX - app.frame.minX, dy: coverFrame.midY - app.frame.minY)).tap()
        XCTAssertFalse(app.downloadCard(titled: "Pagination fixture 51").isSelected, app.debugDescription)
        XCTAssertTrue(app.isSelectingDownloads)
        XCTAssertFalse(detailRead.exists)
        XCTAssertFalse(reader.exists)
        app.setDownloadSelection(false)
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))
    }

    @MainActor func testWideDownloadsKeepsCardActionsAndPageScope() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOADS_WIDE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_NOTIFICATION"] = "warm"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-detail_card_width", "1", "-download_list_pagination", "YES", "-download_page_size", "50"]
        app.launch()

        let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 16), app.debugDescription)
        let grid = app.downloadsGrid
        XCTAssertTrue(grid.exists)
        app.topScene.buttons["downloads-page-number-2"].firstMatch.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 7))

        let completed = grid.staticTexts["Pagination fixture 51"].firstMatch
        let running = grid.staticTexts["Pagination fixture 52"].firstMatch
        XCTAssertTrue(completed.isHittable)
        XCTAssertTrue(running.isHittable)
        XCTAssertGreaterThan(running.frame.minX, completed.frame.maxX)
        XCTAssertEqual(running.frame.minY, completed.frame.minY, accuracy: 3)

        // DownloadAdapter: 停止 while waiting or downloading, otherwise 开始 (finished cards too).
        func action(_ number: Int) -> XCUIElement {
            grid.buttons["download-card-action-\(900030000000 + number)"].firstMatch
        }
        XCTAssertEqual(action(51).label, "开始")
        XCTAssertEqual(action(52).label, "停止")
        XCTAssertTrue(action(52).isHittable, app.debugDescription)
        action(52).tap()
        let stopped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "开始"), object: action(52))
        XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 6), .completed, app.debugDescription)
        XCTAssertFalse(app.readerProgress.exists, "The card's button must not also open the reader.")

        // 全选 covers the shown page only.
        app.setDownloadSelection(true)
        app.topScene.buttons["fab-select-all"].firstMatch.tap()
        XCTAssertTrue(app.downloadCard(titled: "Pagination fixture 51").isSelected)
        let dialog = app.requestDownloadRemoval(count: 50)
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.isSelectingDownloads, "Cancel keeps the selection.")
        app.setDownloadSelection(false)
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))

        app.buttons["offline-download-notification-trigger"].firstMatch.tap()
        let back = app.sceneBackButton
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 7))
        let target = app.downloadsGrid.staticTexts["Pagination fixture 294"].firstMatch
        XCTAssertTrue(target.isHittable, app.debugDescription)
        app.popScene()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))
        XCTAssertTrue(completed.isHittable)
    }

    @MainActor func testDownloadPaginationStaysReachableAcrossSelectionAndRotation() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-download_list_pagination", "YES"]
        app.launch()
        let next = app.topScene.buttons["downloads-page-next"].firstMatch
        let page = app.staticTexts["downloads-page-indicator"].firstMatch
        let size = app.topScene.buttons["downloads-page-size"].firstMatch

        func assertControlsReachable() {
            XCTAssertTrue(next.waitForExistence(timeout: 6))
            // Compare the real interactive frames, not just tree presence.
            let reachable = NSPredicate { _, _ in
                next.isHittable && size.isHittable && next.frame.maxY <= app.frame.maxY
                    && size.frame.maxY <= app.frame.maxY
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: reachable, object: nil)],
                                          timeout: 5), .completed,
                           "The pagination bar must stay on screen and own its taps.")
        }
        assertControlsReachable()
        size.tap()
        app.buttons["100条/页"].firstMatch.tap()
        XCTAssertEqual(page.value as? String, "第 1 / 6 页")
        next.tap()
        XCTAssertTrue(app.downloadsGrid.staticTexts["Pagination fixture 101"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(page.value as? String, "第 2 / 6 页")

        // The bar is locked while selecting.
        app.setDownloadSelection(true)
        XCTAssertFalse(next.isEnabled)
        app.setDownloadSelection(false)
        assertControlsReachable()
        XCTAssertEqual(page.value as? String, "第 2 / 6 页")

        XCUIDevice.shared.orientation = .landscapeLeft
        let landscapeNext = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: next)
        XCTAssertEqual(XCTWaiter.wait(for: [landscapeNext], timeout: 6), .completed)
        XCTAssertEqual(page.value as? String, "第 2 / 6 页")
        XCUIDevice.shared.orientation = .portrait
        assertControlsReachable()
        XCTAssertEqual(page.value as? String, "第 2 / 6 页")
        size.tap()
        app.buttons["50条/页"].firstMatch.tap()
    }

    @MainActor func testLargeDownloadsPageSizeAndSelectionOnlyAffectCurrentPage() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-download_list_pagination", "YES"]
        app.launch()
        let grid = app.downloadsGrid
        let indicator = app.staticTexts["downloads-page-indicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 16), app.debugDescription)
        let menu = app.topScene.buttons["downloads-page-size"]
        menu.tap()
        let fifty = app.buttons["50条/页"].firstMatch
        XCTAssertTrue(fifty.waitForExistence(timeout: 5))
        fifty.tap()
        XCTAssertEqual(indicator.label, "共 501 条")
        XCTAssertEqual(indicator.value as? String, "第 1 / 11 页")
        func numbered(_ p: Int) -> XCUIElement { app.topScene.buttons["downloads-page-number-\(p)"].firstMatch }
        func buttonsVisible(_ range: ClosedRange<Int>) {
            XCTAssertEqual((1...11).filter { numbered($0).exists }, Array(range))
        }
        buttonsVisible(1...5)
        XCTAssertTrue(grid.staticTexts["Pagination fixture 1"].isHittable)
        numbered(5).tap()
        XCTAssertTrue(grid.staticTexts["Pagination fixture 201"].waitForExistence(timeout: 7))
        numbered(6).tap()
        XCTAssertEqual(indicator.value as? String, "第 6 / 11 页")
        buttonsVisible(4...8)
        XCTAssertTrue(grid.staticTexts["Pagination fixture 251"].waitForExistence(timeout: 7))
        numbered(8).tap()
        numbered(10).tap()
        numbered(11).tap()
        XCTAssertTrue(grid.staticTexts["Pagination fixture 501"].waitForExistence(timeout: 7))
        buttonsVisible(7...11)
        let next = app.topScene.buttons["downloads-page-next"]
        XCTAssertFalse(next.isEnabled)
        menu.tap()
        let twoHundred = app.buttons["200条/页"].firstMatch
        XCTAssertTrue(twoHundred.waitForExistence(timeout: 5))
        twoHundred.tap()
        XCTAssertEqual(indicator.value as? String, "第 1 / 3 页")
        next.tap()
        XCTAssertTrue(grid.staticTexts["Pagination fixture 201"].waitForExistence(timeout: 7))
        XCTAssertEqual(indicator.value as? String, "第 2 / 3 页")

        app.setDownloadSelection(true)
        XCTAssertFalse(next.isEnabled)
        app.topScene.buttons["fab-select-all"].firstMatch.tap()
        let dialog = app.requestDownloadRemoval(count: 200)
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        app.setDownloadSelection(false)

        // Restore the original size once the bar takes taps again.
        let barReady = NSPredicate { _, _ in menu.isHittable && menu.isEnabled }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: barReady, object: nil)],
                                      timeout: 6), .completed, app.debugDescription)
        menu.tap()
        let restore = app.buttons["50条/页"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 6))
        restore.tap()
    }

    @MainActor func testDisablingDownloadsPaginationShowsNoPageControls() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-download_list_pagination", "NO"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Pagination fixture 1"].waitForExistence(timeout: 16), app.debugDescription)
        XCTAssertFalse(app.buttons["downloads-page-next"].exists)
        XCTAssertFalse(app.staticTexts["downloads-page-indicator"].exists)
    }

    /// The 下载标签 drawer keeps the applied search, and selection locks it
    /// (DownloadsScene: the drawer's edge only opens outside selection).
    @MainActor func testDownloadDrawerPreservesAppliedQueryAndLocksWhileSelecting() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let grid = app.downloadsGrid
        let match = grid.staticTexts["Crown Match"].firstMatch
        let other = grid.staticTexts["Crown Other Label"].firstMatch
        let wrongNamespace = grid.staticTexts["Crown Wrong Namespace"].firstMatch
        let defaultLabel = app.buttons["downloads-label-default"].firstMatch
        let query = "character:ice crown  language:english"
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        app.searchDownloads(query)
        XCTAssertTrue(wrongNamespace.waitForNonExistence(timeout: 5))
        XCTAssertTrue(match.isHittable)

        app.showDownloadLabel("downloads-label-Other Fixture Label")
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        XCTAssertFalse(match.exists)
        app.showDownloadLabel("downloads-label-default")
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        XCTAssertFalse(other.exists)
        XCTAssertFalse(wrongNamespace.exists, "Changing the label keeps the search.")
        // The dialog holds the applied search; 确定 applies it again.
        let dialog = app.openDownloadSearch()
        XCTAssertEqual(app.downloadSearchTitle(in: dialog).label, query)
        dialog.buttons["确定"].firstMatch.tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertFalse(wrongNamespace.exists)

        app.setDownloadSelection(true)
        app.swipeInDownloadLabels()
        XCTAssertFalse(defaultLabel.waitForExistence(timeout: 2), "Selection locks the drawer.")
        XCTAssertTrue(app.isSelectingDownloads)
        match.tap()
        XCTAssertTrue(app.downloadCard(titled: "Crown Match").isSelected)
        // Unchecking the last card leaves selection (DownloadChoiceListener).
        match.tap()
        let left = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "批量操作"),
                                             object: app.topScene.buttons["fab-primary"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [left], timeout: 5), .completed)
        // The same swipe outside selection.
        app.swipeInDownloadLabels()
        XCTAssertTrue(defaultLabel.waitForExistence(timeout: 5))
        XCTAssertTrue(defaultLabel.isSelected)
        app.closeDownloadLabels()
        XCTAssertTrue(match.isHittable)
        XCTAssertFalse(wrongNamespace.exists)
    }

    /// A label only downloads carry still gets a drawer row (DownloadManager adds it to the
    /// label list), and saving its exact name keeps one row and the shown label.
    @MainActor func testLegacyDownloadLabelShowsInDrawerAndCanBeSavedByExactName() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        let group = "Legacy " + String(UUID().uuidString.prefix(5))
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_ORPHAN"] = group
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let grid = app.downloadsGrid
        let orphan = grid.staticTexts["Crown Match"].firstMatch
        let sibling = grid.staticTexts["Crown Other Label"].firstMatch
        let unlabelled = grid.staticTexts["Crown Wrong Namespace"].firstMatch
        // The remembered label is gone, so 下载 opens on 默认.
        XCTAssertTrue(unlabelled.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.sceneTitle.label.hasPrefix("默认("), app.sceneTitle.label)
        XCTAssertFalse(orphan.exists)
        XCTAssertFalse(sibling.exists)

        app.showDownloadLabel("downloads-label-\(group)", count: 1)
        XCTAssertTrue(orphan.waitForExistence(timeout: 6))
        XCTAssertFalse(sibling.exists)
        XCTAssertFalse(unlabelled.exists)
        XCTAssertEqual(app.sceneTitle.label, "\(group)(1)")

        app.openDownloadLabelSettings()
        XCTAssertFalse(app.topScene.buttons["manage-download-label-\(group)"].exists)
        app.topScene.buttons["download-label-manager-add"].firstMatch.tap()
        let alert = app.downloadLabelDialog
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(alert.staticTexts["新标签"].exists, app.debugDescription)
        app.replaceDownloadDialogText(group, in: alert)
        alert.buttons["download-label-dialog-ok"].firstMatch.tap()
        XCTAssertTrue(app.downloadLabelSetting("manage-download-label-\(group)").waitForExistence(timeout: 5))
        app.popScene()
        XCTAssertEqual(app.sceneTitle.label, "\(group)(1)")
        app.openDownloadLabels()
        XCTAssertEqual(app.buttons.matching(identifier: "downloads-label-\(group)").count, 1)
        app.closeDownloadLabels()

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH_REOPEN"] = "1"
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(orphan.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(sibling.exists)
        XCTAssertEqual(app.sceneTitle.label, "\(group)(1)")
    }

    /// Deleting the shown label asks first, then shows 默认, which then holds its downloads
    /// (DownloadLabelsScene delete, DownloadManager.deleteLabel).
    @MainActor func testDownloadLabelDeleteConfirmsAndMovesTaskToDefaultWithoutRemovingDownload() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let grid = app.downloadsGrid
        let member = grid.staticTexts["Crown Other Label"].firstMatch
        let other = grid.staticTexts["Crown Match"].firstMatch
        let label = "Other Fixture Label"
        XCTAssertTrue(other.waitForExistence(timeout: 8), app.debugDescription)
        app.showDownloadLabel("downloads-label-\(label)")
        XCTAssertTrue(member.waitForExistence(timeout: 5))
        XCTAssertTrue(other.waitForNonExistence(timeout: 6), app.debugDescription)

        app.openDownloadLabelSettings()
        let row = app.topScene.buttons["manage-download-label-\(label)"].firstMatch
        let alert = app.descendants(matching: .any)["download-label-delete-dialog"].firstMatch
        func showConfirmation() {
            let delete = app.downloadLabelSetting("manage-download-label-delete-\(label)")
            XCTAssertTrue(delete.isHittable, app.debugDescription)
            delete.tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 4), app.debugDescription)
            XCTAssertTrue(alert.staticTexts["删除“\(label)”？"].exists, app.debugDescription)
        }
        showConfirmation()
        // Android's AlertDialog has OK only; a tap outside cancels it.
        app.tapOutsideDialog()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 4))
        XCTAssertTrue(row.exists)
        showConfirmation()
        alert.buttons["download-label-delete-ok"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        app.popScene()

        XCTAssertTrue(member.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(other.exists)
        XCTAssertTrue(app.sceneTitle.label.hasPrefix("默认("), app.sceneTitle.label)
        app.openDownloadLabels()
        XCTAssertFalse(app.buttons["downloads-label-\(label)"].exists)
        XCTAssertTrue(app.buttons["downloads-label-default"].firstMatch.isSelected)
        app.closeDownloadLabels()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(member.waitForExistence(timeout: 7), app.debugDescription)
    }

    /// 下载标签 rows drag only from the handle (onCheckCanStartDrag), and the order follows
    /// the drop.
    @MainActor func testDownloadLabelsDragOnlyFromTheHandle() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_LABEL_RENAME"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        XCTAssertTrue(app.downloadsGrid.staticTexts["Crown Match"].firstMatch.waitForExistence(timeout: 8))
        app.openDownloadLabelSettings()
        let names = ["Other Fixture Label", "Reserved Fixture Label"]
        let rows = names.map { app.downloadLabelSetting("manage-download-label-\($0)") }
        XCTAssertTrue(rows.allSatisfy(\.isHittable), app.debugDescription)
        let (upper, lower) = rows[0].frame.minY < rows[1].frame.minY ? (0, 1) : (1, 0)
        func center(_ element: XCUIElement) -> XCUICoordinate {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        }
        // The name is the rename button, not a drag start.
        center(rows[upper]).press(forDuration: 0.6, thenDragTo: center(rows[lower]),
                                  withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertFalse(app.downloadLabelDialog.exists)
        XCTAssertLessThan(rows[upper].frame.minY, rows[lower].frame.minY, "A drag on the name moves nothing.")
        let handle = app.topScene.descendants(matching: .any)["manage-download-label-handle-\(names[upper])"].firstMatch
        XCTAssertTrue(handle.exists, app.debugDescription)
        center(handle).press(forDuration: 0.05, thenDragTo: center(rows[lower]),
                             withVelocity: .slow, thenHoldForDuration: 0.3)
        let moved = NSPredicate { _, _ in rows[lower].frame.minY < rows[upper].frame.minY }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 5),
                       .completed, app.debugDescription)
        // DownloadManager.moveLabel: the drawer lists the labels in the new order.
        app.popScene()
        app.openDownloadLabels()
        let drawer = names.map { app.buttons["downloads-label-\($0)"].firstMatch }
        XCTAssertTrue(drawer[lower].waitForExistence(timeout: 5))
        XCTAssertLessThan(drawer[lower].frame.minY, drawer[upper].frame.minY)
        app.closeDownloadLabels()
    }

    /// NewLabelDialogHelper takes the text as typed: only an empty text, exactly 默认 and a
    /// name in use are refused; 全部 and surrounding spaces are kept.
    @MainActor func testDownloadLabelNamesFollowAndroidRules() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        XCTAssertTrue(app.downloadsGrid.staticTexts["Crown Match"].firstMatch.waitForExistence(timeout: 8))
        app.openDownloadLabelSettings()
        let dialog = app.downloadLabelDialog
        func delete(_ name: String) {
            let button = app.downloadLabelSetting("manage-download-label-delete-\(name)")
            guard button.exists else { return }
            button.tap()
            let ok = app.descendants(matching: .any)["download-label-delete-ok"].firstMatch
            XCTAssertTrue(ok.waitForExistence(timeout: 4), app.debugDescription)
            ok.tap()
            XCTAssertTrue(app.topScene.buttons["manage-download-label-\(name)"].waitForNonExistence(timeout: 5))
        }
        func add(_ name: String) {
            app.topScene.buttons["download-label-manager-add"].firstMatch.tap()
            XCTAssertTrue(dialog.waitForExistence(timeout: 5), app.debugDescription)
            app.replaceDownloadDialogText(name, in: dialog)
            dialog.buttons["download-label-dialog-ok"].firstMatch.tap()
        }
        let padded = "  Padded \(UUID().uuidString.prefix(4)) "
        delete("全部")

        add("")
        XCTAssertTrue(dialog.staticTexts["标签文本为空"].waitForExistence(timeout: 4), app.debugDescription)
        app.replaceDownloadDialogText("默认", in: dialog)
        dialog.buttons["download-label-dialog-ok"].firstMatch.tap()
        XCTAssertTrue(dialog.staticTexts["“默认”是无效标签"].waitForExistence(timeout: 4), app.debugDescription)
        app.replaceDownloadDialogText("Other Fixture Label", in: dialog)
        dialog.buttons["download-label-dialog-ok"].firstMatch.tap()
        XCTAssertTrue(dialog.staticTexts["标签已存在"].waitForExistence(timeout: 4), app.debugDescription)
        app.replaceDownloadDialogText("全部", in: dialog)
        dialog.buttons["download-label-dialog-ok"].firstMatch.tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.downloadLabelSetting("manage-download-label-全部").exists, app.debugDescription)

        add(padded)
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.downloadLabelSetting("manage-download-label-\(padded)").exists, app.debugDescription)
        delete(padded)
        delete("全部")
    }

    /// Renaming the shown label refuses a name in use (标签已存在), and the page follows
    /// a rename it accepts.
    @MainActor func testDownloadLabelRenameRejectsDuplicateAndKeepsSelectedLabel() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_LABEL_RENAME"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let grid = app.downloadsGrid
        let member = grid.staticTexts["Crown Other Label"].firstMatch
        let other = grid.staticTexts["Crown Match"].firstMatch
        let source = "Other Fixture Label"
        let updated = "Fixture " + String(UUID().uuidString.prefix(5))
        XCTAssertTrue(other.waitForExistence(timeout: 8), app.debugDescription)
        app.showDownloadLabel("downloads-label-\(source)")
        XCTAssertTrue(member.waitForExistence(timeout: 5))
        XCTAssertTrue(other.waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(app.sceneTitle.label, "\(source)(1)")

        app.openDownloadLabelSettings()
        func rename(_ name: String) {
            let sourceRow = app.downloadLabelSetting("manage-download-label-\(source)")
            XCTAssertTrue(sourceRow.isHittable, app.debugDescription)
            sourceRow.tap()
            let alert = app.downloadLabelDialog
            XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(alert.staticTexts["重命名标签"].exists, app.debugDescription)
            XCTAssertEqual(alert.textFields.firstMatch.value as? String, source)
            app.replaceDownloadDialogText(name, in: alert)
            alert.buttons["download-label-dialog-ok"].firstMatch.tap()
        }
        // RenameLabelDialogHelper keeps the dialog open with the error under the field.
        rename("Reserved Fixture Label")
        let dialog = app.downloadLabelDialog
        XCTAssertTrue(dialog.staticTexts["标签已存在"].waitForExistence(timeout: 4), app.debugDescription)
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 4))
        // containLabel has no exception for the label being renamed: its own name exists too.
        rename(source)
        XCTAssertTrue(dialog.staticTexts["标签已存在"].waitForExistence(timeout: 4), app.debugDescription)
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.topScene.buttons["manage-download-label-\(source)"].exists)
        rename(updated)
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.topScene.buttons["manage-download-label-\(updated)"].waitForExistence(timeout: 5),
                      app.debugDescription)
        XCTAssertFalse(app.topScene.buttons["manage-download-label-\(source)"].exists)
        app.popScene()

        XCTAssertTrue(member.waitForExistence(timeout: 5))
        XCTAssertFalse(other.exists)
        XCTAssertEqual(app.sceneTitle.label, "\(updated)(1)")
        app.openDownloadLabels()
        XCTAssertTrue(app.buttons["downloads-label-\(updated)"].firstMatch.isSelected)
        XCTAssertFalse(app.buttons["downloads-label-\(source)"].exists)
        app.closeDownloadLabels()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(member.waitForExistence(timeout: 7), app.debugDescription)
        XCTAssertFalse(other.exists)
        XCTAssertEqual(app.sceneTitle.label, "\(updated)(1)")
    }

    /// 搜索画廊 (download_search_dialog): 确定 applies within the shown label, the dialog
    /// opens on the applied search, and 取消 clears it (DownloadSearchController).
    @MainActor func testDownloadSearchDialogKeepsLabelAndCancelClearsSearch() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let grid = app.downloadsGrid
        let match = grid.staticTexts["Crown Match"].firstMatch
        let otherLabel = grid.staticTexts["Crown Other Label"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        XCTAssertFalse(otherLabel.exists, "默认 holds only unlabelled downloads.")
        // updateTitle runs in updateForLabel only: a search keeps the label's whole count.
        let labelTitle = app.sceneTitle.label
        XCTAssertTrue(labelTitle.hasPrefix("默认("), labelTitle)

        // Tag clauses match case-insensitively; titles match literally.
        app.searchDownloads("character:ICE crown  language:english")
        XCTAssertTrue(grid.staticTexts["Crown Wrong Namespace"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(match.isHittable)
        XCTAssertFalse(otherLabel.exists)
        XCTAssertFalse(grid.staticTexts["Crown Missing Language"].exists)
        XCTAssertEqual(app.sceneTitle.label, labelTitle)

        // download_search_dialog: a SearchBar titled with the applied key; its title opens the
        // field on the kept text.
        let reopened = app.openDownloadSearch()
        XCTAssertTrue(reopened.staticTexts["搜索画廊"].exists)
        XCTAssertEqual(app.downloadSearchTitle(in: reopened).label, "character:ICE crown  language:english")
        XCTAssertFalse(reopened.textFields.firstMatch.exists)
        app.editDownloadSearch(reopened)
        XCTAssertEqual(reopened.textFields.firstMatch.value as? String, "character:ICE crown  language:english")
        app.replaceDownloadDialogText("JoinedExact Title", in: reopened)
        // The right icon applies like 确定.
        reopened.buttons["downloads-search-magnify"].firstMatch.tap()
        let title = grid.staticTexts.matching(NSPredicate(format: "label IN %@", ["Joined", "Exact Title"])).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        XCTAssertFalse(match.exists)

        app.searchDownloads("joinedExact Title")
        XCTAssertTrue(app.topScene.descendants(matching: .any)["downloads-empty"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(app.sceneTitle.label, labelTitle)

        let draft = app.openDownloadSearch()
        app.editDownloadSearch(draft)
        app.replaceDownloadDialogText("Crown Match", in: draft)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertEqual(draft.textFields.firstMatch.value as? String, "Crown Match")
        draft.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(draft.waitForNonExistence(timeout: 5))
        XCTAssertTrue(match.waitForExistence(timeout: 6))
        XCTAssertTrue(grid.staticTexts["Crown Wrong Namespace"].exists)
        XCTAssertFalse(otherLabel.exists)
        XCTAssertTrue(app.sceneTitle.label.hasPrefix("默认("), app.sceneTitle.label)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(match.waitForExistence(timeout: 6))
    }

    @MainActor func testDownloadBilingualTitleSearchSurvivesRelaunch() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let grid = app.downloadsGrid
        XCTAssertTrue(grid.staticTexts["Crown Match"].firstMatch.waitForExistence(timeout: 8))
        app.terminate()
        // No fixture rows or files are rewritten on the second launch.
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH_REOPEN"] = "1"
        app.launch()
        XCTAssertTrue(grid.staticTexts["Crown Match"].firstMatch.waitForExistence(timeout: 8))
        app.searchDownloads("Exact Title")
        let title = grid.staticTexts.matching(NSPredicate(format: "label IN %@", ["Joined", "Exact Title"])).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        XCTAssertFalse(grid.staticTexts["Crown Match"].exists)
        title.tap()
        XCTAssertTrue(app.waitForReader(timeout: 8), app.debugDescription)
    }

    /// The SearchBar card's title of the scene on top; on Favorites it names the 收藏夹,
    /// then " - " and the keyword once one is applied (favorites_title / favorites_title_2).
    @MainActor private func header(_ app: XCUIApplication) -> XCUIElement {
        app.topScene.buttons["search-bar-title"].firstMatch
    }

    @MainActor private func waitForLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 6) -> Bool {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter.wait(for: [match], timeout: timeout) == .completed
    }

    /// A Favorites card (`favorites-card-<gid>`) of the scene on top.
    @MainActor private func favoriteCard(_ gid: Int64, in app: XCUIApplication) -> XCUIElement {
        app.topScene.descendants(matching: .any)["favorites-card-\(gid)"].firstMatch
    }

    /// Closes the 收藏夹 drawer with a tap on the page beside it.
    @MainActor private func closeFavoritesDrawer(_ app: XCUIApplication) {
        let scrim = app.topScene.buttons["gallery-right-drawer-scrim"].firstMatch
        XCTAssertTrue(scrim.waitForExistence(timeout: 5), app.debugDescription)
        scrim.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        XCTAssertTrue(scrim.waitForNonExistence(timeout: 5))
    }

    @MainActor private func openSynthetic(_ app: XCUIApplication) {
        let item = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        app.tapToPushScene(item)
    }

    @MainActor private func back(_ app: XCUIApplication) {
        let custom = app.sceneBackButton
        let labeled = app.buttons["返回"]
        if custom.waitForExistence(timeout: 2) { custom.tap() }
        else if labeled.exists { labeled.tap() }
        else {
            let native = app.navigationBars.buttons.firstMatch
            if !native.exists { attachHierarchy(app, note: "Missing detail Back") }
            XCTAssertTrue(native.exists)
            native.tap()
        }
    }

    @MainActor private func attachHierarchy(_ app: XCUIApplication, note: String) {
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = note + " hierarchy"
        tree.lifetime = .keepAlways
        add(tree)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = note + " screenshot"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        print(note, app.debugDescription)
    }

    @MainActor private func expectSelection(_ selected: Bool, of element: XCUIElement) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "selected == %@", NSNumber(value: selected)), object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 4), .completed)
    }

    /// Favorites opens on the remembered 收藏夹 (FavoritesScene.onInit: getRecentFavCat); the
    /// fixture remembers 云端收藏, which lists every cloud folder. Local favorites are their own
    /// 收藏夹, reached from the right drawer.
    @MainActor private func checkFlow(cloud: String) {
        let app = launch(cloud: cloud)
        app.openDrawerDestination("favorites")
        let header = header(app)
        XCTAssertTrue(header.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForLabel(header, "云端收藏"), app.debugDescription)
        let headerY = header.frame.minY
        let tip = app.topScene.buttons["favorites-tip"].firstMatch
        switch cloud {
        case "one":
            let cloudCard = favoriteCard(900010000002, in: app)
            XCTAssertTrue(cloudCard.waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertTrue(cloudCard.staticTexts["Synthetic Cloud Gallery"].exists)
        case "failure":
            // ContentLayout shows the error in the tip while there are no rows.
            XCTAssertTrue(tip.waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertFalse(tip.label.contains("什么都没有找到"), tip.label)
        default:
            XCTAssertTrue(tip.waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertTrue(tip.label.contains("什么都没有找到"), tip.label)
        }
        // Favorites was pushed over Home, the root scene.
        app.popToRootScene()
        openSynthetic(app)
        // The fixture's default 收藏夹 is 本地收藏, so the heart adds a local favorite.
        let heart = app.buttons["gallery-detail-favorite"]
        XCTAssertTrue(heart.waitForExistence(timeout: 8))
        expectSelection(false, of: heart)
        heart.tap()
        expectSelection(true, of: heart)
        back(app)
        app.openDrawerDestination("favorites")
        XCTAssertTrue(waitForLabel(header, "云端收藏"), app.debugDescription)
        XCTAssertEqual(header.frame.minY, headerY, accuracy: 2)
        chooseCategory(-2, in: app)
        XCTAssertTrue(waitForLabel(header, "本地收藏"), app.debugDescription)
        let localCard = favoriteCard(900010000001, in: app)
        let localTitle = localCard.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(localTitle.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(localTitle.isHittable, app.debugDescription)
        app.tapToPushScene(localCard)
        XCTAssertTrue(heart.waitForExistence(timeout: 8), app.debugDescription)
        expectSelection(true, of: heart)
        heart.tap()
        expectSelection(false, of: heart)
        back(app)
        XCTAssertTrue(localCard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(header.label, "本地收藏")
        XCTAssertEqual(header.frame.minY, headerY, accuracy: 2)
        app.openDrawerDestination("history")
        XCTAssertTrue(app.waitForScene(titled: "历史", timeout: 6))
        app.openDrawerDestination("downloads")
        XCTAssertTrue(app.topScene.buttons["downloads-start-all"].firstMatch.waitForExistence(timeout: 6))
        // The open Favorites scene is brought back rather than pushed again.
        app.openDrawerDestination("favorites")
        XCTAssertTrue(waitForLabel(header, "本地收藏"), app.debugDescription)
        XCTAssertEqual(header.frame.minY, headerY, accuracy: 2)
    }

    /// 重置阅读进度 (DownloadsScene action_reset_reading_progress) asks first, then
    /// leaves History and the downloaded files alone.
    @MainActor func testDownloadResetKeepsDownloadedReaderAndHistory() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_SAVED_READER_PAGE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PROGRESS_RESET"] = "1"
        app.launch()
        XCTAssertTrue(app.sceneDrawerButton.waitForExistence(timeout: 10))

        let confirmation = app.descendants(matching: .any)["downloads-reset-dialog"].firstMatch
        func showResetConfirmation() {
            app.pickDownloadsMenu("downloads-overflow", [("downloads-reset-progress", "重置阅读进度")])
            XCTAssertTrue(confirmation.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(confirmation.staticTexts["重置所有已下载画廊的阅读进度？"].exists, app.debugDescription)
        }
        app.openDrawerDestination("downloads")
        showResetConfirmation()
        confirmation.buttons["downloads-reset-cancel"].firstMatch.tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        app.popToRootScene()

        app.openDrawerDestination("downloads")
        showResetConfirmation()
        confirmation.buttons["确定"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["阅读进度重置完毕"].firstMatch.waitForExistence(timeout: 6), app.debugDescription)
        app.popToRootScene()
        app.openDrawerDestination("history")
        XCTAssertTrue(app.waitForScene(titled: "历史", timeout: 6))
        XCTAssertTrue(app.topScene.descendants(matching: .any)["history-card-900010000001"].firstMatch
            .waitForExistence(timeout: 6), app.debugDescription)

        app.openDrawerDestination("downloads")
        app.searchDownloads("Progress reset fixture")
        let downloaded = app.downloadsGrid.staticTexts["Progress reset fixture"].firstMatch
        XCTAssertTrue(downloaded.waitForExistence(timeout: 8), app.debugDescription)
        downloaded.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForReaderPage("1/3", timeout: 6), app.debugDescription)
        app.showReaderPanel()
        XCTAssertEqual(app.staticTexts["reader-seek-current-page"].firstMatch.label, "1")
        XCTAssertEqual(app.staticTexts["reader-seek-last-page"].firstMatch.label, "3")
        // The first offline fixture page is red. Check pixels well outside the
        // number, header and seek panel, so a placeholder cannot pass as a read.
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let pixel = CGRect(x: Int(Double(image.width) * 0.65), y: Int(Double(image.height) * 0.43),
                           width: 1, height: 1)
        let sample = try XCTUnwrap(image.cropping(to: pixel))
        var rgba = [UInt8](repeating: 0, count: 4)
        try rgba.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                                                  bitsPerComponent: 8, bytesPerRow: 4,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        XCTAssertGreaterThan(Int(rgba[0]), Int(rgba[1]) + 60)
        XCTAssertGreaterThan(Int(rgba[0]), Int(rgba[2]) + 60)

        app.closeReader()
    }

    @MainActor private func checkMountedImport(nativePicker: Bool, clearResume: Bool = false, verifyPersistence: Bool = false) {
        let importID = UUID().uuidString
        let fileBase = "offline-regression-" + importID
        XCUIDevice.shared.orientation = .portrait
        let app = launch(cloud: "empty", importID: importID, nativePicker: nativePicker, reimportResume: clearResume)
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 8))
        // Home is the root scene; Favorites and History are pushed over it and stay mounted.
        // Imported favorites are local ones, so Favorites shows 本地收藏 while the import runs.
        app.openDrawerDestination("favorites")
        XCTAssertTrue(header(app).waitForExistence(timeout: 8))
        chooseCategory(-2, in: app)
        app.openDrawerDestination("history")
        // Earlier tests on this simulator leave newer History cards above the fixture.
        let resumeRow = app.topScene.staticTexts["Apple resume fixture"].firstMatch
        let resumeGrid = app.topScene.scrollViews["history-grid"].firstMatch
        XCTAssertTrue(resumeGrid.waitForExistence(timeout: 8))
        for _ in 0..<12 where !resumeRow.exists || !resumeRow.isHittable { resumeGrid.swipeUp(velocity: .slow) }
        XCTAssertTrue(resumeRow.waitForExistence(timeout: 8), app.debugDescription)
        if clearResume {
            clearHistory(in: app)
            app.popToRootScene()
        }
        func openImportSettings() -> XCUIElement {
            // 导入数据 is on Settings > 高级 (advanced_settings.xml).
            app.openSettingsPage("advanced")
            let button = app.buttons["settings-import-data"].firstMatch
            app.scrollUntilHittable(button, maxSwipes: 12)
            return button
        }

        func selectFile(using button: XCUIElement) {
            button.tap()
            guard nativePicker else { return }
            // The system file chooser (AdvancedFragment lists the export folder): the export is
            // in this app's own Files folder.
            NativeFilesPickerRegression.openLocalAppFolder(app)
            let file = app.cells.matching(NSPredicate(format: "identifier CONTAINS %@ OR label CONTAINS %@",
                                                     fileBase, fileBase)).firstMatch
            NativeFilesPickerRegression.tapVisibleFile(file, in: app)
            XCTAssertTrue(app.descendants(matching: .any)["Browse View (Picker)"].firstMatch
                .waitForNonExistence(timeout: 8), app.debugDescription)
        }

        func leaveImportSettings() {
            app.settingsBack()
            app.closeSettings()
        }

        // 导入数据 imports at once (no preview, as Android), then toasts 导入数据成功.
        selectFile(using: openImportSettings())
        if !app.waitForToast("导入数据成功", timeout: 10) { attachHierarchy(app, note: "Import failed") }
        XCTAssertFalse(app.staticTexts["无法读取文件"].exists)
        leaveImportSettings()
        app.openDrawerDestination("favorites")
        // The mounted scene (or, after the clear, a new one opening on the remembered 收藏夹).
        XCTAssertTrue(waitForLabel(header(app), "本地收藏"), app.debugDescription)
        let importedFavorite = app.topScene.staticTexts["Imported favorite fixture"].firstMatch
        XCTAssertTrue(importedFavorite.waitForExistence(timeout: 8))
        app.openDrawerDestination("history")
        XCTAssertTrue(app.waitForScene(titled: "历史"))
        let historyGrid = app.topScene.scrollViews["history-grid"].firstMatch
        let importedRead = app.topScene.staticTexts["Imported reading 54"].firstMatch
        XCTAssertTrue(historyGrid.waitForExistence(timeout: 8), app.debugDescription)
        // History has no search (Android HistoryScene): newer cards left by earlier tests
        // can sit above the imported ones, so scroll down to the newest imported card.
        for _ in 0..<12 where !importedRead.exists || !importedRead.isHittable { historyGrid.swipeUp(velocity: .slow) }
        XCTAssertTrue(importedRead.waitForExistence(timeout: 8), app.debugDescription)
        if clearResume {
            XCTAssertTrue(app.topScene.staticTexts["Reimported previous reading"].firstMatch.exists)
        }
        app.popToRootScene()
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 8))

        if verifyPersistence {
            app.terminate()
            // Leave the selected export on disk; do not reseed or clear the
            // app database on the next launch.
            app.launchEnvironment.removeValue(forKey: "EH_FIXTURE_IMPORT")
            app.launchEnvironment.removeValue(forKey: "EH_FIXTURE_REIMPORT_CLEARED_RESUME")
            app.launch()
            XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 8))
            app.openDrawerDestination("favorites")
            chooseCategory(-2, in: app)
            XCTAssertTrue(importedFavorite.waitForExistence(timeout: 8))
            app.openDrawerDestination("history")
            XCTAssertTrue(importedRead.waitForExistence(timeout: 8))
            // Importing the same export again adds no duplicate (importDB skips listed gids).
            selectFile(using: openImportSettings())
            XCTAssertTrue(app.waitForToast("导入数据成功", timeout: 10), app.debugDescription)
            leaveImportSettings()
            app.openDrawerDestination("favorites")
            XCTAssertTrue(importedFavorite.waitForExistence(timeout: 8))
            XCTAssertEqual(app.topScene.staticTexts.matching(NSPredicate(format: "label == %@", "Imported favorite fixture")).count, 1)
        }
    }

    @MainActor func testImportRefreshesMountedTabsAndKeepsHistory() {
        checkMountedImport(nativePicker: false)
    }

    @MainActor func testAndroidImportDoesNotRestoreClearedHomeResume() {
        checkMountedImport(nativePicker: false, clearResume: true)
    }

    @MainActor func testNativeFilesImportRefreshesMountedTabs() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_NATIVE_FILE_SMOKE"] == "1",
                          "Native Files provider smoke is an explicit separate check.")
        checkMountedImport(nativePicker: true, clearResume: true, verifyPersistence: true)
    }

    @MainActor func testLaunchPreferenceSelectsPopularAndRankingRequests() {
        let popular = launch(cloud: "empty", launchPage: 1)
        XCTAssertTrue(popular.staticTexts["Synthetic popular launch"].firstMatch.waitForExistence(timeout: 8))
        popular.terminate()

        // The launch page 排行榜 is EhTopListScene; its 昨天 opens the tl=15 gallery list.
        let ranking = launch(cloud: "empty", launchPage: 2)
        let yesterday = ranking.topScene.buttons["top-list-period-15"].firstMatch
        XCTAssertTrue(yesterday.waitForExistence(timeout: 8), ranking.debugDescription)
        yesterday.tap()
        XCTAssertTrue(ranking.topScene.staticTexts["Synthetic ranking launch"].firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor func testApplyKeywordlessMinimumRatingAndReplaceIt() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_SEARCH"] = "1"
        app.launch()

        func openOptions() { app.openListSearchPanel() }
        func chooseRating(_ current: Int, _ next: Int) {
            let currentRating = app.advancedRating(current)
            if !currentRating.isHittable { app.swipeUp() }
            XCTAssertTrue(currentRating.waitForExistence(timeout: 5))
            currentRating.tap()
            app.advancedRating(next).tap()
        }
        func apply() { app.runListSearch() }
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        openOptions()
        app.switches["advanced-search-enable"].firstMatch.tap()
        let rating = app.buttons["advanced-search-minimum-rating"].firstMatch
        if !rating.isHittable { app.swipeUp() }
        XCTAssertTrue(rating.waitForExistence(timeout: 5))
        rating.tap()
        chooseRating(2, 4)
        apply()
        let four = app.staticTexts["Synthetic rating 4"].firstMatch
        let five = app.staticTexts["Synthetic rating 5"].firstMatch
        XCTAssertTrue(four.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Synthetic rating 4 cursor page"].waitForExistence(timeout: 8))

        openOptions()
        chooseRating(4, 5)
        // ← leaves the panel without submitting another query.
        app.exitListSearch()
        XCTAssertFalse(app.topScene.descendants(matching: .any)["search-layout"].exists)
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: four)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
        XCTAssertFalse(five.exists)

        // The panel kept its unapplied 5 stars, as Android's SearchLayout keeps its views.
        openOptions()
        XCTAssertTrue(app.advancedRating(5).waitForExistence(timeout: 5))
        apply()
        XCTAssertTrue(five.waitForExistence(timeout: 8))
        XCTAssertFalse(four.exists)
        XCTAssertFalse(app.staticTexts["Synthetic rating 4 cursor page"].exists)
        XCTAssertTrue(app.staticTexts["Synthetic rating 5 numbered page"].waitForExistence(timeout: 8))
        // Android has no clear-search control: 首页 in the drawer reopens the plain list.
        app.openDrawerDestination("home")
        let home = app.staticTexts["Synthetic Gallery"].firstMatch
        let homeVisible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: home)
        XCTAssertEqual(XCTWaiter.wait(for: [homeVisible], timeout: 5), .completed)
        XCTAssertFalse(five.exists)
    }

    @MainActor func testHomeAndPopularUseSubmittedSearchQuery() {
        let app = launch(cloud: "empty")
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))

        func submit(_ query: String) {
            app.searchList(query)
        }

        submit("offlinehome")
        XCTAssertTrue(app.staticTexts["Synthetic home search result"].firstMatch.waitForExistence(timeout: 8))

        app.openDrawerDestination("popular")
        XCTAssertTrue(app.staticTexts["Synthetic popular launch"].firstMatch.waitForExistence(timeout: 8))
        submit("offlinepopular")
        XCTAssertTrue(app.staticTexts["Synthetic popular search result"].firstMatch.waitForExistence(timeout: 8))
    }

    /// GalleryDetailScene.onTagClick starts a GalleryListScene for the tag, also for a detail
    /// opened from History: the online tag search with its SearchBar and drawer button.
    @MainActor func testHistoryDetailTagOpensGalleryListAndReturnsToHistory() {
        let app = launch(cloud: "empty", launchPage: 5, historyTag: true)
        let historyItem = app.staticTexts["Synthetic tag history item"].firstMatch
        let tag = app.buttons["route fixture"].firstMatch
        let result = app.topScene.staticTexts["Synthetic history tag result"].firstMatch

        XCTAssertTrue(historyItem.waitForExistence(timeout: 8))
        historyItem.tap()
        XCTAssertTrue(tag.waitForExistence(timeout: 8))
        tag.tap()
        // The fixture serves /tag/artist:route fixture with the matching gallery.
        XCTAssertTrue(result.waitForExistence(timeout: 8), app.debugDescription)
        let title = app.topScene.buttons.matching(
            NSPredicate(format: "identifier == 'search-bar-title' AND label == %@", "artist:route fixture")).firstMatch
        XCTAssertTrue(title.exists, app.debugDescription)
        XCTAssertFalse(app.topScene.buttons["history-clear-all"].exists)
        XCTAssertTrue(app.sceneDrawerButton.exists)
        let workspaceBack = app.sceneBackButton
        XCTAssertTrue(workspaceBack.waitForExistence(timeout: 8))
        app.popScene()
        XCTAssertTrue(tag.waitForExistence(timeout: 8))
        back(app)
        XCTAssertTrue(historyItem.waitForExistence(timeout: 8))
    }

    /// Picks a 收藏夹 in the right drawer, which opens from the right edge (Android has no
    /// button for it). Picking the one already shown leaves the drawer open, so close it then.
    @MainActor private func chooseCategory(_ slot: Int, in app: XCUIApplication,
                                           file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.topScene.buttons["fab-primary"].firstMatch.waitForExistence(timeout: 8),
                      app.debugDescription, file: file, line: line)
        app.openListRightDrawer()
        let target = app.topScene.buttons["favorites-slot-\(slot)"].firstMatch
        waitForHittable(target, in: app, file: file, line: line)
        let shown = target.isSelected
        target.tap()
        if shown { closeFavoritesDrawer(app) }
        XCTAssertTrue(app.topScene.buttons["gallery-right-drawer-scrim"].firstMatch.waitForNonExistence(timeout: 5),
                      app.debugDescription, file: file, line: line)
    }

    @MainActor private func waitForEnabled(_ element: XCUIElement, _ enabled: Bool = true) -> Bool {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == %@", NSNumber(value: enabled)),
                                              object: element)
        return XCTWaiter.wait(for: [match], timeout: 5) == .completed
    }

    @MainActor func testFavoritesDrawerReselectKeepsSearchAndChangingCategoryClearsIt() {
        checkFavoritesDrawerSearch()
    }

    @MainActor func testWideFavoritesDrawerReselectKeepsSearchAndChangingCategoryClearsIt() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        checkFavoritesDrawerSearch()
    }

    /// The SearchBar applies a keyword only on submit, keeps its typed text, and the title then reads
    /// "<收藏夹> - <keyword>". Picking the shown 收藏夹 again keeps it; another one drops it
    /// (FavoritesScene.onItemClick in the drawer).
    @MainActor private func checkFavoritesDrawerSearch() {
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        let title = header(app)
        XCTAssertTrue(title.waitForExistence(timeout: 8), app.debugDescription)
        chooseCategory(-2, in: app)
        XCTAssertTrue(waitForLabel(title, "本地收藏"), app.debugDescription)
        let initial = app.topScene.staticTexts["Workspace local favorite"].firstMatch
        XCTAssertTrue(initial.waitForExistence(timeout: 8), app.debugDescription)

        let field = app.beginListSearch()
        field.typeText("fixture-draft-only")
        XCTAssertTrue(initial.exists, "Typing a draft must not filter the shown 收藏夹.")
        app.exitListSearch()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForLabel(title, "本地收藏"))
        XCTAssertTrue(initial.exists)

        // The SearchBar keeps what was typed across leaving and entering search (setState
        // never resets mEditText).
        _ = app.beginListSearch()
        XCTAssertEqual(field.value as? String, "fixture-draft-only")
        let draft = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: draft.count))
        app.searchList("fixture-no-match")
        XCTAssertTrue(waitForLabel(title, "本地收藏 - fixture-no-match"), app.debugDescription)
        XCTAssertTrue(initial.waitForNonExistence(timeout: 5))

        // The title opens search on the applied keyword; leaving it again keeps that keyword.
        _ = app.beginListSearch()
        XCTAssertEqual(field.value as? String, "fixture-no-match")
        field.typeText(" changed")
        app.exitListSearch()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForLabel(title, "本地收藏 - fixture-no-match"), app.debugDescription)

        app.openListRightDrawer()
        let local = app.topScene.buttons["favorites-slot--2"].firstMatch
        waitForHittable(local, in: app)
        XCTAssertTrue(local.isSelected)
        local.tap()
        XCTAssertTrue(app.topScene.buttons["gallery-right-drawer-scrim"].firstMatch.exists,
                      "Picking the shown 收藏夹 leaves the drawer open.")
        closeFavoritesDrawer(app)
        XCTAssertTrue(waitForLabel(title, "本地收藏 - fixture-no-match"), app.debugDescription)

        chooseCategory(0, in: app)
        XCTAssertTrue(app.topScene.staticTexts["Workspace cloud origin"].firstMatch.waitForExistence(timeout: 8),
                      app.debugDescription)
        XCTAssertFalse(title.label.contains(" - "), title.label)
        XCTAssertFalse(field.exists)
        XCTAssertFalse(initial.exists)
    }

    /// GalleryDetailScene.onTagClick starts a GalleryListScene for just that tag, also for a
    /// detail opened from Favorites: the regular list with its drawer button, not Favorites.
    /// Back returns to the detail, then to the same 收藏夹.
    @MainActor func testFavoriteDetailTagOpensGalleryListAndReturnsToFavorites() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(0, in: app)
        let parent = favoriteCard(900010010120, in: app)
        XCTAssertTrue(parent.waitForExistence(timeout: 8), app.debugDescription)
        let parentTitle = header(app).label
        app.tapToPushScene(parent)
        // Android favorites cards carry no tags: the tag comes from the detail, which the
        // workspaces fixture must have cached for this gallery.
        let tag = app.topScene.buttons["fixture first"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 8), app.debugDescription)
        app.tapToPushScene(tag)
        // The fixture serves /tag/artist:fixture first with this gallery.
        let result = app.topScene.staticTexts["Workspace tag gallery list"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(waitForLabel(header(app), "artist:fixture first"), header(app).label)
        XCTAssertTrue(app.sceneDrawerButton.exists, app.debugDescription)
        XCTAssertFalse(app.topScene.buttons["favorites-slot-0"].exists)
        app.popScene()
        XCTAssertTrue(tag.waitForExistence(timeout: 8), app.debugDescription)
        app.popScene()
        XCTAssertTrue(waitForLabel(header(app), parentTitle), app.debugDescription)
        XCTAssertTrue(parent.exists)
    }

    @MainActor func testCloudFavoriteSelectionLocksDrawerNavigation() {
        checkSelectionLocksNavigation(slot: 0, gid: 900010010120)
    }

    /// GoToDialog (FavoritesScene.showPageJumpDialog): OK only; 越界 and 非法数字 show under the
    /// field and the dialog stays open; a page in range closes it.
    @MainActor func testFavoritesPageJumpShowsErrorsInsideTheDialog() {
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(-2, in: app)
        XCTAssertTrue(favoriteCard(900010010121, in: app).waitForExistence(timeout: 8), app.debugDescription)
        app.topScene.buttons["fab-primary"].firstMatch.tap()
        let goTo = app.topScene.buttons["fab-go-to"].firstMatch
        waitForHittable(goTo, in: app)
        goTo.tap()
        let dialog = app.descendants(matching: .any)["favorites-page-jump"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(dialog.buttons["取消"].exists, "GoToDialog has no negative button.")
        let field = dialog.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        field.typeText("5")
        let go = app.buttons["favorites-page-jump-go"].firstMatch
        go.tap()
        let error = app.descendants(matching: .any)["favorites-page-jump-error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(error.label, "越界")
        XCTAssertTrue(dialog.exists, "The dialog stays open to show the error.")
        field.typeText(XCUIKeyboardKey.delete.rawValue + "1")
        go.tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5), app.debugDescription)
    }

    /// FavoriteListSortDialog: 排序 opens once a page reports its order, checks it, and a
    /// choice reloads with the other order. The date jump opens on its last choice
    /// (FavoritesScene keeps jumpSelectorDialog).
    @MainActor func testFavoritesSortDialogAndDateJumpRememberTheChoice() {
        let app = launch(cloud: "one", launchPage: 3, favOrder: "f")
        chooseCategory(-1, in: app)
        XCTAssertTrue(favoriteCard(900010000002, in: app).waitForExistence(timeout: 8), app.debugDescription)
        func fab(_ id: String) -> XCUIElement {
            app.topScene.buttons["fab-primary"].firstMatch.tap()
            let item = app.topScene.buttons["fab-\(id)"].firstMatch
            waitForHittable(item, in: app)
            return item
        }
        fab("sort").tap()
        let sort = app.descendants(matching: .any)["favorites-sort"].firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(sort.staticTexts["排序"].exists)
        let byFavorite = sort.buttons["按收藏时间"].firstMatch, byUpload = sort.buttons["按上传时间"].firstMatch
        XCTAssertTrue(byFavorite.isSelected, app.debugDescription)
        XCTAssertFalse(byUpload.isSelected)
        byUpload.tap()
        XCTAssertTrue(sort.waitForNonExistence(timeout: 5))
        XCTAssertTrue(favoriteCard(900010000002, in: app).waitForExistence(timeout: 8), app.debugDescription)
        fab("sort").tap()
        XCTAssertTrue(sort.waitForExistence(timeout: 5))
        XCTAssertTrue(sort.buttons["按上传时间"].firstMatch.isSelected, app.debugDescription)
        app.tapOutsideDialog()
        XCTAssertTrue(sort.waitForNonExistence(timeout: 5))

        fab("go-to").tap()
        let jump = app.descendants(matching: .any)["favorites-date-jump"].firstMatch
        XCTAssertTrue(jump.waitForExistence(timeout: 5), app.debugDescription)
        jump.buttons["favorites-date-jump-1w"].firstMatch.tap()
        app.tapOutsideDialog()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 5))
        fab("go-to").tap()
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        XCTAssertTrue(jump.buttons["favorites-date-jump-1w"].firstMatch.isSelected, app.debugDescription)
        jump.buttons["favorites-date-jump-mode"].firstMatch.tap()
        XCTAssertTrue(jump.descendants(matching: .any)["favorites-date-jump-picker"].firstMatch.waitForExistence(timeout: 3))
        app.tapOutsideDialog()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 5))
        fab("go-to").tap()
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        XCTAssertTrue(jump.descendants(matching: .any)["favorites-date-jump-picker"].firstMatch.exists,
                      "The dialog keeps the date picker it was left on.")
        jump.buttons["favorites-date-jump-go"].firstMatch.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 5))
        XCTAssertTrue(favoriteCard(900010000002, in: app).waitForExistence(timeout: 8), app.debugDescription)
    }

    /// DeleteDialogHelper: 删除收藏 has OK only; a tap outside cancels and keeps the selection.
    @MainActor func testFavoritesDeleteDialogHasOnlyOKAndOutsideTapKeepsSelection() {
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(-2, in: app)
        let card = favoriteCard(900010010121, in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        card.press(forDuration: 0.8)
        expectSelection(true, of: card)
        let delete = app.topScene.buttons["fab-delete"].firstMatch
        waitForHittable(delete, in: app)
        delete.tap()
        let dialog = app.descendants(matching: .any)["favorites-delete-dialog"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(dialog.staticTexts["删除 1 项收藏？"].exists)
        XCTAssertFalse(dialog.buttons["取消"].exists)
        XCTAssertTrue(dialog.buttons["确定"].exists)
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(card.exists)
        expectSelection(true, of: card)
        app.topScene.buttons["fab-primary"].firstMatch.tap()
        expectSelection(false, of: card)
    }

    /// guideCollections: Back does nothing while the guide is up (onBackPressed returns), and
    /// 知道了 opens the 收藏夹 drawer.
    @MainActor func testFavoritesGuideSwallowsEdgeBackThenOpensTheDrawer() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = "empty"
        app.launchEnvironment["EH_FIXTURE_WORKSPACES"] = "1"
        app.launchEnvironment["EH_FIXTURE_LIBRARY_GUIDES"] = "1"
        app.launch()
        // A drawer visit pushes Favorites over the launch page, so Back would pop it.
        app.openDrawerDestination("favorites")
        let guide = app.descendants(matching: .any)["favorites-guide"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 8), app.debugDescription)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "edge back settles")], timeout: 1)
        XCTAssertTrue(guide.exists, "Back does not dismiss the guide.")
        XCTAssertTrue(header(app).exists, "Back does not leave Favorites under the guide.")
        let gotIt = app.buttons["favorites-guide-got-it"].firstMatch
        XCTAssertTrue(gotIt.waitForExistence(timeout: 3), app.debugDescription)
        gotIt.tap()
        XCTAssertTrue(guide.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.topScene.buttons["favorites-slot--2"].firstMatch.waitForExistence(timeout: 5),
                      "知道了 opens the 收藏夹 drawer.")
    }

    @MainActor func testLocalFavoriteSelectionLocksDrawerNavigation() {
        checkSelectionLocksNavigation(slot: -2, gid: 900010010121)
    }

    /// A long press starts choice mode: Android locks both drawers and the SearchBar, and the
    /// FAB shows the selection actions. The primary FAB button leaves choice mode.
    @MainActor private func checkSelectionLocksNavigation(slot: Int, gid: Int64) {
        continueAfterFailure = false
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(slot, in: app)
        let card = favoriteCard(gid, in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        let menu = app.sceneDrawerButton
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        XCTAssertTrue(menu.isEnabled)
        card.press(forDuration: 0.8)
        expectSelection(true, of: card)
        XCTAssertTrue(waitForEnabled(menu, false), app.debugDescription)
        XCTAssertFalse(header(app).isEnabled, "The SearchBar does not open search while selecting.")
        for item in ["download", "delete", "move", "select-all"] {
            waitForHittable(app.topScene.buttons["fab-\(item)"].firstMatch, in: app)
        }
        XCTAssertFalse(app.topScene.buttons["fab-refresh"].firstMatch.isHittable)
        app.openListRightDrawer()
        XCTAssertFalse(app.topScene.buttons["favorites-slot-0"].firstMatch.waitForExistence(timeout: 2),
                       "The 收藏夹 drawer stays shut while selecting.")
        let primary = app.topScene.buttons["fab-primary"].firstMatch
        primary.tap()
        expectSelection(false, of: card)
        XCTAssertTrue(waitForEnabled(menu), app.debugDescription)
        XCTAssertTrue(waitForLabel(primary, "更多操作"), primary.label)
    }

    /// In choice mode a tap toggles a card instead of opening its detail; unchecking the last
    /// one ends choice mode (FavoritesScene.onItemClick), and the next tap opens the detail.
    @MainActor func testCloudFavoriteSelectionTapsToggleRowsInsteadOfOpeningDetail() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_FAST_LIBRARY"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "3"
        app.launch()
        chooseCategory(0, in: app)
        let first = favoriteCard(900010022000, in: app)
        let second = favoriteCard(900010022001, in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(second.waitForExistence(timeout: 5), app.debugDescription)
        let detailTitle = app.topScene.buttons["gallery-detail-copy-title"].firstMatch

        first.press(forDuration: 0.8)
        expectSelection(true, of: first)
        second.tap()
        expectSelection(true, of: second)
        first.tap()
        expectSelection(false, of: first)
        XCTAssertTrue(second.isSelected, "Unchecking one card keeps choice mode while another is checked.")
        XCTAssertFalse(detailTitle.exists, "A tap in choice mode must not open the detail.")
        second.tap()
        expectSelection(false, of: second)
        XCTAssertTrue(waitForEnabled(app.sceneDrawerButton), "The last unchecked card ends choice mode.")

        app.tapToPushScene(first)
        XCTAssertTrue(detailTitle.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(detailTitle.label.contains("Cloud Favorite route item 0"), detailTitle.label)
    }

    /// A pull in choice mode refreshes nothing and keeps the checked card; unchecking it ends
    /// choice mode and unlocks the 收藏夹 drawer on the same 收藏夹.
    @MainActor func testFavoriteDrawerRestoresAfterLastDeselectAndPullKeepsScope() {
        continueAfterFailure = false
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(0, in: app)
        let card = favoriteCard(900010010120, in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        let slotTitle = header(app).label
        card.press(forDuration: 0.8)
        expectSelection(true, of: card)
        XCTAssertTrue(waitForEnabled(app.sceneDrawerButton, false))
        let top = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 155)),
                  withVelocity: .fast, thenHoldForDuration: 0)
        waitForHittable(card, in: app)
        XCTAssertTrue(card.isSelected, "A pull while selecting keeps the checked card.")
        card.tap()
        expectSelection(false, of: card)
        XCTAssertTrue(waitForEnabled(app.sceneDrawerButton), app.debugDescription)
        XCTAssertTrue(waitForLabel(header(app), slotTitle), app.debugDescription)
        app.openListRightDrawer()
        let slot = app.topScene.buttons["favorites-slot-0"].firstMatch
        waitForHittable(slot, in: app)
        XCTAssertTrue(slot.isSelected)
        slot.tap()
        XCTAssertTrue(app.topScene.buttons["gallery-right-drawer-scrim"].firstMatch.exists)
        closeFavoritesDrawer(app)
        XCTAssertTrue(card.isHittable)
    }

    @MainActor func testLocalFavoriteBatchDownloadNamesRetainedConflictAndEndsSelection() {
        checkFavoriteDownloadConflict(cloud: false)
    }

    @MainActor func testCloudFavoriteBatchDownloadNamesRetainedConflictAndEndsSelection() {
        checkFavoriteDownloadConflict(cloud: true)
    }

    /// The selection FAB's 下载 goes through CommonOperations.startDownload (the 下载 label
    /// dialog here) and leaves choice mode, as Android FavoritesScene does. The gallery whose
    /// kept files do not match the download quality is not started and says so.
    @MainActor private func checkFavoriteDownloadConflict(cloud: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_WORKSPACES"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = "empty"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "3"
        app.launchEnvironment["EH_FIXTURE_FAVORITE_DOWNLOAD_CONFLICT"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_ENTRY_GROUP"] = "1"
        app.launchArguments += ["-default_download_quality", "original"]
        app.launch()
        chooseCategory(cloud ? 0 : -2, in: app)
        let retained = favoriteCard(900010000110, in: app)
        let clean = favoriteCard(900010000111, in: app)
        XCTAssertTrue(retained.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(clean.waitForExistence(timeout: 8), app.debugDescription)
        retained.press(forDuration: 0.8)
        expectSelection(true, of: retained)
        clean.tap()
        expectSelection(true, of: clean)
        app.tapListFab("download")
        let group = app.buttons["Fixture Download Group"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["download-label-dialog-item-0"].firstMatch.tap()
        // One toast per gallery, the later replacing the earlier: the kept files' refusal or
        // the clean gallery's 已添加至下载列表.
        let retainedToast = app.staticTexts["本地图片已保留。可在下载设置中恢复原任务。"].firstMatch
        let addedToast = app.staticTexts["已添加至下载列表"].firstMatch
        let deadline = Date().addingTimeInterval(6)
        var reported = false
        repeat {
            if retainedToast.exists || addedToast.exists { reported = true; break }
        } while Date() < deadline
        XCTAssertTrue(reported, app.debugDescription)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        expectSelection(false, of: retained)
        expectSelection(false, of: clean)
        XCTAssertTrue(waitForEnabled(app.sceneDrawerButton), "Choice mode ended with the download.")
    }

    /// The sort fixture's downloads carry no label; earlier tests can leave 下载 on another one.
    @MainActor private func launchDownloadSortFixture(launchPage: Int? = 4) -> XCUIApplication {
        let app = launch(cloud: "empty", launchPage: launchPage, localReader: true, downloadSort: true)
        if launchPage == nil { app.openDrawerDestination("downloads") }
        XCTAssertTrue(app.topScene.buttons["fab-primary"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        if !app.sceneTitle.label.hasPrefix("默认(") { app.showDownloadLabel("downloads-label-default") }
        return app
    }

    /// gotoFilterAndSort: a kind, status or sort choice transforms the label's whole list, so it
    /// replaces the previous one; the title keeps the label's count (updateTitle only runs in
    /// updateForLabel). The menus are plain items, nothing is shown checked.
    @MainActor func testDownloadFilterChoicesReplaceEachOtherAndKeepTheLabelCount() {
        let app = launchDownloadSortFixture()
        let grid = app.downloadsGrid
        let zebra = grid.staticTexts["Sort Fixture Zebra"].firstMatch
        let apple = grid.staticTexts["Sort Fixture Apple"].firstMatch
        XCTAssertTrue(zebra.waitForExistence(timeout: 8))
        XCTAssertTrue(apple.exists)
        let labelTitle = app.sceneTitle.label

        app.pickDownloadsMenu("downloads-sort-filter", [("downloads-filter-kind", "根据类型过滤"), ("", "MANGA")])
        XCTAssertTrue(apple.waitForNonExistence(timeout: 6))
        XCTAssertTrue(zebra.exists)
        XCTAssertEqual(app.sceneTitle.label, labelTitle)

        // A status choice starts again from the label's list: the kind filter is gone.
        app.pickDownloadsMenu("downloads-sort-filter", [("downloads-filter-status", "根据状态过滤"), ("", "全部")])
        XCTAssertTrue(apple.waitForExistence(timeout: 6))
        XCTAssertTrue(zebra.exists)
        app.pickDownloadsMenu("downloads-sort-filter", [("downloads-filter-kind", "根据类型过滤")])
        let manga = app.buttons["downloads-kind-MANGA"].firstMatch
        XCTAssertTrue(manga.waitForExistence(timeout: 3))
        XCTAssertFalse(manga.isSelected, "Android's filter items are not checkable.")
        app.tapOutsideDialog()
        XCTAssertEqual(app.sceneTitle.label, labelTitle)
    }

    /// DownloadsScene.onBackPressed returns while a guide is up; 知道了 on the labels guide opens
    /// the 下载标签 drawer.
    @MainActor func testDownloadsGuideSwallowsEdgeBack() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = "empty"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SORT"] = "1"
        app.launchEnvironment["EH_FIXTURE_LIBRARY_GUIDES"] = "1"
        app.launch()
        app.openDrawerDestination("downloads")
        let thumbGuide = app.descendants(matching: .any)["downloads-thumb-guide"].firstMatch
        XCTAssertTrue(thumbGuide.waitForExistence(timeout: 10), app.debugDescription)
        let title = app.sceneTitle.label
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)),
                   withVelocity: .fast, thenHoldForDuration: 0)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "edge back settles")], timeout: 1)
        XCTAssertTrue(thumbGuide.exists, "Back does not dismiss the guide.")
        XCTAssertEqual(app.sceneTitle.label, title, "Back does not leave 下载 under the guide.")
        app.buttons["downloads-thumb-guide-got-it"].firstMatch.tap()
        let labelsGuide = app.descendants(matching: .any)["downloads-labels-guide"].firstMatch
        XCTAssertTrue(labelsGuide.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["downloads-labels-guide-got-it"].firstMatch.tap()
        XCTAssertTrue(app.buttons["downloads-label-default"].firstMatch.waitForExistence(timeout: 5),
                      "知道了 opens the 下载标签 drawer.")
    }

    /// 停止所选 only stops waiting or running downloads, then leaves selection
    /// (DownloadsScene.onClickSecondaryFab, position 2).
    @MainActor func testDownloadSelectionDoesNotPauseCompletedItem() {
        let app = launchDownloadSortFixture()
        let card = app.downloadCard(titled: "Sort Fixture Zebra")
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.staticTexts["已完成"].exists)
        // A long press selects (DownloadsScene.onItemLongClick).
        app.downloadsGrid.staticTexts["Sort Fixture Zebra"].firstMatch.press(forDuration: 0.8)
        let primary = app.topScene.buttons["fab-primary"].firstMatch
        let selecting = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "收起操作"), object: primary)
        XCTAssertEqual(XCTWaiter.wait(for: [selecting], timeout: 5), .completed, app.debugDescription)
        XCTAssertTrue(card.isSelected)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "FAB column animation")], timeout: 0.8)
        app.topScene.buttons["fab-stop"].firstMatch.tap()
        let left = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "批量操作"), object: primary)
        XCTAssertEqual(XCTWaiter.wait(for: [left], timeout: 5), .completed)
        XCTAssertTrue(card.staticTexts["已完成"].exists)
        XCTAssertEqual(card.buttons["download-card-action-900010000025"].firstMatch.label, "开始")
    }

    /// 移动 (MoveDialogHelper): cancelling keeps the selection; a label moves both and leaves
    /// selection. Deleting that label later keeps the downloaded pages.
    @MainActor func testDownloadGroupMovePreservesSelectionOnCancelThenMovesBothRows() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SORT"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_GROUP_MOVE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let groupName = "Batch move fixture group"
        let grid = app.downloadsGrid
        let a = grid.staticTexts["Batch move first fixture"].firstMatch
        let b = grid.staticTexts["Batch move second fixture"].firstMatch
        XCTAssertTrue(a.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(b.exists)
        a.press(forDuration: 0.8)
        let selecting = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "收起操作"),
                                                  object: app.topScene.buttons["fab-primary"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [selecting], timeout: 5), .completed, app.debugDescription)
        b.tap()
        XCTAssertTrue(app.downloadCard(titled: "Batch move first fixture").isSelected)
        XCTAssertTrue(app.downloadCard(titled: "Batch move second fixture").isSelected)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "FAB column animation")], timeout: 0.8)

        let move = app.topScene.buttons["fab-move"].firstMatch
        let group = app.buttons[groupName].firstMatch
        move.tap()
        XCTAssertTrue(group.waitForExistence(timeout: 6), app.debugDescription)
        // Android's list dialog has no 取消; a tap outside it cancels.
        app.tapOutsideDialog()
        XCTAssertTrue(group.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.isSelectingDownloads, "Cancel keeps the selection.")
        XCTAssertTrue(app.downloadCard(titled: "Batch move second fixture").isSelected)

        move.tap()
        XCTAssertTrue(group.waitForExistence(timeout: 6))
        group.tap()
        let left = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "批量操作"),
                                             object: app.topScene.buttons["fab-primary"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [left], timeout: 6), .completed)
        XCTAssertTrue(a.waitForNonExistence(timeout: 6), "Both moved out of 默认.")
        XCTAssertFalse(b.exists)

        app.showDownloadLabel("downloads-label-\(groupName)", count: 2)
        XCTAssertTrue(a.waitForExistence(timeout: 6))
        XCTAssertTrue(b.exists)
        XCTAssertEqual(app.sceneTitle.label, "\(groupName)(2)")
        // The label and the downloaded pages have their own lifetimes.
        app.openDownloadLabelSettings()
        let row = app.topScene.buttons["manage-download-label-\(groupName)"].firstMatch
        let deletion = app.descendants(matching: .any)["download-label-delete-dialog"].firstMatch
        func showDeletion() {
            let delete = app.downloadLabelSetting("manage-download-label-delete-\(groupName)")
            XCTAssertTrue(delete.isHittable, app.debugDescription)
            delete.tap()
            XCTAssertTrue(deletion.waitForExistence(timeout: 5))
        }
        showDeletion()
        app.tapOutsideDialog()
        XCTAssertTrue(deletion.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        showDeletion()
        deletion.buttons["download-label-delete-ok"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 6))
        app.popScene()
        XCTAssertTrue(a.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(b.exists)
        XCTAssertTrue(app.sceneTitle.label.hasPrefix("默认("), app.sceneTitle.label)

        app.terminate()
        // Relaunch without reseeding the gallery, disk pages, or the label.
        for key in ["EH_FIXTURE_LOCAL_READER", "EH_FIXTURE_DOWNLOAD_SORT", "EH_FIXTURE_DOWNLOAD_GROUP_MOVE"] {
            app.launchEnvironment.removeValue(forKey: key)
        }
        app.launch()
        app.openDownloadLabels()
        XCTAssertFalse(app.buttons["downloads-label-\(groupName)"].exists)
        app.showDownloadLabel("downloads-label-default")
        // The simulator keeps other tests' downloads; search for these two.
        app.searchDownloads("Batch move")
        XCTAssertTrue(a.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(b.exists)
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForReaderPage("1/3", timeout: 8), app.debugDescription)
        app.showReaderPanel()
        XCTAssertEqual(app.staticTexts["reader-seek-current-page"].firstMatch.label, "1")
        XCTAssertEqual(app.staticTexts["reader-seek-last-page"].firstMatch.label, "3")
        func firstPageIsRed() -> Bool {
            guard let image = app.screenshot().image.cgImage,
                  let sample = image.cropping(to: CGRect(
                    x: Int(Double(image.width) * 0.65), y: Int(Double(image.height) * 0.43),
                    width: 1, height: 1)) else { return false }
            var rgba: [UInt8] = [0, 0, 0, 0]
            rgba.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            // The first offline fixture page is red. A blank canvas,
            // stale cover, or network placeholder cannot pass this.
            return Int(rgba[0]) > Int(rgba[1]) + 60 && Int(rgba[0]) > Int(rgba[2]) + 60
        }
        XCTAssertTrue(firstPageIsRed(), "The original offline page must render after relaunch.")
        app.closeReader()
        XCTAssertTrue(a.waitForExistence(timeout: 8))
    }

    @MainActor func testFailedDownloadFileRemovalWarnsAndRestoresOriginal() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let id = UUID().uuidString
        print("Failed download deletion fixture UUID: " + id)
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_BATCH_DELETE"] = id
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_BATCH_DELETE_FAIL"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let grid = app.downloadsGrid
        let target = grid.staticTexts["Batch deletion First"].firstMatch
        let other = grid.staticTexts["Batch deletion Second"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 8), app.debugDescription)
        target.press(forDuration: 0.8)
        XCTAssertTrue(app.downloadCard(titled: "Batch deletion First").isSelected, app.debugDescription)
        _ = app.requestDownloadRemoval(count: 1)
        app.setDownloadRemovalDeletesFiles(true)
        app.buttons["downloads-remove-confirm"].firstMatch.tap()
        let warning = app.staticTexts["已删除下载记录，1 个画廊的文件未能完全删除。可在下载设置中尝试恢复。"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5),
                      "A successful database deletion must not hide a failed file removal.")
        XCTAssertTrue(target.waitForNonExistence(timeout: 6))
        XCTAssertTrue(other.isHittable)

        app.openSettingsPage("downloads")
        let restore = app.buttons["settings-restore-downloads"].firstMatch
        for _ in 0..<9 where !restore.isHittable { app.swipeUp() }
        XCTAssertTrue(restore.isHittable, app.debugDescription)
        restore.tap()
        let restored = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "成功恢复 1 项")).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 6), app.debugDescription)

        app.settingsBack()
        // Settings covered Downloads, the launch page, which stayed mounted.
        app.closeSettings()
        XCTAssertTrue(target.waitForExistence(timeout: 8), app.debugDescription)
        target.tap()
        let drawn = NSPredicate { _, _ in
            guard let image = app.screenshot().image.cgImage,
                  let sample = image.cropping(to: CGRect(
                    x: Int(Double(image.width) * 0.56), y: Int(Double(image.height) * 0.46),
                    width: 1, height: 1))
            else { return false }
            var pixel: [UInt8] = [0, 0, 0, 0]
            pixel.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return Int(pixel[0]) > Int(pixel[1]) + 65 && Int(pixel[0]) > Int(pixel[2]) + 65
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: drawn, object: nil)], timeout: 8),
                       .completed, "A restored record must display the original first image offline.")
    }

    /// 删除所选 asks 从下载列表移除 N 项？; cancelling keeps the selection.
    @MainActor func testBatchDownloadDeletionCancelsThenKeepsUnselectedOfflineProgress() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        let runID = UUID().uuidString
        // Allows a read-only check of this fixture's isolated download root.
        print("Batch deletion fixture UUID: " + runID)
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_BATCH_DELETE"] = runID
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        // Left to right, so the right third is the next page. A plain "0" reaches the
        // app as a string, which the reader settings ignore.
        app.launchArguments += ["-reading_direction", "<integer>0</integer>"]
        app.launch()

        let grid = app.downloadsGrid
        let first = grid.staticTexts["Batch deletion First"].firstMatch
        let second = grid.staticTexts["Batch deletion Second"].firstMatch
        let keep = grid.staticTexts["Batch deletion Keep"].firstMatch

        func showsBlueOriginal() -> Bool {
            guard let image = app.screenshot().image.cgImage,
                  let sample = image.cropping(to: CGRect(
                    x: Int(Double(image.width) * 0.56), y: Int(Double(image.height) * 0.46),
                    width: 1, height: 1))
            else { return false }
            var rgba: [UInt8] = [0, 0, 0, 0]
            rgba.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return Int(rgba[2]) > Int(rgba[0]) + 75 && Int(rgba[2]) > Int(rgba[1]) + 45
        }

        XCTAssertTrue(first.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(second.isHittable)
        XCTAssertTrue(keep.isHittable)
        keep.tap()
        XCTAssertTrue(app.waitForReaderPage("1/2", timeout: 8), app.debugDescription)
        app.tapReaderRight()
        XCTAssertTrue(app.waitForReaderPage("2/2"), app.debugDescription)
        let bluePage = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in showsBlueOriginal() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [bluePage], timeout: 8), .completed,
                       "The retained item must display its actual second offline image before deletion.")
        app.closeReader()
        XCTAssertTrue(keep.waitForExistence(timeout: 8))

        app.setDownloadSelection(true)
        first.tap()
        second.tap()
        var dialog = app.requestDownloadRemoval(count: 2)
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(first.exists && second.exists && keep.exists)
        XCTAssertTrue(app.downloadCard(titled: "Batch deletion First").isSelected)
        XCTAssertTrue(app.downloadCard(titled: "Batch deletion Second").isSelected)
        dialog = app.requestDownloadRemoval(count: 2)
        app.setDownloadRemovalDeletesFiles(true)
        app.buttons["downloads-remove-confirm"].firstMatch.tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(first.waitForNonExistence(timeout: 8))
        XCTAssertTrue(second.waitForNonExistence(timeout: 8))
        XCTAssertTrue(keep.isHittable)
        XCTAssertFalse(app.isSelectingDownloads)

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_BATCH_REOPEN"] = "1"
        app.launch()
        XCTAssertTrue(keep.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(first.exists || second.exists)
        keep.tap()
        let reopenedBlue = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in showsBlueOriginal() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [reopenedBlue], timeout: 8), .completed,
                       "The original second page must still render after relaunch without reseeding.")
        XCTAssertTrue(app.waitForReaderPage("2/2"), app.debugDescription)
    }

    /// The remove dialog's 删除图片文件 is remembered (DownloadsScene: Settings.putRemoveImageFiles).
    @MainActor func testSingleDownloadRemovalCanCancelAndRemembersTheFilesChoice() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SORT"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SHARE_ID"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_DELETE_CONFIRMATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let grid = app.downloadsGrid
        let target = grid.staticTexts["Sort Fixture Zebra"].firstMatch
        let other = grid.staticTexts["Sort Fixture Apple"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(other.exists)
        // CheckBoxDialogBuilder has OK only: a tap outside cancels.

        target.press(forDuration: 0.8)
        var dialog = app.requestDownloadRemoval(count: 1)
        XCTAssertFalse(dialog.buttons["取消"].exists, "CheckBoxDialogBuilder has OK only.")
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(target.exists)
        XCTAssertTrue(other.exists)
        XCTAssertTrue(app.downloadCard(titled: "Sort Fixture Zebra").isSelected, "Cancel keeps the selection.")

        dialog = app.requestDownloadRemoval(count: 1)
        app.setDownloadRemovalDeletesFiles(false)
        app.buttons["downloads-remove-confirm"].firstMatch.tap()
        XCTAssertTrue(target.waitForNonExistence(timeout: 8))
        XCTAssertTrue(other.exists)
        XCTAssertFalse(app.isSelectingDownloads)

        other.press(forDuration: 0.8)
        dialog = app.requestDownloadRemoval(count: 1)
        XCTAssertEqual(app.buttons["downloads-remove-files"].firstMatch.value as? String, "未选中")
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(other.exists)
        app.setDownloadSelection(false)
    }

    // Local written fixture recordings only. No destructive confirmation is accepted.
    @MainActor func testDownloadCategoryAndTitleOrderScopeSelectAll() {
        continueAfterFailure = false
        let app = launchDownloadSortFixture(launchPage: nil)
        let grid = app.downloadsGrid
        let zebra = grid.staticTexts["Sort Fixture Zebra"].firstMatch
        let apple = grid.staticTexts["Sort Fixture Apple"].firstMatch
        XCTAssertTrue(zebra.waitForExistence(timeout: 8))
        XCTAssertTrue(apple.exists)

        app.pickDownloadsMenu("downloads-sort-filter", [("downloads-sort-order", "对内容排序"), ("", "按名称升序")])
        let appleFirst = NSPredicate { _, _ in
            apple.exists && zebra.exists && (apple.frame.maxY <= zebra.frame.minY
                || (abs(apple.frame.minY - zebra.frame.minY) < 3 && apple.frame.minX < zebra.frame.minX))
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: appleFirst, object: nil)], timeout: 6),
                       .completed, app.debugDescription)

        app.pickDownloadsMenu("downloads-sort-filter", [("downloads-filter-kind", "根据类型过滤"), ("", "MANGA")])
        XCTAssertTrue(apple.waitForNonExistence(timeout: 6))
        XCTAssertTrue(zebra.exists)

        // 全选 picks only what the filters show.
        app.setDownloadSelection(true)
        app.topScene.buttons["fab-select-all"].firstMatch.tap()
        let dialog = app.requestDownloadRemoval(count: 1)
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(zebra.exists)
        app.setDownloadSelection(false)
    }

    @MainActor func testDownloadedReaderPageJumpAndReopenRetainsProgress() {
        let app = launch(cloud: "empty", localReader: true)
        openSynthetic(app)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()

        XCTAssertTrue(app.waitForReaderPage("1/3", timeout: 8), app.debugDescription)
        // The seek bar jumps on release; the middle of three is page 2 in any direction.
        app.seekReader(to: 0.5)
        XCTAssertTrue(app.waitForReaderPage("2/3"), app.debugDescription)
        app.closeReader()
        back(app)
        openSynthetic(app)

        let resume = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        if !app.waitForReaderPage("2/3", timeout: 8) { attachHierarchy(app, note: "Reader reopen did not show page 2") }
        XCTAssertEqual(app.readerProgressText, "2/3")
    }

    @MainActor func testSuccessfulEmptyCloudAndLocalFavoriteReopen() { checkFlow(cloud: "empty") }
    @MainActor func testCloudFailureStillShowsLocalAndStableHeader() { checkFlow(cloud: "failure") }
    @MainActor func testMixedLocalCloudAndNavigation() { checkFlow(cloud: "one") }

}
#endif
