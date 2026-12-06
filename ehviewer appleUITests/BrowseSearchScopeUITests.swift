import XCTest

final class BrowseSearchScopeUITests: XCTestCase {
    @MainActor func testSubscriptionKeywordUsesWatchedEndpoint() {
        continueAfterFailure = false
        let app = launch(listMode: 2)
        app.buttons["订阅"].firstMatch.tap()
        XCTAssertTrue(gallery(named: "Synthetic subscription origin", in: app).waitForExistence(timeout: 8))
        typeKeyword(in: app, submit: true, placeholder: "搜索订阅")
        XCTAssertTrue(gallery(named: "Scoped fixture result", in: app).waitForExistence(timeout: 8),
                      "Submitting in Subscriptions must request /watched with the keyword.")
        XCTAssertFalse(gallery(named: "Global fixture result", in: app).exists)
    }

    @MainActor func testExplicitFullSiteSearchFromSubscriptionUsesGlobalEndpoint() {
        continueAfterFailure = false
        let app = launch(listMode: 2)
        app.buttons["订阅"].firstMatch.tap()
        XCTAssertTrue(gallery(named: "Synthetic subscription origin", in: app).waitForExistence(timeout: 8))
        typeKeyword(in: app, submit: false, placeholder: "搜索订阅")
        let global = app.buttons["浏览-搜全站"]
        XCTAssertTrue(global.waitForExistence(timeout: 6))
        global.tap()
        XCTAssertTrue(gallery(named: "Global fixture result", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(gallery(named: "Scoped fixture result", in: app).exists)
    }

    @MainActor func testHomeKeywordRemainsGlobal() {
        continueAfterFailure = false
        let app = launch()
        typeKeyword(in: app, submit: true)
        XCTAssertTrue(gallery(named: "Global fixture result", in: app).waitForExistence(timeout: 8))
    }

    @MainActor func testNarrowPaneKeepsSearchAndDrawerReachable() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launch(listMode: 2, paneWidth: 320)
        let field = app.textFields["browse-query-field"].firstMatch
        let advanced = app.buttons["gallery-advanced-options"].firstMatch
        let drawer = app.buttons["gallery-right-drawer-open"].firstMatch
        let bottomBar = app.otherElements["workspace-floating-tabs"].firstMatch
        XCTAssertTrue(field.isHittable && advanced.isHittable && drawer.isHittable && bottomBar.isHittable,
                      app.debugDescription)
        XCTAssertLessThanOrEqual(drawer.frame.maxX - field.frame.minX, 320)
        XCTAssertEqual(field.placeholderValue, "搜索")
        drawer.tap()
        let close = app.buttons["gallery-right-drawer-close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 6), app.debugDescription)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        typeKeyword(in: app, submit: true, placeholder: "搜索")
        XCTAssertTrue(gallery(named: "Global fixture result", in: app).waitForExistence(timeout: 8))
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testWideListSubscriptionSearchKeepsOnlyTheActiveField() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch(listMode: 0)
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide iPhone layout")
        let field = app.textFields["browse-query-field"].firstMatch
        XCTAssertEqual(field.placeholderValue, "搜索标签或标题")
        let subscription = app.buttons.matching(identifier: "订阅").allElementsBoundByIndex
            .first(where: \.isHittable) ?? app.buttons["订阅"].firstMatch
        subscription.tap()
        XCTAssertTrue(gallery(named: "Synthetic subscription origin", in: app).waitForExistence(timeout: 8))
        typeKeyword(in: app, submit: true, placeholder: "搜索订阅")
        XCTAssertTrue(gallery(named: "Scoped fixture result", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(gallery(named: "Global fixture result", in: app).exists)
        XCTAssertEqual(app.textFields.matching(identifier: "browse-query-field").count, 1)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testAdvancedEditorBackRestoresFormThenScrolledGallery() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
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
        app.buttons["advanced-search-return-to-options"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertEqual(entry.label, "kept")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["advanced-search-normal-title"].isHittable)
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
        app.switches["advanced-search-enable"].firstMatch.tap()
        let minimum = app.buttons["advanced-search-minimum-rating"].firstMatch
        reveal(minimum, in: app)
        minimum.tap()
        let current = app.advancedRating(2)
        reveal(current, in: app)
        current.tap()
        app.advancedRating(5).tap()
        options.buttons["应用"].tap()
        XCTAssertTrue(app.staticTexts["Synthetic rating 5"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Synthetic rating 5 numbered page"].waitForExistence(timeout: 8))
    }

    @MainActor func testChineseAdvancedWatchedSearchUsesOnePageBoundWithoutKeyword() {
        continueAfterFailure = false
        let app = launch(chinese: true)
        app.buttons["订阅"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Synthetic subscription origin"].waitForExistence(timeout: 8))
        let options = openAdvanced(in: app)
        XCTAssertEqual(app.staticTexts["advanced-search-normal-title"].label, "搜索范围")
        let mode = app.buttons["advanced-search-mode-1"]
        XCTAssertTrue(mode.isSelected)
        XCTAssertEqual(mode.label, "订阅搜索")
        let advanced = app.switches["advanced-search-enable"].firstMatch
        XCTAssertEqual(advanced.label, "启用高级选项")
        advanced.tap()
        let pages = app.buttons["advanced-search-page-range"].firstMatch
        reveal(pages, in: app)
        XCTAssertEqual(pages.label, "页数范围")
        pages.tap()
        let from = app.textFields["advanced-search-page-from"].firstMatch
        reveal(from, in: app)
        XCTAssertEqual(from.placeholderValue, "最少")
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
        app.switches["advanced-search-enable"].firstMatch.tap()
        let pages = app.buttons["advanced-search-page-range"].firstMatch
        reveal(pages, in: app)
        pages.tap()
        let from = app.textFields["advanced-search-page-from"].firstMatch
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

        let history = #"draft-kept l:"english$""#
        rows[history].firstMatch.tap()
        XCTAssertEqual(field.value as? String, history)
        XCTAssertTrue(rows[history].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(options.isHittable)
        XCTAssertFalse(app.staticTexts["Unexpected draft request"].exists)
        field.typeText(" ice cr")
        let tag = app.buttons["advanced-query-tag"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        tag.tap()
        let expected = #"draft-kept l:"english$" ice  c:"ice crown$""#
        XCTAssertEqual(field.value as? String, expected)
        app.buttons["advanced-search-return-to-options"].tap()
        XCTAssertEqual(entry.label, expected)
        XCTAssertEqual(from.value as? String, "17")
        XCTAssertFalse(app.staticTexts["Unexpected draft request"].exists)
        options.buttons["应用"].tap()
        XCTAssertTrue(app.staticTexts["Only one watched draft request"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Unexpected draft request"].exists)
    }

    @MainActor func testOrdinaryHistoryAndTrailingBlankTagWaitForSubmit() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SEARCH_SCOPE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_DRAFT"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        app.textFields.firstMatch.tap()
        let field = app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("l:")
        let history = #"l:"english$" ice"#
        let row = app.buttons.matching(identifier: "browse-query-history")[history].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertEqual(field.value as? String, history)
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Unexpected draft request"].exists)
        field.typeText(" cr ")
        let tag = app.buttons["browse-query-tag"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        tag.tap()
        XCTAssertEqual(field.value as? String, #"l:"english$" ice cr  c:"ice crown$""#)
        XCTAssertFalse(app.staticTexts["Confirmed ordinary draft request"].exists)
        XCTAssertFalse(app.staticTexts["Unexpected draft request"].exists)
        field.typeText("\n")
        XCTAssertTrue(app.staticTexts["Confirmed ordinary draft request"].waitForExistence(timeout: 8))
    }

    @MainActor func testAdvancedLinkOpensDetailAndBackKeepsWatchedDraft() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SEARCH_SCOPE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_SEARCH"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_LINK"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))
        let tabs = app.buttons.matching(NSPredicate(format: "label == %@", "订阅"))
        try XCTUnwrap(tabs.allElementsBoundByIndex.first(where: \.isHittable)).tap()
        XCTAssertTrue(app.staticTexts["Synthetic subscription origin"].waitForExistence(timeout: 8))
        let options = openAdvanced(in: app)
        app.switches["advanced-search-enable"].firstMatch.tap()
        let pages = app.buttons["advanced-search-page-range"].firstMatch
        reveal(pages, in: app)
        pages.tap()
        let from = app.textFields["advanced-search-page-from"].firstMatch
        reveal(from, in: app)
        from.tap()
        from.typeText("17")

        let entry = app.buttons["advanced-search-query-open"]
        let field = app.textFields["advanced-search-query-field"]
        let link = app.buttons["advanced-query-link"]
        let direct = "https://e-hentai.org/g/900010015101/a1b2c3d4e5/"
        let image = "https://exhentai.org/s/b2c3d4e5f6/900010015102-7"
        entry.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(direct)
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "gallery-detail-copy-title")
            .matching(NSPredicate(format: "label == %@", "Direct link fixture")).firstMatch.waitForExistence(timeout: 7), app.debugDescription)
        app.buttons["gallery-detail-back"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertEqual(entry.label, direct)
        XCTAssertEqual(from.value as? String, "17")
        XCTAssertFalse(field.exists)

        entry.tap()
        app.buttons["advanced-search-query-clear"].tap()
        field.tap()
        field.typeText(image)
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        let retry = app.buttons["gallery-link-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 6))
        retry.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "gallery-detail-copy-title")
            .matching(NSPredicate(format: "label == %@", "Resolved link fixture")).firstMatch.waitForExistence(timeout: 7), app.debugDescription)
        XCTAssertFalse(retry.exists)
        app.buttons["gallery-detail-back"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertEqual(entry.label, image)
        XCTAssertEqual(from.value as? String, "17")
        XCTAssertFalse(field.exists)

        entry.tap()
        app.buttons["advanced-search-query-clear"].tap()
        app.buttons["advanced-search-return-to-options"].tap()
        options.buttons["应用"].tap()
        XCTAssertTrue(app.staticTexts["Watched open-ended page range"].waitForExistence(timeout: 8))
    }

    @MainActor func testBrowseLinkOpensDetailThenReturnsToGallery() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SEARCH_SCOPE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_LINK"] = "1"
        app.launch()
        let origin = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(origin.waitForExistence(timeout: 8))
        app.textFields.firstMatch.tap()
        let focused = app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 5))
        focused.typeText("900010015101/a1b2c3d4e5")
        let link = app.buttons["browse-query-link"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "gallery-detail-copy-title")
            .matching(NSPredicate(format: "label == %@", "Direct link fixture")).firstMatch.waitForExistence(timeout: 7), app.debugDescription)
        app.buttons["gallery-detail-back"].tap()
        XCTAssertTrue(origin.waitForExistence(timeout: 6))
        XCTAssertTrue(origin.isHittable)
        XCTAssertFalse(link.exists)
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

    @MainActor private func launch(chinese: Bool = false, listMode: Int? = nil, paneWidth: Int? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SEARCH_SCOPE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_SEARCH"] = "1"
        if let listMode { app.launchArguments += ["-list_mode", String(listMode)] }
        if let paneWidth { app.launchEnvironment["EH_FIXTURE_PANE_WIDTH"] = String(paneWidth) }
        if chinese {
            app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        }
        app.launch()
        XCTAssertTrue(gallery(named: "Synthetic Gallery", in: app).waitForExistence(timeout: 8), app.debugDescription)
        return app
    }

    @MainActor private func gallery(named title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
    }

    @MainActor private func typeKeyword(in app: XCUIApplication, submit: Bool, placeholder: String = "搜索标签或标题") {
        let fields = app.textFields.matching(identifier: "browse-query-field")
        let field = fields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(fields.count, 1, app.debugDescription)
        XCTAssertEqual(app.textFields.count, 1, "A retained source must not expose its native field.")
        XCTAssertEqual(field.placeholderValue, placeholder)
        XCTAssertTrue(field.isHittable)
        field.tap()
        let focused = fields.matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 5), app.debugDescription)
        focused.typeText(submit ? "offlineparity\n" : "offlineparity")
    }
}

extension XCUIApplication {
    @MainActor func advancedRating(_ value: Int) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label IN %@", ["\(value) stars", "\(value) 星"])).firstMatch
    }
}
