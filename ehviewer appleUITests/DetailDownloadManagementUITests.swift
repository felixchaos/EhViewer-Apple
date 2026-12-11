import XCTest

/// Android GalleryDetailScene: the download button reads the queue state; in the queue it
/// offers 移除下载项 (the list entry only), and 阅读 reads the downloaded pages.
final class DetailDownloadManagementUITests: XCTestCase {
    @MainActor func testCompletedDownloadManagementCancellationAndOfflineRead() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launch()

        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let manage = app.buttons["gallery-detail-download"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 8))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "已下载"), object: manage)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 6), .completed)
        manage.tap()
        let dialog = app.descendants(matching: .any)["gallery-download-remove-dialog"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.staticTexts["移除下载项"].exists)
        XCTAssertTrue(app.buttons["gallery-download-remove-confirm"].exists)
        app.buttons["gallery-download-remove-cancel"].firstMatch.tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 6))
        XCTAssertEqual(manage.label, "已下载", "Cancelling must keep the download.")
        app.topScene.buttons["gallery-detail-read"].firstMatch.tap()
        XCTAssertTrue(app.waitForReader(timeout: 8), app.debugDescription)
    }

    @MainActor func testRemovalUpdatesSameDetailAndAfterReopening() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launch()

        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let manage = app.buttons["gallery-detail-download"].firstMatch
        let finished = "已下载"
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", finished), object: manage)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        manage.tap()
        let confirm = app.buttons["gallery-download-remove-confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 6), app.debugDescription)
        confirm.tap()
        let updated = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in manage.exists && manage.isEnabled && manage.label == "下载" },
            object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 8), .completed, app.debugDescription)
        app.popScene()
        XCTAssertTrue(row.isHittable)
        app.tapToPushScene(row)
        let reopened = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in manage.exists && manage.isEnabled && manage.label == "下载" },
            object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [reopened], timeout: 8), .completed)
    }
}
