import XCTest

/// Run explicitly with the six neutral large-page fixtures on a single simulator.
final class ReaderDecodeBudgetUITests: XCTestCase {
    @MainActor func testSixLargeLocalPagesAndImmediateReverse() throws {
        let (app, read) = try makeReader()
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

    @MainActor func testLegacyLargePageSwipesAndZoomAtOriginalDecodeSize() throws {
        let (app, read) = try makeReader(legacyGestures: true)
        let pixels = app.staticTexts["fixture-reader-budget"]
        func waitForPage(_ page: Int, phase: String, after action: () -> Void) {
            let clock = ContinuousClock()
            let start = clock.now
            action()
            let condition = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", "\(page)|4000|6000"), object: pixels
            )
            XCTAssertEqual(XCTWaiter.wait(for: [condition], timeout: 8), .completed)
            // XCTest wait times include input injection and accessibility queries.
            // They separate test phases and are not measurements of frame timing.
            print("EHReaderInteraction phase=\(phase) page=\(page) UIWait=\(start.duration(to: clock.now))")
        }

        waitForPage(1, phase: "initial-local-display") { read.tap() }
        let forwardStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.76, dy: 0.32))
        let forwardEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.32))
        func drag(from: XCUICoordinate, to: XCUICoordinate) {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
        }
        waitForPage(2, phase: "forward") { drag(from: forwardStart, to: forwardEnd) }
        waitForPage(3, phase: "forward") { drag(from: forwardStart, to: forwardEnd) }
        waitForPage(2, phase: "warm-reverse") { drag(from: forwardEnd, to: forwardStart) }

        let page = app.staticTexts["reader-zoom-page-2"].firstMatch
        let zoomed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Zoomed"), object: page
        )
        app.pinch(withScale: 1.8, velocity: 0.8)
        XCTAssertEqual(XCTWaiter.wait(for: [zoomed], timeout: 6), .completed)
        XCTAssertEqual(pixels.value as? String, "2|4000|6000", "Zoom must not turn the page or replace the image.")

        let controls = app.buttons["reader-close"]
        if !controls.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.63)).tap()
        }
        XCTAssertTrue(controls.waitForExistence(timeout: 5))
        controls.tap()
        XCTAssertTrue(read.waitForExistence(timeout: 5))
    }

    @MainActor func testLargePairUsesTwoFullResolutionSourcesThroughZoomAndToggle() throws {
        let (app, read) = try makeReader(pair: true)
        defer { XCUIDevice.shared.orientation = .portrait }
        read.tap()
        let next = app.buttons["Fixture Reader Next"]
        XCTAssertTrue(next.waitForExistence(timeout: 8))
        next.tap()
        let spread = app.descendants(matching: .any)["reader-fixture-active-spread"].firstMatch
        func waitForSpread(_ suffix: String) {
            let expected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", "4000x6000|4000x6000|\(suffix)"), object: spread
            )
            XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 10), .completed, app.debugDescription)
        }
        waitForSpread("fit")
        app.pinch(withScale: 2.1, velocity: 0.8)
        waitForSpread("zoomed")
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
        center.doubleTap()
        waitForSpread("fit")
        let toggle = app.buttons["双页"].firstMatch
        if !toggle.isHittable { center.tap() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertTrue(spread.waitForNonExistence(timeout: 5))
        let pixels = app.staticTexts["fixture-reader-budget"]
        XCTAssertEqual(pixels.value as? String, "2|4000|6000")
    }

    @MainActor private func makeReader(legacyGestures: Bool = false, pair: Bool = false) throws -> (XCUIApplication, XCUIElement) {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_DECODE_BUDGET"] == "1")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = pair ? .landscapeLeft : .portrait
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
        if pair {
            app.launchEnvironment["EH_FIXTURE_LARGE_READER_PAIR"] = "1"
            app.launchArguments = ["-page_scaling", "3"]
        }
        if legacyGestures {
            app.launchEnvironment["EH_FIXTURE_LEGACY_READER_GESTURES"] = "1"
            app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
            app.launchArguments = ["-page_scaling", "3"]
        }
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 9))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 7))

        return (app, read)
    }

}
