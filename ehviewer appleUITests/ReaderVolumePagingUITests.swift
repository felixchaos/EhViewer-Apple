import XCTest

final class ReaderVolumePagingUITests: XCTestCase {
    @MainActor func testInactiveMountedReaderDoesNotAutomaticallyTurnOrSavePage() throws {
        let app = try phaseReader()
        let first = app.staticTexts["Fixture page 1"]
        let second = app.staticTexts["Fixture page 2"]
        let saved = app.staticTexts["Fixture saved"]
        let initialSaved = saved.value as? String
        app.buttons["Fixture auto page"].tap()
        app.buttons["Fixture deactivate"].tap()

        let inverted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: second)
        inverted.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [inverted], timeout: 6.4), .completed)
        XCTAssertTrue(first.exists)
        XCTAssertEqual(saved.value as? String, initialSaved)
        app.buttons["Fixture activate"].tap()
        let early = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: second)
        early.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [early], timeout: 1), .completed,
                       "An old tick must not advance immediately on activation.")
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        // Toggling the fixture phase refreshes the snapshot from the real progress store.
        app.buttons["Fixture deactivate"].tap()
        XCTAssertEqual(saved.value as? String, "1")
    }

    @MainActor func testInactiveMountedReaderIgnoresVolumePaging() throws {
        let app = try phaseReader()
        setPaging(true, in: app)
        let first = app.staticTexts["Fixture page 1"]
        let second = app.staticTexts["Fixture page 2"]
        let down = app.buttons["Fixture volume down"]
        app.buttons["Fixture queue volume"].tap()
        app.buttons["Fixture deactivate"].tap()
        down.tap()
        XCTAssertTrue(first.exists)
        XCTAssertFalse(second.exists)
        app.buttons["Fixture activate"].tap()
        app.buttons["Fixture deliver queued"].tap()
        XCTAssertTrue(first.exists, "A callback from an earlier scene session must be ignored.")
        down.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        setPaging(false, in: app)
    }

    @MainActor private func phaseReader() throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_VOLUME_PAGING"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_VOLUME_PAGING"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_PHASE"] = "1"
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        XCTAssertTrue(app.staticTexts["Fixture page 1"].waitForExistence(timeout: 8))
        return app
    }

    @MainActor func testVolumePagingChangesInsideTheSameReader() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_VOLUME_PAGING"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_VOLUME_PAGING"] = "1"
        app.launch()

        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()

        let down = app.buttons["Fixture volume down"]
        let up = app.buttons["Fixture volume up"]
        let first = app.staticTexts["Fixture page 1"]
        let second = app.staticTexts["Fixture page 2"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        down.tap()
        XCTAssertTrue(first.exists)

        setPaging(true, in: app)
        down.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 6), "Enabling volume keys must take effect without reopening.")
        up.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 6))

        setPaging(false, in: app)
        down.tap()
        XCTAssertTrue(first.exists)

        setPaging(true, in: app)
        down.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        setPaging(false, in: app)
    }

    @MainActor func testVolumePagesThroughFinalTallImage() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_VOLUME_PAGING"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_VOLUME_PAGING"] = "1"
        app.launchEnvironment["EH_FIXTURE_TALL_VOLUME"] = "1"
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        let finalPage = app.staticTexts["Fixture page 3"]
        XCTAssertTrue(finalPage.waitForExistence(timeout: 8))
        setPaging(true, in: app)
        let scroll = app.staticTexts["Fixture scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        let start = try XCTUnwrap((scroll.value as? String).flatMap(Int.init))
        XCTAssertGreaterThan(start, 500, "The final image must already start below the previous two images.")
        let down = app.buttons["Fixture volume down"]
        down.tap()
        let later = try XCTUnwrap(waitForOffset(scroll) { $0 - start > 450 },
                                  "The last image must scroll down instead of ignoring the key.")
        XCTAssertLessThan(later - start, Int(app.frame.height) + 20)
        XCTAssertTrue(finalPage.exists)
        app.buttons["Fixture volume up"].tap()
        XCTAssertNotNil(waitForOffset(scroll) { abs($0 - start) < 30 })
        XCTAssertTrue(finalPage.exists)
        setPaging(false, in: app)
    }

    @MainActor func testPageAndArrowKeysUseTheSameVerticalStepAsVolume() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_VOLUME_PAGING"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_VOLUME_PAGING"] = "1"
        app.launchEnvironment["EH_FIXTURE_TALL_VOLUME"] = "1"
        app.launchEnvironment["EH_FIXTURE_KEY_COMMANDS"] = "1"
        app.launch()

        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        let finalPage = app.staticTexts["Fixture page 3"]
        let scroll = app.staticTexts["Fixture scroll"]
        XCTAssertTrue(finalPage.waitForExistence(timeout: 8))
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))

        setPaging(true, in: app)
        let start = try XCTUnwrap(waitForOffset(scroll) { $0 > 500 })
        app.buttons["Fixture volume down"].tap()
        let volumeOffset = try XCTUnwrap(waitForOffset(scroll) { $0 - start > 450 })
        app.buttons["Fixture volume up"].tap()
        XCTAssertNotNil(waitForOffset(scroll) { abs($0 - start) < 30 })
        setPaging(false, in: app)

        // Page Up / Down and the up / down arrows step like the volume keys (reader.md D.5).
        // The probes send each key through the responder chain.
        for (down, up) in [("Fixture PgDn", "Fixture PgUp"), ("Fixture Down", "Fixture Up")] {
            app.buttons[down].tap()
            let offset = try XCTUnwrap(waitForOffset(scroll) { $0 - start > 450 },
                                      "The keyboard must advance inside the final image.")
            XCTAssertEqual(Double(offset), Double(volumeOffset), accuracy: 30)
            XCTAssertTrue(finalPage.exists)
            app.buttons[up].tap()
            XCTAssertNotNil(waitForOffset(scroll) { abs($0 - start) < 30 })
            XCTAssertTrue(finalPage.exists)
        }
    }

    @MainActor private func waitForOffset(_ element: XCUIElement, until matches: (Int) -> Bool) -> Int? {
        let deadline = Date().addingTimeInterval(5)
        var stable: (offset: Int, since: Date)?
        repeat {
            if let offset = (element.value as? String).flatMap(Int.init), matches(offset) {
                // The same UIKit animated stride can be sampled at different
                // intermediate offsets. Compare settled endpoints instead.
                if let prior = stable, prior.offset == offset {
                    if Date().timeIntervalSince(prior.since) >= 0.32 { return offset }
                } else {
                    stable = (offset, Date())
                }
            } else {
                stable = nil
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.18))
        } while Date() < deadline
        return nil
    }

    /// Turns 使用音量键翻页 on or off in 菜单 and applies it with 确定 (reader.md G row 11).
    @MainActor private func setPaging(_ enabled: Bool, in app: XCUIApplication) {
        app.openReaderMenu()
        // The fixture probes hide while 菜单 is open, so the switch only needs scrolling into view.
        app.setReaderMenuSwitch("volume-page", enabled)
        app.applyReaderMenu()
    }
}
