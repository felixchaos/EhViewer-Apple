import XCTest

/// History as ported from Android HistoryScene (docs/android-spec/library.md §C).
/// The wide history fixture seeds twelve records, newest first.
final class HistoryAndroidUITests: XCTestCase {
    /// A toolbar titled 历史 with 全部清除, Android cards, and no search or resume button (C1, C2).
    @MainActor func testCardsShowTheAndroidFieldsWithoutSearchOrResume() throws {
        let app = openHistory()
        let card = app.topScene.descendants(matching: .any)["history-card-900010019000"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.staticTexts["Wide history fixture 0"].exists)
        XCTAssertTrue(card.staticTexts["Neutral Uploader 0"].exists)
        XCTAssertTrue(card.staticTexts["2026-12-01"].exists)
        XCTAssertTrue(card.staticTexts["EN"].exists)
        XCTAssertTrue(app.topScene.buttons["history-clear-all"].isHittable)
        XCTAssertFalse(app.topScene.buttons["history-search-toggle"].exists)
        XCTAssertFalse(app.topScene.buttons["history-resume-900010019000"].exists)
        attach(app, "history")
    }

    /// Tapping a card opens detail (onItemClick).
    @MainActor func testTapOpensDetail() throws {
        let app = openHistory()
        let card = app.topScene.descendants(matching: .any)["history-card-900010019002"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-copy-title"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.topScene.buttons["gallery-detail-copy-title"].firstMatch.label.contains("fixture 2"))
    }

    /// A long press asks 下载 / 收藏 under the gallery's title (onItemLongClick).
    @MainActor func testLongPressOffersDownloadAndFavorite() throws {
        let app = openHistory()
        let card = app.topScene.descendants(matching: .any)["history-card-900010019001"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.press(forDuration: 0.8)
        XCTAssertTrue(app.staticTexts["Wide history fixture 1"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["下载"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["收藏"].exists)
        attach(app, "history-long-press")
    }

    /// 全部清除 asks 清除所有阅读历史？ and then shows the 这里是阅读历史 tip (C1, C4).
    @MainActor func testClearAllConfirmsThenShowsTheTip() throws {
        let app = openHistory()
        let clear = app.topScene.buttons["history-clear-all"]
        XCTAssertTrue(clear.waitForExistence(timeout: 8))
        clear.tap()
        XCTAssertTrue(app.staticTexts["清除所有阅读历史？"].waitForExistence(timeout: 3))
        // Android's dialog has only 全部清除; a tap outside cancels it.
        app.tapOutsideDialog()
        XCTAssertTrue(app.staticTexts["清除所有阅读历史？"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.topScene.descendants(matching: .any)["history-card-900010019000"].firstMatch.exists)
        clear.tap()
        let confirm = app.buttons["history-clear-confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.topScene.staticTexts["这里是阅读历史"].waitForExistence(timeout: 5))
        attach(app, "history-empty")
    }

    /// Swiping a card left removes it at once (REACTION_CAN_SWIPE_LEFT). The whole card is the
    /// swipeable container, so the swipe may start anywhere on it.
    @MainActor func testLeftSwipeRemovesTheCard() throws {
        let app = openHistory()
        let card = app.topScene.descendants(matching: .any)["history-card-900010019001"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.8))
        start.press(forDuration: 0.03, thenDragTo: card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)))
        XCTAssertTrue(card.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.topScene.descendants(matching: .any)["history-card-900010019000"].firstMatch.exists)
    }

    /// A slow swipe released short of half the card slides it back (SwipeDismissItemAnimator).
    @MainActor func testShortLeftSwipeSlidesTheCardBack() throws {
        let app = openHistory()
        let card = app.topScene.descendants(matching: .any)["history-card-900010019001"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        // The title moves with the card's offset; the card's own frame is its layout slot.
        let title = card.staticTexts.firstMatch
        let frame = title.frame
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        start.press(forDuration: 0.03, thenDragTo: card.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)),
                    withVelocity: .slow, thenHoldForDuration: 0.4)
        let back = NSPredicate { _, _ in title.exists && abs(title.frame.minX - frame.minX) < 2 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: back, object: nil)], timeout: 4),
                       .completed, app.debugDescription)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "no late removal")], timeout: 1)
        XCTAssertTrue(card.exists)
    }

    @MainActor private func openHistory() -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_HISTORY_WIDE"] = "1"
        app.launch()
        app.openDrawerDestination("history")
        return app
    }

    @MainActor private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
