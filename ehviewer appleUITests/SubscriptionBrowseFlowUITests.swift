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
            app.openDrawerDestination("subscription")
        }
        func focusWatchedField(applied: String? = nil) throws -> XCUIElement {
            let field = app.beginListSearch()
            if let applied { XCTAssertEqual(field.value as? String, applied) }
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true {
                field.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
            }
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
        // Android SearchBarMover: scrolling down moves the SearchBar card off the top.
        // XCTest still lists the hidden card, so check that it left the touchable screen.
        let cardTitle = app.topScene.buttons["search-bar-title"].firstMatch
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: cardTitle)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 3), .completed,
                       "Advancing through a long list should hide its search bar.")
        let restoreStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.48))
        let restoreEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.55))
        restoreStart.press(forDuration: 0.08, thenDragTo: restoreEnd, withVelocity: .slow, thenHoldForDuration: 0)
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: cardTitle)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 3), .completed,
                       "A downward drag away from the top must restore the search bar.")
        let visible = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Watched origin row "))
        let anchor = try XCTUnwrap(visible.allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.midY > app.frame.height * 0.38 && $0.frame.midY < app.frame.height * 0.66
                && $0.label != "Watched origin row 1"
        })
        let anchorY = anchor.frame.midY

        // Android STATE_SEARCH: the panel takes the list's place under the SearchBar.
        let panel = app.openListSearchPanel()
        let enable = app.switches["advanced-search-enable"].firstMatch
        let initialFilter = enable.value as? String
        enable.tap()
        let draftFilter = enable.value as? String
        XCTAssertNotEqual(draftFilter, initialFilter)
        app.typeInListSearchField("fixtureflow")
        let suggestions = XCTAttachment(screenshot: app.screenshot())
        suggestions.name = "Compact search panel — editing"
        suggestions.lifetime = .keepAlways
        add(suggestions)
        XCTAssertEqual(app.topScene.textFields["browse-query-field"].firstMatch.value as? String, "fixtureflow")
        XCTAssertEqual(enable.value as? String, draftFilter)
        // ← leaves search without applying the panel or the typed keyword.
        app.exitListSearch()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 6))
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

        // The applied keyword titles the list and refills the field; the panel starts from it.
        _ = try focusWatchedField(applied: "fixtureflow")
        app.exitListSearch()
        app.openListSearchPanel()
        XCTAssertEqual(app.topScene.textFields["browse-query-field"].firstMatch.value as? String, "fixtureflow")
        app.switches["advanced-search-enable"].firstMatch.tap()
        let rating = app.buttons["advanced-search-minimum-rating"].firstMatch
        if !rating.isHittable { app.swipeUp() }
        XCTAssertTrue(rating.waitForExistence(timeout: 5))
        rating.tap()
        let stars = app.advancedRating(2)
        if !stars.isHittable { app.swipeUp() }
        stars.tap()
        app.advancedRating(4).tap()
        app.runListSearch()
        // Android's empty tip offers no relaxing action; the search panel undoes the filter.
        XCTAssertTrue(app.staticTexts["什么都没有找到"].firstMatch.waitForExistence(timeout: 8))
        app.openListSearchPanel()
        app.switches["advanced-search-enable"].firstMatch.tap()
        app.runListSearch()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(cursor.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Unexpected global flow result"].exists)

        // 订阅 in the drawer starts the plain list again from its top, as Android's
        // onNavigationItemSelected builds a new ListUrlBuilder; the search is left behind.
        try selectSubscriptions()
        let firstRow = app.topScene.staticTexts["Watched origin row 1"].firstMatch
        let visibleAgain = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == YES"), object: firstRow)
        XCTAssertEqual(XCTWaiter.wait(for: [visibleAgain], timeout: 7), .completed, app.debugDescription)
        XCTAssertFalse(first.exists)
        XCTAssertEqual(app.topScene.buttons["search-bar-title"].firstMatch.label, "订阅")
        XCTAssertFalse(app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch.exists,
                       "Returning to the source must not focus its search field.")
    }

    @MainActor func testLoadingAndRetryKeepWatchedSearchAvailable() throws {
        let app = try launchShortWatched("retry")
        let loading = app.descendants(matching: .any)["正在加载…"].firstMatch
        XCTAssertTrue(loading.waitForExistence(timeout: 4))
        XCTAssertTrue(searchTitle(in: app).isHittable, "Loading must not block search.")
        try openAndCloseAdvanced(in: app)
        // Android's tip view: a tap on the tip retries (GalleryListScene's ContentHelper).
        let retry = app.descendants(matching: .any)["eh-tip"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 18))
        XCTAssertTrue(searchTitle(in: app).isHittable, "Error must not block search.")
        retry.tap()
        let result = app.staticTexts["Single watched result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.65))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.30))
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(searchTitle(in: app).waitForExistence(timeout: 3) && searchTitle(in: app).isHittable,
                      "A bounce on a short list must not hide search.")
        try submitScopedQuery(in: app)
    }

    @MainActor func testEmptyWatchedListKeepsAdvancedAndScopeAvailable() throws {
        let app = try launchShortWatched("empty")
        XCTAssertTrue(app.staticTexts["什么都没有找到"].firstMatch.waitForExistence(timeout: 6))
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
        app.openDrawerDestination("subscription")
        return app
    }

    /// The SearchBar card's title, which turns into the search field when tapped.
    @MainActor private func searchTitle(in app: XCUIApplication) -> XCUIElement {
        app.topScene.buttons["search-bar-title"].firstMatch
    }

    @MainActor private func openAndCloseAdvanced(in app: XCUIApplication) throws {
        let panel = app.openListSearchPanel()
        app.exitListSearch()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
    }

    @MainActor private func submitScopedQuery(in app: XCUIApplication) throws {
        app.searchList("offlineparity")
        XCTAssertTrue(app.staticTexts["Scoped fixture result"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Global fixture result"].exists)
    }
}
