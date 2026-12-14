import XCTest
import UIKit

final class GalleryDirectReadUITests: XCTestCase {
    /// The reader's page background, grey_850 (#323232) in the Light theme (reader.md B.2),
    /// reaches every screen edge over the light app.
    @MainActor func testDirectReadCoversTopAndBottomInLightAppearance() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_SAVED_READER_PAGE"] = "1"
        // 匹配屏幕 leaves bands above and below the page; 全屏 hides the status bar; no
        // brightness mask. Plist values, since a plain "true" reaches the app as a string.
        app.launchArguments += ["-theme", "1", "-page_scaling", "<integer>3</integer>",
                                "-reading_fullscreen", "<true/>", "-custom_screen_lightness", "<false/>"]
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.press(forDuration: 0.8)
        let read = app.buttons["gallery-row-read-directly"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForReaderPage("2/3", timeout: 8), app.debugDescription)
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "Direct reader screen edges"
        attachment.lifetime = .keepAlways
        add(attachment)
        let image = try XCTUnwrap(screenshot.image.cgImage)
        // Outside the fitted page and the info header. Check both ends on both
        // sides so a white edge or an accidental placement cannot pass. The 2:3 page leaves
        // its bands above and below on a phone and beside it on an iPad: there the screen's
        // corners are in them.
        let bandsBeside = Double(image.height) / Double(image.width) < 1.5
        let points = bandsBeside ? [(0.008, 0.008), (0.992, 0.008), (0.008, 0.992), (0.992, 0.992)]
                                 : [(0.16, 0.025), (0.84, 0.025), (0.16, 0.985), (0.84, 0.985)]
        for (x, y) in points {
            let rect = CGRect(x: Double(image.width) * x, y: Double(image.height) * y, width: 1, height: 1).integral
            let sample = try XCTUnwrap(image.cropping(to: rect))
            var rgba = [UInt8](repeating: 0, count: 4)
            try rgba.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                                                      bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            for channel in rgba.prefix(3) {
                XCTAssertEqual(Int(channel), 0x32, accuracy: 14, "Reader edge at (\(x), \(y)): \(rgba)")
            }
        }
    }

    @MainActor func testDirectReadRestoresSecondPageAndReturnsToTheSameRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_SAVED_READER_PAGE"] = "1"
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let originalY = row.frame.midY
        row.press(forDuration: 0.8)

        let read = app.buttons["gallery-row-read-directly"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        XCTAssertFalse(app.readerProgress.exists, "Long press alone must not open the reader.")
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForReaderPage("2/3", timeout: 8), app.debugDescription)
        XCTAssertFalse(app.sceneDrawerButton.isHittable, "The reader must cover the scene header.")
        app.closeReader()

        let menu = app.sceneDrawerButton
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: menu)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 8), .completed)
        XCTAssertFalse(app.readerProgress.exists)
        XCTAssertTrue(row.exists)
        XCTAssertEqual(row.frame.midY, originalY, accuracy: 2)
        // A retained accessibility node is not enough: the actual row must
        // respond to a normal tap and open detail, not start reading again.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let detailRead = app.buttons["gallery-detail-read"]
        XCTAssertTrue(detailRead.waitForExistence(timeout: 8))
        XCTAssertTrue(detailRead.isHittable)
        XCTAssertFalse(app.readerProgress.exists, "A normal row tap must open the detail, not the reader.")
    }
    /// Android's reader writes no history (only detail does, reader.md A.2), but it saves
    /// the page: reading again after a relaunch resumes there.
    @MainActor func testFirstUncachedReadWritesNoHistoryAndResumesAfterRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "reset"
        app.launch()
        let row = app.staticTexts["First visit fixture"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.press(forDuration: 0.8)
        let read = app.buttons["gallery-row-read-directly"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()

        XCTAssertTrue(app.waitForReaderPage("1/3", timeout: 8), app.debugDescription)
        // The seek bar jumps on release; the middle of three is page 2 in any direction.
        app.seekReader(to: 0.5)
        XCTAssertTrue(app.waitForReaderPage("2/3"), app.debugDescription)
        app.closeReader()

        let menu = app.sceneDrawerButton
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: menu)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        app.openDrawerDestination("history")
        XCTAssertTrue(app.staticTexts["历史"].waitForExistence(timeout: 6))
        // The fixture's seeded row shows the list has loaded.
        XCTAssertTrue(app.topScene.staticTexts["Previous visit fixture"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.topScene.staticTexts["First visit fixture"].firstMatch.exists,
                       "Reading straight from the list adds no History row.")

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "keep"
        app.launch()
        let listRow = app.galleryRow(titled: "First visit fixture")
        XCTAssertTrue(listRow.waitForExistence(timeout: 8))
        listRow.press(forDuration: 0.8)
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForReaderPage("2/3", timeout: 8), app.debugDescription)
    }

    /// History has no resume button (Android HistoryScene): a card opens detail, whose read
    /// button starts the reader and later reopens the latest page; Back returns to the card.
    @MainActor func testHistoryDetailReadResumesAndReturnsToTheSameHistoryCard() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "reset"
        app.launch()
        app.openDrawerDestination("history")
        let card = app.topScene.descendants(matching: .any)["history-card-900010000031"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        let anchor = card.frame.minY
        app.tapToPushScene(card)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8), app.debugDescription)
        read.tap()

        XCTAssertTrue(app.waitForReaderPage("1/3", timeout: 8), app.debugDescription)
        // The seek bar jumps on release; the middle of three is page 2 in any direction.
        app.seekReader(to: 0.5)
        XCTAssertTrue(app.waitForReaderPage("2/3"), app.debugDescription)
        app.closeReader()
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        XCTAssertTrue(app.waitForReaderPage("2/3", timeout: 8), "Detail reopens the latest page without a relaunch.")
        app.closeReader()

        app.popScene()
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.minY, anchor, accuracy: 3)
    }

    @MainActor func testNewDirectReadKeepsTheScrolledRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launch()
        let row = app.staticTexts["First visit fixture"].firstMatch
        let visibleArea = (app.frame.height * 0.24)...(app.frame.height * 0.84)
        for _ in 0..<5 {
            if row.exists, visibleArea.contains(row.frame.midY) { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(row.exists)
        XCTAssertTrue(visibleArea.contains(row.frame.midY))
        let originalY = row.frame.midY
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8)
        let read = app.buttons["gallery-row-read-directly"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForReader(timeout: 8), app.debugDescription)
        app.closeReader()
        // Downward browsing can leave the list header collapsed. Verify the
        // actual destination restored, rather than requiring the header's drawer button.
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 8), .completed, app.debugDescription)
        XCTAssertEqual(row.frame.midY, originalY, accuracy: 2)
    }

    /// With no page count the reader asks the gallery page. Android shows a failure as red
    /// text with no retry (reader.md E.1); opening the reader again asks again.
    @MainActor func testMissingMetadataShowsErrorAndReopeningAsksAgain() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "missing-reset"
        app.launch()
        openMissingCount(app)
        let error = app.staticTexts["奇怪的错误"]
        XCTAssertTrue(error.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.buttons["重试"].exists, "Android offers no retry.")
        XCTAssertFalse(app.readerProgress.exists, "No page count, no N/M.")
        // Without pages there is no seek panel, so no Back arrow: the edge swipe closes.
        app.swipeReaderClosed()
        XCTAssertTrue(error.waitForNonExistence(timeout: 6))

        // The fixture's first answer was an HTTP error whose body reads "99 pages";
        // the second answers three pages.
        openMissingCount(app)
        XCTAssertTrue(app.waitForReaderPage("1/3", timeout: 8), app.debugDescription)
    }

    @MainActor private func openMissingCount(_ app: XCUIApplication) {
        let row = app.staticTexts["Missing page count fixture"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.press(forDuration: 0.8)
        let read = app.buttons["gallery-row-read-directly"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
    }
}
