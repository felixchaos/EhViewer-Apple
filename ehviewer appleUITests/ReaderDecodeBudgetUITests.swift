import XCTest

/// Run explicitly with the six neutral large-page fixtures on a single simulator.
final class ReaderDecodeBudgetUITests: XCTestCase {
    @MainActor func testSixLargeLocalPagesAndImmediateReverse() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_DECODE_BUDGET"] == "1")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_LARGE_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_LARGE_READER_PATH"] = try XCTUnwrap(
            ProcessInfo.processInfo.environment["EH_FIXTURE_LARGE_READER_PATH"]
        )
        if let mode = ProcessInfo.processInfo.environment["EH_FIXTURE_READER_CACHE_VARIANT"] {
            app.launchEnvironment["EH_FIXTURE_READER_CACHE_VARIANT"] = mode
        }
        app.launch()
        let row = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 9))
        row.tap()
        let read = app.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 7))

        let pixels = app.staticTexts["fixture-reader-budget"]
        func visible(_ page: Int, after action: () -> Void) {
            let clock = ContinuousClock()
            let start = clock.now
            action()
            let condition = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", "\(page)|4000|6000"), object: pixels
            )
            XCTAssertEqual(XCTWaiter.wait(for: [condition], timeout: 6), .completed)
            print("EHReaderBudgetUI page=\(page) wait=\(start.duration(to: clock.now))")
        }

        visible(1) { read.tap() }
        let next = app.buttons["Fixture Reader Next"]
        let previous = app.buttons["Fixture Reader Previous"]
        for page in 2...5 { visible(page) { next.tap() } }
        for page in [4, 3] { visible(page) { previous.tap() } }

        app.buttons["Fixture Reader Digest"].tap()
        let digest = app.staticTexts["fixture-reader-digest"]
        XCTAssertTrue(digest.waitForExistence(timeout: 5))
        XCTAssertEqual(digest.label, "70cc490d3b9e1da3e6eeb02d4c0a872f9769f22f645507b87d90467b2291ad6e")
    }
}
