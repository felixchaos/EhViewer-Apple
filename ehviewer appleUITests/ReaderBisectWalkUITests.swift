import XCTest

/// Temporary, with `EhReaderBisect`: the reader's diagnostic stages only run inside the layout
/// loop of iPadOS 17, which no simulator here has. These tests walk the stages as the loop
/// would, and require a reader that still shows its pages, turns them and closes afterwards.
final class ReaderBisectWalkUITests: XCTestCase {
    @MainActor func testReaderSurvivesEveryStage() throws {
        try walk("all")
    }

    @MainActor func testPagesComeBackAfterTheStageWithoutThem() throws {
        try walk("viewport")
    }

    @MainActor func testReaderStaysAsShippedWhenTheLoopDoesNotReturn() throws {
        try walk("header")
    }

    @MainActor private func walk(_ mode: String) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_BISECT_WALK"] = mode
        app.launchEnvironment["EH_FIXTURE_CENSUS"] = "1"
        app.launch()

        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 7), app.debugDescription)
        read.tap()

        // Sixteen stages at 0.3 s each in the pages state, 1.5 s for the last to count as the
        // end of the loop, and up to 3 s with every part restored.
        Thread.sleep(forTimeInterval: 12)
        XCTAssertTrue(app.readerImage(1).waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.waitForReaderPage("1/3"), app.debugDescription)
        // The default direction is right to left, so the left third is next.
        app.tapReaderLeft()
        XCTAssertTrue(app.waitForReaderPage("2/3"), app.debugDescription)
        XCTAssertTrue(app.readerImage(2).waitForExistence(timeout: 8), app.debugDescription)
        app.closeReader()
        XCTAssertTrue(read.waitForExistence(timeout: 6), app.debugDescription)
    }
}
