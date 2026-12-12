import XCTest

/// GalleryPreviewsScene's ContentLayout: the first load, its tips, and the pages at either end.
/// The fixture's gallery has 40 images on five preview pages of eight.
final class GalleryPreviewsSceneUITests: XCTestCase {
    @MainActor private func openPreviews(_ environment: [String: String] = [:]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DEEP_READER_DIRECTORY"] = "1"
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launch()
        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 10), app.debugDescription)
        app.tapToPushScene(gallery)
        let all = app.buttons["gallery-detail-all-previews"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 7), app.debugDescription)
        for _ in 0..<8 where !all.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(all.isHittable, app.debugDescription)
        app.tapToPushScene(all)
        return app
    }

    /// onGetException before any preview: the readable error in the tip; a tap refreshes.
    @MainActor func testFirstLoadFailureShowsTheTipWhichRetries() {
        continueAfterFailure = false
        let app = openPreviews(["EH_FIXTURE_PREVIEW_PAGES": "fail-once"])
        let tip = app.descendants(matching: .any)["gallery-previews-tip"].firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(tip.label.contains("超时"), tip.label)
        XCTAssertFalse(app.buttons["gallery-preview-image-1"].exists)
        tip.tap()
        XCTAssertTrue(app.buttons["gallery-preview-image-1"].waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertFalse(tip.exists)
    }

    /// A page without previews shows ContentHelper's default empty string.
    @MainActor func testNoPreviewsShowTheDefaultEmptyTip() {
        continueAfterFailure = false
        let app = openPreviews(["EH_FIXTURE_PREVIEW_PAGES": "empty"])
        let tip = app.descendants(matching: .any)["gallery-previews-tip"].firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(tip.label, "No hint")
    }

    /// The scroll listener: at the bottom the next preview page is added under the grid.
    @MainActor func testTheBottomOfTheGridLoadsTheNextPage() {
        continueAfterFailure = false
        let app = openPreviews()
        let first = app.buttons["gallery-preview-image-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 6), app.debugDescription)
        let ninth = app.buttons["gallery-preview-image-9"]
        for _ in 0..<6 where !ninth.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(ninth.waitForExistence(timeout: 6), app.debugDescription)
        let seventeenth = app.buttons["gallery-preview-image-17"]
        for _ in 0..<8 where !seventeenth.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(seventeenth.waitForExistence(timeout: 6), app.debugDescription)
    }

    /// 跳页 to a page away from the loaded ones shows that page alone; a pull at the top then
    /// adds the page before it above the rows. Preview pages 2 and 3 are unavailable here, so
    /// the bottom stops after the first page.
    @MainActor func testPullAtTheTopOfALaterPageLoadsThePageBefore() {
        continueAfterFailure = false
        let app = openPreviews(["EH_FIXTURE_PREVIEW_PAGES": "fast", "EH_FIXTURE_GRID_DIRECT_JUMP": "1"])
        XCTAssertTrue(app.buttons["gallery-preview-image-1"].waitForExistence(timeout: 6), app.debugDescription)
        app.buttons["gallery-preview-batch-open"].tap()
        let slider = app.sliders["gallery-preview-batch-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        XCTAssertEqual(slider.value as? String, "1")
        slider.adjust(toNormalizedSliderPosition: 1)
        XCTAssertEqual(slider.value as? String, "5")
        app.buttons["gallery-preview-batch-apply"].tap()
        let lastPage = app.buttons["gallery-preview-image-33"]
        XCTAssertTrue(lastPage.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertFalse(app.buttons["gallery-preview-image-1"].exists)
        XCTAssertFalse(app.buttons["gallery-preview-image-32"].exists)

        let grid = app.scrollViews["gallery-previews-grid"].firstMatch
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            .press(forDuration: 0.05,
                   thenDragTo: grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["gallery-preview-image-32"].waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(lastPage.exists)
        XCTAssertFalse(app.buttons["gallery-preview-image-24"].exists, "Only the page before is added.")
    }
}
