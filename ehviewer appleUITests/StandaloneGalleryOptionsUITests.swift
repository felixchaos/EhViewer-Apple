import XCTest

final class StandaloneGalleryOptionsUITests: XCTestCase {
    @MainActor func testPushedListOnlyStagesOptionsOnApply() {
        let app = openPushedList()
        let original = app.staticTexts["Synthetic Gallery"].firstMatch
        let four = app.staticTexts["Synthetic rating 4"].firstMatch
        let five = app.staticTexts["Synthetic rating 5"].firstMatch
        let sheet = app.navigationBars["搜索选项"]

        openOptions(in: app)
        app.switches["advanced-search-enable"].firstMatch.tap()
        let minimumRating = app.buttons["advanced-search-minimum-rating"].firstMatch
        reveal(minimumRating, in: app)
        minimumRating.tap()
        chooseRating(2, next: 4, in: app)
        sheet.buttons["应用"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        leaveSearchFocus(in: app)
        XCTAssertTrue(original.isHittable, "Apply on a standalone list must not submit a request.")
        XCTAssertFalse(four.exists)
        submit(in: app)
        XCTAssertTrue(four.waitForExistence(timeout: 8))

        openOptions(in: app)
        chooseRating(4, next: 5, in: app)
        sheet.buttons["取消"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        submit(in: app)
        XCTAssertTrue(four.waitForExistence(timeout: 8))
        XCTAssertFalse(five.exists)

        openOptions(in: app)
        chooseRating(4, next: 5, in: app)
        let grabberArea = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.10))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.92))
        grabberArea.press(forDuration: 0.05, thenDragTo: bottom)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        submit(in: app)
        XCTAssertTrue(four.waitForExistence(timeout: 8))
        XCTAssertFalse(five.exists, "Swipe dismissal must not retain the draft.")
        openOptions(in: app)
        reveal(app.advancedRating(4), in: app)
        XCTAssertFalse(app.advancedRating(5).exists)
        sheet.buttons["取消"].tap()
    }

    @MainActor func testPushedListUsesSharedDownloadAndFavoritePickers() {
        let app = openPushedList()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        let downloadPicker = app.navigationBars["下载到"]
        let favoritePicker = app.navigationBars["选择收藏夹"]

        row.press(forDuration: 0.8)
        app.buttons["gallery-row-download"].firstMatch.tap()
        XCTAssertTrue(downloadPicker.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Fixture download label"].firstMatch.exists)
        downloadPicker.buttons["取消"].tap()
        XCTAssertTrue(downloadPicker.waitForNonExistence(timeout: 5))

        row.press(forDuration: 0.8)
        app.buttons["gallery-row-favorite"].firstMatch.tap()
        XCTAssertTrue(favoritePicker.waitForExistence(timeout: 6))
        favoritePicker.buttons["取消"].tap()
        XCTAssertTrue(favoritePicker.waitForNonExistence(timeout: 5))

        row.press(forDuration: 0.8)
        app.buttons["gallery-row-favorite"].firstMatch.tap()
        XCTAssertTrue(favoritePicker.waitForExistence(timeout: 6), "Cancel must not add the gallery or change the default.")
        app.buttons["本地收藏"].firstMatch.tap()
        XCTAssertTrue(favoritePicker.waitForNonExistence(timeout: 5))
        row.press(forDuration: 0.8)
        let removeFavorite = app.buttons["gallery-row-favorite"].firstMatch
        XCTAssertTrue(removeFavorite.waitForExistence(timeout: 5))
        XCTAssertEqual(removeFavorite.label, "取消收藏")
    }

    @MainActor func testManualJumpReplacesRowsAndNextCursorKeepsTheSearch() {
        XCUIDevice.shared.orientation = .portrait
        let app = openPushedList(manualJump: true)
        let original = app.staticTexts["Search result before jump"].firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 8))

        let entry = app.buttons["gallery-list-jump"].firstMatch
        XCTAssertTrue(entry.isHittable, app.debugDescription)
        entry.tap()
        let jump = app.navigationBars["跳页"].buttons["跳转"].firstMatch
        XCTAssertTrue(jump.waitForExistence(timeout: 6))
        jump.tap()

        let updated = app.staticTexts["Manual jump result"].firstMatch
        let following = app.staticTexts["Same search next page"].firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 8), app.debugDescription)
        if !following.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(following.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(original.exists)
        XCTAssertFalse(app.staticTexts["Lost query on next page"].exists)
        XCTAssertEqual(searchField(in: app).value as? String, "neutral route")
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

    @MainActor private func openOptions(in app: XCUIApplication) {
        let options = app.topScene.buttons["gallery-advanced-options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        XCTAssertTrue(options.isHittable)
        options.tap()
        XCTAssertTrue(app.navigationBars["搜索选项"].waitForExistence(timeout: 6))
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

    @MainActor private func searchField(in app: XCUIApplication) -> XCUIElement {
        let fields = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "搜索标签或标题"))
        let visible = fields.allElementsBoundByIndex.first(where: \.isHittable)
        XCTAssertNotNil(visible)
        return visible ?? fields.firstMatch
    }

    @MainActor private func leaveSearchFocus(in app: XCUIApplication) {
        let cancel = app.buttons["取消"].firstMatch
        if cancel.isHittable { cancel.tap() }
    }

    @MainActor private func submit(in app: XCUIApplication) {
        let field = searchField(in: app)
        XCTAssertTrue(field.isHittable, app.debugDescription)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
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
