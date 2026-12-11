import XCTest

/// The reader as ported from Android GalleryActivity (docs/android-spec/reader.md).
/// The local fixture gallery has three pages and reads left to right.
final class ReaderAndroidUITests: XCTestCase {
    // MARK: Chrome

    /// Android opens with nothing over the page; the info header is always there (B.3-B.5).
    @MainActor func testOpensWithNoChromeAndKeepsTheInfoHeader() throws {
        let app = try openReader()
        XCTAssertFalse(app.buttons["reader-close"].exists)
        XCTAssertFalse(app.sliders["reader-seek-slider"].exists)
        XCTAssertEqual(progress(app), "1/3")
        attachScreenshot(app, "reader-open")
    }

    /// The bottom-centre zone toggles the seek panel, auto-turn button and Back; they hide after 3 s.
    @MainActor func testBottomCentreTogglesSeekPanelThatHidesAfterThreeSeconds() throws {
        let app = try openReader()
        tap(app, 0.5, 0.8)
        let slider = app.sliders["reader-seek-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["reader-auto-page-toggle"].exists)
        XCTAssertTrue(app.buttons["reader-close"].isHittable)
        XCTAssertEqual(progress(app), "1/3", "The info header stays while the panel shows.")
        attachScreenshot(app, "reader-panel")
        XCTAssertTrue(slider.waitForNonExistence(timeout: 6), "The panel hides 3 s after it shows.")

        tap(app, 0.5, 0.8)
        XCTAssertTrue(slider.waitForExistence(timeout: 3))
        tap(app, 0.5, 0.8)
        XCTAssertTrue(slider.waitForNonExistence(timeout: 3))
    }

    @MainActor func testBackArrowWithThePanelClosesTheReader() throws {
        let app = try openReader()
        tap(app, 0.5, 0.8)
        let close = app.buttons["reader-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        close.tap()
        XCTAssertTrue(app.images["reader-image-1"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].waitForExistence(timeout: 5))
    }

    @MainActor func testLeadingEdgeSwipeClosesTheReader() throws {
        let app = try openReader()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.006, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.images["reader-image-1"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].waitForExistence(timeout: 5))
    }

    // MARK: Paging

    /// Side zones turn pages at once, in the reading direction (C.1, D.1).
    @MainActor func testSideZonesTurnPages() throws {
        let app = try openReader()
        tap(app, 0.9, 0.5)
        XCTAssertTrue(waitForProgress(app, "2/3"))
        tap(app, 0.9, 0.5)
        XCTAssertTrue(waitForProgress(app, "3/3"))
        tap(app, 0.9, 0.5)
        XCTAssertTrue(waitForProgress(app, "3/3"), "The last page stays.")
        tap(app, 0.1, 0.5)
        XCTAssertTrue(waitForProgress(app, "2/3"))
    }

    /// A drag turns the page only past the 48 dp gap; a short one snaps back (C.5).
    @MainActor func testDragTurnsOnlyPastThePageGap() throws {
        let app = try openReader()
        let image = app.images["reader-image-1"]
        let restingX = image.frame.minX
        drag(app, from: 0.6, by: -30)
        XCTAssertTrue(waitForProgress(app, "1/3"))
        XCTAssertEqual(image.frame.minX, restingX, accuracy: 2, "A short drag snaps back.")
        drag(app, from: 0.8, by: -200)
        XCTAssertTrue(waitForProgress(app, "2/3"))
        drag(app, from: 0.2, by: 200)
        XCTAssertTrue(waitForProgress(app, "1/3"))
    }

    @MainActor func testSeekBarJumpsOnRelease() throws {
        let app = try openReader()
        tap(app, 0.5, 0.8)
        let slider = app.sliders["reader-seek-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 3))
        slider.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(waitForProgress(app, "3/3"))
    }

    // MARK: Menu

    /// The top-centre zone opens 菜单; changes apply only on 确定 (G).
    @MainActor func testMenuAppliesOnlyOnOK() throws {
        let app = try openReader()
        tap(app, 0.5, 0.2)
        let menu = app.descendants(matching: .any)["reader-menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["菜单"].exists)
        attachScreenshot(app, "reader-menu")
        let showProgress = app.switches["reader-menu-show-progress"].firstMatch
        XCTAssertTrue(showProgress.exists)
        flip(showProgress)
        // Outside the card, clear of the Dynamic Island.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96)).tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 3))
        XCTAssertEqual(progress(app), "1/3", "Dismissing discards the change.")

        tap(app, 0.5, 0.2)
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        flip(showProgress)
        app.buttons["reader-menu-ok"].tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["reader-hud-progress"].exists, "确定 applies the change.")

        tap(app, 0.5, 0.2)
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        flip(showProgress)
        app.buttons["reader-menu-ok"].tap()
        XCTAssertTrue(waitForProgress(app, "1/3"))
    }

    /// 阅读方向, 自动翻页 and the header switches apply together on 确定 and reopen as set (G).
    @MainActor func testMenuDirectionIntervalAndClockApplyTogether() throws {
        let app = try openReader()
        app.openReaderMenu()
        app.pickReaderMenu("direction", "从右至左")
        app.setReaderMenuAutoPageInterval(15)
        app.setReaderMenuSwitch("show-clock", false)
        app.applyReaderMenu()
        XCTAssertFalse(app.staticTexts["reader-hud-clock"].exists)
        // Right to left, the left third is the next page.
        app.tapReaderLeft()
        XCTAssertTrue(app.waitForReaderPage("2/3"))
        app.tapReaderRight()
        XCTAssertTrue(app.waitForReaderPage("1/3"))

        app.openReaderMenu()
        XCTAssertTrue(app.buttons["reader-menu-direction"].label.contains("从右至左"))
        XCTAssertEqual(app.sliders["reader-menu-auto-page-interval"].value as? String, "15 秒")
        app.setReaderMenuSwitch("show-clock", true)
        app.applyReaderMenu()
        XCTAssertTrue(app.staticTexts["reader-hud-clock"].waitForExistence(timeout: 3))
    }

    // MARK: Page menu

    /// Long press opens 第 N 页 with 刷新 / 分享 / 保存 / 保存到 … (D.4).
    @MainActor func testLongPressOpensThePageMenu() throws {
        let app = try openReader()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1)
        XCTAssertTrue(app.staticTexts["第 1 页"].waitForExistence(timeout: 3))
        for label in ["刷新", "分享", "保存", "保存到 …"] {
            XCTAssertTrue(app.buttons[label].exists, label)
        }
        attachScreenshot(app, "reader-page-menu")
    }

    // MARK: Zoom

    /// Double tap steps through Android's stops: 1:1 pixel, fit width, fit height, 2x the larger (D.2).
    @MainActor func testDoubleTapStepsThroughZoomStops() throws {
        let app = try openReader()
        let image = app.images["reader-image-1"]
        let fit = image.frame
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        func waitForWidth(_ condition: @escaping (CGFloat) -> Bool) -> Bool {
            let match = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition(image.frame.width) }, object: nil)
            return XCTWaiter.wait(for: [match], timeout: 3) == .completed
        }
        // The fixture page (360×540 px) is taller than the screen's shape, so its stops
        // are 1:1 pixel (120 pt), fit width (402 pt), fit height, and twice that.
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.doubleTap()
        XCTAssertTrue(waitForWidth { $0 > fit.width + 4 }, "A double tap zooms past 匹配屏幕.")
        attachScreenshot(app, "reader-zoomed")
        var widths: [CGFloat] = [image.frame.width]
        for _ in 0..<3 where image.frame.width >= fit.width - 4 {
            center.doubleTap()
            _ = waitForWidth { abs($0 - widths.last!) > 4 }
            widths.append(image.frame.width)
        }
        XCTAssertLessThan(image.frame.width, fit.width - 4,
                          "Past the largest stop, the smallest comes next: \(widths)")
        XCTAssertEqual(image.frame.width, 120, accuracy: 2, "The smallest stop shows one image pixel per screen pixel.")
        XCTAssertEqual(progress(app), "1/3", "Double taps never turn the page.")
    }

    // MARK: Guide

    @MainActor func testFirstRunGuideHasTwoSteps() throws {
        let app = try openReader(guide: true)
        let guide = app.descendants(matching: .any)["reader-guide"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        // The guide is one button for VoiceOver; its label is the step's text.
        XCTAssertTrue(guide.label.contains("进度条"), guide.label)
        attachScreenshot(app, "reader-guide-1")
        guide.tap()
        let second = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "长按打开页面菜单"), object: guide)
        XCTAssertEqual(XCTWaiter.wait(for: [second], timeout: 3), .completed)
        guide.tap()
        XCTAssertTrue(guide.waitForNonExistence(timeout: 3))
    }

    // MARK: Helpers

    @MainActor private func openReader(guide: Bool = false) throws -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        if guide { app.launchEnvironment["EH_FIXTURE_READER_GUIDE"] = "1" }
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 7))
        read.tap()
        XCTAssertTrue(app.images["reader-image-1"].waitForExistence(timeout: 8), app.debugDescription)
        if !guide { XCTAssertTrue(waitForProgress(app, "1/3")) }
        return app
    }

    @MainActor private func tap(_ app: XCUIApplication, _ x: CGFloat, _ y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    @MainActor private func drag(_ app: XCUIApplication, from x: CGFloat, by dx: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    @MainActor private func flip(_ toggle: XCUIElement) {
        // A SwiftUI Toggle's switch sits at its trailing edge.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    @MainActor private func progress(_ app: XCUIApplication) -> String? {
        let label = app.staticTexts["reader-hud-progress"]
        return label.exists ? label.label : nil
    }

    @MainActor private func waitForProgress(_ app: XCUIApplication, _ text: String) -> Bool {
        let label = app.staticTexts["reader-hud-progress"]
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", text), object: label)
        return XCTWaiter.wait(for: [match], timeout: 4) == .completed
    }

    @MainActor private func attachScreenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
