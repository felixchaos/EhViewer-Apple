import XCTest

final class DetailTagLayoutUITests: XCTestCase {
    @MainActor func testDetailUploaderAndCategoryOpenIndependentListsAndReturn() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_TABLET_GRID"] = "1"
        app.launchEnvironment["EH_FIXTURE_DETAIL_LINKS"] = "1"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide gallery")
        let home = app.buttons["gallery-grid-900010000001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        let anchor = home.frame
        home.tap()

        let uploader = app.buttons["gallery-detail-uploader"].firstMatch
        let category = app.buttons["gallery-detail-category"].firstMatch
        XCTAssertTrue(uploader.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(category.isHittable)
        uploader.tap()
        let uploaderList = app.navigationBars["Fixture Artist"]
        XCTAssertTrue(uploaderList.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["gallery-grid-900010012001"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["gallery-grid-900010012002"].firstMatch.waitForExistence(timeout: 8),
                      "Pagination must keep the same uploader endpoint.")
        uploaderList.buttons.firstMatch.tap()
        XCTAssertTrue(uploader.isHittable)

        category.tap()
        let categoryList = app.navigationBars["Misc"]
        XCTAssertTrue(categoryList.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["gallery-grid-900010012003"].firstMatch.waitForExistence(timeout: 8),
                      "A category-only search must remain valid without a keyword.")
        XCTAssertFalse(app.buttons["gallery-grid-900010012001"].firstMatch.isHittable)
        categoryList.buttons.firstMatch.tap()
        XCTAssertTrue(category.isHittable)
        app.buttons["gallery-detail-back"].firstMatch.tap()
        XCTAssertTrue(home.isHittable)
        XCTAssertEqual(home.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(home.frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testLongGalleryTagWrapsWithinViewportWithoutClippingOtherTags() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LONG_DETAIL_TAGS"] = "1"
        app.launch()

        let gallery = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        gallery.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 8))

        let previous = app.buttons["fixture before long tag"].firstMatch
        let longTag = String(repeating: "fixture long tag ", count: 8) + "end"
        let oversized = app.buttons.matching(NSPredicate(format: "label == %@", longTag)).firstMatch
        let following = app.buttons["fixture after long tag"].firstMatch
        XCTAssertTrue(previous.waitForExistence(timeout: 8))
        XCTAssertTrue(oversized.waitForExistence(timeout: 8))
        XCTAssertTrue(following.waitForExistence(timeout: 8))

        let viewport = app.frame
        for chip in [previous, oversized, following] {
            XCTAssertGreaterThanOrEqual(chip.frame.minX, viewport.minX)
            XCTAssertLessThanOrEqual(chip.frame.maxX, viewport.maxX + 1)
        }
        XCTAssertGreaterThan(oversized.frame.height, previous.frame.height * 1.5,
                             "The title should wrap instead of being truncated on one line.")
        XCTAssertGreaterThanOrEqual(following.frame.minY + 1, oversized.frame.maxY,
                                    "A wrapped chip must reserve enough height for the following row.")
    }
}
