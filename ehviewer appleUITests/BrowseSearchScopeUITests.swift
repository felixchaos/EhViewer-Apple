import XCTest

final class BrowseSearchScopeUITests: XCTestCase {
    @MainActor func testSubscriptionKeywordUsesWatchedEndpoint() {
        continueAfterFailure = false
        let app = launch()
        app.buttons["订阅"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Synthetic subscription origin"].waitForExistence(timeout: 8))
        typeKeyword(in: app, submit: true)
        XCTAssertTrue(app.staticTexts["Scoped fixture result"].waitForExistence(timeout: 8),
                      "Submitting in Subscriptions must request /watched with the keyword.")
        XCTAssertFalse(app.staticTexts["Global fixture result"].exists)
    }

    @MainActor func testExplicitFullSiteSearchFromSubscriptionUsesGlobalEndpoint() {
        continueAfterFailure = false
        let app = launch()
        app.buttons["订阅"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Synthetic subscription origin"].waitForExistence(timeout: 8))
        typeKeyword(in: app, submit: false)
        let global = app.buttons["浏览-搜全站"]
        XCTAssertTrue(global.waitForExistence(timeout: 6))
        global.tap()
        XCTAssertTrue(app.staticTexts["Global fixture result"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Scoped fixture result"].exists)
    }

    @MainActor func testHomeKeywordRemainsGlobal() {
        continueAfterFailure = false
        let app = launch()
        typeKeyword(in: app, submit: true)
        XCTAssertTrue(app.staticTexts["Global fixture result"].waitForExistence(timeout: 8))
    }

    @MainActor func testAdvancedEditorBackRestoresFormThenScrolledGallery() throws {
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
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide gallery")
        let card = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let anchor = card.frame
        let options = openAdvanced(in: app)
        let entry = app.buttons["advanced-search-query-open"]
        entry.tap()
        let field = app.textFields["advanced-search-query-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("draft")
        let clear = app.buttons["advanced-search-query-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout: 5))
        field.typeText("kept")
        options.buttons["advanced-search-back"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertEqual(entry.label, "kept")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Normal Search"].isHittable)
        options.buttons["advanced-search-back"].tap()
        XCTAssertTrue(options.waitForNonExistence(timeout: 6))
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(card.frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testAdvancedBlankFiveStarSearchPreservesNumberedPagination() {
        continueAfterFailure = false
        let app = launch()
        let options = openAdvanced(in: app)
        app.switches["Enable advance options"].firstMatch.tap()
        let minimum = app.buttons["Minimum Rating:"].firstMatch
        reveal(minimum, in: app)
        minimum.tap()
        let current = app.buttons["2 stars"].firstMatch
        reveal(current, in: app)
        current.tap()
        app.buttons["5 stars"].firstMatch.tap()
        options.buttons["应用"].tap()
        XCTAssertTrue(app.staticTexts["Synthetic rating 5"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Synthetic rating 5 numbered page"].waitForExistence(timeout: 8))
    }

    @MainActor func testAdvancedWatchedSearchUsesOnePageBoundWithoutKeyword() {
        continueAfterFailure = false
        let app = launch()
        app.buttons["订阅"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Synthetic subscription origin"].waitForExistence(timeout: 8))
        let options = openAdvanced(in: app)
        app.switches["Enable advance options"].firstMatch.tap()
        let pages = app.buttons["Pages:"].firstMatch
        reveal(pages, in: app)
        pages.tap()
        let from = app.textFields["from"].firstMatch
        reveal(from, in: app)
        from.tap()
        from.typeText("17")
        options.buttons["应用"].tap()
        XCTAssertTrue(app.staticTexts["Watched open-ended page range"].waitForExistence(timeout: 8))
    }

    @MainActor func testAdvancedHistoryAndTagEditDraftWithoutSubmitting() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SEARCH_SCOPE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_DRAFT"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        let tabs = app.buttons.matching(NSPredicate(format: "label == %@", "订阅"))
        try XCTUnwrap(tabs.allElementsBoundByIndex.first(where: \.isHittable)).tap()
        XCTAssertTrue(app.staticTexts["Synthetic subscription origin"].waitForExistence(timeout: 8))
        let options = openAdvanced(in: app)
        app.switches["Enable advance options"].firstMatch.tap()
        let pages = app.buttons["Pages:"].firstMatch
        reveal(pages, in: app)
        pages.tap()
        let from = app.textFields["from"].firstMatch
        reveal(from, in: app)
        from.tap()
        from.typeText("17")

        let entry = app.buttons["advanced-search-query-open"]
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        let field = app.textFields["advanced-search-query-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let rows = app.buttons.matching(identifier: "advanced-query-history")
        XCTAssertTrue(rows["unrelated-history"].firstMatch.waitForExistence(timeout: 5))
        field.typeText("draft")
        XCTAssertFalse(rows["unrelated-history"].firstMatch.exists)
        let removed = rows["draft-remove"].firstMatch
        XCTAssertTrue(removed.isHittable)
        removed.press(forDuration: 0.8)
        XCTAssertTrue(removed.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "draft")

        rows["draft-kept"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, "draft-kept")
        XCTAssertTrue(options.isHittable)
        XCTAssertFalse(app.staticTexts["Unexpected draft request"].exists)
        field.typeText(" fixt")
        let tag = app.buttons["advanced-query-tag"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        tag.tap()
        XCTAssertEqual((field.value as? String)?.trimmingCharacters(in: .whitespaces), "draft-kept f:fixturetag$")
        options.buttons["advanced-search-back"].tap()
        XCTAssertEqual(entry.label.trimmingCharacters(in: .whitespaces), "draft-kept f:fixturetag$")
        XCTAssertEqual(from.value as? String, "17")
        XCTAssertFalse(app.staticTexts["Unexpected draft request"].exists)
        options.buttons["应用"].tap()
        XCTAssertTrue(app.staticTexts["Only one watched draft request"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Unexpected draft request"].exists)
    }

    @MainActor @discardableResult private func openAdvanced(in app: XCUIApplication) -> XCUIElement {
        let advanced = app.buttons.matching(identifier: "gallery-advanced-options")
            .allElementsBoundByIndex.first(where: \.isHittable) ?? app.buttons["gallery-advanced-options"].firstMatch
        XCTAssertTrue(advanced.waitForExistence(timeout: 6))
        advanced.tap()
        let options = app.navigationBars["搜索选项"]
        XCTAssertTrue(options.waitForExistence(timeout: 6), app.debugDescription)
        return options
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.78))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.38))
        for _ in 0..<5 where !element.isHittable {
            bottom.press(forDuration: 0.08, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0)
        }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }

    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SEARCH_SCOPE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_SEARCH"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        return app
    }

    @MainActor private func typeKeyword(in app: XCUIApplication, submit: Bool) {
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        let focused = app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 5))
        focused.typeText(submit ? "offlineparity\n" : "offlineparity")
    }
}
