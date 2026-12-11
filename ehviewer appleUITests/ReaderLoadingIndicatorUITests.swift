import XCTest

final class ReaderLoadingIndicatorUITests: XCTestCase {
    @MainActor func testReaderKeyboardResponderFollowsThePresentedSurface() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_AUTO_PAGE"] = "seek-direction"
        app.launchEnvironment["EH_FIXTURE_READER_RESPONDER"] = "1"
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()

        func expectPage(_ page: Int, _ reason: String) {
            XCTAssertTrue(app.staticTexts["Fixture page \(page)"].waitForExistence(timeout: 5), reason + " " + app.debugDescription)
        }

        func probe(_ surface: String, _ direction: String) {
            let button = app.buttons["reader-responder-\(surface)-\(direction)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5), app.debugDescription)
            button.tap()
        }

        func reveal(_ button: XCUIElement) {
            if !button.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap() }
            XCTAssertTrue(button.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(button.isHittable)
        }

        expectPage(3, "Initial reader position")
        probe("artwork", "next")
        expectPage(4, "UIKit must route an action to the visible reader")
        let settings = app.buttons["reader-settings"]
        reveal(settings)
        settings.tap()
        probe("settings", "next")
        probe("settings", "escape")
        let settingsDone = app.buttons["reader-settings-done"]
        XCTAssertTrue(settingsDone.isHittable)
        settingsDone.tap()
        expectPage(4, "The settings sheet must prevent a hidden page change")
        probe("artwork", "previous")
        expectPage(3, "The reader must regain routing after settings closes")

        let directory = app.buttons["reader-pages"]
        reveal(directory)
        directory.tap()
        let title = app.navigationBars["跳转到第 3 页"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        probe("directory", "next")
        probe("directory", "escape")
        XCTAssertTrue(title.exists, "Reader position must not change under the directory")
        let target = app.buttons["reader-directory-page-2"].firstMatch
        XCTAssertTrue(target.isHittable)
        target.tap()
        expectPage(2, "The explicit directory selection must win")
        probe("artwork", "previous")
        expectPage(1, "The reader must regain routing after selecting a page")

        probe("artwork", "escape")
        XCTAssertTrue(read.waitForExistence(timeout: 5), "Escape returns to the presenting detail after the panels close")
    }

    @MainActor func testSpreadLongPressTargetsTheTouchedPage() throws {
        try checkSpreadLongPress(includeNativeExportCancellation: true)
    }

    @MainActor func testSpreadLongPressSelectsSourcePageWithoutTurning() throws {
        try checkSpreadLongPress(includeNativeExportCancellation: false)
    }

    @MainActor private func checkSpreadLongPress(includeNativeExportCancellation: Bool) throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "horizontal", autoPage: "end-spread", fit: true)
        let spread = app.descendants(matching: .any)["reader-drawn-spread"].firstMatch
        let currentPage = app.staticTexts["Fixture page 2"]
        XCTAssertTrue(spread.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(currentPage.exists)
        let refresh = app.buttons["刷新本页"].firstMatch
        let file = app.buttons["存储到文件"].firstMatch
        let cancel = app.buttons["取消"].firstMatch
        func press(_ x: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.46)).press(forDuration: 0.75)
        }
        press(0.09)
        XCTAssertFalse(refresh.exists, "Blank margin must not open either page.")
        for (x, page) in [(0.35 as CGFloat, 3), (0.65 as CGFloat, 2)] {
            press(x)
            XCTAssertTrue(refresh.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(file.exists)
            XCTAssertTrue(app.staticTexts["第 \(page) 页"].firstMatch.exists, app.debugDescription)
            if cancel.isHittable { cancel.tap() }
            else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.09, dy: 0.36)).tap() }
            XCTAssertTrue(refresh.waitForNonExistence(timeout: 5))
            XCTAssertTrue(currentPage.exists)
        }
        guard includeNativeExportCancellation else { return }
        press(0.35)
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        file.tap()
        let picker = app.descendants(matching: .any)["Browse View (Picker)"].firstMatch
        let filename = picker.textFields["DOCPicker.filenameTextField"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(filename.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(filename.value as? String, "900010000041-3")
        XCTAssertFalse(app.buttons["reader-close"].firstMatch.isHittable, "Files must be the active surface.")
        NativeFilesPickerRegression.cancel(in: app, picker: picker)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(filename.waitForNonExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Fixture Files cancellations: 1"].waitForExistence(timeout: 5),
                      "Picker dismissal must deliver its cancellation callback.")
        XCTAssertTrue(spread.waitForExistence(timeout: 5))
        XCTAssertTrue(currentPage.exists)
        let close = app.buttons["reader-close"].firstMatch
        if !close.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.67)).tap() }
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 5))
    }

    @MainActor func testAutomaticRTLPageTurnsUseInitialAndRecurringDelayAndPause() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openReader(mode: "horizontal", autoPage: "cadence")
        let first = app.staticTexts["Fixture page 1"]
        let second = app.staticTexts["Fixture page 2"]
        let third = app.staticTexts["Fixture page 3"]
        let fourth = app.staticTexts["Fixture page 4"]
        let toggle = app.buttons["reader-auto-page-toggle"]
        let close = app.buttons["reader-close"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let clock = ContinuousClock()
        let started = clock.now
        toggle.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 4.5))
        let firstArrival = started.duration(to: clock.now)
        XCTAssertGreaterThan(firstArrival, .seconds(1.3))
        XCTAssertLessThan(firstArrival, .seconds(4.5))
        XCTAssertTrue(third.waitForExistence(timeout: 5.5))
        let secondArrival = started.duration(to: clock.now)
        XCTAssertGreaterThan(secondArrival, .seconds(5.3))
        XCTAssertLessThan(secondArrival, .seconds(9))
        XCTAssertTrue(toggle.isHittable, "Automatic turns must not dismiss the pause control.")
        toggle.tap()
        XCTAssertFalse(fourth.waitForExistence(timeout: 4.6))
        XCTAssertTrue(third.exists)

        toggle.tap()
        close.tap()
        let read = app.buttons["gallery-detail-read"]
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        XCTAssertFalse(fourth.waitForExistence(timeout: 2.3))
        read.tap()
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        if !toggle.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "开始自动翻页")
    }

    @MainActor func testAutomaticPagingPausesOnHomeAndResumesFromTheSamePage() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openReader(mode: "horizontal", autoPage: "cadence")
        let first = app.staticTexts["Fixture page 1"]
        let second = app.staticTexts["Fixture page 2"]
        let third = app.staticTexts["Fixture page 3"]
        let fourth = app.staticTexts["Fixture page 4"]
        let toggle = app.buttons["reader-auto-page-toggle"]
        let reveal = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 5))

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 4))
        // Stay away longer than the next scheduled turn.
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 3))
        XCTAssertTrue(second.exists, "Leaving the app must not commit the next page.")
        XCTAssertFalse(third.waitForExistence(timeout: 0.65),
                       "A turn scheduled before backgrounding must not fire on return.")
        XCTAssertTrue(third.waitForExistence(timeout: 4), "An enabled timer should resume with a new delay.")

        if !toggle.exists { reveal.tap() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.label, "暂停自动翻页")
        toggle.tap()
        XCTAssertFalse(fourth.waitForExistence(timeout: 4.6))
        XCTAssertTrue(third.exists)

        let close = app.buttons["reader-close"]
        if !close.exists { reveal.tap() }
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        close.tap()
        let read = app.buttons["gallery-detail-read"]
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        read.tap()
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        if !toggle.exists { reveal.tap() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.label, "开始自动翻页")
    }

    @MainActor func testWideVerticalAutoTurnsOnePageAndReturnsToTheSamePosition() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "vertical", autoPage: "vertical-wide")
        let second = app.staticTexts["Fixture page 2"]
        let third = app.staticTexts["Fixture page 3"]
        let fourth = app.staticTexts["Fixture page 4"]
        let toggle = app.buttons["reader-auto-page-toggle"]
        let close = app.buttons["reader-close"]
        let reveal = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.65))
        XCTAssertGreaterThan(app.frame.width, 700)
        XCTAssertTrue(second.waitForExistence(timeout: 8), app.debugDescription)
        if !toggle.exists { reveal.tap() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(app.buttons["上→下"].exists)
        XCTAssertFalse(app.buttons["双页"].exists)
        toggle.tap()
        XCTAssertTrue(third.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertFalse(fourth.exists, "Wide vertical mode must not advance across a whole spread.")
        toggle.tap()
        XCTAssertTrue(third.exists)
        close.tap()
        let read = app.buttons["gallery-detail-read"]
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.tap()
        XCTAssertTrue(third.waitForExistence(timeout: 8), app.debugDescription)
    }

    @MainActor func testAutomaticPageTurnsStopAtFinalSinglePage() throws {
        XCUIDevice.shared.orientation = .portrait
        try checkAutomaticEnd(mode: "end-single", previousPage: 4, endPage: 5)
    }

    @MainActor func testAutomaticPageTurnsStopAtFinalSpread() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        try checkAutomaticEnd(mode: "end-spread", previousPage: 2, endPage: 4)
    }

    @MainActor private func checkAutomaticEnd(mode: String, previousPage: Int, endPage: Int) throws {
        let app = try openReader(mode: "horizontal", autoPage: mode)
        let previous = app.staticTexts["Fixture page \(previousPage)"]
        let end = app.staticTexts["Fixture page \(endPage)"]
        let toggle = app.buttons["reader-auto-page-toggle"]
        let backward = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.40))
        let controls = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.64))
        func revealAutoPageControl() {
            if !toggle.exists { controls.tap() }
            XCTAssertTrue(toggle.waitForExistence(timeout: 2))
            XCTAssertTrue(toggle.isHittable)
        }
        XCTAssertTrue(previous.waitForExistence(timeout: 6))
        revealAutoPageControl()
        toggle.tap()
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        // The seek bar auto-hides independently. Let the end tick elapse,
        // reopen the bar if necessary, then inspect its actual play state.
        XCTAssertFalse(previous.waitForExistence(timeout: 4.4))
        revealAutoPageControl()
        XCTAssertEqual(toggle.label, "开始自动翻页")
        XCTAssertTrue(end.exists)

        backward.tap()
        XCTAssertTrue(previous.waitForExistence(timeout: 5))
        XCTAssertFalse(end.waitForExistence(timeout: 3.3), "Going back must not restart the timer.")
        XCTAssertTrue(previous.exists)
    }

    @MainActor func testReaderScreenLockUpdatesWindowWithoutLosingCurrentPage() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "horizontal", autoPage: "end-spread", rotationFixture: true)
        let page = app.staticTexts["Fixture page 2"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        let gear = app.buttons["reader-settings"].firstMatch
        if !gear.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.66)).tap()
        }
        XCTAssertTrue(gear.isHittable, app.debugDescription)
        gear.tap()
        let lock = app.buttons["锁定横屏"].firstMatch
        for _ in 0..<7 where !lock.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(lock.isHittable, app.debugDescription)
        lock.tap()
        func waitForLandscape(_ landscape: Bool) {
            let geometry = NSPredicate { _, _ in
                (app.frame.width > app.frame.height) == landscape
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: geometry, object: nil)],
                                         timeout: 8), .completed, app.debugDescription)
        }
        waitForLandscape(true)
        let done = app.buttons["reader-settings-done"].firstMatch
        if done.waitForExistence(timeout: 2) { done.tap() }
        XCTAssertTrue(page.waitForExistence(timeout: 5), app.debugDescription)
        let close = app.buttons["reader-close"].firstMatch
        if !close.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60)).tap() }
        XCTAssertTrue(close.isHittable, app.debugDescription)
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 5))
    }

    @MainActor func testReaderIntervalPreservesAndExplicitlyReplacesLegacyValue() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openReader(mode: "horizontal", autoPage: "legacy")
        let settings = app.buttons["reader-settings"]
        let done = app.buttons["reader-settings-done"]
        let value = app.staticTexts["reader-auto-page-interval-label"]
        let resetLegacy = app.buttons["reader-auto-page-interval-reset-legacy"]
        let slider = app.sliders["reader-auto-page-interval"]
        func scrollToInterval() {
            for _ in 0..<6 where !slider.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(slider.isHittable, app.debugDescription)
        }
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 4))
        scrollToInterval()
        XCTAssertTrue(value.label.contains("45"))
        done.tap()
        settings.tap()
        scrollToInterval()
        XCTAssertTrue(value.label.contains("45"))
        if !resetLegacy.isHittable { app.swipeUp(velocity: .slow) }
        resetLegacy.tap()
        XCTAssertTrue(value.label.contains("15"))
        XCTAssertFalse(resetLegacy.exists)
        slider.adjust(toNormalizedSliderPosition: 0)
        XCTAssertTrue(value.label.contains("1 秒"))
        done.tap()
        settings.tap()
        scrollToInterval()
        XCTAssertTrue(value.label.contains("1 秒"))
    }

    @MainActor func testCompactReaderSeparatesCenterAndUsesAndroidSideThirds() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openReader(mode: "horizontal", compactTapFixture: true)
        let page2 = app.staticTexts["Fixture page 2"]
        let page3 = app.staticTexts["Fixture page 3"]
        let close = app.buttons["reader-close"]
        let seek = app.sliders["reader-seek-slider"]
        let done = app.buttons["reader-settings-done"]
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.25))
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.68))
        XCTAssertTrue(page2.waitForExistence(timeout: 7))
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))

        upper.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(page2.exists)
        XCTAssertFalse(seek.exists)
        lower.tap()
        XCTAssertTrue(seek.waitForExistence(timeout: 4))
        XCTAssertTrue(close.isHittable)
        XCTAssertTrue(seek.waitForNonExistence(timeout: 5))
        XCTAssertTrue(close.isHittable, "The seek timeout must not hide Back.")

        // Both taps are in the old 20% dead band, and the left tap is also
        // outside the old 30% side zone. They belong to the Android thirds.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.17)).tap()
        XCTAssertTrue(page3.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["reader-image-loading"].firstMatch.exists,
                      "A known page waiting for artwork must still accept an edge tap.")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.31, dy: 0.17)).tap()
        XCTAssertTrue(page2.waitForExistence(timeout: 5))
        if !close.exists { lower.tap() }
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 5))
    }

    @MainActor func testReaderProgressOverlayRespectsSettingWithoutDisablingSeekOrBack() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "horizontal", compactTapFixture: true)
        let progress = app.staticTexts["reader-hud-progress"]
        let clock = app.staticTexts["reader-hud-clock"]
        let settingsDone = app.buttons["reader-settings-done"]
        let showProgress = app.switches["reader-settings-show-progress"].firstMatch
        let showClock = app.switches["reader-settings-show-clock"].firstMatch
        let close = app.buttons["reader-close"]
        let seek = app.sliders["reader-seek-slider"]
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.25))
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.67))
        let next = app.coordinate(withNormalizedOffset: CGVector(dx: 0.77, dy: 0.34))
        let page2 = app.staticTexts["Fixture page 2"]
        let page3 = app.staticTexts["Fixture page 3"]

        func openSettings() {
            upper.tap()
            XCTAssertTrue(settingsDone.waitForExistence(timeout: 5))
            for _ in 0..<3 where !showProgress.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(showProgress.isHittable)
        }

        XCTAssertTrue(page2.waitForExistence(timeout: 7))
        hideReaderChrome(in: app)
        func set(_ toggle: XCUIElement, to enabled: Bool) {
            let value = enabled ? "1" : "0"
            if toggle.value as? String != value {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            }
            XCTAssertEqual(toggle.value as? String, value)
        }

        openSettings()
        set(showProgress, to: true)
        set(showClock, to: true)
        settingsDone.tap()
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue(progress.label.hasPrefix("2 /"))
        XCTAssertTrue(clock.exists)
        XCTAssertLessThan(progress.frame.midY, app.frame.height * 0.25)

        openSettings()
        XCTAssertEqual(showProgress.value as? String, "1")
        set(showProgress, to: false)
        settingsDone.tap()
        XCTAssertTrue(progress.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(clock.exists, "The clock is independent of page progress.")
        next.tap()
        XCTAssertTrue(page3.waitForExistence(timeout: 5))
        XCTAssertFalse(progress.exists)

        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width > 800 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [wide], timeout: 8), .completed)
        XCTAssertTrue(page3.exists)
        XCTAssertFalse(progress.exists)
        lower.tap()
        XCTAssertTrue(seek.waitForExistence(timeout: 5))
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 5))
    }

    @MainActor func testReaderBatteryDisplayTogglesAndSurvivesReopening() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openReader(mode: "horizontal", compactTapFixture: true, batteryFixture: true)
        let sample = app.staticTexts.matching(NSPredicate(format: "label == %@", "61%")).firstMatch
        let battery = app.switches["reader-settings-show-battery"].firstMatch
        let done = app.buttons["reader-settings-done"]
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.25))
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.67))
        let close = app.buttons["reader-close"]
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        let page = app.staticTexts["Fixture page 2"]
        XCTAssertTrue(page.waitForExistence(timeout: 6))
        hideReaderChrome(in: app)

        func setDisplay(_ enabled: Bool) {
            upper.tap()
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            for _ in 0..<3 where !battery.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(battery.isHittable, app.debugDescription)
            let value = enabled ? "1" : "0"
            if battery.value as? String != value {
                battery.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            }
            XCTAssertEqual(battery.value as? String, value)
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        }

        setDisplay(true)
        XCTAssertTrue(sample.waitForExistence(timeout: 4), app.debugDescription)
        setDisplay(false)
        XCTAssertTrue(sample.waitForNonExistence(timeout: 4))
        XCTAssertTrue(page.exists)
        setDisplay(true)
        XCTAssertTrue(sample.waitForExistence(timeout: 4), app.debugDescription)
        lower.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        close.tap()
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        XCTAssertFalse(sample.exists)
        read.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 6))
        hideReaderChrome(in: app)
        XCTAssertTrue(sample.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(page.exists)
    }

    @MainActor private func hideReaderChrome(in app: XCUIApplication) {
        let close = app.buttons["reader-close"]
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60))
        for _ in 0..<3 {
            if !close.exists { return }
            // If the seek panel timed out, the first tap reveals it; the next hides the chrome.
            center.tap()
            if close.waitForNonExistence(timeout: 1.5) { return }
        }
        XCTAssertFalse(close.exists, app.debugDescription)
    }

    /// Exercise the tablet-only tap map on an offline landscape simulator.
    @MainActor func testTabletCenterSeparatesSettingsFromSeekAndKeepsBackReachable() throws {
        try checkSplitTabletCenter(legacy: false)
    }

    @MainActor func testTabletCenterLegacyGesturePathKeepsBackReachable() throws {
        try checkSplitTabletCenter(legacy: true)
    }

    @MainActor private func checkSplitTabletCenter(legacy: Bool) throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "spread", splitCenter: true, legacy: legacy)
        let close = app.buttons["reader-close"]
        let seek = app.sliders["reader-seek-slider"]
        let done = app.buttons["reader-settings-done"]
        let loading = app.descendants(matching: .any)["reader-image-loading"].firstMatch
        XCTAssertTrue(loading.waitForExistence(timeout: 5))
        // Opening a page is not a forward gesture; set up the hidden state
        // explicitly instead of relying on a scroll-position callback.
        if close.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60)).tap()
        }
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.25))
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.75))

        upper.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 4), "Upper center opens settings even while art is loading.")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertFalse(seek.exists, "Opening and closing settings must not change initial seek visibility.")

        lower.tap()
        XCTAssertTrue(seek.waitForExistence(timeout: 4))
        XCTAssertTrue(close.isHittable, "The lower-center action has to make Back reachable.")
        XCTAssertFalse(done.exists)
        let initialPage = seek.value as? String
        XCTAssertNotNil(initialPage)

        let spread = app.descendants(matching: .any)["reader-drawn-spread"].firstMatch
        XCTAssertTrue(spread.waitForExistence(timeout: 26))
        // The earlier progress panel can time out while the files load.
        // Reopen if needed; settings still leaves manually visible controls alone.
        if !seek.exists { lower.tap(); XCTAssertTrue(seek.waitForExistence(timeout: 3)) }
        upper.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 4), "The loaded spread uses the same tap map.")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(seek.isHittable)
        XCTAssertEqual(seek.value as? String, initialPage, "Settings must not turn a page.")
        XCTAssertTrue(app.buttons["reader-pages"].isHittable, "Thumbnail page navigation remains available.")

        // With the controls displayed, tap the lower artwork above the Slider
        // itself; taking a tap from the Slider would break scrubbing.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60)).tap()
        XCTAssertTrue(seek.waitForNonExistence(timeout: 4))
        lower.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
        let detailBack = app.sceneBackButton
        XCTAssertTrue(detailBack.isHittable)
        app.popScene()
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").isHittable)
    }

    @MainActor func testLandscapeEdgeBackWorksWithHiddenChromeAndPendingArtwork() throws {
        try checkPendingArtworkEdgeBack(orientation: .landscapeLeft, legacy: false)
    }

    @MainActor func testOppositeLandscapeEdgeBackWorksWithHiddenChromeAndPendingArtwork() throws {
        try checkPendingArtworkEdgeBack(orientation: .landscapeRight, legacy: false)
    }

    @MainActor func testLegacyLandscapeEdgeBackWorksWithHiddenChromeAndPendingArtwork() throws {
        try checkPendingArtworkEdgeBack(orientation: .landscapeRight, legacy: true)
    }

    @MainActor private func checkPendingArtworkEdgeBack(orientation: UIDeviceOrientation, legacy: Bool) throws {
        XCUIDevice.shared.orientation = orientation
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "spread", splitCenter: true, legacy: legacy)
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        let loading = app.descendants(matching: .any)["reader-image-loading"].firstMatch
        XCTAssertTrue(loading.waitForExistence(timeout: 6))
        let close = app.buttons["reader-close"]
        XCTAssertFalse(close.isHittable)

        // Start at the window's physical edge, outside the landscape safe inset.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.021, dy: 0.31))
        let short = app.coordinate(withNormalizedOffset: CGVector(dx: 0.065, dy: 0.31))
        let full = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.31))
        start.press(forDuration: 0.05, thenDragTo: short, withVelocity: .slow, thenHoldForDuration: 0.35)
        XCTAssertTrue(loading.exists)
        XCTAssertFalse(close.isHittable, "A cancelled swipe cannot toggle the toolbar.")
        start.press(forDuration: 0.05, thenDragTo: full, withVelocity: .fast, thenHoldForDuration: 0)
        let detail = app.topScene.buttons["gallery-detail-read"].firstMatch
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: detail)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 6), .completed,
                       "A full edge swipe must close the reader without needing the toolbar or a decoded image.")
        XCTAssertFalse(loading.exists)
    }

    @MainActor func testSinglePageSettingsChangeRenderedScaleAndStartEdge() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openReader(mode: "horizontal", autoPage: "artwork-placement")
        let close = app.buttons["reader-close"].firstMatch

        func checkImage(left: String, right: String, file: StaticString = #filePath, line: UInt = #line) {
            var observed = ["?", "?"]
            let pixels = NSPredicate { _, _ in
                guard let image = UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage
                else { return false }
                observed = [0.20, 0.80].map { x in
                    guard let pixel = image.cropping(to: CGRect(x: Int(Double(image.width) * x),
                                                                 y: Int(Double(image.height) * 0.45),
                                                                 width: 1, height: 1)) else { return "?" }
                    var rgba = [UInt8](repeating: 0, count: 4)
                    return rgba.withUnsafeMutableBytes { bytes in
                        guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                                                      bitsPerComponent: 8, bytesPerRow: 4,
                                                      space: CGColorSpaceCreateDeviceRGB(),
                                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                              let px = bytes.bindMemory(to: UInt8.self).baseAddress
                        else { return "?" }
                        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                        if px[0] > 195, px[1] < 65, px[2] > 195 { return "magenta" }
                        if px[0] < 65, px[1] > 195, px[2] > 195 { return "cyan" }
                        return "\(px[0]),\(px[1]),\(px[2])"
                    }
                }
                return observed == [left, right]
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: pixels, object: nil)],
                                          timeout: 5), .completed,
                           "Expected \(left), \(right) on screen; drew \(observed).", file: file, line: line)
        }

        XCTAssertTrue(app.staticTexts["Fixture page 1"].waitForExistence(timeout: 6))
        checkImage(left: "magenta", right: "cyan")  // The whole strip fits.
        chooseReaderSetting("reader-picker-page-scaling", "适应高度", in: app)
        checkImage(left: "magenta", right: "magenta")  // Cropped to the beginning.
        chooseReaderSetting("reader-picker-start-position", "右上", in: app)
        checkImage(left: "cyan", right: "cyan")  // Same saved page, other edge.
        XCTAssertTrue(app.staticTexts["Fixture page 1"].exists)

        chooseReaderSetting("reader-picker-page-scaling", "适应屏幕", in: app)
        checkImage(left: "magenta", right: "cyan")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.50))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.23, dy: 0.50))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.staticTexts["Fixture page 2"].waitForExistence(timeout: 6))
        if !close.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.68)).tap() }
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 5))
    }

    @MainActor func testFixedScaleKeepsTheLastUserZoomAcrossPages() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openReader(mode: "horizontal", autoPage: "fixed-artwork-scale")
        let first = app.staticTexts["Fixture page 1"].firstMatch
        let second = app.staticTexts["Fixture page 2"].firstMatch

        // Actual painted height, not a picker value or UIKit's relative zoom.
        func paintedHeight(yellow: Bool) -> CGFloat? {
            guard let image = UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage,
                  let stripe = image.cropping(to: CGRect(x: Int(Double(image.width) * 0.24), y: 0,
                                                        width: 1, height: image.height)) else { return nil }
            var rgba = [UInt8](repeating: 0, count: image.height * 4)
            return rgba.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: 1, height: image.height,
                                              bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                      let px = bytes.bindMemory(to: UInt8.self).baseAddress else { return nil }
                context.draw(stripe, in: CGRect(x: 0, y: 0, width: 1, height: image.height))
                var rows = 0
                for y in (image.height / 20)..<(image.height * 19 / 20) {
                    let r = px[y * 4], g = px[y * 4 + 1], b = px[y * 4 + 2]
                    let painted = yellow ? r > 195 && g > 195 && b < 65
                        : b > 195 && ((r > 195 && g < 65) || (g > 195 && r < 65))
                    if painted { rows += 1 }
                }
                guard rows > 0 else { return nil }
                return CGFloat(rows) * app.frame.height / CGFloat(image.height)
            }
        }

        func waitForHeight(yellow: Bool, label: String, matching: (CGFloat) -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) throws -> CGFloat {
            let deadline = Date().addingTimeInterval(7)
            var observed: CGFloat?
            repeat {
                observed = paintedHeight(yellow: yellow)
                if let observed, matching(observed) { return observed }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            } while Date() < deadline
            XCTFail("\(label); rendered height \(String(describing: observed))", file: file, line: line)
            return try XCTUnwrap(observed, file: file, line: line)
        }

        XCTAssertTrue(first.waitForExistence(timeout: 6))
        let fit = try waitForHeight(yellow: false, label: "The first page must fit") { $0 > 75 && $0 < 180 }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50)).doubleTap()
        let magnified = try waitForHeight(yellow: false, label: "Double tap must zoom to the native target") {
            abs($0 - fit * 2.5) <= 15
        }
        chooseReaderSetting("reader-picker-page-scaling", "固定缩放", in: app)
        XCTAssertTrue(first.exists)
        func jump(to page: Int) {
            let directory = app.buttons["reader-pages"].firstMatch
            if !directory.isHittable {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.65)).tap()
            }
            XCTAssertTrue(directory.waitForExistence(timeout: 5))
            directory.tap()
            let target = app.buttons[String(page)].firstMatch
            XCTAssertTrue(target.waitForExistence(timeout: 5))
            target.tap()
        }
        jump(to: 2)
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        _ = try waitForHeight(yellow: true, label: "The next page must use the manual scale (\(magnified) pt)") {
            abs($0 - magnified) <= 15
        }

        app.pinch(withScale: 1.38, velocity: 0.75)
        let pinched = try waitForHeight(yellow: true, label: "Pinching a fixed-scale page must change its artwork") {
            $0 > magnified + 32 && $0 < 500
        }
        XCTAssertTrue(second.exists)
        jump(to: 1)
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        _ = try waitForHeight(yellow: false, label: "The newly pinched scale must follow a return to page 1 (\(pinched) pt)") {
            abs($0 - pinched) <= 15
        }
        chooseReaderSetting("reader-picker-page-scaling", "原始大小", in: app)
        XCTAssertTrue(first.exists)
        _ = try waitForHeight(yellow: false, label: "Original size must not use the remembered scale") {
            abs($0 - pinched) > 28
        }
    }

    @MainActor private func chooseReaderSetting(_ pickerID: String, _ label: String, in app: XCUIApplication) {
        let settings = app.buttons["reader-settings"].firstMatch
        let done = app.buttons["reader-settings-done"].firstMatch
        if !settings.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.69)).tap()
        }
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let picker = app.descendants(matching: .any)[pickerID].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        let button = app.buttons.matching(NSPredicate(format: "label == %@", label))
            .allElementsBoundByIndex.last(where: \.isHittable)
        if let button { button.tap() }
        else {
            let option = app.staticTexts[label].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 4))
            option.tap()
        }
        let readback = (picker.value as? String ?? "") + picker.label
        XCTAssertTrue(readback.contains(label) || picker.staticTexts[label].exists)
        done.tap()
    }

    @MainActor func testContinuousPageIntervalUpdatesInPlaceWithoutMovingTheReader() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openReader(mode: "vertical", autoPage: "vertical-spacing")
        let third = app.staticTexts["Fixture page 3"]
        let fourth = app.staticTexts["Fixture page 4"]
        let settings = app.buttons["reader-settings"].firstMatch
        let done = app.buttons["reader-settings-done"].firstMatch
        let toggle = app.switches["reader-settings-page-interval"].firstMatch

        // Measure the separation between the actual green and red pages.
        // Measuring rendered pixels catches a toggle that only changes storage.
        func boundary() -> (gap: Double, center: Double)? {
            guard let image = UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage,
                  let column = image.cropping(to: CGRect(x: Int(Double(image.width) * 0.19), y: 0,
                                                        width: 1, height: image.height)) else { return nil }
            let scale = Double(image.height) / app.frame.height
            var rgba = [UInt8](repeating: 0, count: image.height * 4)
            return rgba.withUnsafeMutableBytes { bytes in
                guard let ctx = CGContext(data: bytes.baseAddress, width: 1, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                      let px = bytes.bindMemory(to: UInt8.self).baseAddress else { return nil }
                ctx.draw(column, in: CGRect(x: 0, y: 0, width: 1, height: image.height))
                var green: [Int] = []
                var red: [Int] = []
                for y in (image.height / 10)..<(image.height * 9 / 10) {
                    let r = Int(px[y * 4]), g = Int(px[y * 4 + 1]), b = Int(px[y * 4 + 2])
                    if g > 135 && g > r + 80 && g > b + 50 { green.append(y) }
                    if r > 170 && r > g + 85 && r > b + 75 { red.append(y) }
                }
                guard let g0 = green.first, let g1 = green.last, let r0 = red.first, let r1 = red.last else { return nil }
                let left: Int, right: Int
                if g1 < r0 { left = g1; right = r0 }
                else if r1 < g0 { left = r1; right = g0 }
                else { return nil }
                return (Double(right - left - 1) / scale, Double(right + left) / (2 * scale))
            }
        }

        func measure(gap: ClosedRange<Double>, file: StaticString = #filePath, line: UInt = #line) throws -> Double {
            let deadline = Date().addingTimeInterval(6)
            var observed: (gap: Double, center: Double)?
            repeat {
                observed = boundary()
                if let observed, gap.contains(observed.gap) { return observed.center }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            } while Date() < deadline
            XCTFail("Expected rendered spacing \(gap) pt; found \(String(describing: observed)).",
                    file: file, line: line)
            return try XCTUnwrap(observed?.center, file: file, line: line)
        }

        func changeInterval(from current: String, to next: String) {
            if !settings.isHittable {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.68)).tap()
            }
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            settings.tap()
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertEqual(toggle.value as? String, current)
            let control = toggle.switches.firstMatch
            if control.exists { control.tap() }
            else { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap() }
            XCTAssertTrue(waitForValue(next, of: toggle, timeout: 3))
            done.tap()
        }

        XCTAssertTrue(third.waitForExistence(timeout: 6))
        let resumed = try measure(gap: 0...2)
        let dragStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.80))
        let dragEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.64))
        dragStart.press(forDuration: 0.05, thenDragTo: dragEnd, withVelocity: .slow, thenHoldForDuration: 0.15)
        let before = try measure(gap: 0...2)
        XCTAssertGreaterThan(abs(before - resumed), 50, "Exercise a position inside the page, not its resume anchor.")
        XCTAssertTrue(third.exists)
        changeInterval(from: "0", to: "1")
        let spaced = try measure(gap: 6...12)
        XCTAssertLessThanOrEqual(abs(spaced - before), 12, "Toggling must not jump to a different artwork position.")
        XCTAssertTrue(third.exists)
        changeInterval(from: "1", to: "0")
        let restored = try measure(gap: 0...2)
        XCTAssertLessThanOrEqual(abs(restored - before), 5)
        XCTAssertTrue(third.exists)

        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.84))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.23))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(fourth.waitForExistence(timeout: 5), "A fresh scroll must still advance reading progress.")
    }

    @MainActor func testDirectionPickerAndShortcutAgreeWithSwipeAndReopen() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openReader(mode: "vertical", autoPage: "direction-owner", fit: true)
        let picker = app.descendants(matching: .any)["reader-picker-direction"].firstMatch
        let settings = app.buttons["reader-settings"].firstMatch
        let close = app.buttons["reader-close"].firstMatch
        let done = app.buttons["reader-settings-done"].firstMatch
        let seek = app.sliders["reader-seek-slider"].firstMatch
        let preference = app.staticTexts["Fixture direction preference"]
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch

        func current(_ page: Int) {
            XCTAssertTrue(app.staticTexts["Fixture page \(page)"].waitForExistence(timeout: 6))
        }
        func showsPaintedPage(red: Bool) {
            let colored = NSPredicate { _, _ in
                let capture = XCUIScreen.main.screenshot().pngRepresentation
                guard let image = UIImage(data: capture)?.cgImage,
                      let pixel = image.cropping(to: CGRect(x: Int(Double(image.width) * 0.62),
                                                            y: Int(Double(image.height) * 0.44),
                                                            width: 1, height: 1)) else { return false }
                var rgba = [UInt8](repeating: 0, count: 4)
                return rgba.withUnsafeMutableBytes { bytes in
                    guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                                                  bitsPerComponent: 8, bytesPerRow: 4,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                          let px = bytes.bindMemory(to: UInt8.self).baseAddress else { return false }
                    context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    return red ? px[0] > 180 && px[2] < 140 : px[2] > 180 && px[0] < 140
                }
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: colored, object: nil)],
                                          timeout: 5), .completed, "The selected neutral page must actually render.")
        }
        func reveal() {
            if !seek.isHittable {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.69)).tap()
            }
            XCTAssertTrue(seek.waitForExistence(timeout: 5), app.debugDescription)
        }
        func choose(_ label: String) {
            picker.tap()
            let button = app.buttons.matching(NSPredicate(format: "label == %@", label))
                .allElementsBoundByIndex.last(where: \.isHittable)
            if let button { button.tap() }
            else {
                let option = app.staticTexts[label].firstMatch
                XCTAssertTrue(option.waitForExistence(timeout: 4))
                option.tap()
            }
        }
        func swipe(from x: CGFloat, to end: CGFloat) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.50))
            let finish = app.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.50))
            start.press(forDuration: 0.05, thenDragTo: finish, withVelocity: .fast, thenHoldForDuration: 0)
        }

        current(3)
        reveal()
        XCTAssertTrue(app.buttons["上→下"].isHittable)
        XCTAssertEqual(preference.value as? String, "3")
        settings.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        choose("从上到下")
        done.tap()
        XCTAssertEqual(preference.value as? String, "3", "Re-selecting vertical must not rewrite a legacy preference.")

        settings.tap()
        choose("从右到左")
        done.tap()
        current(3)
        reveal()
        XCTAssertTrue(app.buttons["右→左"].isHittable)
        XCTAssertEqual(preference.value as? String, "1")
        swipe(from: 0.24, to: 0.84)
        current(4)
        showsPaintedPage(red: true)

        reveal()
        app.buttons["右→左"].tap()
        current(4)
        XCTAssertTrue(app.buttons["左→右"].isHittable)
        XCTAssertEqual(preference.value as? String, "0")
        swipe(from: 0.80, to: 0.23)
        current(5)
        showsPaintedPage(red: false)

        reveal()
        settings.tap()
        choose("从上到下")
        done.tap()
        current(5)
        XCTAssertEqual(preference.value as? String, "2")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        current(5)
        reveal()
        XCTAssertTrue(app.buttons["上→下"].isHittable)
        XCTAssertFalse(app.buttons["双页"].isHittable)
        close.tap()
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        read.tap()
        current(5)
        reveal()
        XCTAssertTrue(app.buttons["上→下"].isHittable)
    }

    @MainActor func testPortraitSeekMirrorsTrackInRightToLeftReading() throws {
        try checkSeekReadingDirection(orientation: .portrait)
    }

    @MainActor func testLandscapeSeekMirrorsTrackInRightToLeftReading() throws {
        try checkSeekReadingDirection(orientation: .landscapeLeft)
    }

    @MainActor private func checkSeekReadingDirection(orientation: UIDeviceOrientation) throws {
        XCUIDevice.shared.orientation = orientation
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "horizontal", autoPage: "seek-direction")
        let seek = app.sliders["reader-seek-slider"]
        let current = app.staticTexts["reader-seek-current-page"]
        let total = app.staticTexts["reader-seek-last-page"]
        let reveal = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.69))

        func showSlider() {
            if seek.exists { return }
            reveal.tap()
            XCTAssertTrue(seek.waitForExistence(timeout: 2), app.debugDescription)
        }
        func dragLeftFromMiddle() {
            let thumb = seek.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50))
            let left = seek.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.50))
            thumb.press(forDuration: 0.05, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0)
        }
        XCTAssertTrue(app.staticTexts["Fixture page 3"].waitForExistence(timeout: 8))
        showSlider()
        // Landscape can start in a spread. Use the real shortcut to switch
        // to single pages and assert we keep the selected page before seeking.
        if orientation.isLandscape {
            app.buttons["双页"].tap()
            showSlider()
        }
        XCTAssertEqual(current.label, "3")
        XCTAssertTrue(app.buttons["右→左"].isHittable)
        XCTAssertGreaterThan(current.frame.midX, total.frame.midX)
        dragLeftFromMiddle()
        XCTAssertTrue(app.staticTexts["Fixture page 5"].waitForExistence(timeout: 6), app.debugDescription)

        let directory = app.buttons["reader-pages"]
        directory.tap()
        let middle = app.buttons["3"].firstMatch
        XCTAssertTrue(middle.waitForExistence(timeout: 5), app.debugDescription)
        middle.tap()
        XCTAssertTrue(app.staticTexts["Fixture page 3"].waitForExistence(timeout: 6))
        showSlider()
        app.buttons["右→左"].tap()
        showSlider()
        XCTAssertTrue(app.buttons["左→右"].isHittable)
        XCTAssertLessThan(current.frame.midX, total.frame.midX)
        dragLeftFromMiddle()
        XCTAssertTrue(app.staticTexts["Fixture page 1"].waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.buttons["reader-close"].isHittable)
        app.buttons["reader-close"].tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
    }

    @MainActor func testTabletSeekStaysOpenDuringLongDragAndHidesAfterRelease() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "spread-wide-page", splitCenter: true)
        let widePage = app.descendants(matching: .any)["reader-drawn-page-2"].firstMatch
        XCTAssertTrue(widePage.waitForExistence(timeout: 10))
        let seek = app.sliders["reader-seek-slider"]
        let close = app.buttons["reader-close"]
        let reveal = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.75))
        XCTAssertTrue(seek.waitForNonExistence(timeout: 5))
        reveal.tap()
        XCTAssertTrue(seek.waitForExistence(timeout: 4))
        let initialPage = seek.value as? String
        XCTAssertNotNil(initialPage)
        let thumb = seek.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50))
        let samePage = seek.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.50))
        thumb.press(forDuration: 0.05, thenDragTo: samePage, withVelocity: .slow, thenHoldForDuration: 3.35)
        XCTAssertTrue(seek.isHittable, "Releasing on the same page gives the slider a new deadline.")
        XCTAssertEqual(seek.value as? String, initialPage)
        XCTAssertTrue(seek.waitForNonExistence(timeout: 5))
        XCTAssertTrue(close.isHittable, "Timing out never makes Back disappear.")

        reveal.tap()
        XCTAssertTrue(seek.waitForExistence(timeout: 4))
        let end = seek.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.50))
        thumb.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 3.35)
        XCTAssertTrue(seek.isHittable, "Long dragging must not consume the new deadline.")
        XCTAssertNotEqual(seek.value as? String, initialPage, "Releasing commits the requested page.")
        XCTAssertTrue(seek.waitForNonExistence(timeout: 5))
        XCTAssertTrue(close.isHittable)
        XCTAssertTrue(app.buttons["reader-pages"].isHittable, "Thumbnails are independent of the seek timeout.")
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
    }

    @MainActor func testCenterTapRestoresCloseWhileSpreadIsLoading() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "spread")
        let indicator = app.descendants(matching: .any)["reader-image-loading"].firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        let close = app.buttons["reader-close"]
        XCTAssertTrue(close.waitForNonExistence(timeout: 3), "The saved second page starts with chrome hidden.")
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50))
        center.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 3), "The center tap must reveal Back before the image appears.")
        XCTAssertTrue(indicator.exists, "The toolbar must come back while artwork is still loading.")
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
        let detailBack = app.sceneBackButton
        XCTAssertTrue(detailBack.isHittable)
        app.popScene()
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").isHittable)
    }

    @MainActor func testCenterTapRestoresCloseOnLoadedWideSpread() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "spread")
        let spread = app.descendants(matching: .any)["reader-drawn-spread"].firstMatch
        XCTAssertTrue(spread.waitForExistence(timeout: 24))
        let close = app.buttons["reader-close"]
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.46))
        // Resume itself does not hide chrome. A timed-out seek panel first
        // reappears; wait between taps so they are not recognized as a double tap.
        for _ in 0..<3 where close.exists {
            center.tap()
            if close.waitForNonExistence(timeout: 1) { break }
        }
        XCTAssertTrue(close.waitForNonExistence(timeout: 3), app.debugDescription)
        center.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 3), "Fitted spread artwork must reveal Back on a center tap.")
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
    }

    @MainActor func testLandscapePageStaysSoloAndAdjacentPortraitIsStillReachable() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "spread-wide-page")
        let wide = app.descendants(matching: .any)["reader-drawn-page-2"].firstMatch
        let next = app.descendants(matching: .any)["reader-drawn-page-3"].firstMatch
        XCTAssertTrue(wide.waitForExistence(timeout: 10))
        XCTAssertTrue(wide.frame.contains(CGPoint(x: app.frame.midX, y: app.frame.midY)))
        XCTAssertFalse(app.descendants(matching: .any)["reader-drawn-spread"].exists)

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.50)).tap()
        let centered = NSPredicate { _, _ in
            next.exists && next.frame.contains(CGPoint(x: app.frame.midX, y: app.frame.midY))
        }
        let expectation = XCTNSPredicateExpectation(predicate: centered, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed)
    }

    @MainActor func testMixedPageSpreadKeepsBothNeighborsAndExactPageAcrossRotation() throws {
        try checkMixedPageSpread(legacy: false)
    }

    @MainActor func testMixedPageSpreadAcceptsMarginSwipesOnLegacyGesturePath() throws {
        try checkMixedPageSpread(legacy: true)
    }

    @MainActor private func checkMixedPageSpread(legacy: Bool) throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "mixed-page-layout", splitCenter: true, legacy: legacy, fit: true)
        let wide = "reader-drawn-page-2"
        let pair = "reader-drawn-spread"
        let last = "reader-drawn-page-5"

        func expectCenter(_ identifier: String) {
            let item = app.descendants(matching: .any)[identifier].firstMatch
            let centered = NSPredicate { _, _ in
                item.exists && item.frame.contains(CGPoint(x: app.frame.midX, y: app.frame.midY))
            }
            let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: centered, object: nil)], timeout: 8)
            if result != .completed {
                let screenshot = XCTAttachment(screenshot: app.screenshot())
                screenshot.name = "Mixed layout expected " + identifier
                screenshot.lifetime = .keepAlways
                add(screenshot)
            }
            XCTAssertEqual(result, .completed, "Expected centered artwork: " + identifier)
        }

        func drag(next: Bool) {
            // Start clear of the system's Back edge and the bottom reader bar.
            // At these coordinates the fitted pair and final portrait page
            // begin in their black margin, not inside their encoded image.
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: next ? 0.83 : 0.17, dy: 0.48))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: next ? 0.17 : 0.83, dy: 0.48))
            start.press(forDuration: 0.07, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }

        let pages = app.buttons["reader-pages"].firstMatch
        let close = app.buttons["reader-close"].firstMatch
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.53))

        func openDirectory() {
            if !pages.isHittable { center.tap() }
            XCTAssertTrue(pages.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(pages.isHittable, app.debugDescription)
            pages.tap()
        }

        expectCenter(wide)
        drag(next: true)
        expectCenter(pair)
        drag(next: true)
        expectCenter(last)
        drag(next: false)
        expectCenter(pair)

        // Select the second member of the pair, not just the spread anchor.
        openDirectory()
        let fourth = app.buttons["4"].firstMatch
        XCTAssertTrue(fourth.waitForExistence(timeout: 6))
        fourth.tap()
        expectCenter(pair)

        XCUIDevice.shared.orientation = .portrait
        let portraitOnPurpleFourthPage = NSPredicate { _, _ in
            guard app.frame.width < app.frame.height,
                  let image = app.screenshot().image.cgImage,
                  let sample = image.cropping(to: CGRect(
                    x: Int(Double(image.width) * 0.56), y: Int(Double(image.height) * 0.46),
                    width: 1, height: 1)) else { return false }
            var pixel: [UInt8] = [0, 0, 0, 0]
            pixel.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return Int(pixel[0]) > Int(pixel[1]) + 45 && Int(pixel[2]) > Int(pixel[1]) + 85
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: portraitOnPurpleFourthPage,
                                                                      object: nil)], timeout: 8),
                       .completed, "Portrait must render page four, not the paired anchor at page three.")
        openDirectory()
        XCTAssertTrue(app.navigationBars["跳转到第 4 页"].waitForExistence(timeout: 6))
        fourth.tap()

        XCUIDevice.shared.orientation = .landscapeLeft
        expectCenter(pair)
        drag(next: false)
        expectCenter(wide)
        if !close.isHittable { center.tap() }
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
        close.tap()
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.tap()
        expectCenter(wide)
        openDirectory()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 6))
    }

    @MainActor func testCloseDuringLoadingAndReopenResumesWithoutStaleProgress() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "spread")
        let indicator = app.descendants(matching: .any)["reader-image-loading"].firstMatch
        XCTAssertTrue(waitForValue("50%", of: indicator, timeout: 10))
        let close = app.buttons["reader-close"].firstMatch
        if !close.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.50)).tap()
        }
        XCTAssertTrue(close.isHittable)
        close.tap()

        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.tap()
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["reader-drawn-spread"].exists)
        let spread = app.descendants(matching: .any)["reader-drawn-spread"].firstMatch
        XCTAssertTrue(spread.waitForExistence(timeout: 24))
        XCTAssertTrue(indicator.waitForNonExistence(timeout: 4))
    }

    @MainActor func testDoubleSpreadHasOneIndicatorWhenOneImageFinishesEarlier() throws {
        let app = try openReader(mode: "spread")
        let active = app.descendants(matching: .any).matching(identifier: "reader-image-loading")
        let indicator = active.firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        XCTAssertEqual(indicator.label, "正在加载双页图片")
        XCTAssertEqual(active.count, 1)
        XCTAssertTrue(waitForValue("50%", of: indicator, timeout: 10))
        XCTAssertEqual(active.count, 1)
        XCTAssertTrue(waitForValue("90%", of: indicator, timeout: 10))
        XCTAssertEqual(active.count, 1)
        XCTAssertTrue(indicator.waitForNonExistence(timeout: 16))
    }

    @MainActor func testSecondImageArrivingFirstIsDrawnWithoutASecondIndicator() throws {
        let app = try openReader(mode: "spread-reverse")
        let active = app.descendants(matching: .any).matching(identifier: "reader-image-loading")
        let indicator = active.firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForValue("50%", of: indicator, timeout: 10))
        XCTAssertTrue(waitForValue("60%", of: indicator, timeout: 10))
        let second = app.descendants(matching: .any)["reader-drawn-page-3"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 3))
        XCTAssertTrue(second.frame.intersects(app.frame))
        XCTAssertEqual(active.count, 1)
        XCTAssertFalse(app.descendants(matching: .any)["reader-drawn-page-2"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["reader-drawn-spread"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(indicator.waitForNonExistence(timeout: 4))
    }

    @MainActor func testPrimaryFailureRetainsSecondImageAndOffersOneRetry() throws {
        let app = try openReader(mode: "spread-error", splitCenter: true)
        let second = app.descendants(matching: .any)["reader-drawn-page-3"].firstMatch
        let retry = app.buttons.matching(identifier: "reader-retry-page-2")
        XCTAssertTrue(second.waitForExistence(timeout: 18))
        XCTAssertTrue(retry.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(second.exists)
        XCTAssertEqual(retry.count, 1)
        XCTAssertFalse(app.descendants(matching: .any)["reader-image-loading"].exists)
        XCTAssertEqual(retry.firstMatch.label, "重新加载第 2 页")
        XCTAssertFalse(app.buttons["reader-retry-page-3"].exists)
        retry.firstMatch.tap()
        let loading = app.descendants(matching: .any).matching(identifier: "reader-image-loading")
        XCTAssertTrue(loading.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(second.exists)
        XCTAssertEqual(loading.count, 1)
        XCTAssertTrue(app.descendants(matching: .any)["reader-drawn-spread"].firstMatch.waitForExistence(timeout: 16))
        XCTAssertTrue(loading.firstMatch.waitForNonExistence(timeout: 4))
    }

    @MainActor func testTwoFailedPagesRetryOnlyTheTappedPanel() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(mode: "spread-error-both", splitCenter: true)
        let right = app.buttons["reader-retry-page-2"]
        let left = app.buttons["reader-retry-page-3"]
        XCTAssertTrue(right.waitForExistence(timeout: 24))
        XCTAssertTrue(left.exists)
        XCTAssertGreaterThan(right.frame.midX, app.frame.midX)
        XCTAssertLessThan(left.frame.midX, app.frame.midX)

        let seek = app.sliders["reader-seek-slider"]
        let controls = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.75))
        XCTAssertTrue(seek.waitForNonExistence(timeout: 5))
        controls.tap()
        XCTAssertTrue(seek.waitForExistence(timeout: 4))
        XCTAssertTrue(right.exists && left.exists)
        controls.tap()
        XCTAssertTrue(seek.waitForNonExistence(timeout: 4))

        // Tap the information panel itself, not specifically the retry caption.
        right.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        XCTAssertTrue(right.waitForNonExistence(timeout: 5))
        XCTAssertTrue(left.exists)
        let recovered = app.descendants(matching: .any)["reader-drawn-page-2"].firstMatch
        XCTAssertTrue(recovered.waitForExistence(timeout: 16))
        XCTAssertTrue(left.exists, "The other page must stay failed until explicitly retried.")
        XCTAssertFalse(app.descendants(matching: .any)["reader-drawn-page-3"].exists)

        left.tap()
        XCTAssertTrue(left.waitForNonExistence(timeout: 5))
        XCTAssertTrue(recovered.exists, "Keep the recovered page visible while its partner retries.")
        let spread = app.descendants(matching: .any)["reader-drawn-spread"].firstMatch
        XCTAssertTrue(spread.waitForExistence(timeout: 16))

        let detail = app.topScene.buttons["gallery-detail-read"].firstMatch
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.021, dy: 0.31))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.31))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(spread.waitForNonExistence(timeout: 6), app.debugDescription)
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: detail)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 6), .completed, app.debugDescription)
    }

    @MainActor func testVerticalHasOneIndicatorWhileAdjacentImagesLoad() throws {
        try checkSingleIndicator(mode: "vertical")
    }

    @MainActor func testHorizontalHasOneIndicatorWhileAdjacentImagesLoad() throws {
        try checkSingleIndicator(mode: "horizontal")
    }

    @MainActor func testDetailGridUsesStaticPlaceholdersWhileImagesWait() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_LOADING"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_STATIC_PREVIEWS"] = "1"
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let first = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "第 1 页预览")).firstMatch
        for _ in 0..<4 {
            if first.exists, first.frame.midY > 0, first.frame.midY < app.frame.height * 0.85 { break }
            app.swipeUp()
        }
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertTrue(first.frame.midY > 0 && first.frame.midY < app.frame.height)
        XCTAssertEqual(app.activityIndicators.count, 0)
        XCTAssertEqual(app.progressIndicators.count, 0)
    }

    @MainActor private func checkSingleIndicator(mode: String) throws {
        let app = try openReader(mode: mode)
        let active = app.descendants(matching: .any).matching(identifier: "reader-image-loading")
        let indicator = active.firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        XCTAssertEqual(indicator.label, "正在加载图片")
        XCTAssertEqual(active.count, 1)
        XCTAssertTrue(waitForValue("20%", of: indicator, timeout: 10))
        XCTAssertEqual(active.count, 1)
        XCTAssertTrue(indicator.waitForNonExistence(timeout: 12))
    }

    @MainActor private func waitForValue(_ value: String, of indicator: XCUIElement, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value),
                                                     object: indicator)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor private func openReader(mode: String, splitCenter: Bool = false, legacy: Bool = false,
                                           autoPage: String? = nil, compactTapFixture: Bool = false,
                                           fit: Bool = false, batteryFixture: Bool = false,
                                           rotationFixture: Bool = false) throws -> XCUIApplication {
        if !splitCenter && autoPage == nil && !compactTapFixture {
            try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_LOADING"] == "1")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        if let autoPage {
            app.launchEnvironment["EH_FIXTURE_AUTO_PAGE"] = autoPage
        } else {
            app.launchEnvironment["EH_FIXTURE_READER_LOADING"] = mode
        }
        if compactTapFixture {
            app.launchEnvironment["EH_FIXTURE_VOLUME_PAGING"] = "1"
            app.launchEnvironment["EH_FIXTURE_SAVED_READER_PAGE"] = "1"
        }
        if rotationFixture { app.launchEnvironment["EH_FIXTURE_SCREEN_ROTATION"] = "1" }
        if batteryFixture { app.launchEnvironment["EH_FIXTURE_READER_BATTERY"] = "1" }
        if legacy { app.launchEnvironment["EH_FIXTURE_LEGACY_READER_GESTURES"] = "1" }
        if fit { app.launchArguments += ["-page_scaling", "3"] }
        if autoPage == "end-spread" {
            app.launchEnvironment["EH_FIXTURE_NATIVE_EXPORT_TRACE"] = "1"
        }
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        return app
    }
}
