import XCTest

/// Reader paging, loading and 菜单 behaviour on the offline fixture galleries
/// (docs/android-spec/reader.md).
/// - EH_FIXTURE_AUTO_PAGE galleries have five pages and always open left to right.
/// - EH_FIXTURE_READER_LOADING galleries have three pages; every page read is held about 5 s
///   with a known percentage, then 6 s more (12 s for the slower page).
final class ReaderLoadingIndicatorUITests: XCTestCase {
    // MARK: Auto-turn (D.6)

    /// Right to left, auto-turn still goes to the next page: first after t s, then every 2t.
    @MainActor func testAutomaticRTLPageTurnsUseInitialAndRecurringDelayAndPause() throws {
        let app = try openReader(autoPage: "cadence")
        XCTAssertTrue(app.waitForReaderPage("1/5"))
        pickInMenu(app, "direction", "从右至左")
        let toggle = autoPageToggle(app)
        XCTAssertEqual(toggle.label, "自动翻页")
        let clock = ContinuousClock()
        let started = clock.now
        toggle.tap()
        XCTAssertTrue(app.waitForReaderPage("2/5", timeout: 4.5))
        let firstArrival = started.duration(to: clock.now)
        XCTAssertGreaterThan(firstArrival, .seconds(1.3))
        XCTAssertLessThan(firstArrival, .seconds(4.5))
        XCTAssertTrue(app.waitForReaderPage("3/5", timeout: 5.5))
        let secondArrival = started.duration(to: clock.now)
        XCTAssertGreaterThan(secondArrival, .seconds(5.3))
        XCTAssertLessThan(secondArrival, .seconds(9))
        // It keeps running after the panel hides; the panel comes back to pause it.
        autoPageToggle(app).tap()
        XCTAssertFalse(app.waitForReaderPage("4/5", timeout: 4.6))
        XCTAssertEqual(app.readerProgressText, "3/5")

        // Closing while it runs stops it: the reader reopens where it was, with auto-turn off.
        // Back is still up from the toggle's panel; tap it before the first turn is due.
        autoPageToggle(app).tap()
        app.buttons["reader-close"].tap()
        XCTAssertTrue(app.readerProgress.waitForNonExistence(timeout: 6), "The reader closes.")
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))
        read.tap()
        XCTAssertTrue(app.waitForReaderPage("3/5"), app.debugDescription)
        XCTAssertEqual(autoPageToggle(app).label, "自动翻页")
    }

    /// Leaving the app pauses auto-turn; coming back starts a fresh delay on the same page.
    @MainActor func testAutomaticPagingPausesOnHomeAndResumesFromTheSamePage() throws {
        let app = try openReader(autoPage: "cadence")
        XCTAssertTrue(app.waitForReaderPage("1/5"))
        autoPageToggle(app).tap()
        XCTAssertTrue(app.waitForReaderPage("2/5", timeout: 5))

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 4))
        // Stay away longer than the next scheduled turn.
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 3))
        XCTAssertEqual(app.readerProgressText, "2/5", "Leaving the app must not commit the next page.")
        XCTAssertFalse(app.waitForReaderPage("3/5", timeout: 0.65),
                       "A turn scheduled before leaving must not fire on return.")
        XCTAssertTrue(app.waitForReaderPage("3/5", timeout: 4), "Auto-turn resumes with a new delay.")
        // Still running. Pausing, and closing while running, are covered by the RTL test: one
        // turn interval is too short to reach the toggle here after the resume checks.
        XCTAssertEqual(autoPageToggle(app).label, "暂停自动翻页")
    }

    /// Auto-turn stops by itself at the last page, and turning back does not restart it.
    @MainActor func testAutomaticPageTurnsStopAtFinalSinglePage() throws {
        let app = try openReader(autoPage: "end-single")
        XCTAssertTrue(app.waitForReaderPage("4/5"))
        autoPageToggle(app).tap()
        XCTAssertTrue(app.waitForReaderPage("5/5", timeout: 5))
        // Let the tick after the last page pass, then read the button's state.
        XCTAssertFalse(app.waitForReaderPage("4/5", timeout: 4.4))
        XCTAssertEqual(autoPageToggle(app).label, "自动翻页")
        XCTAssertEqual(app.readerProgressText, "5/5")

        app.tapReaderLeft()
        XCTAssertTrue(app.waitForReaderPage("4/5"))
        XCTAssertFalse(app.waitForReaderPage("5/5", timeout: 3.3), "Going back must not restart auto-turn.")
    }

    /// 自动翻页(秒) runs 0-15 and applies only on 确定. With 0, Android shows the pause icon
    /// but never turns (G row 5, D.6).
    @MainActor func testMenuAutoPageIntervalAppliesOnOKAndZeroNeverTurns() throws {
        let app = try openReader(autoPage: "cadence")
        XCTAssertTrue(app.waitForReaderPage("1/5"))
        let interval = app.sliders["reader-menu-auto-page-interval"].firstMatch
        app.openReaderMenu()
        XCTAssertEqual(interval.value as? String, "2 秒")
        app.setReaderMenuAutoPageInterval(0)
        app.dismissReaderMenu()
        app.openReaderMenu()
        XCTAssertEqual(interval.value as? String, "2 秒", "Dismissing 菜单 discards the change.")
        app.setReaderMenuAutoPageInterval(0)
        app.applyReaderMenu()
        app.openReaderMenu()
        XCTAssertEqual(interval.value as? String, "0 秒")
        app.dismissReaderMenu()

        let toggle = autoPageToggle(app)
        toggle.tap()
        XCTAssertEqual(toggle.label, "暂停自动翻页")
        XCTAssertFalse(app.waitForReaderPage("2/5", timeout: 4))
    }

    // MARK: 菜单: screen and header (G)

    /// 屏幕方向 横屏 turns the reader without losing the page, and applies only while the
    /// reader is open (G row 1: Android sets it on the reader activity).
    @MainActor func testReaderScreenLockUpdatesWindowWithoutLosingCurrentPage() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(autoPage: "end-single")
        XCTAssertTrue(app.waitForReaderPage("4/5"))
        waitForLandscape(app, false)
        pickInMenu(app, "screen-rotation", "横屏")
        waitForLandscape(app, true)
        XCTAssertTrue(app.waitForReaderPage("4/5"), "Rotation keeps the page (K).")

        app.closeReader()
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        waitForLandscape(app, false)
        read.tap()
        XCTAssertTrue(app.waitForReaderPage("4/5"))
        waitForLandscape(app, true)
    }

    /// 显示进度 hides only the header's N/M; the clock, the seek panel and Back stay (B.3, G).
    @MainActor func testReaderProgressOverlayRespectsSettingWithoutDisablingSeekOrBack() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        // This test turns 显示进度 off, so it does not rely on the header to see the reader.
        let app = try openReader(loading: "horizontal", savedPage: true, expectsProgress: false)
        let progress = app.readerProgress
        let clock = app.staticTexts["reader-hud-clock"]
        let current = app.staticTexts["reader-seek-current-page"]

        app.openReaderMenu()
        app.setReaderMenuSwitch("show-progress", true)
        app.setReaderMenuSwitch("show-clock", true)
        app.applyReaderMenu()
        XCTAssertTrue(app.waitForReaderPage("2/3"))
        XCTAssertTrue(clock.exists)
        XCTAssertLessThan(progress.frame.midY, app.frame.height * 0.25, "The header sits at the top.")

        app.openReaderMenu()
        XCTAssertEqual(app.readerMenuSwitch("show-progress").value as? String, "1")
        app.setReaderMenuSwitch("show-progress", false)
        app.applyReaderMenu()
        XCTAssertTrue(progress.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(clock.exists, "The clock is independent of page progress.")
        app.tapReader(0.77, 0.34)
        app.showReaderPanel()
        let turned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "3"), object: current)
        XCTAssertEqual(XCTWaiter.wait(for: [turned], timeout: 3), .completed, "The side zone still turns the page.")
        XCTAssertFalse(progress.exists)

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLandscape(app, true)
        XCTAssertFalse(progress.exists)
        app.showReaderPanel()
        XCTAssertTrue(app.buttons["reader-close"].isHittable)
        XCTAssertEqual(current.label, "3")

        app.openReaderMenu()
        app.setReaderMenuSwitch("show-progress", true)
        app.applyReaderMenu()
        XCTAssertTrue(app.waitForReaderPage("3/3"))
        app.closeReader()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].firstMatch.waitForExistence(timeout: 5))
    }

    /// 显示电量 shows the battery in the header and is kept for the next open (B.3, G).
    @MainActor func testReaderBatteryDisplayTogglesAndSurvivesReopening() throws {
        let app = try openReader(loading: "horizontal", savedPage: true, battery: true)
        XCTAssertTrue(app.waitForReaderPage("2/3"))
        // The fixture battery reads 61 %.
        let battery = app.descendants(matching: .any).matching(identifier: "reader-hud-battery").firstMatch
        func setDisplay(_ enabled: Bool) {
            app.openReaderMenu()
            app.setReaderMenuSwitch("show-battery", enabled)
            app.applyReaderMenu()
        }

        setDisplay(true)
        XCTAssertTrue(battery.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(battery.label.contains("61%"), battery.label)
        setDisplay(false)
        XCTAssertTrue(battery.waitForNonExistence(timeout: 4))
        XCTAssertEqual(app.readerProgressText, "2/3")
        setDisplay(true)
        XCTAssertTrue(battery.waitForExistence(timeout: 4), app.debugDescription)

        app.closeReader()
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        XCTAssertFalse(battery.exists)
        read.tap()
        XCTAssertTrue(app.waitForReaderPage("2/3"))
        XCTAssertTrue(battery.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(battery.label.contains("61%"), battery.label)
    }

    // MARK: Tap zones and Back (D.1, B.5, J)

    @MainActor func testPortraitTapZonesWorkWhilePagesLoad() throws {
        try checkTapZonesWhilePagesLoad(orientation: .portrait)
    }

    /// Android uses the same zones on every screen and in both orientations (K).
    @MainActor func testLandscapeTapZonesWorkWhilePagesLoad() throws {
        try checkTapZonesWhilePagesLoad(orientation: .landscapeLeft)
    }

    /// Thirds across; the centre column is 菜单 above half height and the seek panel below.
    /// None of it waits for the page image.
    @MainActor private func checkTapZonesWhilePagesLoad(orientation: UIDeviceOrientation) throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(orientation: orientation, loading: "horizontal", savedPage: true)
        waitForLandscape(app, orientation.isLandscape)
        XCTAssertTrue(app.waitForReaderPage("2/3"))
        let close = app.buttons["reader-close"]
        let seek = app.sliders["reader-seek-slider"]
        XCTAssertTrue(pageRing(app, 2).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(close.isHittable, "The reader opens with nothing over the page.")

        // Bottom centre: the seek panel and Back, before the image arrives.
        app.tapReader(0.50, 0.75)
        XCTAssertTrue(seek.waitForExistence(timeout: 3))
        XCTAssertTrue(close.isHittable)
        XCTAssertTrue(pageRing(app, 2).exists)
        // Back stands in for Android's navigation bar, which hides with the panel after 3 s.
        XCTAssertTrue(seek.waitForNonExistence(timeout: 6))
        XCTAssertFalse(close.isHittable)

        // The side thirds reach the top of the screen and turn pages that are still loading.
        app.tapReader(0.70, 0.17)
        XCTAssertTrue(app.waitForReaderPage("3/3"))
        XCTAssertTrue(pageRing(app, 3).exists, "Page 3 is still loading.")
        app.tapReader(0.31, 0.17)
        XCTAssertTrue(app.waitForReaderPage("2/3"))

        // Top centre: 菜单. Closing it changes neither the page nor the panel.
        app.tapReader(0.50, 0.25)
        XCTAssertTrue(app.readerMenu.waitForExistence(timeout: 3))
        app.dismissReaderMenu()
        XCTAssertFalse(seek.exists)
        XCTAssertEqual(app.readerProgressText, "2/3")

        app.closeReader()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].firstMatch.waitForExistence(timeout: 6))
        app.popScene()
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 5))
    }

    @MainActor func testLandscapeEdgeBackWorksWithHiddenChromeAndPendingArtwork() throws {
        try checkPendingArtworkEdgeBack(orientation: .landscapeLeft)
    }

    @MainActor func testOppositeLandscapeEdgeBackWorksWithHiddenChromeAndPendingArtwork() throws {
        try checkPendingArtworkEdgeBack(orientation: .landscapeRight)
    }

    /// A leading-edge swipe closes the reader with nothing shown and the page still loading;
    /// a short swipe that is held and let go does nothing.
    @MainActor private func checkPendingArtworkEdgeBack(orientation: UIDeviceOrientation) throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(orientation: orientation, loading: "horizontal")
        waitForLandscape(app, true)
        XCTAssertTrue(app.waitForReaderPage("1/3"))
        let loading = pageRing(app, 1)
        XCTAssertTrue(loading.waitForExistence(timeout: 6), app.debugDescription)
        let close = app.buttons["reader-close"]
        XCTAssertFalse(close.isHittable)

        // Start at the window's physical edge, outside the landscape safe inset.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.021, dy: 0.31))
        let short = app.coordinate(withNormalizedOffset: CGVector(dx: 0.065, dy: 0.31))
        let full = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.31))
        start.press(forDuration: 0.05, thenDragTo: short, withVelocity: .slow, thenHoldForDuration: 0.35)
        XCTAssertTrue(loading.exists)
        XCTAssertFalse(close.isHittable, "A cancelled swipe does not show the panel.")
        XCTAssertEqual(app.readerProgressText, "1/3")
        start.press(forDuration: 0.05, thenDragTo: full, withVelocity: .fast, thenHoldForDuration: 0)
        let detail = app.topScene.buttons["gallery-detail-read"].firstMatch
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: detail)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 6), .completed,
                       "A full edge swipe closes the reader without the panel or a decoded image.")
        XCTAssertTrue(app.readerProgress.waitForNonExistence(timeout: 3))
    }

    // MARK: 菜单: page scaling, start position, page interval, direction (C, G)

    /// 页面缩放 and 开页位置 re-place the page on screen when 菜单 is applied (C.2, C.3).
    @MainActor func testSinglePageSettingsChangeRenderedScaleAndStartEdge() throws {
        let app = try openReader(autoPage: "artwork-placement")
        XCTAssertTrue(app.waitForReaderPage("1/5"))

        // The fixture's first page is 540×180 px: magenta on the left half, cyan on the right.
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

        checkImage(left: "magenta", right: "cyan")  // 匹配屏幕: the whole page fits.
        pickInMenu(app, "page-scaling", "匹配长度")
        checkImage(left: "magenta", right: "magenta")  // Wider than the screen: 左上角 shows its left end.
        pickInMenu(app, "start-position", "右上角")
        checkImage(left: "cyan", right: "cyan")  // The same page from its right end.
        XCTAssertEqual(app.readerProgressText, "1/5")

        pickInMenu(app, "page-scaling", "匹配屏幕")
        checkImage(left: "magenta", right: "cyan")
        drag(app, from: 0.80, to: 0.23)
        XCTAssertTrue(app.waitForReaderPage("2/5"))
        app.closeReader()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].firstMatch.waitForExistence(timeout: 5))
    }

    /// 固定缩放 places every page placed afterwards at the last zoom (C.2; PLM mScaleValue).
    @MainActor func testFixedScaleKeepsTheLastUserZoomAcrossPages() throws {
        let app = try openReader(autoPage: "fixed-artwork-scale")
        XCTAssertTrue(app.waitForReaderPage("1/5"))

        // Pages 1 and 2 are 540×180 px: page 1 magenta and cyan, page 2 yellow.
        // Measure the painted height in points, not a setting.
        func paintedHeight(yellow: Bool) -> CGFloat? {
            guard let image = UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage,
                  let stripe = image.cropping(to: CGRect(x: Int(Double(image.width) * 0.45), y: 0,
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

        let fit = try waitForHeight(yellow: false, label: "The first page fits") {
            $0 > 40 && $0 < app.frame.height / 2
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50)).doubleTap()
        let zoomed = try waitForHeight(yellow: false, label: "A double tap zooms to the next stop") { $0 > fit + 40 }
        pickInMenu(app, "page-scaling", "固定缩放")
        XCTAssertEqual(app.readerProgressText, "1/5")
        _ = try waitForHeight(yellow: false, label: "固定缩放 keeps the zoom on screen (\(zoomed) pt)") {
            abs($0 - zoomed) <= 15
        }

        app.tapReaderRight()
        XCTAssertTrue(app.waitForReaderPage("2/5"))
        _ = try waitForHeight(yellow: true, label: "The next page uses the last zoom (\(zoomed) pt)") {
            abs($0 - zoomed) <= 15
        }

        app.pinch(withScale: 0.6, velocity: -0.75)
        let pinched = try waitForHeight(yellow: true, label: "A pinch changes the page's zoom") {
            $0 > 20 && $0 < zoomed - 32
        }
        XCTAssertEqual(app.readerProgressText, "2/5")
        // A page already bound keeps its zoom, as on Android; jump away and back so page 1
        // is placed again.
        app.seekReader(to: 1)
        XCTAssertTrue(app.waitForReaderPage("5/5"))
        app.seekReader(to: 0)
        XCTAssertTrue(app.waitForReaderPage("1/5"))
        _ = try waitForHeight(yellow: false, label: "Page 1 is placed at the pinched zoom (\(pinched) pt)") {
            abs($0 - pinched) <= 15
        }

        pickInMenu(app, "page-scaling", "原始尺寸")
        XCTAssertEqual(app.readerProgressText, "1/5")
        _ = try waitForHeight(yellow: false, label: "原始尺寸 ignores the remembered zoom") { abs($0 - pinched) > 28 }
    }

    /// 显示页面间隔 in 从上至下 puts 28 dp between pages and keeps the page being read where
    /// it is (C.4, C.6).
    @MainActor func testContinuousPageIntervalUpdatesInPlaceWithoutMovingTheReader() throws {
        // The fixture turns 显示页面间隔 off and resumes on page 3.
        let app = try openReader(autoPage: "vertical-spacing")
        XCTAssertTrue(app.waitForReaderPage("3/5"))
        // Auto-page fixtures open left to right; switching direction keeps the page (C.1).
        pickInMenu(app, "direction", "从上至下")
        XCTAssertTrue(app.waitForReaderPage("3/5"))

        // Page 3 is green and page 4 red: where page 3 ends and the gap after it, in points.
        func boundary() -> (gap: Double, pageEnd: Double)? {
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
                guard let greenEnd = green.last, let redStart = red.first, greenEnd < redStart else { return nil }
                return (Double(redStart - greenEnd - 1) / scale, Double(greenEnd) / scale)
            }
        }

        func measure(gap: ClosedRange<Double>, file: StaticString = #filePath, line: UInt = #line) throws -> Double {
            let deadline = Date().addingTimeInterval(6)
            var observed: (gap: Double, pageEnd: Double)?
            repeat {
                observed = boundary()
                if let observed, gap.contains(observed.gap) { return observed.pageEnd }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            } while Date() < deadline
            XCTFail("Expected rendered spacing \(gap) pt; found \(String(describing: observed)).",
                    file: file, line: line)
            return try XCTUnwrap(observed?.pageEnd, file: file, line: line)
        }

        func setInterval(_ enabled: Bool) {
            app.openReaderMenu()
            app.setReaderMenuSwitch("page-interval", enabled)
            app.applyReaderMenu()
        }

        let resumed = try measure(gap: 0...2)
        let dragStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.80))
        let dragEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.64))
        dragStart.press(forDuration: 0.05, thenDragTo: dragEnd, withVelocity: .slow, thenHoldForDuration: 0.15)
        let before = try measure(gap: 0...2)
        XCTAssertGreaterThan(abs(before - resumed), 50, "Measure inside the page, not at its top.")
        XCTAssertEqual(app.readerProgressText, "3/5")
        setInterval(true)
        let spaced = try measure(gap: 24...32)
        XCTAssertEqual(spaced, before, accuracy: 4, "The page being read stays where it is.")
        XCTAssertEqual(app.readerProgressText, "3/5")
        setInterval(false)
        let restored = try measure(gap: 0...2)
        XCTAssertEqual(restored, before, accuracy: 4)
        XCTAssertEqual(app.readerProgressText, "3/5")

        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.84))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.23))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.waitForReaderPage("4/5"), "A fresh scroll still moves the reading position.")
    }

    /// 阅读方向 decides which way a drag turns, survives rotation and is kept for the next
    /// open (C.1, K). The plain local gallery opens with the saved direction.
    @MainActor func testMenuDirectionAgreesWithSwipeRotationAndReopen() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(fit: true)
        XCTAssertTrue(app.waitForReaderPage("1/3"))

        pickInMenu(app, "direction", "从右至左")
        XCTAssertEqual(app.readerProgressText, "1/3")
        // Right to left, the next page is on the left: dragging right shows it.
        drag(app, from: 0.24, to: 0.84)
        XCTAssertTrue(app.waitForReaderPage("2/3"))
        expectCentred(app, page: 2)

        pickInMenu(app, "direction", "从左至右")
        XCTAssertEqual(app.readerProgressText, "2/3", "Switching direction keeps the page.")
        // The same drag now goes back.
        drag(app, from: 0.24, to: 0.84)
        XCTAssertTrue(app.waitForReaderPage("1/3"))
        expectCentred(app, page: 1)
        drag(app, from: 0.80, to: 0.23)
        XCTAssertTrue(app.waitForReaderPage("2/3"))
        expectCentred(app, page: 2)

        pickInMenu(app, "direction", "从上至下")
        XCTAssertEqual(app.readerProgressText, "2/3")
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLandscape(app, true)
        XCTAssertTrue(app.waitForReaderPage("2/3"), "Rotation keeps the page.")

        app.closeReader()
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        read.tap()
        XCTAssertTrue(app.waitForReaderPage("2/3"), app.debugDescription)
        app.openReaderMenu()
        XCTAssertTrue(app.buttons["reader-menu-direction"].firstMatch.label.contains("从上至下"),
                      "阅读方向 is kept for the next open.")
        // Leave Android's default for the next test.
        app.pickReaderMenu("direction", "从右至左")
        app.applyReaderMenu()
        XCTAssertEqual(app.readerProgressText, "2/3")
    }

    // MARK: Seek panel (B.4)

    @MainActor func testPortraitSeekMirrorsTrackInRightToLeftReading() throws {
        try checkSeekReadingDirection(orientation: .portrait)
    }

    @MainActor func testLandscapeSeekMirrorsTrackInRightToLeftReading() throws {
        try checkSeekReadingDirection(orientation: .landscapeLeft)
    }

    /// Right to left, the track is reversed and the current page sits on the right.
    @MainActor private func checkSeekReadingDirection(orientation: UIDeviceOrientation) throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(orientation: orientation, autoPage: "seek-direction")
        XCTAssertTrue(app.waitForReaderPage("3/5"))
        let seek = app.sliders["reader-seek-slider"]
        let current = app.staticTexts["reader-seek-current-page"]
        let total = app.staticTexts["reader-seek-last-page"]
        func dragLeftFromMiddle() {
            app.showReaderPanel()
            let thumb = seek.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50))
            let left = seek.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.50))
            thumb.press(forDuration: 0.05, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0)
        }

        pickInMenu(app, "direction", "从右至左")
        app.showReaderPanel()
        XCTAssertEqual(current.label, "3")
        XCTAssertEqual(total.label, "5")
        XCTAssertGreaterThan(current.frame.midX, total.frame.midX)
        dragLeftFromMiddle()
        XCTAssertTrue(app.waitForReaderPage("5/5"), "Right to left, the left end of the track is the last page.")

        // Right to left, the right third is the previous page.
        app.tapReaderRight()
        XCTAssertTrue(app.waitForReaderPage("4/5"))
        app.tapReaderRight()
        XCTAssertTrue(app.waitForReaderPage("3/5"))

        pickInMenu(app, "direction", "从左至右")
        app.showReaderPanel()
        XCTAssertEqual(current.label, "3")
        XCTAssertLessThan(current.frame.midX, total.frame.midX)
        dragLeftFromMiddle()
        XCTAssertTrue(app.waitForReaderPage("1/5"))
        app.closeReader()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].firstMatch.waitForExistence(timeout: 6))
    }

    /// Touching the seek bar stops the 3 s auto-hide; releasing starts it again and commits
    /// the page (GA:770-782).
    @MainActor func testSeekPanelStaysOpenDuringLongDragAndHidesAfterRelease() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try openReader(orientation: .landscapeLeft, autoPage: "seek-direction")
        XCTAssertTrue(app.waitForReaderPage("3/5"))
        let seek = app.sliders["reader-seek-slider"]
        let close = app.buttons["reader-close"]
        let thumb = seek.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50))

        app.showReaderPanel()
        let samePage = seek.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.50))
        thumb.press(forDuration: 0.05, thenDragTo: samePage, withVelocity: .slow, thenHoldForDuration: 3.35)
        XCTAssertTrue(seek.isHittable, "Releasing gives the panel a new 3 s.")
        XCTAssertEqual(app.readerProgressText, "3/5")
        XCTAssertTrue(seek.waitForNonExistence(timeout: 5))
        XCTAssertFalse(close.isHittable, "Back hides with the panel, like Android's navigation bar.")

        app.showReaderPanel()
        let end = seek.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.50))
        thumb.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 3.35)
        XCTAssertTrue(seek.isHittable, "A long drag does not use up the panel's time.")
        XCTAssertTrue(app.waitForReaderPage("5/5"), "Releasing commits the page.")
        XCTAssertTrue(seek.waitForNonExistence(timeout: 5))
    }

    // MARK: Page loading (E.2, E.3)

    /// Android EhGalleryProvider.stop gives the queen back 3 s after the reader closes: a
    /// reader opened again before that continues the page in flight instead of loading it anew.
    /// The fixture's page 2 arrives 6 s after its 20 %; a fresh load would take 11 s.
    @MainActor func testCloseDuringLoadingAndReopenContinuesThePageInFlight() throws {
        let app = try openReader(loading: "horizontal", savedPage: true, optIn: true)
        XCTAssertTrue(app.waitForReaderPage("2/3"))
        let ring = pageRing(app, 2)
        XCTAssertTrue(waitForValue("20%", of: ring, timeout: 10), app.debugDescription)
        app.closeReader()

        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 2))
        read.tap()
        XCTAssertTrue(app.waitForReaderPage("2/3"), "The reader resumes on the page it closed on.")
        let image = app.readerImage(2)
        XCTAssertTrue(image.waitForExistence(timeout: 8), "The transfer in flight goes on. " + app.debugDescription)
        XCTAssertEqual(image.value as? String, "已加载")
        XCTAssertTrue(ring.waitForNonExistence(timeout: 4))
    }

    /// A failed page shows its number and red error text; tapping the text retries that page
    /// only (E.2, E.3). The fixture fails page 2's first read and opens right to left.
    @MainActor func testFailedPageOffersOneRetryThatLoadsIt() throws {
        let app = try openReader(loading: "spread-error")
        XCTAssertTrue(app.waitForReaderPage("2/3"))
        let retry = app.descendants(matching: .any).matching(identifier: "reader-retry-page-2")
        XCTAssertTrue(retry.firstMatch.waitForExistence(timeout: 24), app.debugDescription)
        XCTAssertEqual(retry.count, 1)
        XCTAssertEqual(retry.firstMatch.label, "重新加载第 2 页")
        XCTAssertFalse(pageRing(app, 2).exists, "A failed page has no ring.")
        XCTAssertTrue(app.readerImage(3).exists, "The failure does not hold back the next page.")
        XCTAssertFalse(app.descendants(matching: .any)["reader-retry-page-3"].exists)

        retry.firstMatch.tap()
        XCTAssertTrue(pageRing(app, 2).waitForExistence(timeout: 5), "Tapping the error text retries the page.")
        XCTAssertFalse(retry.firstMatch.exists)
        XCTAssertEqual(app.readerProgressText, "2/3", "The retry tap does not turn the page.")
        let image = app.readerImage(2)
        XCTAssertTrue(image.waitForExistence(timeout: 16), app.debugDescription)
        XCTAssertTrue(pageRing(app, 2).waitForNonExistence(timeout: 4))
    }

    @MainActor func testVerticalPageHasOneIndicatorWhileItLoads() throws {
        try checkSingleIndicator(mode: "vertical")
    }

    @MainActor func testHorizontalPageHasOneIndicatorWhileItLoads() throws {
        try checkSingleIndicator(mode: "horizontal")
    }

    @MainActor func testDetailGridUsesStaticPlaceholdersWhileImagesWait() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_LOADING"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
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
        // The list stays mounted under the detail scene; only the detail page counts.
        XCTAssertEqual(app.topScene.activityIndicators.count, 0)
        XCTAssertEqual(app.topScene.progressIndicators.count, 0)
    }

    /// Every waiting page has its own ring, with the percentage once it is known (E.2).
    @MainActor private func checkSingleIndicator(mode: String) throws {
        let app = try openReader(loading: mode, optIn: true)
        XCTAssertTrue(app.waitForReaderPage("1/3"))
        let rings = app.descendants(matching: .any).matching(identifier: "reader-page-1").firstMatch
            .descendants(matching: .any).matching(identifier: "reader-image-loading")
        let indicator = rings.firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(indicator.label, "正在加载图片")
        XCTAssertEqual(rings.count, 1)
        if mode == "vertical" {
            // Unloaded pages are 256 dp high, so the next ones wait on screen too.
            XCTAssertTrue(pageRing(app, 2).exists)
        }
        XCTAssertTrue(waitForValue("20%", of: indicator, timeout: 10))
        XCTAssertEqual(rings.count, 1)
        XCTAssertTrue(app.readerImage(1).waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(indicator.waitForNonExistence(timeout: 4))
    }

    // MARK: Helpers

    /// Opens the synthetic gallery's reader from its detail page.
    /// - `loading`: EH_FIXTURE_READER_LOADING mode; `autoPage`: EH_FIXTURE_AUTO_PAGE scenario.
    /// - `savedPage`: resume on page 2. `fit`: force 匹配屏幕. `battery`: a 61 % fixture battery.
    /// - `optIn`: slow loading tests run only with EH_RUN_READER_LOADING=1.
    @MainActor private func openReader(orientation: UIDeviceOrientation = .portrait, loading: String? = nil,
                                       autoPage: String? = nil, savedPage: Bool = false, fit: Bool = false,
                                       battery: Bool = false, expectsProgress: Bool = true,
                                       optIn: Bool = false) throws -> XCUIApplication {
        if optIn {
            try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_LOADING"] == "1")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        if let loading { app.launchEnvironment["EH_FIXTURE_READER_LOADING"] = loading }
        if let autoPage { app.launchEnvironment["EH_FIXTURE_AUTO_PAGE"] = autoPage }
        if savedPage { app.launchEnvironment["EH_FIXTURE_SAVED_READER_PAGE"] = "1" }
        if battery { app.launchEnvironment["EH_FIXTURE_READER_BATTERY"] = "1" }
        if fit { app.launchArguments += ["-page_scaling", "<integer>3</integer>"] }
        app.launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        if expectsProgress {
            XCTAssertTrue(app.waitForReader(), app.debugDescription)
        } else {
            let viewport = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier IN %@", ["reader-pager", "reader-scroll"])).firstMatch
            XCTAssertTrue(viewport.waitForExistence(timeout: 8), app.debugDescription)
        }
        return app
    }

    /// Opens 菜单, picks an option and applies it with 确定.
    @MainActor private func pickInMenu(_ app: XCUIApplication, _ id: String, _ option: String,
                                       file: StaticString = #filePath, line: UInt = #line) {
        app.openReaderMenu(file: file, line: line)
        app.pickReaderMenu(id, option, file: file, line: line)
        app.applyReaderMenu(file: file, line: line)
    }

    /// The auto-turn button, which shows with the seek panel.
    @MainActor private func autoPageToggle(_ app: XCUIApplication,
                                           file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        app.showFreshReaderPanel(file: file, line: line)
        let toggle = app.buttons["reader-auto-page-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3), file: file, line: line)
        return toggle
    }

    /// The loading ring inside one page (1-based).
    @MainActor private func pageRing(_ app: XCUIApplication, _ page: Int) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "reader-page-\(page)").firstMatch
            .descendants(matching: .any).matching(identifier: "reader-image-loading").firstMatch
    }

    @MainActor private func drag(_ app: XCUIApplication, from x: CGFloat, to end: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5)),
                    withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// Waits until a page's loaded image covers the middle of the screen.
    @MainActor private func expectCentred(_ app: XCUIApplication, page: Int,
                                          file: StaticString = #filePath, line: UInt = #line) {
        let image = app.readerImage(page)
        let centred = NSPredicate { _, _ in
            image.exists && image.frame.contains(CGPoint(x: app.frame.midX, y: app.frame.midY))
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: centred, object: nil)], timeout: 5),
                       .completed, "Page \(page) is the one on screen.", file: file, line: line)
    }

    @MainActor private func waitForLandscape(_ app: XCUIApplication, _ landscape: Bool,
                                             file: StaticString = #filePath, line: UInt = #line) {
        let geometry = NSPredicate { _, _ in (app.frame.width > app.frame.height) == landscape }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: geometry, object: nil)],
                                      timeout: 8), .completed,
                       "The window is \(landscape ? "landscape" : "portrait").", file: file, line: line)
    }

    @MainActor private func waitForValue(_ value: String, of indicator: XCUIElement, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value),
                                                     object: indicator)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}
