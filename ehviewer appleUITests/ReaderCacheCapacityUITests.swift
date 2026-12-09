import XCTest

final class ReaderCacheCapacityUITests: XCTestCase {
    @MainActor func testClearReadingCacheReportsFilesystemFailure() {
        let app = openCacheSettings(failure: true)
        app.buttons["清空阅读缓存"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["无法清空阅读缓存。"].firstMatch.waitForExistence(timeout: 5),
                      "A cache-path failure must not report success.")
        XCTAssertEqual(app.staticTexts["settings-reader-cache-usage"].firstMatch.label, "无法读取")

        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        let alternateEntry = app.buttons["settings-downloads-entry"].firstMatch
        for _ in 0..<5 where !alternateEntry.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(alternateEntry.isHittable)
        alternateEntry.tap()
        let clear = app.buttons["清空阅读缓存"].firstMatch
        for _ in 0..<7 where !clear.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(clear.isHittable)
        XCTAssertTrue(app.staticTexts["无法清空阅读缓存。"].firstMatch.waitForExistence(timeout: 5),
                      "Opening another Settings presentation must not erase the failed result.")
        XCTAssertTrue(clear.isEnabled, "A completed failure must still allow retry.")
    }

    @MainActor func testClearReadingCacheRemovesSeededBytesWithoutRestart() {
        let app = openCacheSettings(failure: false)
        let usage = app.staticTexts["settings-reader-cache-usage"].firstMatch
        let seeded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "43"), object: usage)
        XCTAssertEqual(XCTWaiter.wait(for: [seeded], timeout: 5), .completed)
        app.buttons["清空阅读缓存"].firstMatch.tap()
        let empty = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "0"), object: usage)
        XCTAssertEqual(XCTWaiter.wait(for: [empty], timeout: 5), .completed)

        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        let downloads = app.buttons["settings-downloads-entry"].firstMatch
        for _ in 0..<5 where !downloads.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(downloads.isHittable)
        downloads.tap()
        for _ in 0..<7 where !usage.isHittable { app.swipeUp(velocity: .slow) }
        let reopened = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "0"), object: usage)
        XCTAssertEqual(XCTWaiter.wait(for: [reopened], timeout: 5), .completed)
    }

    @MainActor func testDiskCachedPagesStillRenderAfterRelaunchAndBacktracking() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launchArguments += ["-reading_direction", "0"]

        func open(_ mode: String) {
            app.launchEnvironment["EH_FIXTURE_DISK_READER"] = mode
            app.launch()
            let row = app.staticTexts["Synthetic Gallery"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            row.tap()
            let read = app.buttons["gallery-detail-read"].firstMatch
            XCTAssertTrue(read.waitForExistence(timeout: 5))
            read.tap()
        }

        func visible(_ page: Int) {
            let rendered = app.staticTexts["reader-zoom-page-\(page)"].firstMatch
            let shown = NSPredicate { _, _ in rendered.exists && rendered.isHittable }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)],
                                          timeout: 8), .completed, "Page \(page) must render from encoded cache bytes.")
        }

        func expectNoMetadata() {
            let count = app.staticTexts["fixture-disk-metadata-requests"].firstMatch
            XCTAssertTrue(count.waitForExistence(timeout: 4))
            XCTAssertEqual(count.label, "0", "An encoded cache hit must not wait for page metadata.")
        }

        open("seed")
        visible(1)
        let forward = app.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: 0.50))
        let backward = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.50))
        forward.tap()
        visible(2)
        expectNoMetadata()

        // A clean process has no decoded page in memory and the fixture will
        // not seed again, provide a local download or serve an image request.
        app.terminate()
        open("reuse")
        visible(2)
        backward.tap()
        visible(1)
        forward.tap()
        visible(2)
        expectNoMetadata()
    }

    @MainActor private func openCacheSettings(failure: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment[failure ? "EH_FIXTURE_READ_CACHE_CLEAR_FAILURE" : "EH_FIXTURE_READ_CACHE_LIMIT"] = "1"
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        let profile = app.buttons["我的"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        profile.tap()
        let download = app.buttons.matching(NSPredicate(format: "label == %@", "下载"))
            .allElementsBoundByIndex.first { $0.isHittable && $0.frame.midY < app.frame.height * 0.83 }
        XCTAssertNotNil(download)
        download?.tap()
        let clear = app.buttons["清空阅读缓存"].firstMatch
        for _ in 0..<7 where !clear.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(clear.isHittable)
        return app
    }

    @MainActor func testLoweringCapacityAppliesWithoutRestart() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_READ_CACHE_LIMIT"] = "1"
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        let profile = app.buttons["我的"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        profile.tap()
        let download = app.buttons.matching(NSPredicate(format: "label == %@", "下载"))
            .allElementsBoundByIndex.first { $0.isHittable && $0.frame.midY < app.frame.height * 0.83 }
        XCTAssertNotNil(download)
        download?.tap()
        let picker = app.descendants(matching: .any)["settings-reader-cache-capacity"].firstMatch
        for _ in 0..<7 where !picker.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(picker.isHittable)
        let usage = app.staticTexts["settings-reader-cache-usage"].firstMatch
        let initial = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "43"), object: usage)
        XCTAssertEqual(XCTWaiter.wait(for: [initial], timeout: 5), .completed)
        picker.tap()
        let lower = app.buttons["40 MB"].firstMatch
        XCTAssertTrue(lower.waitForExistence(timeout: 5))
        lower.tap()
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "0"), object: usage)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed,
                       "Usage should update after applying the new limit within this app session.")
        XCTAssertTrue((picker.value as? String)?.contains("40 MB") == true || picker.label.contains("40 MB")
                      || picker.staticTexts["40 MB"].exists,
                      "Selected capacity: \(String(describing: picker.value)), \(picker.label)")
    }
}
