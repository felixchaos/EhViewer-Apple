import XCTest

final class TabletGalleryGridUITests: XCTestCase {
    @MainActor func testWideGridFitsAnAdditionalCardAndOpensThatGallery() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_GESTURES"] == "1")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchEnvironment["EH_FIXTURE_TABLET_GRID"] = "1"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        let cards = (150...152).map { id in
            app.descendants(matching: .any)["gallery-grid-900010000\(id)"].firstMatch
        }
        for card in cards {
            XCTAssertTrue(card.waitForExistence(timeout: 8))
            XCTAssertTrue(card.isHittable)
        }
        XCTAssertEqual(cards[0].frame.minY, cards[2].frame.minY, accuracy: 2)
        XCTAssertGreaterThan(cards[2].frame.minX, cards[1].frame.maxX)
        cards[2].tap()
        XCTAssertTrue(app.buttons["gallery-detail-back"].waitForExistence(timeout: 6))
        let title = app.staticTexts.matching(identifier: "Resume list filler 2")
        XCTAssertTrue(title.allElementsBoundByIndex.contains(where: \.isHittable))
    }
}
