import XCTest

/// Zoom in the reader as Android's GL gallery does it (docs/android-spec/reader.md C.2, C.5, C.6, D.2, D.3).
/// The gesture fixture has three 360×540 px pages; with 从上至下 each page is 360×1560 px.
final class ReaderZoomOwnershipUITests: XCTestCase {
    // MARK: Pager (从左至右)

    /// Drags turn fitted pages both ways; a double tap zooms without showing the panel, and
    /// the bottom-centre zone still shows it on a zoomed page (zones ignore zoom, D.1).
    @MainActor func testFittedReaderPagesRepeatedlyAndZoomedReaderRevealsBackAtCenter() throws {
        let app = try openReader()
        let fit = try XCTUnwrap(settledFrame(of: app.readerImage(1)))
        for page in [2, 3] {
            drag(app, from: 0.84, to: 0.15)
            XCTAssertTrue(waitForFittedPage(app, page, width: fit.width))
        }
        for page in [2, 1] {
            drag(app, from: 0.21, to: 0.83)
            XCTAssertTrue(waitForFittedPage(app, page, width: fit.width))
        }

        let close = app.buttons["reader-close"]
        XCTAssertFalse(close.exists)
        try zoomIn(app, page: 1, beyond: fit.width)
        XCTAssertFalse(close.exists, "Double tap zoom must not also show the seek panel.")
        XCTAssertFalse(app.readerMenu.exists, "Double tap zoom must not open 菜单.")
        app.showReaderPanel()
        XCTAssertTrue(close.isHittable)
        XCTAssertEqual(app.readerProgressText, "1/3")
        close.tap()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
    }

    /// A seek-bar jump binds pages again, so a zoomed page neither zooms nor locks the next
    /// one; a tap-zone turn shows the next page at its own fit (PLM places a page when it binds it).
    @MainActor func testJumpFromZoomedPageDoesNotLockTheNextPage() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_GESTURES"] == "1")
        let app = try openReader()
        let fit = try XCTUnwrap(settledFrame(of: app.readerImage(1)))
        try zoomIn(app, page: 1, beyond: fit.width)
        app.seekReader(to: 0.5)
        XCTAssertTrue(waitForFittedPage(app, 2, width: fit.width), "The seek bar must reach page 2 at its own fit.")
        drag(app, from: 0.84, to: 0.15)
        XCTAssertTrue(waitForFittedPage(app, 3, width: fit.width),
                      "The unzoomed destination must not inherit page 1's scroll lock.")

        // Let the panel hide (3 s) so the next seek starts from a fresh panel.
        XCTAssertTrue(app.sliders["reader-seek-slider"].waitForNonExistence(timeout: 6))
        app.seekReader(to: 0)
        XCTAssertTrue(waitForFittedPage(app, 1, width: fit.width), "A jump places page 1 again at its fit.")
        try zoomIn(app, page: 1, beyond: fit.width)
        app.tapReaderRight()
        XCTAssertTrue(waitForFittedPage(app, 2, width: fit.width), "Turning from a zoomed page shows the next one fitted.")
    }

    /// 固定缩放: every page placed after a zoom uses the last zoom (PLM mScaleValue, C.2).
    @MainActor func testFixedScaleCarriesTheZoomToNewPages() throws {
        let app = try openReader(scaling: 4)
        // 固定缩放 starts at 1.0: one image pixel per screen pixel.
        let start = try XCTUnwrap(settledFrame(of: app.readerImage(1)))
        let first = try zoomIn(app, page: 1, beyond: start.width)
        let zoomed = try zoomIn(app, page: 1, beyond: first.width)
        app.seekReader(to: 1)
        XCTAssertTrue(app.waitForReaderPage("3/3"))
        // A zoomed page can be wider than the screen, so wait for its frame, not for a hit.
        let third = app.readerImage(3)
        XCTAssertNotNil(waitForFrame(of: third) {
            (third.value as? String) == "已加载" && abs($0.width - zoomed.width) <= 2
        }, "Page 3 is placed at page 1's last zoom (\(zoomed.width) pt).")
    }

    /// Pinch zooms the page; a vertical drag then pans inside it and never turns the page,
    /// since only a mostly horizontal first move can leave the page (PLM:639-641).
    @MainActor func testTabletHorizontalPinchThenVerticalPanStaysOnSamePage() throws {
        let app = try openReader(tallPages: true)
        let first = app.readerImage(1)
        let fit = try XCTUnwrap(settledFrame(of: first))
        app.pinch(withScale: 1.85, velocity: 0.8)
        let zoomed = try XCTUnwrap(waitForFrame(of: first) { $0.width > fit.width * 5 / 4 }, "Pinch zooms page 1.")
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.77))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.25))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        let moved = try XCTUnwrap(waitForFrame(of: first) {
            $0.minY < zoomed.minY - 80 && abs($0.width - zoomed.width) <= 2
        })
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.05)
        XCTAssertNotNil(waitForFrame(of: first) { $0.minY > moved.minY + 80 && abs($0.width - zoomed.width) <= 2 })
        XCTAssertEqual(app.readerProgressText, "1/3", "Vertical panning must not page forward.")
        app.closeReader()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].waitForExistence(timeout: 6))
    }

    // MARK: Continuous scroll (从上至下)

    /// Double tap zooms the strip to 2x around the tap; the zoomed strip pans sideways and
    /// scrolls both ways at the same zoom; a second double tap returns to 1x (C.6, D.2).
    @MainActor func testVerticalReaderZoomsAndPansWithoutLeavingContinuousScroll() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_GESTURES"] == "1")
        let app = try openReader(vertical: true)
        let page = app.readerImage(1)
        let fit = try XCTUnwrap(settledFrame(of: page))
        let point = app.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.43))
        point.doubleTap()
        let zoomed = try XCTUnwrap(waitForFrame(of: page) { $0.width > fit.width * 3 / 2 },
                                   "Double tap must enlarge the vertical reader's pages.")
        XCTAssertLessThan(zoomed.minY, fit.minY - 60, "Zoom should keep the tapped region under the finger.")
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.81, dy: 0.53))
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.21, dy: 0.53))
        right.press(forDuration: 0.05, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0.05)
        let panned = try XCTUnwrap(waitForFrame(of: page) { $0.minX < zoomed.minX - 30 })
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.77))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.23))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        let firstScroll = try XCTUnwrap(waitForFrame(of: page) {
            $0.minY < panned.minY - 120 && abs($0.width - zoomed.width) <= 2
        })
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        let secondScroll = try XCTUnwrap(waitForFrame(of: page) {
            $0.minY < firstScroll.minY - 120 && abs($0.width - zoomed.width) <= 2
        }, "A second forward drag should continue to scroll while zoomed.")
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.05)
        XCTAssertNotNil(waitForFrame(of: page) { $0.minY > secondScroll.minY + 120 && abs($0.width - zoomed.width) <= 2 },
                        "A reverse drag must return toward earlier content without resetting zoom.")
        XCTAssertEqual(app.readerProgressText, "1/3")
        point.doubleTap()
        XCTAssertNotNil(waitForFrame(of: page) { abs($0.width - fit.width) <= 2 && abs($0.minX) <= 2 })
    }

    /// Android saves progress on every current-page change, drags in 从上至下 included,
    /// and 阅读 resumes there (reader.md I.1, A.3).
    @MainActor func testFreshVerticalDragPersistsAcrossPageBoundaryAndReopensThere() throws {
        let app = try openReader(vertical: true)
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.76))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.23))
        // Real drags, not a jump: the first page any part of which is on screen is current (C.6).
        for _ in 0..<8 where app.readerProgressText != "2/3" {
            bottom.press(forDuration: 0.08, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.05)
        }
        XCTAssertTrue(app.waitForReaderPage("2/3"), "The drags must scroll page 1 off screen.")
        app.closeReader()
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.tap()
        XCTAssertTrue(waitForShownPage(app, 2), "阅读 must resume on the page the drags reached.")
        app.closeReader()
        XCTAssertTrue(read.waitForExistence(timeout: 6))
    }

    /// Pinch works in the strip within its 1x-2x range and never switches to the pager (D.3).
    @MainActor func testVerticalReaderSupportsTwoFingerPinch() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_GESTURES"] == "1")
        let app = try openReader(vertical: true)
        let page = app.readerImage(1)
        let fit = try XCTUnwrap(settledFrame(of: page))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.43)).doubleTap()
        let zoomed = try XCTUnwrap(waitForFrame(of: page) { $0.width > fit.width * 3 / 2 })
        app.pinch(withScale: 0.65, velocity: -0.35)
        let shrunk = try XCTUnwrap(waitForFrame(of: page) { $0.width < zoomed.width * 9 / 10 },
                                   "Pinch-in (fit: \(fit.width), zoom: \(zoomed.width)).")
        app.pinch(withScale: 1.7, velocity: 1)
        let enlarged = try XCTUnwrap(waitForFrame(of: page) { $0.width > shrunk.width * 5 / 4 },
                                     "Pinching out must enlarge images without switching to horizontal paging.")
        XCTAssertLessThanOrEqual(enlarged.width, fit.width * 2 + 2, "The strip zooms to 2x at most.")
        XCTAssertEqual(app.readerProgressText, "1/3")
    }

    // MARK: Helpers

    /// Opens the gesture fixture from detail 阅读 and waits for page 1.
    /// `scaling` is 页面缩放 for this launch only (3 匹配屏幕, 4 固定缩放).
    @MainActor private func openReader(vertical: Bool = false, tallPages: Bool = false,
                                       scaling: Int = 3) throws -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        if vertical { app.launchEnvironment["EH_FIXTURE_VERTICAL_GESTURES"] = "1" }
        if tallPages { app.launchEnvironment["EH_FIXTURE_HORIZONTAL_TALL_PAN"] = "1" }
        app.launchArguments += ["-page_scaling", "<integer>\(scaling)</integer>"]
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        XCTAssertTrue(waitForShownPage(app, 1), app.debugDescription)
        return app
    }

    /// Double-taps the centre until page `page` is wider than `width`; returns its settled frame.
    @MainActor @discardableResult
    private func zoomIn(_ app: XCUIApplication, page: Int, beyond width: CGFloat) throws -> CGRect {
        let image = app.readerImage(page)
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.doubleTap()
        if let zoomed = waitForFrame(of: image, timeout: 3, matching: { $0.width > width + 4 }) { return zoomed }
        // Once more, in case the first double tap was not recognised.
        center.doubleTap()
        return try XCTUnwrap(waitForFrame(of: image, timeout: 3) { $0.width > width + 4 },
                             "A double tap zooms page \(page).")
    }

    /// Waits until `page` is current, loaded and on screen.
    @MainActor private func waitForShownPage(_ app: XCUIApplication, _ page: Int) -> Bool {
        let image = app.readerImage(page)
        let shown = NSPredicate { _, _ in
            app.readerProgressText == "\(page)/3" && image.exists
                && (image.value as? String) == "已加载" && image.isHittable
        }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 6) == .completed
    }

    /// Waits until `page` is shown at the given (fitted) width.
    @MainActor private func waitForFittedPage(_ app: XCUIApplication, _ page: Int, width: CGFloat) -> Bool {
        waitForShownPage(app, page)
            && waitForFrame(of: app.readerImage(page), matching: { abs($0.width - width) <= 2 }) != nil
    }

    @MainActor private func settledFrame(of element: XCUIElement) -> CGRect? {
        waitForFrame(of: element) { _ in true }
    }

    /// Polls the element's frame until it matches and has stopped moving between two samples.
    @MainActor private func waitForFrame(of element: XCUIElement, timeout: TimeInterval = 6,
                                         matching: (CGRect) -> Bool) -> CGRect? {
        var last: CGRect?
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists {
                let frame = element.frame
                if matching(frame), let last, abs(last.minX - frame.minX) < 1, abs(last.minY - frame.minY) < 1,
                   abs(last.width - frame.width) < 1 {
                    return frame
                }
                last = frame
            } else {
                last = nil
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return nil
    }

    @MainActor private func drag(_ app: XCUIApplication, from startX: CGFloat, to endX: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: startX, dy: 0.50))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: 0.50))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }
}
