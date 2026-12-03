import XCTest

final class TabletGalleryGridUITests: XCTestCase {
    @MainActor func testMixedCoversScrollAppendAndReturnWithoutMoving() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_WATERFALL"] = "1"
        app.launchEnvironment["EH_FIXTURE_TABLET_GRID"] = "1"
        app.launchArguments += ["-list_mode", "2", "-thumb_size", "1"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide gallery.")
        func card(_ index: Int) -> XCUIElement {
            app.descendants(matching: .any)["gallery-grid-\(900010000250 + index)"].firstMatch
        }
        let first = card(0), short = card(1), clippedTall = card(2), unknown = card(3)
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(short.isHittable)
        XCTAssertEqual(first.frame.minY, short.frame.minY, accuracy: 2)
        XCTAssertEqual(first.frame.minY, clippedTall.frame.minY, accuracy: 2)
        XCTAssertEqual(first.frame.height / first.frame.width, 2, accuracy: 0.04)
        XCTAssertEqual(short.frame.height / short.frame.width, 1 / 1.5, accuracy: 0.04)
        XCTAssertEqual(clippedTall.frame.height / clippedTall.frame.width, 1 / 0.33, accuracy: 0.04)
        XCTAssertEqual(unknown.frame.height / unknown.frame.width, 1 / 0.67, accuracy: 0.04)
        let followers = (5..<10).map(card)
        XCTAssertTrue(followers.contains { candidate in
            candidate.exists && abs(candidate.frame.minX - short.frame.minX) < 2 &&
                abs(candidate.frame.minY - short.frame.maxY - 4) < 2
        }, "The next tile should fill the shortest column, not a fixed second row.")

        let appended = card(20)
        XCTAssertFalse(appended.exists)
        let scroll = app.scrollViews["gallery-waterfall-scroll"].firstMatch
        XCTAssertTrue(scroll.exists)
        let leadingGap = (first.frame.maxX + short.frame.minX) / 2 - scroll.frame.minX
        let origin = scroll.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: leadingGap, dy: scroll.frame.height * 0.88))
        let end = origin.withOffset(CGVector(dx: leadingGap, dy: scroll.frame.height * 0.38))
        let originalY = first.frame.minY
        start.press(forDuration: 0.04, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(!first.isHittable || first.frame.minY < originalY - 30,
                      "Dragging a gap between covers must scroll the page.")
        for _ in 0..<12 {
            if appended.isHittable { break }
            start.press(forDuration: 0.04, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(appended.isHittable, "Paging must append a new hittable cover. \(app.debugDescription)")
        let anchor = appended.frame
        appended.tap()
        let back = app.buttons["gallery-detail-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Waterfall fixture 20"].firstMatch.isHittable)
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 6))
        XCTAssertTrue(appended.isHittable)
        XCTAssertEqual(appended.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(appended.frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires iOS wide gallery.")
        #endif
    }

    @MainActor func testWideGridFitsAnAdditionalCardAndOpensThatGallery() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchEnvironment["EH_FIXTURE_TABLET_GRID"] = "1"
        app.launchArguments += ["-list_mode", "2", "-thumb_size", "1"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires a wide gallery viewport.")
        let cards = (150...155).map { id in
            app.descendants(matching: .any)["gallery-grid-900010000\(id)"].firstMatch
        }
        for card in cards {
            XCTAssertTrue(card.waitForExistence(timeout: 8))
            XCTAssertTrue(card.isHittable)
        }
        for (previous, next) in zip(cards, cards.dropFirst()) {
            XCTAssertEqual(previous.frame.minY, next.frame.minY, accuracy: 2)
            XCTAssertGreaterThan(next.frame.minX, previous.frame.maxX)
        }
        let anchor = cards[2].frame
        cards[2].tap()
        XCTAssertTrue(app.buttons["gallery-detail-back"].waitForExistence(timeout: 6))
        let title = app.staticTexts.matching(identifier: "Resume list filler 2")
        XCTAssertTrue(title.allElementsBoundByIndex.contains(where: \.isHittable))
        app.buttons["gallery-detail-back"].tap()
        XCTAssertTrue(cards[2].waitForExistence(timeout: 5))
        XCTAssertEqual(cards[2].frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(cards[2].frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires iOS wide gallery.")
        #endif
    }
}
