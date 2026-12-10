#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
import CoreGraphics
import UIKit
import XCTest

final class FavoritesOfflineUITests: XCTestCase {
    @MainActor private func launch(cloud: String, importID: String? = nil, nativePicker: Bool = false, launchPage: Int? = nil, localReader: Bool = false, historyTag: Bool = false, clearFinished: Bool = false, downloadSort: Bool = false, workspaces: Bool = false, reimportResume: Bool = false, archiveSharing: Bool = false, archiveDelay: Bool = false) -> XCUIApplication {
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
        let back = app.buttons["drawer-visit-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 16), app.debugDescription)
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 7), app.debugDescription)
        let target = app.collectionViews["downloads-active-list"].staticTexts["Pagination fixture 255"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 7))
        XCTAssertTrue(target.isHittable, app.debugDescription)
        back.tap()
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
        app.buttons["downloads-page-number-2"].firstMatch.tap()
        XCTAssertEqual(indicator.value as? String, "第 2 / 11 页")
        app.buttons["offline-download-notification-trigger"].firstMatch.tap()
        let back = app.buttons["drawer-visit-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 7))
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 7), app.debugDescription)
        let target = app.collectionViews["downloads-active-list"].staticTexts["Pagination fixture 294"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 7))
        XCTAssertTrue(target.isHittable)
        back.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 5))
        XCTAssertTrue(app.collectionViews["downloads-active-list"].staticTexts["Pagination fixture 51"].firstMatch.isHittable)
    }

    @MainActor func testDownloadVisitBackClosesDrawerThenSelectionBeforePopping() {
        continueAfterFailure = false
        let app = launchDownloadNotificationFixture("warm")
        let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 16))
        app.buttons["downloads-page-number-2"].firstMatch.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))
        app.buttons["offline-download-notification-trigger"].firstMatch.tap()
        let back = app.buttons["drawer-visit-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 7))
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 7))
        func visibleButton(_ identifier: String) -> XCUIElement {
            let matches = app.buttons.matching(identifier: identifier)
            return matches.allElementsBoundByIndex.first(where: \.isHittable) ?? matches.firstMatch
        }
        let open = visibleButton("downloads-label-open")
        XCTAssertTrue(open.isHittable, app.debugDescription)
        let close = app.buttons["downloads-label-close"].firstMatch
        open.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 5))

        visibleButton("downloads-actions").tap()
        app.buttons["批量操作"].firstMatch.tap()
        let done = app.buttons["downloads-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let target = app.collectionViews["downloads-active-list"].staticTexts["Pagination fixture 294"].firstMatch
        XCTAssertTrue(target.isHittable)
        target.tap()
        back.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(target.isHittable)
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 5))
        back.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 5))
    }

    @MainActor func testCompletedAndStaleDownloadNotificationsOpenList() {
        for delivery in ["completed", "removed"] {
            let app = launchDownloadNotificationFixture(delivery)
            let back = app.buttons["drawer-visit-back"].firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 12), app.debugDescription)
            let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
            XCTAssertTrue(indicator.waitForExistence(timeout: 7))
            XCTAssertEqual(indicator.value as? String, "第 1 / 11 页")
            let first = app.collectionViews["downloads-active-list"].staticTexts["Pagination fixture 1"].firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 5), delivery)
            XCTAssertTrue(first.isHittable, delivery)
            app.terminate()
        }
    }

    @MainActor func testHistoryLiveSearchMatchesBothTitlesAndUploaderAndClosesCleanly() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_HISTORY_SEARCH"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launchArguments = ["-show_jpn_title", "NO"]
        app.launch()

        let willow = app.staticTexts["History search willow"].firstMatch
        let pine = app.staticTexts["History search pine"].firstMatch
        XCTAssertTrue(willow.waitForExistence(timeout: 8))
        XCTAssertTrue(pine.exists)
        let toggle = app.buttons["history-search-toggle"].firstMatch
        let field = app.textFields["history-search-field"].firstMatch

        for query in ["WILLOW", "yanagi", "CEDAR"] {
            toggle.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.typeText(query)
            XCTAssertTrue(willow.waitForExistence(timeout: 5))
            XCTAssertTrue(pine.waitForNonExistence(timeout: 5), "History must filter before submit for \(query).")
            app.buttons["取消"].firstMatch.tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            XCTAssertTrue(pine.waitForExistence(timeout: 5))
        }
        toggle.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("fixture missing")
        XCTAssertTrue(app.staticTexts["无匹配记录"].firstMatch.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(willow.waitForExistence(timeout: 5))
        XCTAssertTrue(pine.exists)
    }

    @MainActor func testHistoryRotationKeepsScrolledResultsAndDetail() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_FAST_LIBRARY"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launchArguments = ["-detail_card_width", "1"]
        app.launch()
        let search = app.buttons["搜索"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("History route item\n")
        let thumb = app.descendants(matching: .any)["history-fast-scroll-thumb"].firstMatch
        XCTAssertTrue(thumb.waitForExistence(timeout: 6))
        let x = (thumb.frame.midX - app.frame.minX) / app.frame.width
        thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.96)),
                   withVelocity: .slow, thenHoldForDuration: 0.25)
        let last = app.staticTexts["History route item 23"].firstMatch
        let first = app.staticTexts["History route item 0"].firstMatch
        let visibleLast = NSPredicate { _, _ in last.exists && last.isHittable }
        func assertAnchor(_ phase: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: visibleLast, object: nil)],
                                         timeout: 6), .completed, phase, file: file, line: line)
            XCTAssertFalse(first.isHittable, phase, file: file, line: line)
        }
        assertAnchor("Portrait near the bottom")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.scrollViews["history-wide-grid"].firstMatch.waitForExistence(timeout: 8))
        assertAnchor("Expanded grid must retain the same end of the list")
        last.tap()
        let title = app.buttons["gallery-detail-copy-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertTrue(title.label.contains("History route item 23"))
        XCUIDevice.shared.orientation = .portrait
        let back = app.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        XCTAssertTrue(title.label.contains("History route item 23"))
        back.tap()
        assertAnchor("Back from rotated detail must reveal the same record")
        XCTAssertEqual(field.value as? String, "History route item")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.scrollViews["history-wide-grid"].firstMatch.waitForExistence(timeout: 8))
        assertAnchor("Expanding a second time must not reset the list")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.collectionViews["history-compact-list"].firstMatch.waitForExistence(timeout: 8))
        assertAnchor("Collapsing the grid must retain the end of the list")
    }

    @MainActor func testDownloadedReaderRotationKeepsLogicalPageAndBack() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = "empty"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchArguments = ["-gallery_show_progress", "NO"]
        app.launch()
        openSynthetic(app)
        let read = app.buttons["阅读"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        let pages = app.buttons["reader-pages"].firstMatch
        XCTAssertTrue(pages.waitForExistence(timeout: 8))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 5))
        app.buttons["2"].firstMatch.tap()

        func assertPageTwo() {
            if !pages.isHittable {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
            }
            XCTAssertTrue(pages.isHittable)
            pages.tap()
            XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
            app.buttons["完成"].firstMatch.tap()
        }
        assertPageTwo()
        XCUIDevice.shared.orientation = .landscapeLeft
        assertPageTwo()
        XCUIDevice.shared.orientation = .portrait
        assertPageTwo()
        app.buttons["reader-close"].firstMatch.tap()
        let resume = app.buttons["继续阅读"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        // The detail stays mounted under the reader and the progress HUD
        // is disabled; the page directory confirms a successful resume.
        assertPageTwo()
        XCTAssertFalse(app.staticTexts["reader-hud-progress"].exists)
        app.buttons["reader-close"].firstMatch.tap()
    }

    @MainActor func testWideHistoryFastScrollAndBackKeepTheReachedCard() {
        checkLibraryFastScroll(source: "History", wide: true, launchPage: "5")
    }

    @MainActor func testCompactLocalFavoritesFastScrollAndBackKeepTheReachedItem() {
        checkLibraryFastScroll(source: "Local Favorite", wide: false, launchPage: "3", category: -2)
    }

    @MainActor func testWideCloudFavoritesFastScrollAndBackKeepTheReachedCard() {
        checkLibraryFastScroll(source: "Cloud Favorite", wide: true, launchPage: "3", category: 0)
    }

    @MainActor private func checkLibraryFastScroll(source: String, wide: Bool, launchPage: String,
                                                    category: Int? = nil) {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = wide ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_FAST_LIBRARY"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = launchPage
        app.launchArguments = ["-detail_card_width", "1"]
        app.launch()
        if let category {
            let categoryButton = app.buttons["favorites-category-open"].firstMatch
            XCTAssertTrue(categoryButton.waitForExistence(timeout: 8))
            XCTAssertTrue(categoryButton.isHittable, "A long local preview must leave the category button reachable.")
            if wide, categoryButton.value as? String == "全部" {
                let allLocal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "查看全部")).firstMatch
                XCTAssertTrue(allLocal.isHittable, "Capping the preview must retain access to every local favorite.")
            }
            chooseCategory(category, in: app)
            let close = app.buttons["favorites-category-close"].firstMatch
            if close.isHittable { close.tap() }
        } else {
            let search = app.buttons["搜索"].firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 8))
            search.tap()
            let field = app.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.typeText("History route item\n")
        }

        let prefix = "\(source) route item "
        let first = app.staticTexts[prefix + "0"].firstMatch
        let last = app.staticTexts[prefix + "23"].firstMatch
        let thumbID = category == nil ? "history-fast-scroll-thumb" : "favorites-fast-scroll-thumb"
        let thumb = app.descendants(matching: .any)[thumbID].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(thumb.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(first.isHittable)
        XCTAssertFalse(last.isHittable)

        let targetX = (thumb.frame.midX - app.frame.minX) / app.frame.width
        func drag(to y: CGFloat) {
            thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: targetX, dy: y)),
                       withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        func waitForHit(_ item: XCUIElement) {
            let predicate = NSPredicate { _, _ in item.exists && item.isHittable }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)],
                                         timeout: 7), .completed, app.debugDescription)
        }
        drag(to: 0.96)
        waitForHit(last)
        XCTAssertFalse(first.isHittable)
        let anchor = last.frame
        last.tap()
        let back = app.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)
        let title = app.buttons["gallery-detail-copy-title"].firstMatch
        XCTAssertTrue(title.label.contains(prefix + "23"), app.debugDescription)
        back.tap()
        waitForHit(last)
        XCTAssertEqual(last.frame.minY, anchor.minY, accuracy: 5, "Back must retain the list position.")
        if category == nil {
            XCTAssertEqual(app.textFields.firstMatch.value as? String, "History route item")
        }
        XCTAssertTrue(thumb.isHittable)
        drag(to: 0.10)
        waitForHit(first)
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
        let drawer = app.buttons["favorites-category-open"].firstMatch
        let expectedCategory = try XCTUnwrap(drawer.value as? String)
        let scroll = app.scrollViews["gallery-waterfall-scroll"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 8))
        func card(_ offset: Int) -> XCUIElement {
            app.buttons["gallery-grid-\(900010022000 + offset)"].firstMatch
        }
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.88))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.40))
        for _ in 0..<7 {
            if card(16).isHittable { break }
            start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(card(16).isHittable)
        let viewport = scroll.frame
        let candidates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "gallery-grid-900010022"))
        let visible = try XCTUnwrap(candidates.allElementsBoundByIndex.compactMap { item -> (String, CGRect)? in
            let frame = item.frame
            guard frame.minY >= viewport.minY + 1, frame.minY < viewport.maxY - 40 else { return nil }
            return (item.identifier, frame)
        }.min { lhs, rhs in
            abs(lhs.1.minY - rhs.1.minY) < 1 ? lhs.0 < rhs.0 : lhs.1.minY < rhs.1.minY
        })
        let anchor = app.buttons[visible.0].firstMatch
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
            XCTAssertEqual(drawer.value as? String, expectedCategory)
        }
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.frame.width < 600)
        assertSame(true)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.frame.width >= 800)
        assertSame(false)
        anchor.tap()
        let detailBack = app.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(detailBack.waitForExistence(timeout: 8))
        detailBack.tap()
        assertSame(false)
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
        app.buttons["downloads-label-open"].firstMatch.tap()
        app.buttons["downloads-label-default"].firstMatch.tap()
        XCTAssertTrue(waitForPage(page, "第 1 / 11 页", timeout: 7))
        app.buttons["downloads-page-number-2"].firstMatch.tap()
        let compact = app.collectionViews["downloads-active-list"].firstMatch
        let grid = app.scrollViews["downloads-active-grid"].firstMatch
        let thumb = app.descendants(matching: .any)["download-fast-scroll-thumb"].firstMatch
        XCTAssertTrue(thumb.waitForExistence(timeout: 5))
        thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1, thenDragTo: compact.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.98)),
            withVelocity: .slow, thenHoldForDuration: 0.25
        )

        func assertReachedEnd(_ list: XCUIElement, _ phase: String) {
            XCTAssertTrue(list.waitForExistence(timeout: 8))
            let last = list.staticTexts["Pagination fixture 100"].firstMatch
            let visible = NSPredicate { _, _ in last.exists && last.isHittable }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: visible, object: nil)],
                                         timeout: 7), .completed, phase)
            XCTAssertTrue(waitForPage(page, "第 2 / 11 页", timeout: 5))
            XCTAssertEqual(app.buttons["downloads-label-open"].firstMatch.value as? String, "默认")
        }
        assertReachedEnd(compact, "Compact page before the reflow")
        XCUIDevice.shared.orientation = .landscapeLeft
        assertReachedEnd(grid, "Grid retains scroll and collection")
        XCUIDevice.shared.orientation = .portrait
        assertReachedEnd(compact, "List retains scroll and collection after return")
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
        let list = wide ? app.scrollViews["downloads-active-grid"].firstMatch
            : app.collectionViews["downloads-active-list"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 16))
        let second = app.buttons["downloads-page-number-2"].firstMatch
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

        // A normal row action must be outside the handle's independent hit region.
        XCTAssertTrue(app.buttons["download-cover-900030000051"].firstMatch.isHittable)
        let fifth = app.buttons["downloads-page-number-5"].firstMatch
        if fifth.isHittable { fifth.tap() }
        let nextPage = app.buttons["downloads-page-next"].firstMatch
        for _ in 0..<10 {
            if !nextPage.isEnabled { break }
            nextPage.tap()
        }
        XCTAssertTrue(waitForPage(page, "第 11 / 11 页", timeout: 5))
        XCTAssertTrue(thumb.waitForNonExistence(timeout: 5), "A list that fits does not need a fast-scroll target.")
    }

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
        let grid = app.scrollViews["downloads-active-grid"].firstMatch
        let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
        let reorder = app.buttons["downloads-reorder-toggle"].firstMatch
        let cover = app.buttons["download-cover-900030000051"].firstMatch
        let a = grid.staticTexts["Pagination fixture 51"].firstMatch
        let hidden = grid.staticTexts["Pagination fixture 52"].firstMatch
        let b = grid.staticTexts["Pagination fixture 53"].firstMatch
        let filters = app.buttons
        func chooseSecondPage() {
            let second = app.buttons["downloads-page-number-2"].firstMatch
            XCTAssertTrue(second.waitForExistence(timeout: 12))
            second.tap()
            XCTAssertTrue(a.waitForExistence(timeout: 6))
        }
        XCTAssertTrue(indicator.waitForExistence(timeout: 14))
        let finished = filters.matching(NSPredicate(format: "label BEGINSWITH %@", "已完成")).firstMatch
        XCTAssertTrue(finished.isHittable)
        finished.tap()
        chooseSecondPage()
        XCTAssertTrue(b.isHittable)
        XCTAssertFalse(hidden.exists)
        XCTAssertLessThan(a.frame.minX, b.frame.minX)
        XCTAssertEqual(reorder.label, "开启拖动排序")
        reorder.tap()
        XCTAssertEqual(reorder.label, "关闭拖动排序")
        XCTAssertTrue(cover.isHittable)
        cover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.62, thenDragTo: reorder.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
            withVelocity: .slow, thenHoldForDuration: 0.2
        )
        XCTAssertLessThan(a.frame.minX, b.frame.minX, "Dropping outside the list must not reorder.")
        cover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.62, thenDragTo: b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
            withVelocity: .slow, thenHoldForDuration: 0.4
        )
        let swapped = NSPredicate { _, _ in a.exists && b.exists && b.frame.minX < a.frame.minX }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: swapped, object: nil)],
                                     timeout: 7), .completed, app.debugDescription)
        XCTAssertFalse(hidden.exists)
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 5))
        XCTAssertFalse(app.buttons["reader-close"].exists)
        XCTAssertFalse(app.buttons["gallery-detail-read"].exists)

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_KEEP_DISPLAY_ORDER"] = "1"
        app.launch()
        chooseSecondPage()
        XCTAssertTrue(hidden.isHittable)
        XCTAssertLessThan(b.frame.minX, hidden.frame.minX)
        XCTAssertEqual(b.frame.minY, hidden.frame.minY, accuracy: 3)
        XCTAssertTrue(app.buttons["download-row-accessory-pause"].firstMatch.exists)
        XCTAssertEqual(reorder.label, "关闭拖动排序")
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
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOADS_WIDE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_COVER_ROUTE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-detail_card_width", "1", "-download_list_pagination", "YES", "-download_page_size", "50"]
        app.launch()
        let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 16), app.debugDescription)
        app.buttons["downloads-page-number-2"].firstMatch.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 7))
        let plain = app.staticTexts["Pagination fixture 51"].firstMatch
        let cover = app.buttons["download-cover-900030000051"].firstMatch
        let local = app.buttons["download-cover--900030000052"].firstMatch
        let readerBack = app.buttons["reader-close"].firstMatch
        let detailRead = app.buttons["gallery-detail-read"].firstMatch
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
        XCTAssertFalse(readerBack.exists)
        let detailBack = app.buttons["gallery-detail-back"].firstMatch
        if detailBack.isHittable { detailBack.tap() }
        else { app.navigationBars.firstMatch.buttons.firstMatch.tap() }
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))
        XCTAssertEqual(plain.frame.minY, anchor.minY, accuracy: 3)
        XCTAssertEqual(plain.frame.minX, anchor.minX, accuracy: 3)

        tapPosition(of: local)
        let info = app.alerts["本地导入信息"].firstMatch
        XCTAssertTrue(info.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(info.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Local cover fixture")).firstMatch.exists)
        XCTAssertFalse(detailRead.exists)
        XCTAssertFalse(readerBack.exists)
        info.buttons["好"].tap()

        tapPosition(of: plain)
        XCTAssertTrue(readerBack.waitForExistence(timeout: 6))
        let page = app.buttons["reader-pages"].firstMatch
        XCTAssertTrue(page.isHittable)
        readerBack.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))
        XCTAssertEqual(plain.frame.minY, anchor.minY, accuracy: 3)

        if wide {
            app.buttons["downloads-select-wide"].firstMatch.tap()
            let bar = app.descendants(matching: .any)["downloads-selection-bar"].firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
            XCTAssertFalse(cover.exists)
            // Selection adds a checkmark where the cover used to start.
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: coverFrame.midX + 24 - app.frame.minX, dy: coverFrame.midY - app.frame.minY)).tap()
            XCTAssertTrue(bar.buttons["删除"].firstMatch.isEnabled)
            XCTAssertFalse(detailRead.exists)
            XCTAssertFalse(readerBack.exists)
            bar.buttons["完成"].firstMatch.tap()
            XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))
        }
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
        let grid = app.scrollViews["downloads-active-grid"].firstMatch
        XCTAssertTrue(grid.exists)
        app.buttons["downloads-page-number-2"].firstMatch.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 7))

        let completed = grid.staticTexts["Pagination fixture 51"].firstMatch
        let running = grid.staticTexts["Pagination fixture 52"].firstMatch
        XCTAssertTrue(completed.isHittable)
        XCTAssertTrue(running.isHittable)
        XCTAssertGreaterThan(running.frame.minX, completed.frame.maxX)
        XCTAssertEqual(running.frame.minY, completed.frame.minY, accuracy: 3)

        func card(_ number: Int) -> XCUIElement {
            grid.descendants(matching: .any)["download-card-\(900030000000 + number)"].firstMatch
        }
        let pause = card(52).buttons["download-row-accessory-pause"].firstMatch
        XCTAssertTrue(pause.isHittable, app.debugDescription)
        pause.tap()
        XCTAssertTrue(card(52).buttons["download-row-accessory-resume"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(card(51).buttons["download-row-accessory-resume"].exists)
        XCTAssertFalse(app.buttons["reader-close"].exists, "The status button must not also open the reader.")

        let select = app.buttons["downloads-select-wide"].firstMatch
        XCTAssertTrue(select.isHittable, app.debugDescription)
        select.tap()
        let selectBar = app.descendants(matching: .any)["downloads-selection-bar"].firstMatch
        XCTAssertTrue(selectBar.waitForExistence(timeout: 7))
        XCTAssertFalse(card(52).buttons["download-row-accessory-resume"].exists)
        selectBar.buttons["全选"].firstMatch.tap()
        selectBar.buttons["删除"].firstMatch.tap()
        let confirmation = app.staticTexts["确认删除 50 个下载？"].firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), app.debugDescription)
        let cancel = app.buttons["取消"].firstMatch
        if cancel.isHittable { cancel.tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.35)).tap() }
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        selectBar.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))

        app.buttons["offline-download-notification-trigger"].firstMatch.tap()
        let back = app.buttons["drawer-visit-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForPage(indicator, "第 6 / 11 页", timeout: 7))
        let target = app.scrollViews["downloads-active-grid"].staticTexts["Pagination fixture 294"].firstMatch
        XCTAssertTrue(target.isHittable, app.debugDescription)
        back.tap()
        XCTAssertTrue(waitForPage(indicator, "第 2 / 11 页", timeout: 6))
        XCTAssertTrue(completed.isHittable)

        completed.press(forDuration: 0.8)
        let airDrop = app.buttons["download-row-airdrop"].firstMatch
        XCTAssertTrue(airDrop.waitForExistence(timeout: 5))
        airDrop.tap()
        let sheet = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), app.debugDescription)
        let name = sheet.descendants(matching: .any)["LP.CaptionBar.TopCaption"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(name.label.hasPrefix("Pagination fixture 51"))
        sheet.buttons["header.closeButton"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 6))
    }

    @MainActor func testDownloadPaginationStaysReachableWhenCompactTabsReturn() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-download_list_pagination", "YES"]
        app.launch()
        let tabs = app.descendants(matching: .any)["workspace-floating-tabs"].firstMatch
        let next = app.buttons["downloads-page-next"].firstMatch
        let page = app.staticTexts["downloads-page-indicator"].firstMatch
        let size = app.buttons["downloads-page-size"].firstMatch

        func assertControlsAboveTabs() {
            XCTAssertTrue(tabs.waitForExistence(timeout: 6), app.debugDescription)
            XCTAssertTrue(next.waitForExistence(timeout: 6))
            // Compare the real interactive frames, not just tree presence.
            let clear = NSPredicate { _, _ in
                next.isHittable && size.isHittable && next.frame.maxY <= tabs.frame.minY + 2
                    && size.frame.maxY <= tabs.frame.minY + 2
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: clear, object: nil)],
                                          timeout: 5), .completed,
                           "The floating tab strip must not own taps on the pagination footer.")
        }
        assertControlsAboveTabs()
        size.tap()
        app.buttons["每页 100 本"].firstMatch.tap()
        XCTAssertEqual(page.value as? String, "第 1 / 6 页")
        next.tap()
        XCTAssertTrue(app.staticTexts["Pagination fixture 101"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(page.value as? String, "第 2 / 6 页")

        app.buttons["downloads-actions"].firstMatch.tap()
        app.buttons["批量操作"].firstMatch.tap()
        let done = app.buttons["downloads-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(tabs.waitForNonExistence(timeout: 6))
        XCTAssertFalse(next.isEnabled)
        done.tap()
        assertControlsAboveTabs()
        XCTAssertEqual(page.value as? String, "第 2 / 6 页")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(tabs.waitForNonExistence(timeout: 6))
        XCTAssertTrue(next.isHittable)
        XCTAssertEqual(page.value as? String, "第 2 / 6 页")
        XCUIDevice.shared.orientation = .portrait
        assertControlsAboveTabs()
        XCTAssertEqual(page.value as? String, "第 2 / 6 页")
        size.tap()
        app.buttons["每页 50 本"].firstMatch.tap()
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
        let indicator = app.staticTexts["downloads-page-indicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 16), app.debugDescription)
        let menu = app.buttons["downloads-page-size"]
        menu.tap()
        let fifty = app.buttons["每页 50 本"].firstMatch
        XCTAssertTrue(fifty.waitForExistence(timeout: 5))
        fifty.tap()
        XCTAssertEqual(indicator.label, "共 501 本")
        XCTAssertEqual(indicator.value as? String, "第 1 / 11 页")
        func numbered(_ p: Int) -> XCUIElement { app.buttons["downloads-page-number-\(p)"].firstMatch }
        func buttonsVisible(_ range: ClosedRange<Int>) {
            XCTAssertEqual((1...11).filter { numbered($0).exists }, Array(range))
        }
        buttonsVisible(1...5)
        XCTAssertTrue(app.staticTexts["Pagination fixture 1"].isHittable)
        numbered(5).tap()
        XCTAssertTrue(app.staticTexts["Pagination fixture 201"].waitForExistence(timeout: 7))
        numbered(6).tap()
        XCTAssertEqual(indicator.value as? String, "第 6 / 11 页")
        buttonsVisible(4...8)
        XCTAssertTrue(app.staticTexts["Pagination fixture 251"].waitForExistence(timeout: 7))
        numbered(8).tap()
        numbered(10).tap()
        numbered(11).tap()
        XCTAssertTrue(app.staticTexts["Pagination fixture 501"].waitForExistence(timeout: 7))
        buttonsVisible(7...11)
        let next = app.buttons["downloads-page-next"]
        XCTAssertFalse(next.isEnabled)
        menu.tap()
        let twoHundred = app.buttons["每页 200 本"].firstMatch
        XCTAssertTrue(twoHundred.waitForExistence(timeout: 5))
        twoHundred.tap()
        XCTAssertEqual(indicator.value as? String, "第 1 / 3 页")
        next.tap()
        XCTAssertTrue(app.staticTexts["Pagination fixture 201"].waitForExistence(timeout: 7))
        XCTAssertEqual(indicator.value as? String, "第 2 / 3 页")

        let actions = app.buttons["downloads-actions"].firstMatch
        actions.tap()
        app.buttons["批量操作"].firstMatch.tap()
        let selection = app.descendants(matching: .any)["downloads-selection-bar"].firstMatch
        XCTAssertTrue(selection.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled)
        selection.buttons["全选"].firstMatch.tap()
        actions.tap()
        let delete = app.buttons["批量删除 (200)"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 6))
        delete.tap()
        let confirmation = app.staticTexts["确认删除 200 个下载？"].firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 6))
        let cancel = app.buttons["取消"].firstMatch
        if cancel.isHittable { cancel.tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.85)).tap() }
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        selection.buttons["完成"].firstMatch.tap()

        // Restore the original size after the floating bar and footer have
        // finished exchanging places. AX existence alone can precede its hit region.
        let footerReady = NSPredicate { _, _ in menu.isHittable && menu.isEnabled }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: footerReady, object: nil)],
                                      timeout: 6), .completed, app.debugDescription)
        menu.tap()
        let restore = app.buttons["每页 50 本"].firstMatch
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

    @MainActor func testDownloadDrawerPreservesAppliedQueryAndLocksWhileSelecting() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let match = app.staticTexts["Crown Match"].firstMatch
        let other = app.staticTexts["Crown Other Label"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        let open = app.buttons["downloads-label-open"].firstMatch
        let close = app.buttons["downloads-label-close"].firstMatch
        let all = app.buttons["downloads-label-all"].firstMatch
        let custom = app.buttons["downloads-label-custom-Other Fixture Label"].firstMatch
        let defaultLabel = app.buttons["downloads-label-default"].firstMatch
        app.buttons["downloads-search-open"].firstMatch.tap()
        let field = app.textFields["downloads-search-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("character:ice crown  language:english")
        app.buttons["downloads-search-apply"].firstMatch.tap()
        let query = app.buttons["downloads-search-current"].firstMatch
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        XCTAssertTrue(other.isHittable)
        open.tap()
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(all.isSelected)
        all.tap()
        XCTAssertTrue(close.isHittable)
        custom.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(query.isHittable)
        XCTAssertTrue(other.isHittable)
        XCTAssertFalse(match.exists)
        open.tap()
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        XCTAssertTrue(custom.isSelected)
        defaultLabel.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        XCTAssertFalse(other.exists)
        XCTAssertTrue(query.isHittable)

        app.buttons["downloads-actions"].firstMatch.tap()
        app.buttons["批量操作"].firstMatch.tap()
        let done = app.buttons["downloads-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertFalse(open.isEnabled)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.991, dy: 0.55))
        let inside = app.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.55))
        edge.press(forDuration: 0.05, thenDragTo: inside, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertFalse(close.exists)
        XCTAssertTrue(done.isHittable)
        match.tap()
        XCTAssertTrue(done.isHittable)
        match.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(query.isHittable)
        XCTAssertTrue(open.isEnabled)
        // Same swipe as above, now outside selection.
        edge.press(forDuration: 0.05, thenDragTo: inside, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(defaultLabel.isSelected)
        close.tap()
        XCTAssertTrue(match.isHittable)
    }

    @MainActor func testLegacyDownloadGroupAppearsInAllAndCanBeRestoredByExactName() {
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
        let orphan = app.staticTexts["Crown Match"].firstMatch
        let sibling = app.staticTexts["Crown Other Label"].firstMatch
        let open = app.buttons["downloads-label-open"].firstMatch
        XCTAssertTrue(orphan.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(sibling.exists)
        open.tap()
        let restored = app.buttons["downloads-label-custom-\(group)"].firstMatch
        XCTAssertFalse(restored.exists)
        app.buttons["downloads-label-default"].firstMatch.tap()
        XCTAssertFalse(orphan.exists)
        open.tap()
        app.buttons["downloads-manage-labels"].firstMatch.tap()
        app.buttons["download-label-manager-add"].tap()
        let alert = app.alerts["新建标签"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
        let field = alert.textFields.firstMatch
        field.tap()
        field.typeText(group)
        alert.buttons["创建"].tap()
        XCTAssertTrue(app.buttons["manage-download-label-\(group)"].waitForExistence(timeout: 5))
        app.buttons["download-label-manager-done"].tap()
        open.tap()
        restored.tap()
        XCTAssertTrue(orphan.waitForExistence(timeout: 7))
        XCTAssertFalse(sibling.exists)

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH_REOPEN"] = "1"
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(orphan.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(sibling.exists)
        XCTAssertEqual(app.staticTexts["downloads-current-label"].firstMatch.label, group)
    }

    @MainActor private func selectDownloadGroup(_ button: XCUIElement, in app: XCUIApplication, count: Int? = nil) {
        let close = app.buttons["downloads-label-close"].firstMatch
        let historyTab = app.buttons["历史"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        XCTAssertTrue(historyTab.waitForNonExistence(timeout: 4),
                      "A covered tab must not receive a tap meant for the drawer.")
        let drawer = app.collectionViews.allElementsBoundByIndex.last(where: \.isHittable)
        // Stop the drag when the finger lifts, rather than flinging through
        // a reused fixture's many labels and tapping a still-moving row.
        for _ in 0..<15 where !button.isHittable {
            let from = drawer?.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.82))
            if let to = drawer?.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.23)) {
                from?.press(forDuration: 0.08, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.18)
            }
        }
        XCTAssertTrue(button.isHittable, app.debugDescription)
        if let count { XCTAssertTrue(button.label.hasSuffix(count.formatted()), app.debugDescription) }
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.5)).tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6), app.debugDescription)
        let downloadsTab = app.buttons.matching(
            NSPredicate(format: "label == %@ AND selected == true", "下载")).firstMatch
        XCTAssertTrue(downloadsTab.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(historyTab.waitForExistence(timeout: 4))
        XCTAssertTrue(historyTab.isHittable)
    }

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
        let member = app.staticTexts["Crown Other Label"].firstMatch
        let other = app.staticTexts["Crown Match"].firstMatch
        let open = app.buttons["downloads-label-open"].firstMatch
        let label = "Other Fixture Label"
        XCTAssertTrue(member.waitForExistence(timeout: 8), app.debugDescription)
        open.tap()
        let group = app.buttons["downloads-label-custom-\(label)"].firstMatch
        selectDownloadGroup(group, in: app)
        XCTAssertTrue(member.waitForExistence(timeout: 5))
        XCTAssertTrue(other.waitForNonExistence(timeout: 6), app.debugDescription)
        open.tap()
        app.buttons["downloads-manage-labels"].firstMatch.tap()

        let row = app.buttons["manage-download-label-\(label)"].firstMatch
        let swipeDelete = app.buttons.matching(NSPredicate(format: "label IN %@", ["Delete", "删除"])).firstMatch
        let alert = app.alerts["删除下载标签"].firstMatch
        func showConfirmation() {
            let manager = app.collectionViews.allElementsBoundByIndex.last(where: \.isHittable)
            for _ in 0..<12 where !row.isHittable { manager?.swipeUp(velocity: .slow) }
            XCTAssertTrue(row.isHittable, app.debugDescription)
            if !swipeDelete.isHittable { row.swipeLeft() }
            XCTAssertTrue(swipeDelete.waitForExistence(timeout: 4), app.debugDescription)
            swipeDelete.tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 4), app.debugDescription)
        }
        showConfirmation()
        alert.buttons["取消"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        showConfirmation()
        alert.buttons["删除标签"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        app.buttons["download-label-manager-done"].tap()

        XCTAssertTrue(member.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(other.exists)
        open.tap()
        XCTAssertFalse(app.buttons["downloads-label-custom-\(label)"].exists)
        app.buttons["downloads-label-default"].firstMatch.tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(member.waitForExistence(timeout: 7), app.debugDescription)
    }

    @MainActor func testDownloadLabelRenameRejectsDuplicateAndKeepsSelectedGroup() {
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
        let list = app.collectionViews["downloads-active-list"].firstMatch
        let member = list.staticTexts["Crown Other Label"].firstMatch
        let other = list.staticTexts["Crown Match"].firstMatch
        let open = app.buttons["downloads-label-open"].firstMatch
        let source = "Other Fixture Label"
        let updated = "Fixture " + String(UUID().uuidString.prefix(5))
        XCTAssertTrue(member.waitForExistence(timeout: 8), app.debugDescription)
        let actions = app.buttons["downloads-actions"].firstMatch
        actions.tap()
        let defaultMenu = app.buttons["downloads-default-label-menu"].firstMatch
        XCTAssertTrue(defaultMenu.waitForExistence(timeout: 5), app.debugDescription)
        defaultMenu.tap()
        app.buttons[source].firstMatch.tap()
        open.tap()
        let sourceGroup = app.buttons["downloads-label-custom-\(source)"].firstMatch
        selectDownloadGroup(sourceGroup, in: app)
        XCTAssertTrue(member.waitForExistence(timeout: 5))
        XCTAssertTrue(other.waitForNonExistence(timeout: 6), app.debugDescription)
        let tag = list.cells.containing(.staticText, identifier: "Crown Other Label").firstMatch
            .buttons["gallery-row-tag-character:ice crown"]
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        tag.tap()
        let pinned = app.buttons["downloads-pinned-label"].firstMatch
        XCTAssertTrue(pinned.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(pinned.label, source)
        let childActions = app.buttons.matching(identifier: "downloads-actions").allElementsBoundByIndex
            .first(where: \.isHittable)
        XCTAssertNotNil(childActions)
        childActions?.tap()
        app.buttons["管理下载标签"].firstMatch.tap()

        func rename(_ name: String) {
            let sourceRow = app.buttons["manage-download-label-\(source)"].firstMatch
            let manager = app.collectionViews.allElementsBoundByIndex.last(where: \.isHittable)
            for _ in 0..<12 where !sourceRow.isHittable { manager?.swipeUp(velocity: .slow) }
            XCTAssertTrue(sourceRow.isHittable, app.debugDescription)
            sourceRow.tap()
            let alert = app.alerts["重命名标签"].firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
            let field = alert.textFields.firstMatch
            field.tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: source.count) + name)
            alert.buttons["确定"].tap()
        }
        rename("Reserved Fixture Label")
        let error = app.staticTexts["download-label-management-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(error.label, "标签名称已存在")
        XCTAssertTrue(app.buttons["manage-download-label-\(source)"].exists)
        rename(updated)
        XCTAssertTrue(app.buttons["manage-download-label-\(updated)"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["manage-download-label-\(source)"].exists)
        app.buttons["download-label-manager-done"].tap()
        XCTAssertTrue(pinned.waitForExistence(timeout: 5))
        XCTAssertEqual(pinned.label, updated)
        XCTAssertTrue(member.waitForExistence(timeout: 5))
        XCTAssertTrue(other.waitForNonExistence(timeout: 6), app.debugDescription)
        app.buttons["workspace-back"].firstMatch.tap()
        let group = app.staticTexts["downloads-current-label"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertEqual(group.label, updated)
        XCTAssertTrue(member.waitForExistence(timeout: 5))
        XCTAssertTrue(other.waitForNonExistence(timeout: 6), app.debugDescription)
        actions.tap()
        XCTAssertTrue(defaultMenu.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(defaultMenu.label.contains(updated), defaultMenu.label)
        defaultMenu.tap()
        app.buttons["每次询问"].firstMatch.tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        let grid = app.scrollViews["downloads-active-grid"].firstMatch
        let wideMember = grid.staticTexts["Crown Other Label"].firstMatch
        XCTAssertTrue(wideMember.waitForExistence(timeout: 7), app.debugDescription)
        XCTAssertFalse(grid.staticTexts["Crown Match"].exists)
        XCTAssertEqual(app.staticTexts["downloads-current-label"].firstMatch.label, updated)
    }

    @MainActor func testDownloadLocalSearchKeepsLabelAndUsesExplicitApply() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let match = app.staticTexts["Crown Match"]
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Crown Other Label"].exists)
        app.buttons["downloads-label-open"].firstMatch.tap()
        app.buttons["downloads-label-default"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Crown Other Label"].waitForNonExistence(timeout: 5))
        let open = app.buttons["downloads-search-open"]
        let field = app.textFields["downloads-search-field"]
        let apply = app.buttons["downloads-search-apply"]
        let clear = app.buttons["downloads-search-clear-draft"]
        let committed = app.buttons["downloads-search-current"]

        open.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("ice cr")
        let tag = app.buttons["downloads-query-tag"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        tag.tap()
        XCTAssertEqual(field.value as? String, "ice  character:ice crown")
        XCTAssertFalse(committed.exists)
        clear.tap()
        field.tap()
        field.typeText("character:ICE crown  language:english")
        apply.tap()
        XCTAssertTrue(committed.waitForExistence(timeout: 5))
        XCTAssertTrue(match.isHittable)
        XCTAssertFalse(app.staticTexts["Crown Other Label"].exists)
        XCTAssertFalse(app.staticTexts["Crown Wrong Namespace"].exists)
        XCTAssertFalse(app.staticTexts["Crown Missing Language"].exists)

        open.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "character:ICE crown  language:english")
        clear.tap()
        field.tap()
        field.typeText("JoinedExact Title")
        apply.tap()
        let title = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["Joined", "Exact Title"])).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        XCTAssertFalse(match.exists)

        open.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        clear.tap()
        field.tap()
        field.typeText("joinedExact Title")
        apply.tap()
        XCTAssertTrue(app.staticTexts["无匹配下载"].waitForExistence(timeout: 6))

        open.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        clear.tap()
        field.tap()
        field.typeText("Crown Match")
        XCUIDevice.shared.orientation = .landscapeLeft
        let cancel = app.buttons["downloads-search-cancel"]
        let wideEditor = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in app.frame.width > 800 && cancel.isHittable }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [wideEditor], timeout: 8), .completed)
        XCTAssertEqual(field.value as? String, "Crown Match")
        cancel.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["无匹配下载"].waitForExistence(timeout: 6))
        XCTAssertEqual(committed.label, "joinedExact Title")
        XCTAssertFalse(match.exists)

        XCUIDevice.shared.orientation = .portrait
        let clearApplied = app.buttons["downloads-search-clear-applied"]
        let narrowList = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in app.frame.width < 500 && clearApplied.isHittable }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [narrowList], timeout: 8), .completed)
        clearApplied.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 6))
        XCTAssertFalse(committed.exists)
        XCTAssertFalse(app.staticTexts["Crown Other Label"].exists)
        XCTAssertTrue(app.staticTexts["Crown Wrong Namespace"].exists)
    }

    @MainActor func testDownloadBilingualTitleSearchSurvivesRelaunch() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        XCTAssertTrue(app.staticTexts["Crown Match"].waitForExistence(timeout: 8))
        app.terminate()
        // No fixture rows or files are rewritten on the second launch.
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH_REOPEN"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Crown Match"].waitForExistence(timeout: 8))
        app.buttons["downloads-search-open"].tap()
        let field = app.textFields["downloads-search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Exact Title")
        app.buttons["downloads-search-apply"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        let title = app.collectionViews.cells.staticTexts
            .matching(NSPredicate(format: "label IN %@", ["Joined", "Exact Title"])).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Crown Match"].exists)
        title.tap()
        XCTAssertTrue(app.buttons["reader-close"].waitForExistence(timeout: 8))
    }

    @MainActor func testNestedDownloadTagsPreserveSearchLabelAndReturn() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SEARCH"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_WORKSPACES"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let list = app.collectionViews["downloads-active-list"]
        let match = list.staticTexts["Crown Match"].firstMatch
        let other = list.staticTexts["Crown Other Label"].firstMatch
        let wrongNamespace = list.staticTexts["Crown Wrong Namespace"].firstMatch
        let missingLanguage = list.staticTexts["Crown Missing Language"].firstMatch
        let second = list.staticTexts["Crown Second Match"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        app.buttons["downloads-label-open"].firstMatch.tap()
        app.buttons["downloads-label-default"].firstMatch.tap()

        func actionable(_ id: String) -> XCUIElement {
            let results = app.buttons.matching(identifier: id)
            return results.allElementsBoundByIndex.first(where: \.isHittable) ?? results.firstMatch
        }
        func apply(_ query: String) {
            actionable("downloads-search-open").tap()
            let field = app.textFields["downloads-search-field"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(query)
            app.buttons["downloads-search-apply"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        }
        func chip(_ tag: String) -> XCUIElement {
            list.cells.containing(.staticText, identifier: "Crown Match").firstMatch
                .buttons["gallery-row-tag-" + tag]
        }

        apply("language:english")
        XCTAssertTrue(wrongNamespace.isHittable)
        XCTAssertFalse(other.exists)
        let bar = app.descendants(matching: .any)["workspace-floating-tabs"].firstMatch
        XCTAssertTrue(bar.isHittable)
        let barFrame = bar.frame
        let first = chip("character:ice crown")
        XCTAssertTrue(first.isHittable)
        first.tap()
        let pinned = app.buttons["downloads-pinned-label"]
        XCTAssertTrue(pinned.waitForExistence(timeout: 6))
        XCTAssertFalse(pinned.isEnabled)
        XCTAssertTrue(second.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.frame.intersects(second.frame))
        XCTAssertFalse(wrongNamespace.exists)
        XCTAssertFalse(missingLanguage.exists)
        XCTAssertFalse(other.exists)
        XCTAssertEqual(bar.frame.midY, barFrame.midY, accuracy: 1)
        XCTAssertEqual(bar.frame.minX, barFrame.minX, accuracy: 1)

        apply("Crown Match")
        XCTAssertFalse(second.exists)
        let secondTag = chip("language:english")
        XCTAssertTrue(secondTag.isHittable)
        secondTag.tap()
        let tags = app.staticTexts["workspace-tags"].firstMatch
        XCTAssertTrue(tags.waitForExistence(timeout: 5))
        XCTAssertTrue(tags.label.contains("language:english"))
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        XCTAssertTrue(app.frame.intersects(match.frame))
        XCTAssertFalse(second.exists)
        XCTAssertTrue(pinned.exists)
        XCTAssertEqual(bar.frame.midY, barFrame.midY, accuracy: 1)

        actionable("downloads-actions").tap()
        let clear = app.buttons["清空当前已完成"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        let confirmation = app.staticTexts["删除 1 个已完成的下载？"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        let cancel = app.buttons["取消"].firstMatch
        if cancel.isHittable {
            cancel.tap()
        } else {
            // The anchored confirmation can omit its Cancel button.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.85)).tap()
        }
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertTrue(match.exists)

        let back = app.buttons["workspace-back"].firstMatch
        back.tap()
        let current = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                       "downloads-search-current", "Crown Match")).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        XCTAssertTrue(current.isHittable)
        XCTAssertFalse(second.exists)
        back.tap()
        XCTAssertTrue(wrongNamespace.waitForExistence(timeout: 6))
        XCTAssertTrue(second.exists)
        XCTAssertFalse(other.exists)
        XCTAssertFalse(back.exists)
        XCTAssertEqual(actionable("downloads-search-current").label, "language:english")
        XCTAssertEqual(bar.frame.minX, barFrame.minX, accuracy: 1)
    }

    @MainActor private func tab(_ name: String, in app: XCUIApplication) {
        // Both the floating tab bar and the expanded sidebar are actual production controls.
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8), name)
        button.tap()
    }

    @MainActor private func header(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "favorites-page-header").firstMatch
    }

    @MainActor private func openSynthetic(_ app: XCUIApplication) {
        let item = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        item.tap()
    }

    @MainActor private func back(_ app: XCUIApplication) {
        let custom = app.buttons["gallery-detail-back"]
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

    @MainActor private func expectSelection(_ selected: Bool, heart: XCUIElement) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "selected == %@", NSNumber(value: selected)), object: heart
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 4), .completed)
    }

    @MainActor private func checkFlow(cloud: String) {
        let app = launch(cloud: cloud)
        tab("收藏", in: app)
        let header = header(app)
        XCTAssertTrue(header.waitForExistence(timeout: 8))
        let emptyY = header.frame.minY
        tab("首页", in: app)
        openSynthetic(app)
        let heart = app.buttons["gallery-detail-favorite"]
        XCTAssertTrue(heart.waitForExistence(timeout: 8))
        expectSelection(false, heart: heart)
        heart.tap()
        expectSelection(true, heart: heart)
        back(app)
        tab("收藏", in: app)
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(header.frame.minY, emptyY, accuracy: 2)
        if cloud == "one" {
            XCTAssertTrue(app.staticTexts["Synthetic Cloud Gallery"].firstMatch.exists)
        }
        // Home remains mounted with another instance of "Synthetic Gallery".
        // Tap the local favorite's actual row, not the first title in the app.
        let localRow = app.descendants(matching: .any)
            .matching(identifier: "local-favorite-gallery-900010000001").firstMatch
        let localTitle = localRow.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(localTitle.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(localTitle.isHittable, app.debugDescription)
        XCTAssertTrue(localRow.images["gallery-row-favorite-membership"].firstMatch.waitForExistence(timeout: 5))
        localTitle.tap()
        XCTAssertTrue(heart.waitForExistence(timeout: 8), app.debugDescription)
        expectSelection(true, heart: heart)
        heart.tap()
        expectSelection(false, heart: heart)
        back(app)
        XCTAssertTrue(localRow.waitForNonExistence(timeout: 5))
        XCTAssertEqual(header.frame.minY, emptyY, accuracy: 2)
        tab("历史", in: app)
        XCTAssertTrue(app.staticTexts["阅读历史"].waitForExistence(timeout: 6))
        tab("下载", in: app)
        XCTAssertTrue(app.staticTexts["下载"].firstMatch.waitForExistence(timeout: 6))
        tab("收藏", in: app)
        XCTAssertEqual(header.frame.minY, emptyY, accuracy: 2)
    }

    @MainActor func testDownloadResetRefreshesHomeAndKeepsDownloadedReaderAndHistory() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_SAVED_READER_PAGE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PROGRESS_RESET"] = "1"
        app.launch()

        let resume = app.buttons["home-continue-reading"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        let oldPage = app.staticTexts["2 / 3 页 · 66%"].firstMatch
        XCTAssertTrue(oldPage.exists, app.debugDescription)

        func showResetConfirmation() {
            let actions = app.buttons["downloads-actions"].firstMatch
            XCTAssertTrue(actions.waitForExistence(timeout: 6))
            actions.tap()
            app.buttons["重置全部阅读进度"].firstMatch.tap()
            XCTAssertTrue(app.buttons["重置"].firstMatch.waitForExistence(timeout: 5))
        }
        tab("下载", in: app)
        showResetConfirmation()
        let cancel = app.buttons["取消"].firstMatch
        if cancel.isHittable { cancel.tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.2)).tap() }
        XCTAssertTrue(app.buttons["重置"].firstMatch.waitForNonExistence(timeout: 5))
        tab("首页", in: app)
        XCTAssertTrue(oldPage.exists)

        tab("下载", in: app)
        showResetConfirmation()
        app.buttons["重置"].firstMatch.tap()
        tab("首页", in: app)
        XCTAssertTrue(resume.exists, "Resetting downloaded pages must keep the recent gallery.")
        XCTAssertTrue(oldPage.waitForNonExistence(timeout: 6))
        tab("历史", in: app)
        XCTAssertTrue(app.collectionViews["history-compact-list"].firstMatch.staticTexts["Progress reset fixture"]
            .firstMatch.waitForExistence(timeout: 6))

        tab("下载", in: app)
        app.buttons["downloads-search-open"].firstMatch.tap()
        let query = app.textFields["downloads-search-field"].firstMatch
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.tap()
        query.typeText("Progress reset fixture")
        app.buttons["downloads-search-apply"].firstMatch.tap()
        let downloaded = app.collectionViews["downloads-active-list"].firstMatch.staticTexts["Progress reset fixture"].firstMatch
        XCTAssertTrue(downloaded.waitForExistence(timeout: 8), app.debugDescription)
        downloaded.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let current = app.staticTexts["reader-seek-current-page"].firstMatch
        if !current.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap() }
        XCTAssertTrue(current.waitForExistence(timeout: 6))
        XCTAssertEqual(current.label, "1")
        XCTAssertEqual(app.staticTexts["reader-seek-last-page"].firstMatch.label, "3")
        // The first offline fixture page is red. Check pixels well outside
        // the number and HUD, so a black placeholder cannot pass as a read.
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

        // A passive open and close must not recreate the reset resume key.
        app.buttons["reader-close"].tap()
        XCTAssertTrue(app.buttons["reader-close"].waitForNonExistence(timeout: 6))
        tab("首页", in: app)
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertFalse(resume.label.contains("1 / 3 页"))
        XCTAssertFalse(resume.staticTexts["1 / 3 页 · 33%"].exists)
    }

    @MainActor private func checkMountedImport(nativePicker: Bool, clearResume: Bool = false, verifyPersistence: Bool = false) {
        let importID = UUID().uuidString
        let fileBase = "offline-regression-" + importID
        XCUIDevice.shared.orientation = .portrait
        let app = launch(cloud: "empty", importID: importID, nativePicker: nativePicker, reimportResume: clearResume)
        XCTAssertTrue(app.staticTexts["Apple resume fixture"].firstMatch.waitForExistence(timeout: 8))
        tab("收藏", in: app)
        XCTAssertTrue(header(app).waitForExistence(timeout: 8))
        tab("历史", in: app)
        XCTAssertTrue(app.staticTexts["Apple resume fixture"].firstMatch.waitForExistence(timeout: 8))
        if clearResume {
            app.buttons["清空"].firstMatch.tap()
            let sheet = app.sheets.firstMatch
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            sheet.buttons["清空"].tap()
            XCTAssertTrue(app.staticTexts["无阅读记录"].firstMatch.waitForExistence(timeout: 6))
            tab("首页", in: app)
            XCTAssertTrue(app.buttons["home-continue-reading"].firstMatch.waitForNonExistence(timeout: 6))
        }
        func openImportSettings() -> XCUIElement {
            tab("我的", in: app)
            let entry = app.buttons["settings-favorites-entry"].firstMatch
            for _ in 0..<3 where !entry.isHittable { app.swipeUp() }
            XCTAssertTrue(entry.isHittable)
            entry.tap()
            let button = app.buttons["settings-android-library-import"].firstMatch
            if !button.waitForExistence(timeout: 8) { attachHierarchy(app, note: "Missing import control") }
            XCTAssertTrue(button.isHittable)
            return button
        }

        func selectFile(using button: XCUIElement) {
            button.tap()
            guard nativePicker else { return }
            let searchField = app.searchFields.firstMatch
            XCTAssertTrue(searchField.waitForExistence(timeout: 6))
            searchField.tap()
            if (searchField.value as? String) != importID {
                searchField.typeText(importID)
            }
            let file = app.cells.matching(NSPredicate(format: "identifier CONTAINS %@ OR label CONTAINS %@",
                                                     fileBase, fileBase)).firstMatch
            XCTAssertTrue(file.waitForExistence(timeout: 8), app.debugDescription)
            file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        }

        func leaveImportSettings() {
            let labeledBack = app.buttons["返回"].firstMatch
            let duoSystemBack = app.buttons["BackButton"].firstMatch
            let nativeBack = app.navigationBars.buttons.firstMatch
            if labeledBack.isHittable {
                labeledBack.tap()
            } else if duoSystemBack.isHittable {
                duoSystemBack.tap()
            } else if nativeBack.isHittable {
                nativeBack.tap()
            } else {
                attachHierarchy(app, note: "Missing settings Back after import")
                XCTFail("Missing settings Back after import")
            }
        }

        let importButton = openImportSettings()
        selectFile(using: importButton)
        let preview = app.staticTexts["导入预览"]
        if !preview.waitForExistence(timeout: 8) { attachHierarchy(app, note: "The import selection did not open preview") }
        XCTAssertTrue(preview.exists)
        if clearResume {
            app.navigationBars["导入安卓资料"].buttons["取消"].tap()
            XCTAssertTrue(preview.waitForNonExistence(timeout: 6))
            XCTAssertFalse(app.alerts["导入完成"].exists)
            if verifyPersistence {
                leaveImportSettings()
                tab("历史", in: app)
                XCTAssertTrue(app.staticTexts["无阅读记录"].firstMatch.waitForExistence(timeout: 6),
                              "Cancelling preview must not commit imported rows.")
                selectFile(using: openImportSettings())
            } else {
                selectFile(using: importButton)
            }
            XCTAssertTrue(preview.waitForExistence(timeout: 6))
        }
        app.buttons["导入"].tap()
        let success = app.alerts["导入完成"]
        if !success.waitForExistence(timeout: 8) { attachHierarchy(app, note: "Import failed") }
        XCTAssertTrue(success.exists)
        success.buttons["好"].tap()
        leaveImportSettings()
        tab("收藏", in: app)
        let importedFavorite = app.staticTexts["Imported favorite fixture"].firstMatch
        XCTAssertTrue(importedFavorite.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@ AND selected == true", "收藏")).firstMatch.exists)
        tab("历史", in: app)
        let historyList = app.collectionViews["history-compact-list"].firstMatch
        let importedRead = historyList.staticTexts["Imported reading 54"].firstMatch
        if !clearResume {
            // Existing more-recent fixture rows can put the imported records
            // below the initial viewport. Find the actual imported entry.
            app.buttons["history-search-toggle"].firstMatch.tap()
            let search = app.textFields["history-search-field"].firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.typeText("Imported reading 54")
        }
        XCTAssertTrue(importedRead.waitForExistence(timeout: 8), app.debugDescription)
        if !clearResume { app.buttons["取消"].firstMatch.tap() }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@ AND selected == true", "历史")).firstMatch.exists)
        if clearResume {
            XCTAssertTrue(app.staticTexts["Reimported previous reading"].firstMatch.exists)
        }
        tab("首页", in: app)
        if clearResume {
            XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["home-continue-reading"].firstMatch.exists)
        } else {
            XCTAssertTrue(app.staticTexts["Apple resume fixture"].firstMatch.waitForExistence(timeout: 8))
        }

        if verifyPersistence {
            app.terminate()
            // Leave the selected export on disk; do not reseed or clear the
            // app database on the next launch.
            app.launchEnvironment.removeValue(forKey: "EH_FIXTURE_IMPORT")
            app.launchEnvironment.removeValue(forKey: "EH_FIXTURE_REIMPORT_CLEARED_RESUME")
            app.launch()
            XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["home-continue-reading"].firstMatch.exists)
            tab("收藏", in: app)
            XCTAssertTrue(importedFavorite.waitForExistence(timeout: 8))
            tab("历史", in: app)
            XCTAssertTrue(importedRead.waitForExistence(timeout: 8))
            selectFile(using: openImportSettings())
            XCTAssertTrue(preview.waitForExistence(timeout: 8))
            let confirm = app.navigationBars["导入安卓资料"].buttons["导入"]
            XCTAssertTrue(confirm.exists)
            XCTAssertFalse(confirm.isEnabled, "Importing the same export twice must not add duplicates.")
            app.navigationBars["导入安卓资料"].buttons["取消"].tap()
            XCTAssertTrue(preview.waitForNonExistence(timeout: 6))
        }
    }

    @MainActor func testImportRefreshesMountedTabsAndKeepsHomeResume() {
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

        let ranking = launch(cloud: "empty", launchPage: 2)
        XCTAssertTrue(ranking.staticTexts["Synthetic ranking launch"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(ranking.buttons["全部时间"].firstMatch.exists)
    }

    @MainActor func testApplyKeywordlessMinimumRatingAndReplaceIt() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_SEARCH"] = "1"
        app.launch()

        func openOptions() {
            let fields = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "搜索标签或标题"))
                .allElementsBoundByIndex.filter(\.isHittable)
            // On blank filtered results the visible field leaves room for its
            // Clear affordance; the retained origin can still appear in AX.
            let field = fields.min(by: { $0.frame.width < $1.frame.width })
            XCTAssertNotNil(field)
            field?.tap()
            openFocusedAdvanced()
            XCTAssertTrue(app.navigationBars["搜索选项"].waitForExistence(timeout: 5))
        }
        func openFocusedAdvanced() {
            let candidates = app.buttons.matching(identifier: "gallery-advanced-focus-entry")
            XCTAssertTrue(candidates.firstMatch.waitForExistence(timeout: 5))
            for _ in 0..<3 where !candidates.allElementsBoundByIndex.contains(where: \.isHittable) {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.58, dy: 0.52))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.58, dy: 0.26))
                start.press(forDuration: 0.07, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
            }
            let visible = candidates.allElementsBoundByIndex.first(where: \.isHittable)
            XCTAssertNotNil(visible)
            visible?.tap()
        }
        func chooseRating(_ current: Int, _ next: Int) {
            let currentRating = app.advancedRating(current)
            if !currentRating.isHittable { app.swipeUp() }
            XCTAssertTrue(currentRating.waitForExistence(timeout: 5))
            currentRating.tap()
            app.advancedRating(next).tap()
        }
        func apply() {
            let apply = app.buttons["应用"].firstMatch
            if apply.exists { apply.tap() } else { app.buttons["完成"].firstMatch.tap() }
        }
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
        app.navigationBars["搜索选项"].buttons["取消"].tap()
        XCTAssertFalse(app.navigationBars["搜索选项"].exists)
        // The advanced form returns to search focus; leave the search panel
        // separately without submitting another query.
        if !four.isHittable {
            let exit = app.buttons.matching(NSPredicate(format: "label == %@", "退出搜索编辑")).firstMatch
            if exit.isHittable { exit.tap() }
            else if app.buttons["取消"].firstMatch.isHittable { app.buttons["取消"].firstMatch.tap() }
        }
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: four)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
        XCTAssertFalse(five.exists)

        openOptions()
        chooseRating(4, 5)
        apply()
        XCTAssertTrue(five.waitForExistence(timeout: 8))
        XCTAssertFalse(four.exists)
        XCTAssertFalse(app.staticTexts["Synthetic rating 4 cursor page"].exists)
        XCTAssertTrue(app.staticTexts["Synthetic rating 5 numbered page"].waitForExistence(timeout: 8))
        app.buttons["清除搜索"].firstMatch.tap()
        let home = app.staticTexts["Synthetic Gallery"].firstMatch
        let homeVisible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: home)
        XCTAssertEqual(XCTWaiter.wait(for: [homeVisible], timeout: 5), .completed)
        XCTAssertFalse(five.exists)
    }

    @MainActor func testClearFiltersKeepsTypedQuery() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_SEARCH"] = "1"
        app.launch()
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "搜索标签或标题")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("offline-filter-reset")
        let advanced = app.buttons["gallery-advanced-focus-entry"].firstMatch
        XCTAssertTrue(advanced.waitForExistence(timeout: 5))
        advanced.tap()
        app.switches["advanced-search-enable"].firstMatch.tap()
        app.buttons["应用"].firstMatch.tap()

        let relax = app.buttons["清除筛选条件"].firstMatch
        XCTAssertTrue(relax.waitForExistence(timeout: 8))
        relax.tap()
        XCTAssertTrue(app.staticTexts["Synthetic same query after clearing filters"].waitForExistence(timeout: 8))
    }

    @MainActor func testHomeAndPopularUseSubmittedSearchQuery() {
        let app = launch(cloud: "empty")
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))

        func submit(_ query: String) {
            // The wide shell keeps Home's submitted search mounted when a
            // sidebar destination is selected. Target the current empty input,
            // not Home's retained field that still holds the prior query.
            let placeholder = "搜索标签或标题"
            let emptyInput = NSPredicate(format: "placeholderValue == %@ AND (value == %@ OR value == %@ OR value == nil)", placeholder, placeholder, "")
            let field = app.textFields.matching(emptyInput).firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertTrue(field.isHittable)
            field.tap()
            field.typeText(query + "\n")
        }

        submit("offlinehome")
        XCTAssertTrue(app.staticTexts["Synthetic home search result"].firstMatch.waitForExistence(timeout: 8))

        let popular = app.buttons["热门"].firstMatch
        XCTAssertTrue(popular.waitForExistence(timeout: 5))
        popular.tap()
        XCTAssertTrue(app.staticTexts["Synthetic popular launch"].firstMatch.waitForExistence(timeout: 8))
        submit("offlinepopular")
        XCTAssertTrue(app.staticTexts["Synthetic popular search result"].firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor func testHistoryDetailTagShowsScopedResultAndReturnsToHistory() {
        let app = launch(cloud: "empty", launchPage: 5, historyTag: true)
        let historyItem = app.staticTexts["Synthetic tag history item"].firstMatch
        let tag = app.buttons["route fixture"].firstMatch
        let result = app.staticTexts["Synthetic history tag result"].firstMatch

        XCTAssertTrue(historyItem.waitForExistence(timeout: 8))
        historyItem.tap()
        XCTAssertTrue(tag.waitForExistence(timeout: 8))
        tag.tap()
        // The matching record is in local history, not a remote lookup.
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["阅读历史"].firstMatch.isHittable)
        let workspaceBack = app.buttons["workspace-back"].firstMatch
        XCTAssertTrue(workspaceBack.waitForExistence(timeout: 8))
        workspaceBack.tap()
        XCTAssertTrue(tag.waitForExistence(timeout: 8))
        back(app)
        XCTAssertTrue(historyItem.waitForExistence(timeout: 8))
    }

    @MainActor func testHistoryTagKeepsTheTappedGalleryAfterDetailCacheEviction() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = "empty"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launchEnvironment["EH_FIXTURE_HISTORY_TAG"] = "1"
        app.launchEnvironment["EH_FIXTURE_EVICT_TAG_DETAIL"] = "1"
        app.launch()

        let history = app.collectionViews["history-compact-list"].firstMatch
        let item = history.staticTexts["Synthetic tag history item"].firstMatch
        let outside = history.staticTexts["Outside scope fixture"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        XCTAssertTrue(outside.exists)
        app.buttons["history-search-toggle"].firstMatch.tap()
        let search = app.textFields["history-search-field"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Synthetic")
        XCTAssertTrue(outside.waitForNonExistence(timeout: 5))
        item.tap()
        let detailTag = app.buttons["route fixture"].firstMatch
        XCTAssertTrue(detailTag.waitForExistence(timeout: 8))
        detailTag.tap()

        let back = app.buttons["workspace-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        let matches = app.collectionViews.matching(identifier: "history-compact-list").allElementsBoundByIndex
        guard let scope = matches.last else { return XCTFail("Missing filtered history list") }
        let other = scope.staticTexts["Synthetic history tag result"].firstMatch
        let tapped = scope.staticTexts["Synthetic tag history item"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 8))
        XCTAssertTrue(tapped.waitForExistence(timeout: 5))
        XCTAssertFalse(scope.staticTexts["Outside scope fixture"].firstMatch.exists)

        // A committed write re-emits the live list while detail is still evicted.
        other.press(forDuration: 0.8)
        let remove = app.buttons["删除"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertTrue(other.waitForNonExistence(timeout: 5))
        XCTAssertTrue(tapped.exists)
        back.tap()
        XCTAssertTrue(detailTag.waitForExistence(timeout: 8))
        self.back(app)
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        XCTAssertFalse(outside.exists)
    }

    @MainActor func testClearingHistorySearchOnlyRemovesConfirmedMatches() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_HISTORY_SEARCH"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launchArguments = ["-show_jpn_title", "NO"]
        app.launch()

        let willow = app.staticTexts["History search willow"].firstMatch
        let pine = app.staticTexts["History search pine"].firstMatch
        let toggle = app.buttons["history-search-toggle"].firstMatch
        let field = app.textFields["history-search-field"].firstMatch
        XCTAssertTrue(willow.waitForExistence(timeout: 8))
        XCTAssertTrue(pine.exists)

        toggle.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("CEDAR\n")
        XCTAssertTrue(pine.waitForNonExistence(timeout: 5))
        let dialog = openClearHistoryDialog(in: app)
        let cancel = dialog.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
        if cancel.exists, cancel.isHittable {
            cancel.tap()
        } else {
            // Popover-style confirmation uses an outside-tap dismiss region
            // instead of rendering the system's cancel-role action.
            let dismiss = app.otherElements["PopoverDismissRegion"].firstMatch
            XCTAssertTrue(dismiss.exists)
            let frame = dismiss.frame
            let gap = dialog.frame.minY - frame.minY
            XCTAssertGreaterThan(gap, 60)
            dismiss.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: gap / (2 * frame.height))).tap()
        }
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(willow.exists, "Cancelling must preserve the matched history.")
        XCTAssertEqual(field.value as? String, "CEDAR")

        confirmClearHistory(in: app)
        XCTAssertTrue(willow.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["无匹配记录"].firstMatch.waitForExistence(timeout: 6))
        toggle.tap()
        XCTAssertTrue(pine.waitForExistence(timeout: 8), "Clearing a search must not erase unrelated history.")
        XCTAssertFalse(willow.exists)
    }

    @MainActor func testClearingNestedHistoryKeepsParentAndOutsideScope() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = "empty"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launchEnvironment["EH_FIXTURE_HISTORY_TAG"] = "1"
        app.launchEnvironment["EH_FIXTURE_EVICT_TAG_DETAIL"] = "1"
        app.launch()
        let history = app.collectionViews["history-compact-list"].firstMatch
        let item = history.staticTexts["Synthetic tag history item"].firstMatch
        let outside = history.staticTexts["Outside scope fixture"].firstMatch
        let parentSearch = app.buttons["history-search-toggle"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        XCTAssertTrue(outside.exists)

        parentSearch.tap()
        let field = app.textFields["history-search-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Synthetic\n")
        XCTAssertTrue(outside.waitForNonExistence(timeout: 5))
        item.tap()
        let detailTag = app.buttons["route fixture"].firstMatch
        XCTAssertTrue(detailTag.waitForExistence(timeout: 8))
        detailTag.tap()

        let workspaceBack = app.buttons["workspace-back"].firstMatch
        XCTAssertTrue(workspaceBack.waitForExistence(timeout: 8))
        let other = app.staticTexts["Synthetic history tag result"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 8))
        app.buttons["history-workspace-search-toggle"].firstMatch.tap()
        let childField = app.textFields.matching(identifier: "history-search-field").allElementsBoundByIndex
            .last(where: { $0.isHittable })
        guard let childField else { return XCTFail("Missing active child search field") }
        childField.typeText("result\n")
        XCTAssertTrue(other.isHittable)
        confirmClearHistory(in: app)
        XCTAssertTrue(other.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["无匹配记录"].firstMatch.waitForExistence(timeout: 6))

        workspaceBack.tap()
        XCTAssertTrue(detailTag.waitForExistence(timeout: 8))
        back(app)
        XCTAssertTrue(item.waitForExistence(timeout: 8), "Child cleanup must preserve other parent rows.")
        XCTAssertEqual(field.value as? String, "Synthetic")
        XCTAssertFalse(outside.exists, "Parent search must still apply after return.")
        parentSearch.tap()
        XCTAssertTrue(outside.waitForExistence(timeout: 8), "Rows outside the inherited query must remain.")
        XCTAssertFalse(history.staticTexts["Synthetic history tag result"].firstMatch.exists)
    }

    @MainActor private func openClearHistoryDialog(in app: XCUIApplication) -> XCUIElement {
        let titles = ["清空", "清空筛选结果"]
        let controls = app.buttons.matching(NSPredicate(format: "label IN %@", titles))
        XCTAssertTrue(controls.firstMatch.waitForExistence(timeout: 6))
        guard let trigger = controls.allElementsBoundByIndex.last(where: { $0.isHittable }) else {
            XCTFail("Cannot reach the history clear action.")
            return app.sheets.firstMatch
        }
        trigger.tap()
        let dialog = app.sheets.firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        return dialog
    }

    @MainActor private func confirmClearHistory(in app: XCUIApplication) {
        let dialog = openClearHistoryDialog(in: app)
        let confirm = dialog.buttons.matching(NSPredicate(format: "label IN %@", ["清空", "清空筛选结果"])).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
    }

    @MainActor private func chooseCategory(_ slot: Int, in app: XCUIApplication) {
        let button = app.buttons["favorites-category-open"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        let target = app.buttons["favorites-slot-\(slot)"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 6))
        target.tap()
    }

    @MainActor func testFavoritesDrawerReselectKeepsSearchAndChangingCategoryClearsIt() {
        checkFavoritesDrawerSearch()
    }

    @MainActor func testWideFavoritesDrawerReselectKeepsSearchAndChangingCategoryClearsIt() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        checkFavoritesDrawerSearch()
    }

    @MainActor private func checkFavoritesDrawerSearch() {
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        let initial = app.staticTexts["Workspace local favorite"].firstMatch
        XCTAssertTrue(initial.waitForExistence(timeout: 8))
        let open = app.buttons["favorites-category-open"].firstMatch
        let close = app.buttons["favorites-category-close"].firstMatch
        XCTAssertFalse(app.buttons["favorites-slot-0"].exists)
        let search = app.buttons["favorites-search-open"].firstMatch
        let field = app.textFields["favorites-search-field"].firstMatch
        let cancel = app.buttons["favorites-search-cancel"].firstMatch
        let applied = app.buttons["favorites-applied-query"].firstMatch
        search.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("fixture-draft-only")
        XCTAssertTrue(initial.exists, "Typing a draft must not filter the active collection.")
        XCTAssertFalse(applied.exists)
        cancel.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(initial.exists)

        search.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "")
        field.typeText("fixture-no-match")
        app.buttons["favorites-search-apply"].firstMatch.tap()
        XCTAssertTrue(applied.waitForExistence(timeout: 5))
        let appliedQuery = applied.value as? String
        XCTAssertEqual(appliedQuery, "fixture-no-match")
        XCTAssertTrue(initial.waitForNonExistence(timeout: 5))

        applied.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, appliedQuery)
        field.typeText(" changed")
        cancel.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(applied.value as? String, appliedQuery)
        open.tap()
        let all = app.buttons["favorites-slot--1"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(all.isSelected)
        all.tap()
        XCTAssertTrue(close.isHittable, "Selecting the same category should leave the drawer open.")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertEqual(applied.value as? String, appliedQuery)
        chooseCategory(0, in: app)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertFalse(applied.exists)
        XCTAssertTrue(app.staticTexts["Workspace cloud origin"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(initial.exists)
    }

    @MainActor func testFavoriteChildSearchKeepsCategoryTagAndParentList() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(0, in: app)
        let parent = app.staticTexts["Workspace cloud origin"].firstMatch
        XCTAssertTrue(parent.waitForExistence(timeout: 8))
        app.buttons["fixture first"].firstMatch.tap()
        let child = app.staticTexts["Workspace cloud first layer"].firstMatch
        XCTAssertTrue(child.waitForExistence(timeout: 8))
        let search = app.buttons["favorites-workspace-search-open"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(search.isHittable, app.debugDescription)
        search.tap()
        let field = app.textFields["favorites-search-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), app.debugDescription)
        field.typeText("fixture-child-query")
        XCTAssertTrue(child.exists)
        let match = app.staticTexts["Workspace child search match"].firstMatch
        XCTAssertFalse(match.exists)
        app.buttons["favorites-search-apply"].firstMatch.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Incorrect favorites request"].exists)
        XCTAssertFalse(app.staticTexts["Unexpected global workspace request"].exists)
        XCTAssertEqual(app.buttons["favorites-applied-query"].firstMatch.value as? String, "fixture-child-query")
        app.buttons["workspace-back"].firstMatch.tap()
        XCTAssertTrue(parent.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["favorites-applied-query"].firstMatch.exists)
    }

    @MainActor func testCloudTagWorkspacesKeepScopeAndDoNotMoveTabBar() {
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(0, in: app)
        let source = app.staticTexts["Workspace cloud origin"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        let firstTag = app.buttons["fixture first"].firstMatch
        XCTAssertTrue(firstTag.waitForExistence(timeout: 8))
        let tabBar = app.descendants(matching: .any).matching(identifier: "workspace-floating-tabs").firstMatch
        let compact = tabBar.exists
        let originalFrame = compact ? tabBar.frame : .zero
        firstTag.tap()
        let layer1 = app.staticTexts["Workspace cloud first layer"].firstMatch
        XCTAssertTrue(layer1.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["favorites-slot-0"].firstMatch.isHittable, "The workspace keeps the native Favorites category controls.")
        XCTAssertFalse(app.staticTexts["Unexpected global workspace request"].exists)
        if compact {
            XCTAssertTrue(tabBar.exists)
            XCTAssertEqual(tabBar.frame.minX, originalFrame.minX, accuracy: 1)
            XCTAssertEqual(tabBar.frame.midY, originalFrame.midY, accuracy: 1)
        }
        // The root is still mounted under this workspace. Its same-named
        // chip can be reported hittable even at a different on-screen point.
        let firstLayerCard = app.cells.containing(.staticText, identifier: "Workspace cloud first layer").firstMatch
        let layer2Tag = firstLayerCard.buttons["fixture second"].firstMatch
        XCTAssertTrue(layer2Tag.waitForExistence(timeout: 8))
        layer2Tag.tap()
        let layer2 = app.staticTexts["Workspace narrowed both tags"].firstMatch
        XCTAssertTrue(layer2.waitForExistence(timeout: 8), app.debugDescription)
        if compact {
            tab("历史", in: app)
            XCTAssertTrue(app.staticTexts["阅读历史"].firstMatch.waitForExistence(timeout: 8))
            tab("收藏", in: app)
            XCTAssertTrue(layer2.waitForExistence(timeout: 8))
        }
        let workspaceBackButtons = app.buttons.matching(identifier: "workspace-back")
        let workspaceBack = workspaceBackButtons.firstMatch
        XCTAssertTrue(workspaceBack.waitForExistence(timeout: 8))
        XCTAssertEqual(workspaceBackButtons.count, 1, "A suspended workspace must not advertise Back in accessibility.")
        XCTAssertTrue(workspaceBack.isHittable)
        let depth = app.staticTexts["workspace-depth"].firstMatch
        XCTAssertEqual(depth.label, "工作区第 3 层")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.018, dy: 0.51))
        let short = app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.51))
        let long = app.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.51))
        start.press(forDuration: 0.05, thenDragTo: short, withVelocity: .slow, thenHoldForDuration: 0.35)
        XCTAssertEqual(depth.label, "工作区第 3 层", "An incomplete edge swipe must retain the top workspace.")
        start.press(forDuration: 0.05, thenDragTo: long, withVelocity: .fast, thenHoldForDuration: 0)
        let parentDepth = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "工作区第 2 层"), object: depth)
        XCTAssertEqual(XCTWaiter.wait(for: [parentDepth], timeout: 8), .completed,
                       "Edge Back must pop exactly one workspace.")
        XCTAssertTrue(layer1.waitForExistence(timeout: 8))
        let cursor = app.staticTexts["Workspace retained cursor"].firstMatch
        if !cursor.exists { app.swipeUp() }
        XCTAssertTrue(cursor.waitForExistence(timeout: 8))
        XCTAssertEqual(workspaceBackButtons.count, 1)
        workspaceBack.tap()
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        XCTAssertFalse(workspaceBack.exists)
        let opening = app.buttons["favorites-category-open"].firstMatch
        opening.tap()
        let slot = app.buttons["favorites-slot-0"].firstMatch
        XCTAssertTrue(slot.waitForExistence(timeout: 6))
        XCTAssertTrue(slot.isSelected)
        app.buttons["favorites-category-close"].firstMatch.tap()
    }

    @MainActor func testCloudFavoriteSelectionUsesItsActionsInsteadOfTabSwitching() {
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(0, in: app)
        let item = app.staticTexts["Workspace cloud origin"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        let tabBar = app.descendants(matching: .any).matching(identifier: "workspace-floating-tabs").firstMatch
        guard tabBar.exists else { return }
        let actions = app.buttons["cloud-favorite-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 8))
        actions.tap()
        let select = app.buttons["批量操作"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 8))
        select.tap()
        let done = app.buttons["favorites-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["favorites-category-open"].firstMatch.isEnabled)
        XCTAssertTrue(tabBar.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["全选"].firstMatch.isHittable)
        done.tap()
        XCTAssertTrue(tabBar.waitForExistence(timeout: 8))
    }

    @MainActor func testCloudFavoriteBatchSelectionSuppressesSingleRowGestures() {
        continueAfterFailure = false
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(0, in: app)
        let item = app.staticTexts["Workspace cloud origin"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        let point = item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // Positive control: the same press target exposes row actions in browse mode.
        point.press(forDuration: 0.8)
        let copy = app.buttons["复制链接"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.13)).tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5))

        let actions = app.buttons["cloud-favorite-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 8))
        actions.tap()
        let select = app.buttons["批量操作"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 8))
        select.tap()
        let done = app.buttons["favorites-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8))

        point.press(forDuration: 0.8)
        XCTAssertFalse(copy.isHittable, "Batch selection must not expose the row context menu.")
        XCTAssertTrue(done.isHittable, "A batch row long press must not present an overlay.")

        func swipeRow() {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0))
            let y = item.frame.midY - app.frame.minY
            start.withOffset(CGVector(dx: 0, dy: y)).press(
                forDuration: 0.05, thenDragTo: end.withOffset(CGVector(dx: 0, dy: y)),
                withVelocity: .fast, thenHoldForDuration: 0
            )
        }
        let download = app.buttons["gallery-row-swipe-download"].firstMatch
        swipeRow()
        XCTAssertFalse(download.isHittable, "Batch mode must not expose a single-gallery download.")
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        swipeRow()
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertTrue(download.isHittable, "The same swipe shows row actions after leaving batch mode.")
    }

    @MainActor func testFavoriteDrawerRestoresAfterLastDeselectAndPullKeepsScope() {
        continueAfterFailure = false
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(0, in: app)
        let item = app.staticTexts["Workspace cloud origin"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        let open = app.buttons["favorites-category-open"].firstMatch
        let close = app.buttons["favorites-category-close"].firstMatch
        app.buttons["cloud-favorite-actions"].firstMatch.tap()
        app.buttons["批量操作"].firstMatch.tap()
        let done = app.buttons["favorites-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertFalse(open.isEnabled)
        item.tap()
        let top = item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 155)),
                  withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(done.isHittable)
        XCTAssertTrue(item.isHittable)
        item.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        open.tap()
        let slot = app.buttons["favorites-slot-0"].firstMatch
        XCTAssertTrue(slot.waitForExistence(timeout: 5))
        XCTAssertTrue(slot.isSelected)
        slot.tap()
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(item.isHittable)
    }

    @MainActor func testLocalFavoriteSelectionReplacesFloatingNavigation() {
        let app = launch(cloud: "empty", launchPage: 3, workspaces: true)
        chooseCategory(-2, in: app)
        XCTAssertTrue(app.staticTexts["Workspace local favorite"].firstMatch.waitForExistence(timeout: 8))
        let tabBar = app.descendants(matching: .any).matching(identifier: "workspace-floating-tabs").firstMatch
        guard tabBar.exists else { return }
        let actions = app.buttons["local-favorite-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 8))
        actions.tap()
        let select = app.buttons["批量操作"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 8))
        select.tap()
        let done = app.buttons["favorites-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["favorites-category-open"].firstMatch.isEnabled)
        XCTAssertTrue(tabBar.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["全选"].firstMatch.isHittable)
        done.tap()
        XCTAssertTrue(tabBar.waitForExistence(timeout: 8))
    }

    @MainActor func testLocalFavoriteBatchNamesRetainedConflictAndPreservesSelection() {
        checkFavoriteDownloadConflict(cloud: false)
    }

    @MainActor func testCloudFavoriteBatchNamesRetainedConflictAndPreservesSelection() {
        checkFavoriteDownloadConflict(cloud: true)
    }

    @MainActor private func checkFavoriteDownloadConflict(cloud: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_WORKSPACES"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = "empty"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "3"
        app.launchEnvironment["EH_FIXTURE_FAVORITE_DOWNLOAD_CONFLICT"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_ENTRY_GROUP"] = "1"
        app.launch()
        chooseCategory(cloud ? 0 : -2, in: app)
        let retained = app.staticTexts["Retained favorite fixture"].firstMatch
        let clean = app.staticTexts["Clean favorite fixture"].firstMatch
        XCTAssertTrue(retained.waitForExistence(timeout: 8))
        XCTAssertTrue(clean.waitForExistence(timeout: 8))
        let menus = app.buttons.matching(identifier: cloud ? "cloud-favorite-actions" : "local-favorite-actions")
        menus.firstMatch.tap()
        let select = app.buttons["批量操作"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 8))
        select.tap()
        XCTAssertTrue(app.buttons["favorites-selection-done"].firstMatch.waitForExistence(timeout: 8))
        retained.tap()
        clean.tap()
        let batch = app.buttons[cloud ? "下载选中 (2)" : "批量下载 (2)"].firstMatch
        let menu = menus.allElementsBoundByIndex.last(where: \.isHittable)
        XCTAssertNotNil(menu)
        menu?.tap()
        XCTAssertTrue(batch.waitForExistence(timeout: 8))
        batch.tap()
        let quality = app.buttons["download-quality-original"].firstMatch
        XCTAssertTrue(quality.waitForExistence(timeout: 8))
        quality.tap()
        XCTAssertTrue(app.buttons["Fixture Download Group"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["download-setup-submit"].firstMatch.tap()
        let conflict = app.staticTexts["download-setup-conflict-900010000110"].firstMatch
        XCTAssertTrue(conflict.waitForExistence(timeout: 8))
        XCTAssertEqual(conflict.label, "Retained favorite fixture")
        XCTAssertFalse(app.staticTexts["download-setup-conflict-900010000111"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["download-setup-back"].firstMatch.tap()
        let returnMenu = menus.allElementsBoundByIndex.last(where: \.isHittable)
        XCTAssertNotNil(returnMenu)
        returnMenu?.tap()
        XCTAssertTrue(batch.waitForExistence(timeout: 8), "Both selected galleries must still be selected.")
    }

    @MainActor func testDownloadSelectionReplacesTabsAndDoesNotPauseCompletedItem() {
        let app = launch(cloud: "empty", launchPage: 4, localReader: true, downloadSort: true)
        let completed = app.staticTexts["Sort Fixture Zebra"].firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 8))
        let tabBar = app.descendants(matching: .any).matching(identifier: "workspace-floating-tabs").firstMatch
        guard tabBar.exists else { return }
        let actions = app.buttons["downloads-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 8))
        actions.tap()
        let select = app.buttons["批量操作"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 8))
        select.tap()
        let done = app.buttons["downloads-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertTrue(tabBar.waitForNonExistence(timeout: 6))
        completed.tap()
        XCTAssertFalse(app.buttons["暂停"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["开始"].firstMatch.isEnabled)
        done.tap()
        XCTAssertTrue(tabBar.waitForExistence(timeout: 8))
    }

    @MainActor func testDownloadBatchSelectionSuppressesCompletedRowContextMenu() {
        continueAfterFailure = false
        let app = launch(cloud: "empty", launchPage: 4, localReader: true, downloadSort: true)
        let completed = app.staticTexts["Sort Fixture Zebra"].firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 8))
        let point = completed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let share = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "zip")).firstMatch
        point.press(forDuration: 0.8)
        XCTAssertTrue(share.waitForExistence(timeout: 5), "The normal Downloads row must expose Share.")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.13)).tap()
        XCTAssertTrue(share.waitForNonExistence(timeout: 5))

        let actions = app.buttons["downloads-actions"].firstMatch
        actions.tap()
        let select = app.buttons["批量操作"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 8))
        select.tap()

        let done = app.buttons["downloads-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        point.press(forDuration: 0.8)
        XCTAssertFalse(share.isHittable, "The Download batch row must not expose single-item Share.")
        XCTAssertTrue(done.isHittable, "Holding a batch row must not present an overlay.")

        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        point.press(forDuration: 0.8)
        XCTAssertTrue(share.waitForExistence(timeout: 5), "Share must return after leaving batch selection.")
    }

    @MainActor func testDownloadBatchSelectionSuppressesSingleItemSwipesAndAccessory() {
        continueAfterFailure = false
        let app = launch(cloud: "empty", launchPage: 4, localReader: true, downloadSort: true)
        let completed = app.staticTexts["Sort Fixture Zebra"].firstMatch
        let paused = app.staticTexts["Sort Fixture Apple"].firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 8))
        XCTAssertTrue(paused.waitForExistence(timeout: 8))
        let accessory = app.descendants(matching: .any).matching(identifier: "download-row-accessory-resume").firstMatch
        XCTAssertTrue(accessory.waitForExistence(timeout: 5))

        func swipe(_ row: XCUIElement, from: CGFloat, to: CGFloat) {
            let midY = row.frame.midY - app.frame.minY
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0))
            start.withOffset(CGVector(dx: 0, dy: midY)).press(
                forDuration: 0.05, thenDragTo: end.withOffset(CGVector(dx: 0, dy: midY)),
                withVelocity: .slow, thenHoldForDuration: 0
            )
        }

        let swipeDelete = app.buttons["download-row-swipe-delete"].firstMatch
        let swipeResume = app.buttons["download-row-swipe-resume"].firstMatch
        let actions = app.buttons["downloads-actions"].firstMatch
        actions.tap()
        let select = app.buttons["批量操作"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 8))
        select.tap()
        let done = app.buttons["downloads-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertTrue(accessory.waitForNonExistence(timeout: 5))

        swipe(completed, from: 0.76, to: 0.32)
        XCTAssertFalse(swipeDelete.isHittable)
        swipe(paused, from: 0.37, to: 0.65)
        XCTAssertFalse(swipeResume.isHittable)
        XCTAssertTrue(done.isHittable)

        done.tap()
        XCTAssertTrue(accessory.waitForExistence(timeout: 5))
        swipe(completed, from: 0.76, to: 0.32)
        XCTAssertTrue(swipeDelete.waitForExistence(timeout: 5))
        XCTAssertTrue(swipeDelete.isHittable)
        // A revealed delete action may persist until another row is interacted with.
        // Start the leading-swipe positive control from a clean app presentation.
        app.terminate()
        app.launch()
        XCTAssertTrue(paused.waitForExistence(timeout: 8))
        swipe(paused, from: 0.37, to: 0.65)
        XCTAssertTrue(swipeResume.waitForExistence(timeout: 5))
        XCTAssertTrue(swipeResume.isHittable)
    }

    @MainActor func testCompletedDownloadAirDropOpensSystemShareSheet() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch(cloud: "empty", launchPage: 4, localReader: true, downloadSort: true, archiveSharing: true)
        let completed = app.staticTexts["Sort Fixture Zebra"].firstMatch
        let paused = app.staticTexts["Sort Fixture Apple"].firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(paused.waitForExistence(timeout: 8))
        let airDrop = app.buttons["download-row-airdrop"].firstMatch
        paused.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8)
        let resume = app.buttons.matching(NSPredicate(format: "label == %@", "继续")).firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertFalse(airDrop.isHittable)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.13)).tap()

        completed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8)
        XCTAssertTrue(airDrop.waitForExistence(timeout: 5))
        airDrop.coordinate(withNormalizedOffset: CGVector(dx: 0.33, dy: 0.5)).tap()
        let activity = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(activity.waitForExistence(timeout: 10))
        let archiveName = activity.descendants(matching: .any).matching(identifier: "LP.CaptionBar.TopCaption").firstMatch
        let archiveType = activity.descendants(matching: .any).matching(identifier: "LP.CaptionBar.BottomCaption").firstMatch
        XCTAssertTrue(archiveName.waitForExistence(timeout: 5))
        XCTAssertTrue(archiveName.label.hasPrefix("Sort Fixture Zebra"))
        XCTAssertTrue(archiveType.label.localizedCaseInsensitiveContains("zip"))
        activity.buttons["header.closeButton"].tap()
        XCTAssertTrue(activity.waitForNonExistence(timeout: 5))
        XCTAssertTrue(completed.isHittable)
        XCTAssertFalse(app.alerts["分享失败"].exists)
    }

    @MainActor func testLeavingDownloadsRetiresArchiveAndReopeningLetsItShare() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch(cloud: "empty", launchPage: 4, localReader: true, downloadSort: true, archiveSharing: true, archiveDelay: true)
        let completed = app.staticTexts["Sort Fixture Zebra"].firstMatch
        let airDrop = app.buttons["download-row-airdrop"].firstMatch
        let cancel = app.buttons["downloads-cancel-archive"].firstMatch
        let activity = app.otherElements["ActivityListView"].firstMatch
        let home = app.buttons["首页"].firstMatch
        let downloads = app.buttons["下载"].firstMatch

        func begin() {
            XCTAssertTrue(completed.waitForExistence(timeout: 6), app.debugDescription)
            completed.press(forDuration: 0.8)
            XCTAssertTrue(airDrop.waitForExistence(timeout: 5))
            airDrop.coordinate(withNormalizedOffset: CGVector(dx: 0.33, dy: 0.5)).tap()
            XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        }
        begin()
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 3))
        XCTAssertTrue(completed.isHittable)

        begin()
        XCTAssertTrue(home.isHittable)
        home.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 3))
        XCTAssertFalse(activity.waitForExistence(timeout: 6.5))
        downloads.tap()

        begin()
        XCTAssertTrue(activity.waitForExistence(timeout: 10), app.debugDescription)
        let archiveName = activity.descendants(matching: .any)["LP.CaptionBar.TopCaption"].firstMatch
        XCTAssertTrue(archiveName.waitForExistence(timeout: 6))
        XCTAssertTrue(archiveName.label.hasPrefix("Sort Fixture Zebra"))
        activity.buttons["header.closeButton"].tap()
        XCTAssertTrue(activity.waitForNonExistence(timeout: 5))
        XCTAssertTrue(completed.isHittable)
        XCTAssertFalse(app.alerts["分享失败"].exists)
    }

    @MainActor func testDownloadGroupMovePreservesSelectionOnCancelThenMovesBothRows() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SORT"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_GROUP_MOVE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let a = app.staticTexts["Batch move first fixture"].firstMatch
        let b = app.staticTexts["Batch move second fixture"].firstMatch
        XCTAssertTrue(a.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(b.exists)
        app.buttons["downloads-actions"].firstMatch.tap()
        app.buttons["批量操作"].firstMatch.tap()
        let done = app.buttons["downloads-selection-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        a.tap()
        b.tap()
        let move = app.buttons["标签"].firstMatch
        let group = app.buttons["Batch move fixture group"].firstMatch
        let chooser = app.navigationBars["移动到标签"].firstMatch
        move.tap()
        XCTAssertTrue(chooser.waitForExistence(timeout: 6), app.debugDescription)
        chooser.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(chooser.waitForNonExistence(timeout: 6))
        XCTAssertTrue(done.isHittable)
        XCTAssertTrue(move.isEnabled)

        move.tap()
        XCTAssertTrue(chooser.waitForExistence(timeout: 6))
        let lists = app.collectionViews
        let chooserList = lists.element(boundBy: lists.count - 1)
        for _ in 0..<12 where !group.isHittable { chooserList.swipeUp(velocity: .fast) }
        XCTAssertTrue(group.isHittable, app.debugDescription)
        group.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 6))

        app.buttons["downloads-label-open"].firstMatch.tap()
        let filter = app.buttons["downloads-label-custom-Batch move fixture group"].firstMatch
        let close = app.buttons["downloads-label-close"].firstMatch
        selectDownloadGroup(filter, in: app, count: 2)
        XCTAssertTrue(a.exists)
        XCTAssertTrue(b.exists)
        // The group record and the downloaded originals have independent
        // lifetimes. Removing a group must not remove its locally saved pages.
        let groupName = "Batch move fixture group"
        let open = app.buttons["downloads-label-open"].firstMatch
        open.tap()
        app.buttons["downloads-manage-labels"].firstMatch.tap()
        let row = app.buttons["manage-download-label-\(groupName)"].firstMatch
        let deletion = app.alerts["删除下载标签"].firstMatch
        let swipeDelete = app.buttons.matching(NSPredicate(format: "label IN %@", ["Delete", "删除"])).firstMatch
        func showDeletion() {
            XCTAssertTrue(row.waitForExistence(timeout: 6), app.debugDescription)
            let manager = app.collectionViews.allElementsBoundByIndex.last(where: \.isHittable)
            for _ in 0..<12 where !row.isHittable { manager?.swipeUp(velocity: .fast) }
            XCTAssertTrue(row.isHittable)
            if !swipeDelete.isHittable { row.swipeLeft() }
            XCTAssertTrue(swipeDelete.waitForExistence(timeout: 5), app.debugDescription)
            swipeDelete.tap()
            XCTAssertTrue(deletion.waitForExistence(timeout: 5))
        }
        showDeletion()
        deletion.buttons["取消"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        showDeletion()
        deletion.buttons["删除标签"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 6))
        app.buttons["download-label-manager-done"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 6))
        open.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertFalse(filter.exists)
        app.buttons["downloads-label-default"].firstMatch.tap()
        XCTAssertTrue(a.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(b.exists)

        app.terminate()
        // Relaunch without reseeding the gallery, disk pages, or the group.
        for key in ["EH_FIXTURE_LOCAL_READER", "EH_FIXTURE_DOWNLOAD_SORT", "EH_FIXTURE_DOWNLOAD_GROUP_MOVE"] {
            app.launchEnvironment.removeValue(forKey: key)
        }
        app.launch()
        XCTAssertTrue(open.waitForExistence(timeout: 8), app.debugDescription)
        open.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertFalse(filter.exists)
        let defaultGroup = app.buttons["downloads-label-default"].firstMatch
        XCTAssertTrue(defaultGroup.waitForExistence(timeout: 6))
        if defaultGroup.isSelected { close.tap() } else { defaultGroup.tap() }
        XCTAssertTrue(close.waitForNonExistence(timeout: 6), app.debugDescription)
        // This dedicated test simulator retains many synthetic rows from
        // prior workflows. Use the actual persisted Default group and search.
        app.buttons["downloads-search-open"].firstMatch.tap()
        let search = app.textFields["downloads-search-field"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription)
        search.tap()
        search.typeText("Batch move")
        app.buttons["downloads-search-apply"].firstMatch.tap()
        XCTAssertTrue(a.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(b.exists)
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let current = app.staticTexts["reader-seek-current-page"].firstMatch
        if !current.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap() }
        XCTAssertTrue(current.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(current.label, "1")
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
            // The first actual offline fixture page is red. A blank canvas,
            // stale item cover, or network placeholder cannot pass this.
            return Int(rgba[0]) > Int(rgba[1]) + 60 && Int(rgba[0]) > Int(rgba[2]) + 60
        }
        XCTAssertTrue(firstPageIsRed(), "The original offline page must render after relaunch.")
        app.buttons["reader-close"].tap()
        XCTAssertTrue(a.waitForExistence(timeout: 8))
    }

    @MainActor func testFailedDownloadFileRemovalWarnsAndRestoresOriginal() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let id = UUID().uuidString
        print("Failed download deletion fixture UUID: " + id)
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_BATCH_DELETE"] = id
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_BATCH_DELETE_FAIL"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let target = app.staticTexts["Batch deletion First"].firstMatch
        let other = app.staticTexts["Batch deletion Second"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 8), app.debugDescription)
        target.press(forDuration: 0.8)
        let delete = app.buttons["删除"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let files = app.buttons["删除记录和文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 5))
        files.tap()
        let warning = app.staticTexts["已删除下载记录，1 个画廊的文件未能完全删除。可在下载设置中尝试恢复。"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5),
                      "A successful database deletion must not hide a failed file removal.")
        XCTAssertTrue(target.waitForNonExistence(timeout: 6))
        XCTAssertTrue(other.isHittable)

        let profile = app.buttons["我的"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 6))
        profile.tap()
        let entry = app.buttons["settings-downloads-entry"].firstMatch
        for _ in 0..<6 where !entry.isHittable { app.swipeUp() }
        XCTAssertTrue(entry.isHittable, app.debugDescription)
        entry.tap()
        let restore = app.buttons["恢复下载项目"].firstMatch
        for _ in 0..<7 where !restore.isHittable { app.swipeUp() }
        XCTAssertTrue(restore.isHittable, app.debugDescription)
        restore.tap()
        let restored = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "成功恢复 1 个")).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 6), app.debugDescription)

        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        let tabs = app.buttons.matching(NSPredicate(format: "label == %@", "下载")).allElementsBoundByIndex
        let downloads = try XCTUnwrap(tabs.last(where: { $0.isHittable && $0.frame.midY > app.frame.maxY * 0.83 }))
        downloads.tap()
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

    @MainActor func testBatchDownloadDeletionCancelsThenKeepsUnselectedOfflineProgress() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let runID = UUID().uuidString
        // Allows a read-only check of this fixture's isolated download root.
        print("Batch deletion fixture UUID: " + runID)
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_BATCH_DELETE"] = runID
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()

        let first = app.staticTexts["Batch deletion First"].firstMatch
        let second = app.staticTexts["Batch deletion Second"].firstMatch
        let keep = app.staticTexts["Batch deletion Keep"].firstMatch
        let pages = app.buttons["reader-pages"].firstMatch
        let close = app.buttons["reader-close"].firstMatch
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))

        func showPageDirectory() {
            if !pages.isHittable { center.tap() }
            XCTAssertTrue(pages.waitForExistence(timeout: 6), app.debugDescription)
            pages.tap()
        }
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
        showPageDirectory()
        let pageTwo = app.buttons["2"].firstMatch
        XCTAssertTrue(pageTwo.waitForExistence(timeout: 6), app.debugDescription)
        pageTwo.tap()
        let bluePage = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in showsBlueOriginal() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [bluePage], timeout: 8), .completed,
                       "The retained item must display its actual second offline image before deletion.")
        if !close.isHittable { center.tap() }
        XCTAssertTrue(close.waitForExistence(timeout: 6), app.debugDescription)
        close.tap()
        XCTAssertTrue(keep.waitForExistence(timeout: 8))

        app.buttons["downloads-actions"].firstMatch.tap()
        app.buttons["批量操作"].firstMatch.tap()
        let bar = app.descendants(matching: .any)["downloads-selection-bar"].firstMatch
        let delete = bar.buttons["删除"].firstMatch
        let historyTab = app.buttons["历史"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 6))
        XCTAssertFalse(historyTab.isHittable)
        first.tap()
        second.tap()

        let confirmation = app.staticTexts["确认删除 2 个下载？"].firstMatch
        let deleteFiles = app.buttons["删除记录和文件"].firstMatch
        delete.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), app.debugDescription)
        let cancel = app.buttons["取消"].firstMatch
        if cancel.isHittable { cancel.tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.19)).tap() }
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertTrue(first.exists && second.exists && keep.exists)
        XCTAssertTrue(delete.isHittable)
        delete.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), "Cancel must preserve the same two selected items.")
        XCTAssertTrue(deleteFiles.isHittable)
        deleteFiles.tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 8))
        XCTAssertTrue(second.waitForNonExistence(timeout: 8))
        XCTAssertTrue(keep.isHittable)
        XCTAssertTrue(bar.waitForNonExistence(timeout: 6))
        XCTAssertTrue(historyTab.waitForExistence(timeout: 6))
        XCTAssertTrue(historyTab.isHittable)

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_BATCH_REOPEN"] = "1"
        app.launch()
        XCTAssertTrue(keep.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(first.exists || second.exists)
        keep.tap()
        let reopenedBlue = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in showsBlueOriginal() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [reopenedBlue], timeout: 8), .completed,
                       "The original second page must still render after relaunch without reseeding.")
        showPageDirectory()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 6), app.debugDescription)
    }

    @MainActor func testSingleDownloadDeletionKeepsOtherFixtureAndCanCancel() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SORT"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SHARE_ID"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_DELETE_CONFIRMATION"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_STORAGE_BYTES"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let target = app.staticTexts["Sort Fixture Zebra"].firstMatch
        let other = app.staticTexts["Sort Fixture Apple"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(other.exists)
        let total = app.staticTexts["downloads-storage-total"].firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 8), app.debugDescription)
        let originalBytes = storageBytesLabel(total)
        let remove = app.buttons["删除"].firstMatch

        func showConfirmation() {
            target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8)
            XCTAssertTrue(remove.waitForExistence(timeout: 5))
            remove.tap()
            XCTAssertTrue(app.buttons["仅删除记录"].firstMatch.waitForExistence(timeout: 5))
        }

        showConfirmation()
        let cancel = app.buttons["取消"].firstMatch
        if cancel.isHittable { cancel.tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.15)).tap() }
        XCTAssertTrue(app.buttons["仅删除记录"].firstMatch.waitForNonExistence(timeout: 6))
        XCTAssertTrue(target.exists)
        XCTAssertTrue(other.exists)

        showConfirmation()
        app.buttons["仅删除记录"].firstMatch.tap()
        XCTAssertTrue(target.waitForNonExistence(timeout: 8))
        XCTAssertTrue(other.exists)
        XCTAssertTrue(total.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(storageBytesLabel(total), originalBytes, "Removing only the record must keep disk usage.")
    }

    @MainActor func testMountedDownloadTotalRefreshesAfterDeletingFiles() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SORT"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SHARE_ID"] = UUID().uuidString
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_STORAGE_BYTES"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launch()
        let target = app.staticTexts["Sort Fixture Zebra"].firstMatch
        let other = app.staticTexts["Sort Fixture Apple"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(other.exists)
        let total = app.staticTexts["downloads-storage-total"].firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 8), app.debugDescription)
        let originalBytes = storageBytesLabel(total)
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8)
        let remove = app.buttons["删除"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        let deleteFiles = app.buttons["删除记录和文件"].firstMatch
        XCTAssertTrue(deleteFiles.waitForExistence(timeout: 5))
        deleteFiles.tap()
        XCTAssertTrue(target.waitForNonExistence(timeout: 8))
        XCTAssertTrue(other.exists)
        let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            total.exists && total.label.components(separatedBy: " · ").last != originalBytes
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [refreshed], timeout: 8), .completed,
                       "The mounted screen must show changed disk usage without a manual refresh.")
    }

    @MainActor private func storageBytesLabel(_ element: XCUIElement) -> String {
        element.label.components(separatedBy: " · ").last ?? ""
    }

    // Run only on a dedicated offline simulator with no non-fixture downloads.
    @MainActor func testClearFinishedDownloadsRequiresDestructiveConfirmation() {
        let app = launch(cloud: "empty", localReader: true, clearFinished: true)
        tab("下载", in: app)
        let completed = app.staticTexts["Synthetic cleared download"].firstMatch
        let paused = app.staticTexts["Synthetic preserved download"].firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 8))
        XCTAssertTrue(paused.waitForExistence(timeout: 8))
        let actions = app.buttons["downloads-actions"].firstMatch

        func openConfirmation() {
            XCTAssertTrue(actions.waitForExistence(timeout: 5))
            actions.tap()
            let clear = app.buttons["清空已完成"].firstMatch
            XCTAssertTrue(clear.waitForExistence(timeout: 5))
            clear.tap()
            XCTAssertTrue(app.staticTexts["删除 1 个已完成的下载？"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["删除记录和文件"].firstMatch.exists)
        }

        openConfirmation()
        let cancel = app.buttons["取消"].firstMatch
        if cancel.exists { cancel.tap() }
        else {
            // iPad SwiftUI popover omits Cancel; outside-tap is dismissal.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.85)).tap()
        }
        XCTAssertTrue(completed.exists)
        XCTAssertTrue(paused.exists)
        openConfirmation()
        app.buttons["删除记录和文件"].firstMatch.tap()
        XCTAssertTrue(completed.waitForNonExistence(timeout: 8))
        XCTAssertTrue(paused.exists)
    }

    // Local written fixture recordings only. No destructive confirmation is accepted.
    @MainActor func testDownloadCategoryAndTitleOrderScopeSelectAll() {
        continueAfterFailure = false
        let app = launch(cloud: "empty", localReader: true, downloadSort: true)
        tab("下载", in: app)
        let zebra = app.staticTexts["Sort Fixture Zebra"].firstMatch
        let apple = app.staticTexts["Sort Fixture Apple"].firstMatch
        XCTAssertTrue(zebra.waitForExistence(timeout: 8))
        XCTAssertTrue(apple.exists)
        let actions = app.buttons["downloads-actions"].firstMatch

        func tapMenu(_ name: String) {
            let action = app.buttons[name].firstMatch
            if !action.waitForExistence(timeout: 4) {
                attachHierarchy(app, note: "Missing downloads menu action: " + name)
            }
            XCTAssertTrue(action.exists)
            action.tap()
        }

        actions.tap()
        tapMenu("排序：默认顺序")
        // Depending on the OS the picker is a submenu or its options are inlined.
        let sortBy = app.buttons["排序依据"].firstMatch
        if sortBy.exists { sortBy.tap() }
        tapMenu("标题")
        XCTAssertTrue(apple.waitForExistence(timeout: 6))
        XCTAssertLessThan(apple.frame.minY, zebra.frame.minY)

        actions.tap()
        let category = app.buttons["downloads-category"].firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: 5))
        category.tap()
        let categoryOptions = app.buttons["画廊分类"].firstMatch
        if categoryOptions.exists && categoryOptions.isHittable { categoryOptions.tap() }
        tapMenu("Manga")
        XCTAssertTrue(apple.waitForNonExistence(timeout: 6))
        XCTAssertTrue(zebra.exists)
        if app.buttons["Manga"].firstMatch.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.10)).tap()
        }

        actions.tap()
        tapMenu("批量操作")
        actions.tap()
        tapMenu("全选")
        actions.tap()
        tapMenu("批量删除 (1)")
        XCTAssertTrue(app.staticTexts["确认删除 1 个下载？"].firstMatch.waitForExistence(timeout: 5))
        let cancel = app.buttons["取消"].firstMatch
        if cancel.exists { cancel.tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.85)).tap() }
        XCTAssertTrue(zebra.exists)
    }

    @MainActor func testDownloadedReaderPageJumpAndReopenRetainsProgress() {
        let app = launch(cloud: "empty", localReader: true)
        openSynthetic(app)
        let read = app.buttons["阅读"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()

        let pages = app.buttons["reader-pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 8))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 5))
        app.buttons["2"].tap()

        // Reopening the grid proves the logical reading position changed.
        if !pages.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
        }
        XCTAssertTrue(pages.waitForExistence(timeout: 5))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
        app.buttons["完成"].tap()
        app.buttons["reader-close"].tap()
        back(app)
        openSynthetic(app)

        let resume = app.buttons["继续阅读"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        if !pages.waitForExistence(timeout: 3) {
            let hud = app.staticTexts["2 / 3"].firstMatch
            if !hud.waitForExistence(timeout: 4) { attachHierarchy(app, note: "Reader reopen did not show page 2") }
            XCTAssertTrue(hud.exists)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
        }
        XCTAssertTrue(pages.waitForExistence(timeout: 5))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
    }

    @MainActor func testSuccessfulEmptyCloudAndLocalFavoriteReopen() { checkFlow(cloud: "empty") }
    @MainActor func testCloudFailureStillShowsLocalAndStableHeader() { checkFlow(cloud: "failure") }
    @MainActor func testMixedLocalCloudAndNavigation() { checkFlow(cloud: "one") }
}
#endif
