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

    @MainActor func testWidthRoundTripRetainsScrolledGalleryPosition() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_WATERFALL"] = "1"
        app.launchArguments += ["-list_mode", "2", "-thumb_size", "1"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide gallery.")
        let scroll = app.scrollViews["gallery-waterfall-scroll"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 8))
        func card(_ index: Int) -> XCUIElement {
            app.buttons["gallery-grid-\(900010000250 + index)"].firstMatch
        }
        let target = card(20)
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.88))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.38))
        for _ in 0..<10 {
            if target.isHittable { break }
            start.press(forDuration: 0.04, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(target.isHittable)
        let viewport = scroll.frame
        let visibleAnchor = try XCTUnwrap(app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "gallery-grid-900010000")
        ).allElementsBoundByIndex.compactMap { item -> (String, CGRect)? in
            let frame = item.frame
            guard frame.minY >= viewport.minY + 1, frame.minY < viewport.maxY - 40 else { return nil }
            return (item.identifier, frame)
        }.min { a, b in
            abs(a.1.minY - b.1.minY) < 1 ? a.0 < b.0 : a.1.minY < b.1.minY
        })
        let anchor = app.buttons[visibleAnchor.0].firstMatch
        XCTAssertTrue(anchor.isHittable)
        let wideHeight = visibleAnchor.1.height
        let widePosition = visibleAnchor.1.minY - viewport.minY

        XCUIDevice.shared.orientation = .portrait
        let narrow = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width < 500 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [narrow], timeout: 8), .completed)
        let narrowAnchor = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            anchor.isHittable && abs(anchor.frame.minY - scroll.frame.minY - widePosition) <= 26
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [narrowAnchor], timeout: 6), .completed,
                       "Missing \(visibleAnchor.0) at previous relative Y \(widePosition); actual \(anchor.frame.minY - scroll.frame.minY).")

        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width >= 800 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [wide], timeout: 8), .completed)
        let wideAnchor = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            anchor.isHittable && abs(anchor.frame.height - wideHeight) <= 2 &&
                abs(anchor.frame.minY - scroll.frame.minY - widePosition) <= 26
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [wideAnchor], timeout: 6), .completed,
                       "Round trip displaced \(visibleAnchor.0) from \(widePosition) to \(anchor.frame.minY - scroll.frame.minY).")
        #else
        throw XCTSkip("Requires iOS wide gallery.")
        #endif
    }

    @MainActor func testCompactGridUsesCoverSizeAndReturnsToTheTappedGallery() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"

        func card(_ offset: Int) -> XCUIElement {
            app.buttons["gallery-grid-900010000\(150 + offset)"].firstMatch
        }
        app.launchArguments = ["-list_mode", "2"]
        app.launch()
        try XCTSkipUnless((370...449).contains(app.frame.width), "Requires a compact 370–449 point window.")
        let scroll = app.scrollViews["gallery-waterfall-scroll"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 8))
        XCTAssertTrue(card(0).waitForExistence(timeout: 8))

        func chooseCoverSize(_ title: String) {
            let profile = app.buttons["我的"].firstMatch
            XCTAssertTrue(profile.waitForExistence(timeout: 6))
            profile.tap()
            let lists = app.buttons["列表与缩略图"].firstMatch
            XCTAssertTrue(lists.waitForExistence(timeout: 5))
            if !lists.isHittable { app.scrollViews.firstMatch.swipeUp() }
            lists.tap()
            let size = app.descendants(matching: .any)["settings-picker-thumbnail-size"].firstMatch
            let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.82))
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.31))
            for _ in 0..<9 where !size.isHittable {
                bottom.press(forDuration: 0.08, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0)
            }
            XCTAssertTrue(size.isHittable)
            size.tap()
            let option = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            let home = app.buttons["首页"].firstMatch
            XCTAssertTrue(home.waitForExistence(timeout: 5))
            home.tap()
            XCTAssertTrue(card(0).waitForExistence(timeout: 6))
        }

        chooseCoverSize("大")
        XCTAssertTrue(card(3).waitForExistence(timeout: 6))
        XCTAssertGreaterThan(card(3).frame.minY, card(0).frame.minY + 10)
        let largeCoverWidth = card(0).frame.width

        chooseCoverSize("小")
        let compacted = NSPredicate { _, _ in card(0).frame.width < largeCoverWidth * 0.85 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: compacted, object: nil)],
                                      timeout: 6), .completed)
        for index in 1...3 {
            XCTAssertTrue(card(index).isHittable)
            XCTAssertGreaterThan(card(index).frame.minX, card(index - 1).frame.maxX)
            XCTAssertEqual(card(index).frame.minY, card(0).frame.minY, accuracy: 2)
        }

        let tapped = card(2)
        let position = tapped.frame
        tapped.tap()
        let back = app.buttons["gallery-detail-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts.matching(identifier: "Resume list filler 2")
            .allElementsBoundByIndex.contains(where: \.isHittable))
        back.tap()
        XCTAssertTrue(tapped.waitForExistence(timeout: 5))
        XCTAssertEqual(tapped.frame.minX, position.minX, accuracy: 2)
        XCTAssertEqual(tapped.frame.minY, position.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires iOS compact gallery.")
        #endif
    }

    @MainActor func testResponsiveListKeepsReachedGalleryThroughDetailAndRotation() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchArguments = ["-list_mode", "0", "-detail_card_width", "1"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires a landscape iPhone viewport.")
        let list = app.scrollViews["gallery-responsive-list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 8))

        func card(_ index: Int) -> XCUIElement {
            app.descendants(matching: .any)["gallery-list-card-\(900010000150 + index)"].firstMatch
        }
        let first = card(0), second = card(1)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertEqual(first.frame.minY, second.frame.minY, accuracy: 3)
        XCTAssertGreaterThan(second.frame.minX, first.frame.minX)
        XCTAssertGreaterThan(first.frame.width, 300)

        let tail = card(11)
        for _ in 0..<7 where !tail.isHittable { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(tail.isHittable)
        let title = app.staticTexts["Resume list filler 11"].firstMatch
        XCTAssertTrue(title.isHittable)
        title.tap()
        let back = app.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts.matching(identifier: "Resume list filler 11")
            .allElementsBoundByIndex.contains(where: \.isHittable))
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 6))
        let restored = NSPredicate { _, _ in
            app.staticTexts["Resume list filler 11"].firstMatch.isHittable
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: restored, object: nil)],
                                      timeout: 7), .completed)
        XCTAssertFalse(app.staticTexts["Resume list filler 0"].firstMatch.isHittable)
        #else
        throw XCTSkip("Requires iOS responsive browsing.")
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
