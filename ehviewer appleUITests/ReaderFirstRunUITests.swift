import XCTest

/// The reader as a first run meets it, opened with 阅读 on a detail page: the two-step guide is
/// up and the battery in the header is on a charger, so its drawable animates. Both are off in
/// the other reader tests.
///
/// Besides what shows, the reader must come to rest: while nothing changes, nothing is laid out
/// or drawn again. A view that keeps invalidating itself still passes every other test on a fast
/// machine, and freezes a slow device.
final class ReaderFirstRunUITests: XCTestCase {
    @MainActor func testReadFromDetailRestsUnderGuideAndPages() throws {
        try readFromDetail(.portrait)
    }

    @MainActor func testReadFromDetailRestsInLandscape() throws {
        try readFromDetail(.landscapeLeft)
    }

    @MainActor private func readFromDetail(_ orientation: UIDeviceOrientation) throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = orientation
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GUIDE"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_BATTERY"] = "charging"
        app.launchEnvironment["EH_FIXTURE_RENDER_COUNT"] = "1"
        app.launch()

        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 7), app.debugDescription)
        read.tap()

        let guide = app.descendants(matching: .any)["reader-guide"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["reader-hud-battery"].firstMatch.waitForExistence(timeout: 5),
                      app.debugDescription)
        assertAtRest(app, "under the first-run guide")

        guide.tap()
        let second = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "长按打开页面菜单"),
                                               object: guide)
        XCTAssertEqual(XCTWaiter.wait(for: [second], timeout: 3), .completed)
        guide.tap()
        XCTAssertTrue(guide.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.readerImage(1).waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.waitForReaderPage("1/3"), app.debugDescription)
        assertAtRest(app, "on its first page")

        // It still answers: the default direction is right to left, so the left third is next.
        app.tapReaderLeft()
        XCTAssertTrue(app.waitForReaderPage("2/3"), app.debugDescription)
        app.closeReader()
        XCTAssertTrue(read.waitForExistence(timeout: 6), app.debugDescription)
    }

    /// Reads the app's count of layout and drawing passes twice, three seconds apart.
    @MainActor private func assertAtRest(_ app: XCUIApplication, _ what: String,
                                         file: StaticString = #filePath, line: UInt = #line) {
        let probe = app.staticTexts["fixture-render-count"]
        XCTAssertTrue(probe.waitForExistence(timeout: 5), "The render probe shows.", file: file, line: line)
        // Opening work (decoding, the first layout) is over after a moment.
        Thread.sleep(forTimeInterval: 1.5)
        let before = Int(probe.value as? String ?? "") ?? -1
        Thread.sleep(forTimeInterval: 3)
        let after = Int(probe.value as? String ?? "") ?? -1
        XCTAssertGreaterThanOrEqual(before, 0, "The probe reports a count.", file: file, line: line)
        XCTAssertLessThanOrEqual(after - before, 12,
                                 "The reader rests \(what): \(after - before) passes in 3 s (\(before) → \(after)).",
                                 file: file, line: line)
        let note = XCTAttachment(string: "\(what): \(before) → \(after)")
        note.lifetime = .keepAlways
        add(note)
    }
}
