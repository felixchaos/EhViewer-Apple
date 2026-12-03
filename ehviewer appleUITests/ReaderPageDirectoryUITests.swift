import XCTest

final class ReaderPageDirectoryUITests: XCTestCase {
    @MainActor func testDirectoryUsesLocalThumbnailsAndJumpsInsideTheSameReader() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        // Offer the gallery's preview assets too: a real downloaded page must take precedence.
        app.launchEnvironment["EH_FIXTURE_STATIC_PREVIEWS"] = "1"
        app.launch()
        let gallery = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        gallery.tap()
        let read = app.buttons["gallery-detail-read"]
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.tap()

        let directory = app.buttons["reader-pages"]
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50))
        if !directory.waitForExistence(timeout: 4) { center.tap() }
        XCTAssertTrue(directory.waitForExistence(timeout: 4))
        directory.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 5))

        let second = app.buttons["2"].firstMatch
        let drawsLocalThumb = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "本地缩略图"), object: second
        )
        XCTAssertEqual(XCTWaiter.wait(for: [drawsLocalThumb], timeout: 8), .completed)
        XCTAssertTrue(second.isHittable)
        second.tap()

        if !directory.waitForExistence(timeout: 3) { center.tap() }
        XCTAssertTrue(directory.waitForExistence(timeout: 4))
        directory.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForNonExistence(timeout: 5))
        let close = app.buttons["reader-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(read.waitForExistence(timeout: 6))
    }

    @MainActor func testLaterDirectoryBatchCanBeClosedWithoutJumpingAndReopened() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_STATIC_PREVIEWS"] = "1"
        app.launchEnvironment["EH_FIXTURE_DEEP_READER_DIRECTORY"] = "1"
        app.launch()
        let gallery = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        gallery.tap()
        let read = app.buttons["gallery-detail-read"]
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.tap()

        let directory = app.buttons["reader-pages"]
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50))
        func openDirectory(on page: Int) {
            if !directory.waitForExistence(timeout: 3) { center.tap() }
            XCTAssertTrue(directory.waitForExistence(timeout: 4))
            directory.tap()
            XCTAssertTrue(app.navigationBars["跳转到第 \(page) 页"].waitForExistence(timeout: 5))
        }

        openDirectory(on: 29)
        let current = app.buttons["29"].firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 4))
        XCTAssertTrue(current.isHittable, "Opening the directory should scroll to the current page")
        XCTAssertEqual(current.value as? String, "等待缩略图")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 29 页"].waitForNonExistence(timeout: 5))

        openDirectory(on: 29)
        let next = app.buttons["30"].firstMatch
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "目录预览已定位"), object: next)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 8), .completed)
        XCTAssertTrue(next.isHittable)
        next.tap()
        openDirectory(on: 30)
    }
}
