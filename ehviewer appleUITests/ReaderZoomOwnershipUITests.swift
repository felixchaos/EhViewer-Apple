import XCTest

final class ReaderZoomOwnershipUITests: XCTestCase {
    @MainActor func testFittedReaderPagesRepeatedlyAndZoomedReaderRevealsBackAtCenter() throws {
        XCUIDevice.shared.orientation = .portrait
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launchEnvironment["EH_FIXTURE_LEGACY_READER_GESTURES"] = "1"
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()

        let first = app.staticTexts["reader-zoom-page-1"]
        let second = app.staticTexts["reader-zoom-page-2"]
        let third = app.staticTexts["reader-zoom-page-3"]
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.46))
        let close = app.buttons["reader-close"]
        XCTAssertTrue(waitForVisible(first, label: "Fit", in: app))
        swipeForward(in: app)
        XCTAssertTrue(waitForVisible(second, label: "Fit", in: app))
        swipeForward(in: app)
        XCTAssertTrue(waitForVisible(third, label: "Fit", in: app))

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.21, dy: 0.50))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 0.50))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(waitForVisible(second, label: "Fit", in: app))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(waitForVisible(first, label: "Fit", in: app))

        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        center.doubleTap()
        XCTAssertTrue(waitForVisible(first, label: "Zoomed", in: app))
        XCTAssertFalse(close.exists, "Double tap zoom must not also show chrome.")
        center.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["reader-settings-done"].exists)
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(read.waitForExistence(timeout: 6))
    }

    @MainActor func testJumpFromZoomedPageDoesNotLockTheNextPage() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_GESTURES"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()

        let first = app.staticTexts["reader-zoom-page-1"]
        let second = app.staticTexts["reader-zoom-page-2"]
        let third = app.staticTexts["reader-zoom-page-3"]
        XCTAssertTrue(waitForVisible(first, label: "Fit", in: app))
        jumpTo(2, in: app)
        XCTAssertTrue(waitForVisible(second, label: "Fit", in: app))
        swipeForward(in: app)
        XCTAssertTrue(waitForVisible(third, label: "Fit", in: app), "Unzoomed control must allow swiping after a grid jump.")
        jumpTo(1, in: app)
        XCTAssertTrue(waitForVisible(first, label: "Fit", in: app))

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.43)).doubleTap()
        XCTAssertTrue(waitForVisible(first, label: "Zoomed", in: app))
        jumpTo(2, in: app)
        XCTAssertTrue(waitForVisible(second, label: "Fit", in: app), "Grid must reach page 2 even when the prior page was zoomed.")
        swipeForward(in: app)
        XCTAssertTrue(waitForVisible(third, label: "Fit", in: app),
                      "The unzoomed destination must not inherit page 1's scroll lock.")
    }

    @MainActor func testVerticalReaderZoomsAndPansWithoutLeavingContinuousScroll() throws {
        let app = try openVerticalReader()
        let fit = try XCTUnwrap(waitForMetrics(app) { $0.width > 0 })
        let point = app.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.43))
        point.doubleTap()
        let zoomed = try XCTUnwrap(waitForMetrics(app) { $0.width > fit.width * 3 / 2 },
                                   "Double tap must enlarge the vertical reader's canvas.")
        XCTAssertGreaterThan(zoomed.y, fit.y + 60, "Zoom should preserve the tapped region.")
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.81, dy: 0.53))
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.21, dy: 0.53))
        right.press(forDuration: 0.05, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0.05)
        let panned = try XCTUnwrap(waitForMetrics(app) { $0.x > zoomed.x + 30 })
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.77))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.23))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        let firstScroll = try XCTUnwrap(waitForMetrics(app) { $0.y > panned.y + 120 && $0.width == zoomed.width })
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        XCTAssertNotNil(waitForMetrics(app) { $0.y > firstScroll.y + 120 && $0.width == zoomed.width })
        point.doubleTap()
        XCTAssertNotNil(waitForMetrics(app) { abs($0.width - fit.width) <= 2 && abs($0.x) <= 2 })
    }

    @MainActor func testFreshVerticalDragPersistsAcrossPageBoundaryAndReopensThere() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openVerticalReader(legacy: true, splitCenter: true)
        let controls = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.62))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.76))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.23))
        let close = app.buttons["reader-close"]
        let pages = app.buttons["reader-pages"]
        func revealDirectory() {
            if !close.isHittable { controls.tap() }
            if !pages.isHittable { controls.tap() }
            XCTAssertTrue(pages.waitForExistence(timeout: 5))
            pages.tap()
        }
        // Scroll beyond the first synthetic image using real drags, not a jump
        // command. The visible top ID must make it all the way to persistence.
        let before = try XCTUnwrap(waitForMetrics(app) { $0.width > 0 })
        if close.isHittable {
            controls.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }
        for _ in 0..<4 {
            bottom.press(forDuration: 0.08, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        }
        let after = try XCTUnwrap(waitForMetrics(app) { $0.y > before.y + 1_150 },
                                  "The drag must reach the following image before checking progress.")
        let tracking = app.staticTexts["Fixture vertical reader"].value as? String
        print("Vertical fresh drag offset \(before.y) -> \(after.y), position \(tracking ?? "unknown")")
        revealDirectory()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5))
        let title = app.navigationBars.firstMatch.identifier
        XCTAssertNotEqual(title, "跳转到第 1 页")
        XCTAssertTrue(title.hasPrefix("跳转到第 "), title)
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        let resume = app.buttons["继续阅读"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        revealDirectory()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
    }

    @MainActor func testLegacyVerticalZoomCanScrollAndRestoreToolbar() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openVerticalReader(legacy: true)
        let fit = try XCTUnwrap(waitForMetrics(app) { $0.width > 0 })
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.43))
        center.doubleTap()
        let zoomed = try XCTUnwrap(waitForMetrics(app) { $0.width > fit.width * 3 / 2 })
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.77))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.24))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        let first = try XCTUnwrap(waitForMetrics(app) { $0.y > zoomed.y + 120 && $0.width == zoomed.width })
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        XCTAssertNotNil(waitForMetrics(app) { $0.y > first.y + 120 && $0.width == zoomed.width })
        let close = app.buttons["reader-close"]
        if close.exists { center.tap(); XCTAssertTrue(close.waitForNonExistence(timeout: 5)) }
        center.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
    }

    @MainActor func testTabletLegacyVerticalZoomScrollsBothWaysAndReturnsToBrowse() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openVerticalReader(legacy: true, splitCenter: true)
        let fit = try XCTUnwrap(waitForMetrics(app) { $0.width > 0 })
        let zoomPoint = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.43))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.25))
        let toggle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60))
        let close = app.buttons["reader-close"]
        let settings = app.buttons["reader-settings-done"]

        zoomPoint.doubleTap()
        let zoomed = try XCTUnwrap(waitForMetrics(app) { $0.width > fit.width * 3 / 2 })
        XCTAssertFalse(settings.exists, "Double tap must zoom without opening the settings sheet.")
        if close.exists {
            toggle.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }

        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.77))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.24))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        let first = try XCTUnwrap(waitForMetrics(app) { $0.y > zoomed.y + 120 && $0.width == zoomed.width })
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        let second = try XCTUnwrap(waitForMetrics(app) { $0.y > first.y + 120 && $0.width == zoomed.width },
                                   "A second forward drag should continue to scroll while zoomed.")
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.05)
        let reversed = try XCTUnwrap(waitForMetrics(app) { $0.y < second.y - 120 && $0.width == zoomed.width },
                                     "Reverse drag must return toward earlier content without resetting zoom.")

        upper.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
        XCTAssertNotNil(waitForMetrics(app) { $0.width == reversed.width && abs($0.y - reversed.y) < 40 })
        XCTAssertFalse(close.exists, "Opening settings does not bring up the progress controls.")

        toggle.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
        let detailBack = app.sceneBackButton
        XCTAssertTrue(detailBack.isHittable)
        app.popScene()
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").isHittable)
    }

    @MainActor func testTabletLegacyVerticalPinchEndsBeforeFreshBidirectionalDrag() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try openVerticalReader(legacy: true, splitCenter: true)
        let fit = try XCTUnwrap(waitForMetrics(app) { $0.width > 0 })
        let close = app.buttons["reader-close"]
        if close.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60)).tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }
        app.pinch(withScale: 1.8, velocity: 0.8)
        let zoomed = try XCTUnwrap(waitForMetrics(app) { $0.width > fit.width * 5 / 4 })
        let trace = app.staticTexts["Fixture pinch"].value as? String ?? ""
        XCTAssertEqual(trace.split(separator: "|").dropFirst().first, "3", "The two-finger gesture ended before the new drag.")

        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.77))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.24))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        let advanced = try XCTUnwrap(waitForMetrics(app) { $0.y > zoomed.y + 120 && abs($0.width - zoomed.width) <= 2 })
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.05)
        XCTAssertNotNil(waitForMetrics(app) { $0.y < advanced.y - 120 && abs($0.width - zoomed.width) <= 2 })

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60)).tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
    }

    @MainActor func testLegacyVerticalReadingKeepsZoomedPageThroughRotationAndResume() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openVerticalReader(legacy: true, splitCenter: true)
        let pages = app.buttons["reader-pages"]
        let close = app.buttons["reader-close"]
        let controlsPoint = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60))

        func revealControls() {
            if !close.isHittable { controlsPoint.tap() }
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            // Back can stay visible after the page controls themselves time out.
            if !pages.isHittable { controlsPoint.tap() }
            XCTAssertTrue(pages.isHittable)
        }

        func assertPageTwo() {
            revealControls()
            pages.tap()
            XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
            app.buttons["完成"].firstMatch.tap()
        }

        revealControls()
        pages.tap()
        let second = app.buttons["2"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.tap()
        let unzoomed = try XCTUnwrap(waitForMetrics(app) { $0.y > 1000 && $0.width > 0 })
        if close.isHittable {
            controlsPoint.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }
        app.pinch(withScale: 1.8, velocity: 0.8)
        let zoomed = try XCTUnwrap(waitForMetrics(app) { $0.width > unzoomed.width * 5 / 4 })
        XCTAssertGreaterThan(zoomed.y, unzoomed.y)

        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = try XCTUnwrap(waitForMetrics(app) { $0.width > zoomed.width * 3 / 2 })
        assertPageTwo()
        if close.isHittable {
            controlsPoint.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.54, dy: 0.74))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.54, dy: 0.24))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        let advanced = try XCTUnwrap(waitForMetrics(app) { $0.y > wide.y + 100 && abs($0.width - wide.width) <= 2 })
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.05)
        XCTAssertNotNil(waitForMetrics(app) { $0.y < advanced.y - 100 && abs($0.width - wide.width) <= 2 })

        XCUIDevice.shared.orientation = .portrait
        XCTAssertNotNil(waitForMetrics(app) { abs($0.width - zoomed.width) <= 2 })
        assertPageTwo()
        XCTAssertTrue(close.isHittable)
        close.tap()
        let resume = app.buttons["继续阅读"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        assertPageTwo()
        close.tap()
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
    }

    @MainActor func testTabletHorizontalPinchThenVerticalPanStaysOnSamePage() throws {
        XCUIDevice.shared.orientation = .portrait
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launchEnvironment["EH_FIXTURE_HORIZONTAL_TALL_PAN"] = "1"
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        let first = app.staticTexts["reader-zoom-page-1"]
        let next = app.staticTexts["reader-zoom-page-2"]
        XCTAssertTrue(waitForVisible(first, label: "Fit", in: app))
        let close = app.buttons["reader-close"]
        if close.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60)).tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }
        app.pinch(withScale: 1.85, velocity: 0.8)
        let zoomed = try XCTUnwrap(waitForPagedPan(first) { $0.scale > 1250 })
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.77))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.25))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        let moved = try XCTUnwrap(waitForPagedPan(first) { $0.y < zoomed.y - 80 && abs($0.scale - zoomed.scale) <= 2 })
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.05)
        XCTAssertNotNil(waitForPagedPan(first) { $0.y > moved.y + 80 && abs($0.scale - zoomed.scale) <= 2 })
        XCTAssertTrue(waitForVisible(first, label: "Zoomed", in: app))
        if next.exists { XCTAssertFalse(app.frame.contains(next.frame.origin), "Vertical panning must not page forward.") }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60)).tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
    }

    @MainActor private func waitForPagedPan(
        _ page: XCUIElement, matching: ((scale: Int, y: Int)) -> Bool
    ) -> (scale: Int, y: Int)? {
        let deadline = Date().addingTimeInterval(6)
        repeat {
            if page.exists {
                let values = (page.value as? String ?? "").split(separator: "|").compactMap { Int($0) }
                if values.count == 2, matching((values[0], values[1])) { return (values[0], values[1]) }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return nil
    }

    @MainActor func testVerticalReaderSupportsTwoFingerPinch() throws {
        let app = try openVerticalReader()
        let fit = try XCTUnwrap(waitForMetrics(app) { $0.width > 0 })
        let point = app.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.43))
        let controls = app.buttons["reader-pages"]
        if controls.exists {
            point.tap()
            XCTAssertTrue(controls.waitForNonExistence(timeout: 5), "Both fingers need to begin on the artwork, not on toolbars.")
        }
        point.doubleTap()
        let zoomed = try XCTUnwrap(waitForMetrics(app) { $0.width > fit.width * 3 / 2 })
        app.pinch(withScale: 0.65, velocity: -0.35)
        let reduced = waitForMetrics(app) { $0.width < zoomed.width * 9 / 10 }
        let final = app.staticTexts["Fixture vertical zoom"].value as? String ?? "unavailable"
        let phase = app.staticTexts["Fixture pinch"].value as? String ?? "unavailable"
        let shrunk = try XCTUnwrap(reduced, "Pinch-in (fit: \(fit.width), zoom: \(zoomed.width), settled: \(final), phase: \(phase)).")
        app.pinch(withScale: 1.7, velocity: 1)
        XCTAssertNotNil(waitForMetrics(app) { $0.width > shrunk.width * 5 / 4 },
                        "Pinching out must enlarge images without switching to horizontal paging.")
    }

    @MainActor private func openVerticalReader(legacy: Bool = false, splitCenter: Bool = false) throws -> XCUIApplication {
        if !splitCenter {
            try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_GESTURES"] == "1")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launchEnvironment["EH_FIXTURE_VERTICAL_GESTURES"] = "1"
        if legacy { app.launchEnvironment["EH_FIXTURE_LEGACY_READER_GESTURES"] = "1" }
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        XCTAssertTrue(app.staticTexts["Fixture vertical zoom"].waitForExistence(timeout: 8))
        return app
    }

    private struct Metrics { var x: Int; var y: Int; var width: Int }

    @MainActor private func waitForMetrics(_ app: XCUIApplication, matching: (Metrics) -> Bool) -> Metrics? {
        let element = app.staticTexts["Fixture vertical zoom"]
        let deadline = Date().addingTimeInterval(6)
        repeat {
            let values = (element.value as? String ?? "").split(separator: "|").compactMap { Int($0) }
            if values.count == 3 {
                let metrics = Metrics(x: values[0], y: values[1], width: values[2])
                if matching(metrics) { return metrics }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return nil
    }

    @MainActor private func swipeForward(in app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: 0.50))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.50))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    @MainActor private func jumpTo(_ page: Int, in app: XCUIApplication) {
        let directory = app.buttons["reader-pages"]
        if !directory.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.43)).tap()
        }
        XCTAssertTrue(directory.waitForExistence(timeout: 6))
        directory.tap()
        let target = app.buttons[String(page)].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        XCTAssertTrue(target.waitForNonExistence(timeout: 5))
    }

    @MainActor private func waitForVisible(_ page: XCUIElement, label: String, in app: XCUIApplication) -> Bool {
        let deadline = Date().addingTimeInterval(6)
        repeat {
            if page.exists, page.label == label,
               page.frame.midX >= app.frame.minX && page.frame.midX < app.frame.midX,
               page.frame.midY >= app.frame.minY && page.frame.midY < app.frame.midY {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return false
    }
}
