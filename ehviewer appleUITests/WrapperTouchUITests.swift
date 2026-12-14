#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
import XCTest

/// No SwiftUI wrapper around a `UIViewRepresentable` lies over list content whose touches it does
/// not own. On iPadOS 17 such a wrapper takes every touch its hosted view refuses, which froze a
/// Favorites list on the device; the app's touch probe reports each wrapper that would take a
/// touch there (`fixture-wrapper-hits`), so the simulator sees what the device would do.
final class WrapperTouchUITests: XCTestCase {
    @MainActor private func launch(_ environment: [String: String], arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_WRAPPER_HITS"] = "1"
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launchArguments += arguments
        app.launch()
        return app
    }

    /// The hosted classes of the wrappers that took or would take a touch since launch, read
    /// once the probe has refreshed after the last touch.
    @MainActor private func assertNoWrapperHits(_ app: XCUIApplication, file: StaticString = #filePath,
                                                line: UInt = #line) {
        let probe = app.descendants(matching: .any)["fixture-wrapper-hits"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 5), app.debugDescription, file: file, line: line)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "probe refreshes")], timeout: 1)
        XCTAssertEqual(probe.value as? String, "none", "Wrappers took touches meant for the content under them.",
                       file: file, line: line)
    }

    /// Drags the list in `scroll` up by half its height and checks that it moved: `top` no
    /// longer stands where it stood.
    @MainActor private func dragList(_ scroll: XCUIElement, moving top: XCUIElement, in app: XCUIApplication,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let before = top.frame.minY
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.8))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.35))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        let moved = NSPredicate { _, _ in !top.exists || abs(top.frame.minY - before) > 20 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 5),
                       .completed, "The drag must scroll the list.\n\(app.debugDescription)", file: file, line: line)
    }

    /// A card in the middle of the window, clear of the floating search bar and the FABs.
    @MainActor private func hittableCard(_ prefix: String, in app: XCUIApplication) -> XCUIElement {
        let window = app.windows.firstMatch.frame
        let cards = app.topScene.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).allElementsBoundByIndex
        let middle = cards.first {
            $0.exists && $0.isHittable
                && $0.frame.midY > window.minY + window.height * 0.3 && $0.frame.midY < window.minY + window.height * 0.7
        }
        return middle ?? cards.first { $0.exists && $0.isHittable } ?? app.topScene
    }

    @MainActor private func waitForCard(_ prefix: String, in app: XCUIApplication) -> XCUIElement {
        let card = app.topScene.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 12), app.debugDescription)
        return card
    }

    /// 收藏 with a folder picked: the case the device froze in.
    @MainActor func testFavoritesListTakesItsOwnTouches() {
        let app = launch(["EH_FIXTURE_FAST_LIBRARY": "1", "EH_FIXTURE_LAUNCH_PAGE": "3"],
                         arguments: ["-detail_card_width", "1"])
        XCTAssertTrue(app.topScene.buttons["fab-primary"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        app.openListRightDrawer()
        let folder = app.topScene.buttons["favorites-slot-0"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 5), app.debugDescription)
        let shown = folder.isSelected
        folder.tap()
        let scrim = app.topScene.buttons["gallery-right-drawer-scrim"].firstMatch
        if shown { scrim.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap() }
        XCTAssertTrue(scrim.waitForNonExistence(timeout: 5), app.debugDescription)

        let first = waitForCard("favorites-card-", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["favorites-fast-scroll-thumb"].firstMatch
            .waitForExistence(timeout: 5), app.debugDescription)
        dragList(app.topScene, moving: first, in: app)
        app.tapToPushScene(hittableCard("favorites-card-", in: app))
        XCTAssertTrue(app.sceneBackButton.waitForExistence(timeout: 8), app.debugDescription)
        assertNoWrapperHits(app)
    }

    /// 阅读历史.
    @MainActor func testHistoryListTakesItsOwnTouches() {
        let app = launch(["EH_FIXTURE_FAST_LIBRARY": "1", "EH_FIXTURE_LAUNCH_PAGE": "5"],
                         arguments: ["-detail_card_width", "1"])
        let first = waitForCard("history-card-", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["history-fast-scroll-thumb"].firstMatch
            .waitForExistence(timeout: 5), app.debugDescription)
        dragList(app.topScene, moving: first, in: app)
        app.tapToPushScene(hittableCard("history-card-", in: app))
        XCTAssertTrue(app.sceneBackButton.waitForExistence(timeout: 8), app.debugDescription)
        assertNoWrapperHits(app)
    }

    /// 下载: a cover opens the gallery's detail.
    @MainActor func testDownloadsListTakesItsOwnTouches() {
        let app = launch(["EH_FIXTURE_DOWNLOAD_PAGINATION": "1", "EH_FIXTURE_LAUNCH_PAGE": "4"],
                         arguments: ["-detail_card_width", "1", "-download_list_pagination", "YES",
                                     "-download_page_size", "50"])
        let grid = app.downloadsGrid
        XCTAssertTrue(grid.waitForExistence(timeout: 16), app.debugDescription)
        let first = waitForCard("download-cover-", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["download-fast-scroll-thumb"].firstMatch
            .waitForExistence(timeout: 5), app.debugDescription)
        dragList(grid, moving: first, in: app)
        app.tapToPushScene(hittableCard("download-cover-", in: app))
        XCTAssertTrue(app.sceneBackButton.waitForExistence(timeout: 8), app.debugDescription)
        assertNoWrapperHits(app)
    }

    /// The left drawer dragged open from the leading edge, its row, and the scene the row opens:
    /// the way the device reached the list that froze.
    @MainActor func testLeftDrawerAndTheSceneItOpensTakeTheirOwnTouches() {
        let app = launch(["EH_FIXTURE_FAST_LIBRARY": "1"], arguments: ["-detail_card_width", "1", "-list_mode", "0"])
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 10), app.debugDescription)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 2, dy: 0))
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 180, dy: 0)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        let history = app.buttons["adaptive-tab-sidebar-item-history"].firstMatch
        let open = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            history.exists && history.isHittable && app.buttons["android-navigation-scrim"].firstMatch.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [open], timeout: 5), .completed, app.debugDescription)
        history.tap()
        let first = waitForCard("history-card-", in: app)
        dragList(app.topScene, moving: first, in: app)
        app.tapToPushScene(hittableCard("history-card-", in: app))
        XCTAssertTrue(app.sceneBackButton.waitForExistence(timeout: 8), app.debugDescription)
        assertNoWrapperHits(app)
    }

    /// The thumbnail's tag popup: a touch on the list outside it dismisses it and reaches the
    /// card it touched.
    @MainActor func testThumbnailTagPopupLetsOutsideTouchesThrough() {
        let app = launch(["EH_FIXTURE_LIST_ROWS": "1"], arguments: ["-list_mode", "0"])
        let thumb = app.topScene.buttons["gallery-list-thumb-900010000400"].firstMatch
        let popup = app.descendants(matching: .any)["gallery-thumb-tag-popup"].firstMatch
        XCTAssertTrue(thumb.waitForExistence(timeout: 8), app.debugDescription)
        thumb.tap()
        XCTAssertTrue(popup.waitForExistence(timeout: 5), app.debugDescription)
        let next = app.topScene.descendants(matching: .any)["gallery-list-card-900010000401"].firstMatch
        XCTAssertTrue(next.exists, app.debugDescription)
        next.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.topScene.buttons["gallery-detail-back"].waitForExistence(timeout: 8), app.debugDescription)
        assertNoWrapperHits(app)
    }
}
#endif
