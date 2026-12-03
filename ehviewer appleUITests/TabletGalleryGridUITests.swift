import XCTest

final class TabletGalleryGridUITests: XCTestCase {
    @MainActor func testWideGridFitsAnAdditionalCardAndOpensThatGallery() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchEnvironment["EH_FIXTURE_TABLET_GRID"] = "1"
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
