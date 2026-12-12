import XCTest

final class StandaloneGalleryOptionsUITests: XCTestCase {
    /// GalleryListScene STATE_SEARCH: the panel changes nothing until its search FAB runs, and
    /// ← and a keyword search keep the panel's state for next time (Android keeps the
    /// SearchLayout view).
    @MainActor func testPushedListOnlyStagesOptionsOnApply() {
        let app = openPushedList()
        // The home list under the pushed one has its own Synthetic Gallery row.
        let original = app.topScene.staticTexts["Synthetic Gallery"].firstMatch
        let four = app.topScene.staticTexts["Synthetic rating 4"].firstMatch
        let five = app.topScene.staticTexts["Synthetic rating 5"].firstMatch

        app.openListSearchPanel()
        app.switches["advanced-search-enable"].firstMatch.tap()
        let minimumRating = app.buttons["advanced-search-minimum-rating"].firstMatch
        reveal(minimumRating, in: app)
        minimumRating.tap()
        chooseRating(2, next: 4, in: app)
        app.exitListSearch()
        XCTAssertTrue(app.topScene.descendants(matching: .any)["search-layout"].waitForNonExistence(timeout: 5))
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: original)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 5), .completed,
                       "Leaving the panel must not submit a request. \(app.debugDescription)")
        XCTAssertFalse(four.exists)

        app.openListSearchPanel()
        reveal(app.advancedRating(4), in: app)
        app.runListSearch()
        XCTAssertTrue(four.waitForExistence(timeout: 8))
        XCTAssertFalse(app.topScene.descendants(matching: .any)["search-layout"].exists)

        app.openListSearchPanel()
        chooseRating(4, next: 5, in: app)
        app.exitListSearch()
        submit(in: app)
        // GalleryListScene.onApplySearch outside the panel: mUrlBuilder.reset() drops every option.
        XCTAssertTrue(four.waitForNonExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(five.exists, "A keyword search uses neither the applied options nor the panel's draft.")
        // GLS.onUpdateUrlBuilder moves only the mode radio: the panel still holds 5.
        app.openListSearchPanel()
        reveal(app.advancedRating(5), in: app)
        XCTAssertFalse(app.advancedRating(4).exists)
        app.exitListSearch()
    }

    @MainActor func testPushedListUsesSharedDownloadAndFavoritePickers() {
        let app = openPushedList()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        // CommonOperations.startDownload's 下载 label dialog, when labels exist and none is remembered.
        let labelDialog = app.descendants(matching: .any)["download-label-dialog"].firstMatch
        // CommonOperations.addToFavorites' 添加收藏 list dialog; a tap outside cancels it.
        let favoritePicker = app.descendants(matching: .any)["favorite-slot-dialog"].firstMatch

        row.press(forDuration: 0.8)
        let download = app.buttons["gallery-row-download"].firstMatch
        XCTAssertTrue(download.waitForExistence(timeout: 5), app.debugDescription)
        if download.label == "删除下载" {
            // The reader fixtures on the same simulator download this Synthetic Gallery; then
            // Android's item is 删除下载, confirmed by 移除下载项 (cancelled here).
            download.tap()
            let confirm = app.buttons["gallery-row-download-remove-confirm"].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 6), app.debugDescription)
            app.tapOutsideDialog()
            XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        } else {
            download.tap()
            if labelDialog.waitForExistence(timeout: 4) {
                app.tapOutsideDialog()
                XCTAssertTrue(labelDialog.waitForNonExistence(timeout: 5))
            } else {
                XCTAssertTrue(app.waitForToast("已添加至下载列表"), app.debugDescription)
            }
        }

        row.press(forDuration: 0.8)
        app.buttons["gallery-row-favorite"].firstMatch.tap()
        XCTAssertTrue(favoritePicker.waitForExistence(timeout: 6))
        app.tapOutsideDialog()
        XCTAssertTrue(favoritePicker.waitForNonExistence(timeout: 5))

        row.press(forDuration: 0.8)
        app.buttons["gallery-row-favorite"].firstMatch.tap()
        XCTAssertTrue(favoritePicker.waitForExistence(timeout: 6), "Cancel must not add the gallery or change the default.")
        app.buttons["favorite-slot-dialog-item-0"].firstMatch.tap()
        XCTAssertTrue(favoritePicker.waitForNonExistence(timeout: 5))
        // DelegateFavoriteCallback → add_to_favorite_success, for 本地收藏 as for a cloud folder.
        XCTAssertTrue(app.waitForToast("已添加至收藏"), app.debugDescription)
        row.press(forDuration: 0.8)
        let removeFavorite = app.buttons["gallery-row-favorite"].firstMatch
        XCTAssertTrue(removeFavorite.waitForExistence(timeout: 5))
        XCTAssertEqual(removeFavorite.label, "移除收藏")
    }

    @MainActor func testManualJumpReplacesRowsAndNextCursorKeepsTheSearch() {
        XCUIDevice.shared.orientation = .portrait
        let app = openPushedList(manualJump: true)
        let original = app.staticTexts["Search result before jump"].firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 8))

        // A cursor-paged list opens the date jump selector (GalleryListScene.showDateJumpDialog).
        app.tapListFab("go-to")
        let node = app.buttons["gallery-list-date-jump-1d"].firstMatch
        XCTAssertTrue(node.waitForExistence(timeout: 6), app.debugDescription)
        node.tap()
        app.buttons["gallery-list-date-jump-go"].firstMatch.tap()

        let updated = app.staticTexts["Manual jump result"].firstMatch
        let following = app.staticTexts["Same search next page"].firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 8), app.debugDescription)
        if !following.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(following.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(original.exists)
        XCTAssertFalse(app.staticTexts["Lost query on next page"].exists)
        // Android titles a keyword list with its keyword (GalleryListScene.getSuitableTitle).
        XCTAssertEqual(app.topScene.buttons["search-bar-title"].firstMatch.label, "neutral route")
    }

    /// ContentLayout.onRefresh: rows that start after the first page (here a date jump's
    /// result) get the page before them on a pull at the top, above the rows already shown.
    @MainActor func testPullAtTopAfterJumpLoadsThePreviousPageAbove() {
        XCUIDevice.shared.orientation = .portrait
        let app = openPushedList(manualJump: true)
        app.tapListFab("go-to")
        let node = app.buttons["gallery-list-date-jump-1d"].firstMatch
        XCTAssertTrue(node.waitForExistence(timeout: 6), app.debugDescription)
        node.tap()
        app.buttons["gallery-list-date-jump-go"].firstMatch.tap()
        let jumped = app.topScene.staticTexts["Manual jump result"].firstMatch
        XCTAssertTrue(jumped.waitForExistence(timeout: 8), app.debugDescription)

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
        let previous = app.topScene.staticTexts["Page before jump result"].firstMatch
        XCTAssertTrue(previous.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(jumped.exists, "The rows already shown stay under the previous page.")
        XCTAssertLessThan(previous.frame.minY, jumped.frame.minY)
        XCTAssertFalse(app.topScene.staticTexts["Search result before jump"].exists, "A pull here is not a reload.")
    }

    @MainActor private func openPushedList(manualJump: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        if manualJump {
            app.launchEnvironment["EH_FIXTURE_LIST_JUMP"] = "1"
            app.launchArguments += ["-list_mode", "0"]
        } else {
            app.launchEnvironment["EH_FIXTURE_ADVANCED_SEARCH"] = "1"
        }
        app.launchEnvironment["EH_FIXTURE_STANDALONE_LIST"] = "1"
        app.launch()
        let entry = app.buttons["Fixture standalone list"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        let title = manualJump ? "Search result before jump" : "Synthetic Gallery"
        XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 8))
        return app
    }

    @MainActor private func chooseRating(_ current: Int, next: Int, in app: XCUIApplication) {
        let rating = app.advancedRating(current)
        reveal(rating, in: app)
        rating.tap()
        app.advancedRating(next).tap()
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        if !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.waitForExistence(timeout: 5))
    }

    /// Resubmits the list's keyword from the SearchBar, as Android's search state does.
    @MainActor private func submit(in app: XCUIApplication) {
        let field = app.beginListSearch()
        XCTAssertTrue(field.isHittable, app.debugDescription)
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        }
        let focused = app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch
        if !focused.waitForExistence(timeout: 4) {
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.name = "Standalone focus after tapping the visible field"
            capture.lifetime = .keepAlways
            add(capture)
        }
        XCTAssertTrue(focused.exists, app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4), app.debugDescription)
        focused.typeText("\n")
    }
}
