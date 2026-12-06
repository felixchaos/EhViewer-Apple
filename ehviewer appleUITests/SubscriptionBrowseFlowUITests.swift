import XCTest

final class SubscriptionBrowseFlowUITests: XCTestCase {
    @MainActor func testWatchedCursorRatingClearAndSourceScrollAnchor() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SUBSCRIPTION_FLOW"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))

        func selectSubscriptions() throws {
            let candidates = app.buttons.matching(NSPredicate(format: "label == %@", "订阅"))
            let button = try XCTUnwrap(candidates.allElementsBoundByIndex.first(where: \.isHittable))
            button.tap()
        }
        func focusWatchedField(applied: String? = nil) throws -> XCUIElement {
            let condition = applied.map { NSPredicate(format: "value == %@", $0) }
                ?? NSPredicate(format: "placeholderValue == %@", "搜索订阅")
            let candidates = app.textFields.matching(condition)
            let visible = try XCTUnwrap(candidates.allElementsBoundByIndex.first(where: \.isHittable))
            visible.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
            let focused = app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch
            XCTAssertTrue(focused.waitForExistence(timeout: 5))
            return focused
        }

        try selectSubscriptions()
        let firstOrigin = app.staticTexts["Watched origin row 1"]
        XCTAssertTrue(firstOrigin.waitForExistence(timeout: 8))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.77))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.27))
        bottom.press(forDuration: 0.08, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0)
        let searchFields = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "搜索订阅"))
        XCTAssertFalse(searchFields.allElementsBoundByIndex.contains(where: \.isHittable),
                       "Advancing through a long list should hide its search bar.")
        let restoreStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.48))
        let restoreEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.55))
        restoreStart.press(forDuration: 0.08, thenDragTo: restoreEnd, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(searchFields.allElementsBoundByIndex.contains(where: \.isHittable),
                      "A downward drag away from the top must restore the search bar.")
        let visible = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Watched origin row "))
        let anchor = try XCTUnwrap(visible.allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.midY > app.frame.height * 0.38 && $0.frame.midY < app.frame.height * 0.66
                && $0.label != "Watched origin row 1"
        })
        let anchorLabel = anchor.label
        let anchorY = anchor.frame.midY

        let advancedEntry = try XCTUnwrap(app.buttons.matching(identifier: "gallery-advanced-options")
            .allElementsBoundByIndex.first(where: \.isHittable))
        advancedEntry.tap()
        let optionsBar = app.navigationBars["搜索选项"]
        XCTAssertTrue(optionsBar.waitForExistence(timeout: 6))
        let enable = app.switches["advanced-search-enable"].firstMatch
        let initialFilter = enable.value as? String
        enable.tap()
        let draftFilter = enable.value as? String
        XCTAssertNotEqual(draftFilter, initialFilter)
        let queryEntry = app.buttons["advanced-search-query-open"].firstMatch
        queryEntry.tap()
        let draft = app.textFields["advanced-search-query-field"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.typeText("fixtureflow")
        let suggestions = XCTAttachment(screenshot: app.screenshot())
        suggestions.name = "Compact advanced search — editing"
        suggestions.lifetime = .keepAlways
        add(suggestions)
        app.buttons["advanced-search-return-to-options"].tap()
        XCTAssertEqual(queryEntry.label, "fixtureflow")
        XCTAssertEqual(enable.value as? String, draftFilter)
        let form = XCTAttachment(screenshot: app.screenshot())
        form.name = "Compact advanced search — form and retained draft"
        form.lifetime = .keepAlways
        add(form)
        queryEntry.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        optionsBar.buttons["advanced-search-back"].tap()
        XCTAssertTrue(optionsBar.waitForNonExistence(timeout: 6))
        XCTAssertTrue(anchor.isHittable)
        XCTAssertEqual(anchor.frame.midY, anchorY, accuracy: 2)
        XCTAssertFalse(app.staticTexts["Watched flow first result"].exists, "Cancel must not apply the draft.")
        XCTAssertFalse(app.staticTexts["Unexpected global flow result"].exists)

        try focusWatchedField().typeText("fixtureflow\n")
        let first = app.staticTexts["Watched flow first result"]
        let cursor = app.staticTexts["Watched flow cursor result"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(cursor.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Unexpected global flow result"].exists)

        _ = try focusWatchedField(applied: "fixtureflow")
        let candidates = app.buttons.matching(identifier: "gallery-advanced-focus-entry")
        for _ in 0..<3 where !candidates.allElementsBoundByIndex.contains(where: \.isHittable) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.58, dy: 0.52))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.58, dy: 0.26))
            start.press(forDuration: 0.07, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
        let advanced = try XCTUnwrap(candidates.allElementsBoundByIndex.first(where: \.isHittable), app.debugDescription)
        advanced.tap()
        XCTAssertTrue(app.navigationBars["搜索选项"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["advanced-search-query-open"].label, "fixtureflow")
        app.switches["advanced-search-enable"].firstMatch.tap()
        let rating = app.buttons["advanced-search-minimum-rating"].firstMatch
        if !rating.isHittable { app.swipeUp() }
        XCTAssertTrue(rating.waitForExistence(timeout: 5))
        rating.tap()
        let stars = app.advancedRating(2)
        if !stars.isHittable { app.swipeUp() }
        stars.tap()
        app.advancedRating(4).tap()
        app.buttons["应用"].firstMatch.tap()
        let relax = app.buttons["清除筛选条件"].firstMatch
        XCTAssertTrue(relax.waitForExistence(timeout: 8))
        relax.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(cursor.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Unexpected global flow result"].exists)

        try selectSubscriptions()
        let restored = app.staticTexts[anchorLabel].firstMatch
        let visibleAgain = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == YES"), object: restored)
        XCTAssertEqual(XCTWaiter.wait(for: [visibleAgain], timeout: 7), .completed,
                       "Expected \(anchorLabel) at \(anchorY), got \(restored.frame). \(app.debugDescription)")
        XCTAssertEqual(restored.frame.midY, anchorY, accuracy: 2)
        XCTAssertFalse(app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch.exists,
                       "Returning to the retained source must not focus its restored search field.")
    }

    @MainActor func testLoadingAndRetryKeepWatchedSearchAvailable() throws {
        let app = try launchShortWatched("retry")
        let loading = app.staticTexts["正在加载…"].firstMatch
        XCTAssertTrue(loading.waitForExistence(timeout: 4))
        XCTAssertTrue(watchedField(in: app).isHittable, "Loading must not block search.")
        try openAndCloseAdvanced(in: app)
        let retry = app.buttons["重试"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 18))
        XCTAssertTrue(watchedField(in: app).isHittable, "Error must not block search.")
        retry.tap()
        let result = app.staticTexts["Single watched result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.65))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.30))
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(watchedField(in: app).isHittable, "A bounce on a short list must not hide search.")
        try submitScopedQuery(in: app)
    }

    @MainActor func testEmptyWatchedListKeepsAdvancedAndScopeAvailable() throws {
        let app = try launchShortWatched("empty")
        XCTAssertTrue(app.staticTexts["订阅里还没有内容"].firstMatch.waitForExistence(timeout: 6))
        try openAndCloseAdvanced(in: app)
        try submitScopedQuery(in: app)
    }

    @MainActor private func launchShortWatched(_ scenario: String) throws -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SHORT_WATCHED"] = scenario
        app.launchEnvironment["EH_FIXTURE_SEARCH_SCOPE"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        let choices = app.buttons.matching(NSPredicate(format: "label == %@", "订阅"))
        try XCTUnwrap(choices.allElementsBoundByIndex.first(where: \.isHittable)).tap()
        return app
    }

    @MainActor private func watchedField(in app: XCUIApplication) -> XCUIElement {
        let fields = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "搜索订阅"))
        return fields.allElementsBoundByIndex.first(where: \.isHittable) ?? fields.firstMatch
    }

    @MainActor private func openAndCloseAdvanced(in app: XCUIApplication) throws {
        let entries = app.buttons.matching(identifier: "gallery-advanced-options")
        try XCTUnwrap(entries.allElementsBoundByIndex.first(where: \.isHittable)).tap()
        let bar = app.navigationBars["搜索选项"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        bar.buttons["advanced-search-back"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
    }

    @MainActor private func submitScopedQuery(in app: XCUIApplication) throws {
        let field = watchedField(in: app)
        XCTAssertTrue(field.isHittable)
        field.tap()
        let focused = app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 5))
        focused.typeText("offlineparity\n")
        XCTAssertTrue(app.staticTexts["Scoped fixture result"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Global fixture result"].exists)
    }
}
