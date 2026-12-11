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

    /// Drags past the page gap turn large pages both ways, and a pinch zooms the page
    /// without turning it or replacing its full-size bitmap (reader.md C.5, D.3).
    @MainActor func testLargePageSwipesAndZoomAtOriginalDecodeSize() throws {
        let (app, read) = try makeReader(fitted: true)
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

        let page = app.readerImage(2)
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "已加载"), object: page)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 6), .completed)
        let fit = page.frame
        app.pinch(withScale: 1.8, velocity: 0.8)
        let zoomed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            page.exists && page.frame.width > fit.width * 5 / 4
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [zoomed], timeout: 6), .completed, "Pinch zooms page 2.")
        XCTAssertEqual(pixels.value as? String, "2|4000|6000", "Zoom must not turn the page or replace the image.")
        XCTAssertEqual(app.readerProgressText, "2/6")

        app.closeReader()
        XCTAssertTrue(read.waitForExistence(timeout: 5))
    }

    /// `fitted` pins 页面缩放 to 匹配屏幕 for this launch.
    @MainActor private func makeReader(fitted: Bool = false) throws -> (XCUIApplication, XCUIElement) {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_DECODE_BUDGET"] == "1")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_LARGE_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_LARGE_READER_PATH"] = try XCTUnwrap(
            ProcessInfo.processInfo.environment["EH_FIXTURE_LARGE_READER_PATH"]
        )
        if let mode = ProcessInfo.processInfo.environment["EH_FIXTURE_READER_CACHE_VARIANT"] {
            app.launchEnvironment["EH_FIXTURE_READER_CACHE_VARIANT"] = mode
        }
        if fitted { app.launchArguments = ["-page_scaling", "<integer>3</integer>"] }
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 9))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 7))

        return (app, read)
    }
}
