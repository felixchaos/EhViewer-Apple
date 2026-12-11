import XCTest
import UIKit

final class GalleryDirectReadUITests: XCTestCase {
    @MainActor func testDirectReadCoversTopAndBottomInLightAppearance() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_SAVED_READER_PAGE"] = "1"
        app.launchArguments += ["-theme", "1"]
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.press(forDuration: 0.8)
        let read = app.buttons["直接阅读"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["2 / 3"].waitForExistence(timeout: 8))
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "Direct reader screen edges"
        attachment.lifetime = .keepAlways
        add(attachment)
        let image = try XCTUnwrap(screenshot.image.cgImage)
        // Outside the fitted artwork and reader HUD. Check both ends on both
        // sides so a white edge or an accidental placement cannot pass.
        for (x, y) in [(0.16, 0.025), (0.84, 0.025), (0.16, 0.985), (0.84, 0.985)] {
            let rect = CGRect(x: Double(image.width) * x, y: Double(image.height) * y, width: 1, height: 1).integral
            let sample = try XCTUnwrap(image.cropping(to: rect))
            var rgba = [UInt8](repeating: 0, count: 4)
            try rgba.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                                                      bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertLessThanOrEqual(rgba.prefix(3).max() ?? 255, 30, "Reader edge at (\(x), \(y)): \(rgba)")
        }
    }

    @MainActor func testDirectReadRestoresSecondPageAndReturnsToTheSameRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_SAVED_READER_PAGE"] = "1"
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let originalY = row.frame.midY
        row.press(forDuration: 0.8)

        let read = app.buttons["直接阅读"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        let close = app.buttons["reader-close"]
        XCTAssertFalse(close.exists, "Long press alone must not open the reader.")
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        // The HUD may be hidden independently of the selected page.
        // Reopen the actual page directory to verify the committed position.
        if !close.waitForExistence(timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.sceneDrawerButton.isHittable, "The reader must cover the scene header.")

        let pages = app.buttons["reader-pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 8))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(close.isHittable)
        close.tap()

        let menu = app.sceneDrawerButton
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: menu)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 8), .completed)
        XCTAssertFalse(close.exists)
        XCTAssertTrue(row.exists)
        XCTAssertEqual(row.frame.midY, originalY, accuracy: 2)
        // A retained accessibility node is not enough: the actual row must
        // respond to a normal tap and open detail, not start reading again.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let detailRead = app.buttons["gallery-detail-read"]
        XCTAssertTrue(detailRead.waitForExistence(timeout: 8))
        XCTAssertTrue(detailRead.isHittable)
        XCTAssertFalse(close.exists, "A normal row tap must open the detail, not the reader.")
    }
    @MainActor func testFirstUncachedReadPersistsHistoryAndResumeAfterRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "reset"
        app.launch()
        XCTAssertTrue(app.staticTexts["Previous visit fixture"].firstMatch.waitForExistence(timeout: 8))
        let row = app.staticTexts["First visit fixture"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.press(forDuration: 0.8)
        let read = app.buttons["直接阅读"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()

        let pages = app.buttons["reader-pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 8))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 5))
        app.buttons["2"].tap()
        showReaderControls(app)
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
        app.buttons["完成"].firstMatch.tap()
        app.buttons["reader-close"].tap()

        let menu = app.sceneDrawerButton
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: menu)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        app.openDrawerDestination("history")
        XCTAssertTrue(app.staticTexts["历史"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["First visit fixture"].firstMatch.waitForExistence(timeout: 8))

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "keep"
        app.launch()
        let resume = app.buttons["home-continue-reading"]
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        XCTAssertTrue(resume.staticTexts["First visit fixture"].exists || resume.label.contains("First visit fixture"))
        resume.tap()
        showReaderControls(app)
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
    }

    @MainActor func testClearingHistoryInvalidatesMountedHomeResume() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "reset"
        app.launch()
        let resume = app.buttons["home-continue-reading"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        XCTAssertTrue(resume.label.contains("Previous visit fixture") ||
                      resume.staticTexts["Previous visit fixture"].exists)

        app.openDrawerDestination("history")
        let row = app.collectionViews["history-compact-list"].firstMatch.staticTexts["Previous visit fixture"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.buttons["清空"].firstMatch.tap()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), app.debugDescription)
        sheet.buttons["清空"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["无阅读记录"].firstMatch.waitForExistence(timeout: 5))

        // History was pushed over Home; Back returns to the retained Home list.
        let back = app.sceneBackButton
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        app.popScene()
        XCTAssertTrue(app.staticTexts["First visit fixture"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(resume.waitForNonExistence(timeout: 5),
                      "A retained Home list must not offer a resume target deleted from History.")
    }

    @MainActor func testHistoryResumeReturnsToTheSameHistoryRow() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "reset"
        app.launch()
        app.openDrawerDestination("history")
        let entry = app.buttons["history-resume-900010000031"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8), app.debugDescription)
        let anchor = entry.frame.minY
        entry.tap()
        let pages = app.buttons["reader-pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 8))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 5))
        app.buttons["完成"].tap()
        showReaderControls(app)
        app.buttons["reader-close"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertTrue(entry.isHittable)
        XCTAssertEqual(entry.frame.minY, anchor, accuracy: 3)
    }

    @MainActor func testHomeResumeReopensLatestProgressWithoutRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "reset"
        app.launch()
        let resume = app.buttons["home-continue-reading"]
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        XCTAssertTrue(resume.label.contains("Previous visit fixture") || resume.staticTexts["Previous visit fixture"].exists)
        resume.tap()

        let pages = app.buttons["reader-pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 8))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 5))
        let nextThumbnail = app.buttons["reader-directory-page-2"].firstMatch
        XCTAssertTrue(nextThumbnail.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(nextThumbnail.isHittable, app.debugDescription)
        nextThumbnail.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(nextThumbnail.waitForNonExistence(timeout: 5), app.debugDescription)
        let progress = app.staticTexts["reader-hud-progress"].firstMatch
        let committed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "2 / 3"),
                                                   object: progress)
        XCTAssertEqual(XCTWaiter.wait(for: [committed], timeout: 5), .completed, app.debugDescription)
        showReaderControls(app)
        app.buttons["reader-close"].tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                object: app.buttons["reader-close"])
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 8), .completed)
        XCTAssertTrue(resume.exists)
        resume.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.50)).tap()
        showReaderControls(app)
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
        app.buttons["完成"].tap()
        app.buttons["reader-close"].tap()
        let updated = NSPredicate { _, _ in
            resume.label.contains("2 / 3 页") || resume.staticTexts["2 / 3 页 · 66%"].exists
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: updated, object: nil)], timeout: 5),
                       .completed)
    }

    @MainActor func testNewDirectReadUpdatesHomeWithoutDisplacingScrolledRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launch()
        let resume = app.buttons["home-continue-reading"]
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        XCTAssertTrue(resume.label.contains("Previous visit fixture") || resume.staticTexts["Previous visit fixture"].exists)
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
        let read = app.buttons["直接阅读"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        let close = app.buttons["reader-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        close.tap()
        // Downward browsing can leave the list header collapsed. Verify the
        // actual destination restored, rather than requiring the header's drawer button.
        XCTAssertTrue(close.waitForNonExistence(timeout: 8), app.debugDescription)
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 8), .completed, app.debugDescription)
        XCTAssertEqual(row.frame.midY, originalY, accuracy: 2)

        for _ in 0..<6 {
            if resume.exists, resume.frame.midY > app.frame.height * 0.17 { break }
            app.swipeDown()
        }
        XCTAssertTrue(resume.exists)
        XCTAssertGreaterThan(resume.frame.midY, app.frame.height * 0.17)
        XCTAssertTrue(resume.label.contains("First visit fixture") || resume.staticTexts["First visit fixture"].exists)
    }

    @MainActor func testMissingMetadataAllowsRetryAndKeepsPreviousResumeOnFailure() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "missing-reset"
        app.launch()
        openMissingCount(app)
        XCTAssertTrue(app.staticTexts["无法加载画廊"].waitForExistence(timeout: 8))
        app.buttons["reader-close"].tap()

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "missing-keep"
        app.launch()
        let previous = app.buttons["home-continue-reading"]
        XCTAssertTrue(previous.waitForExistence(timeout: 8))
        XCTAssertTrue(previous.staticTexts["Previous visit fixture"].exists || previous.label.contains("Previous visit fixture"))
        openMissingCount(app)
        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        retry.tap()
        let pages = app.buttons["reader-pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 8))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 5))
    }

    @MainActor private func openMissingCount(_ app: XCUIApplication) {
        let row = app.staticTexts["Missing page count fixture"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.press(forDuration: 0.8)
        let read = app.buttons["直接阅读"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
    }

    @MainActor private func showReaderControls(_ app: XCUIApplication) {
        let pages = app.buttons["reader-pages"]
        if !pages.waitForExistence(timeout: 3) {
            XCTAssertTrue(app.staticTexts["2 / 3"].waitForExistence(timeout: 4))
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
        }
        XCTAssertTrue(pages.waitForExistence(timeout: 5))
    }

}
