import XCTest

final class ReaderBackNavigationUITests: XCTestCase {
    @MainActor func testDetailEdgeRetreatCancelsThenCompletesAndKeepsListAnchor() throws {
        let app = try launch(scrolled: true)
        let row = app.staticTexts["First visit fixture"].firstMatch
        let visible = (app.frame.height * 0.24)...(app.frame.height * 0.84)
        for _ in 0..<5 {
            if row.exists, visible.contains(row.frame.midY) { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(row.exists && visible.contains(row.frame.midY))
        let rowY = row.frame.midY
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let detailBack = app.buttons["gallery-detail-back"]
        XCTAssertTrue(detailBack.waitForExistence(timeout: 7))
        XCTAssertTrue(detailBack.isHittable)

        edgeDrag(in: app, to: 0.17, velocity: .slow, hold: 0.4)
        XCTAssertTrue(detailBack.isHittable, "Short, held edge drag should cancel the pop.")
        edgeDrag(in: app, to: 0.78, velocity: .fast, hold: 0)
        XCTAssertTrue(detailBack.waitForNonExistence(timeout: 6), "Completed left-edge drag should pop detail.")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.frame.midY, rowY, accuracy: 4)

        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitForHit(detailBack))
        detailBack.tap()
        XCTAssertTrue(detailBack.waitForNonExistence(timeout: 6))
        XCTAssertEqual(row.frame.midY, rowY, accuracy: 4)
    }

    @MainActor func testReaderButtonReturnsToTheSameDetail() throws {
        let app = try launch()
        let detail = enterDetail(app)
        openReader(app, read: detail)
        let close = app.buttons["reader-close"]
        close.tap()
        XCTAssertTrue(readerArtwork(in: app).waitForNonExistence(timeout: 6))
        assertDetailCanReturnToList(app)
    }

    @MainActor func testReaderEdgeRetreatCancelsThenReturnsToDetail() throws {
        let app = try launch()
        let detail = enterDetail(app)
        openReader(app, read: detail)
        let close = app.buttons["reader-close"]
        edgeDrag(in: app, to: 0.17, velocity: .slow, hold: 0.4)
        XCTAssertTrue(close.isHittable, "Short edge drag should not close the reader.")
        edgeDrag(in: app, to: 0.78, velocity: .fast, hold: 0)
        XCTAssertTrue(readerArtwork(in: app).waitForNonExistence(timeout: 6),
                      "Completed left-edge retreat should close the reader, not only hide its toolbar.")
        assertDetailCanReturnToList(app)
    }

    @MainActor func testReaderBackWorksAfterAdvancingIntoFullscreen() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try launch()
        openReader(app, read: enterDetail(app))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        let close = app.buttons["reader-close"]
        XCTAssertTrue(close.waitForNonExistence(timeout: 6), "Interior paging must still work and hide the toolbar.")
        let page = app.staticTexts["reader-zoom-page-2"]
        XCTAssertTrue(waitForHit(page), "The second page should become visible before testing Back.")
        edgeDrag(in: app, to: 0.17, velocity: .slow, hold: 0.4)
        XCTAssertTrue(waitForHit(page), "Cancelling Back must stay on the same page.")
        XCTAssertFalse(close.exists, "Cancelling Back must not toggle the toolbar.")
        edgeDrag(in: app, to: 0.78, velocity: .fast, hold: 0)
        XCTAssertTrue(readerArtwork(in: app).waitForNonExistence(timeout: 6), "Back must work with the toolbar hidden.")
        assertDetailCanReturnToList(app)
    }

    @MainActor func testLegacyReaderExitsWithEdgeSwipeAfterShortDragAndCenterTap() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try launch(legacy: true)
        enterDetail(app).tap()
        let artwork = app.descendants(matching: .any)["reader-drawn-page-1"].firstMatch
        XCTAssertTrue(artwork.waitForExistence(timeout: 8))
        let close = app.buttons["reader-close"]
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
        center.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6), "The lower center must hide the iOS 17 toolbar.")
        edgeDrag(in: app, to: 0.065, atY: 0.30, fromX: 0.021, velocity: .slow, hold: 0.4)
        XCTAssertTrue(artwork.exists)
        center.tap()
        XCTAssertTrue(waitForHit(close), "A center tap must still restore Back.")
        center.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        edgeDrag(in: app, to: 0.78, atY: 0.30, fromX: 0.021, velocity: .fast, hold: 0)
        XCTAssertTrue(artwork.waitForNonExistence(timeout: 6),
                      "The legacy left edge must exit independently of toolbar state.")
        XCTAssertTrue(waitForHit(app.buttons["gallery-detail-back"]))
    }

    @MainActor func testLandscapeReaderBackAcceptsTheUsableLeadingEdge() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try launch(legacy: true)
        let menu = app.buttons["adaptive-tab-sidebar-toggle"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        // Target the safe-area edge beside the physical cutout rather than
        // the first 24 points of the entire screen.
        let usableLeading = menu.frame.minX - app.frame.minX
        try XCTSkipUnless(usableLeading > 24, "Requires a landscape display with a leading inset.")
        let fromX = (usableLeading + 2) / app.frame.width
        enterDetail(app).tap()
        let artwork = app.descendants(matching: .any)["reader-drawn-page-1"].firstMatch
        XCTAssertTrue(artwork.waitForExistence(timeout: 8))
        edgeDrag(in: app, to: fromX + 0.037, atY: 0.38, fromX: fromX, velocity: .slow, hold: 0.4)
        XCTAssertTrue(artwork.exists, "A short held drag from the usable edge must cancel.")
        edgeDrag(in: app, to: 0.78, atY: 0.38, fromX: fromX, velocity: .fast, hold: 0)
        XCTAssertTrue(artwork.waitForNonExistence(timeout: 6), "The same usable edge must commit a deliberate drag.")
        XCTAssertTrue(waitForHit(app.buttons["gallery-detail-back"]))
    }

    @MainActor func testLeftEdgeStillScrollsVerticallyWithControlsVisible() throws {
        let app = try launch(vertical: true)
        enterDetail(app).tap()
        let trace = app.staticTexts["Fixture vertical reader"]
        let close = app.buttons["reader-close"]
        XCTAssertTrue(trace.waitForExistence(timeout: 8))
        XCTAssertTrue(close.isHittable)
        var offsets: [Int] = []
        for x in [0.025, 0.5] {
            let before = try verticalOffset(trace)
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.71))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.28))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertTrue(trace.exists, "A vertical drag must not dismiss the reader.")
            offsets.append(try verticalOffset(trace) - before)
            if offsets.count == 1 {
                XCTAssertTrue(close.isHittable, "The first edge drag must not toggle the toolbar.")
            }
        }
        XCTAssertGreaterThan(offsets[1], 150, "Center drag control must scroll.")
        XCTAssertGreaterThan(offsets[0], 150, "A vertical drag inside the back edge must scroll, not hit an overlay.")
        XCTAssertEqual(offsets[0], offsets[1], accuracy: 150)
        XCTContext.runActivity(named: "Left edge and center vertical displacement: \(offsets)") { _ in }
    }

    @MainActor func testDirectReaderBackReturnsToSameScrolledListRow() throws {
        let app = try launch(scrolled: true)
        let row = app.staticTexts["First visit fixture"].firstMatch
        let visible = (app.frame.height * 0.24)...(app.frame.height * 0.84)
        for _ in 0..<5 {
            if row.exists, visible.contains(row.frame.midY) { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(row.exists && visible.contains(row.frame.midY))
        let rowY = row.frame.midY
        let profile = app.buttons["我的"].firstMatch
        let startedWithChrome = profile.isHittable
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8)
        let read = app.buttons["直接阅读"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        let close = app.buttons["reader-close"]
        XCTAssertTrue(waitForHit(close))
        edgeDrag(in: app, to: 0.78, velocity: .fast, hold: 0)
        XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        XCTAssertTrue(waitForHit(row))
        XCTAssertEqual(row.frame.midY, rowY, accuracy: 4)
        XCTAssertFalse(app.buttons["gallery-detail-back"].exists, "Direct entry goes straight back to the list.")
        if startedWithChrome {
            XCTAssertTrue(waitForHit(profile))
        } else {
            XCTAssertFalse(profile.isHittable, "Returning should preserve the pre-reader immersive state.")
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.43))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.58))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
            XCTAssertTrue(waitForHit(profile), "A downward drag must still reveal navigation after returning.")
        }
    }

    @MainActor func testResumeReaderButtonReturnsToHome() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_GESTURES"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "reset"
        app.launch()
        let resume = app.descendants(matching: .any)["home-continue-reading"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(resume.label.contains("Previous visit fixture") || resume.staticTexts["Previous visit fixture"].exists)
        resume.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.50)).tap()
        let close = app.buttons["reader-close"]
        XCTAssertTrue(waitForHit(close))
        XCTAssertEqual(close.label, "返回", "The screen reader must not announce a destination that was never opened.")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHit(app.buttons["我的"].firstMatch))
        XCTAssertTrue(resume.label.contains("Previous visit fixture") || resume.staticTexts["Previous visit fixture"].exists)
        XCTAssertFalse(app.buttons["gallery-detail-back"].exists)
    }

    @MainActor private func verticalOffset(_ trace: XCUIElement) throws -> Int {
        let raw = try XCTUnwrap(trace.value as? String)
        return try XCTUnwrap(raw.split(separator: "|").first.flatMap { Int($0) })
    }

    @MainActor private func readerArtwork(in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reader-zoom-page-")).firstMatch
    }

    @MainActor private func waitForHit(_ element: XCUIElement) -> Bool {
        let hit = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: element)
        return XCTWaiter.wait(for: [hit], timeout: 6) == .completed
    }

    @MainActor private func assertDetailCanReturnToList(_ app: XCUIApplication) {
        let back = app.buttons["gallery-detail-back"]
        XCTAssertTrue(waitForHit(back), "The original detail's back button must be real and interactive.")
        XCTAssertGreaterThanOrEqual(back.frame.width, 44)
        XCTAssertGreaterThanOrEqual(back.frame.height, 44)
        back.tap()
        let popped = back.waitForNonExistence(timeout: 6)
        if !popped {
            XCTContext.runActivity(named: "Back failure screenshot") { activity in
                let attachment = XCTAttachment(screenshot: app.screenshot())
                attachment.lifetime = .keepAlways
                activity.add(attachment)
            }
        }
        XCTAssertTrue(popped, "The detail Back tap should return to its list.")
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHit(app.buttons["我的"].firstMatch))
    }

    @MainActor private func launch(scrolled: Bool = false, vertical: Bool = false, legacy: Bool = false) throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_GESTURES"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        if scrolled { app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset" }
        else {
            app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
            app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        }
        if vertical { app.launchEnvironment["EH_FIXTURE_VERTICAL_GESTURES"] = "1" }
        if legacy { app.launchEnvironment["EH_FIXTURE_LEGACY_READER_GESTURES"] = "1" }
        app.launch()
        return app
    }

    @MainActor private func enterDetail(_ app: XCUIApplication) -> XCUIElement {
        let row = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let detail = app.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 7))
        return detail
    }

    @MainActor private func openReader(_ app: XCUIApplication, read: XCUIElement) {
        read.tap()
        XCTAssertTrue(app.buttons["reader-close"].waitForExistence(timeout: 8))
        XCTAssertTrue(readerArtwork(in: app).waitForExistence(timeout: 8))
    }

    @MainActor private func edgeDrag(in app: XCUIApplication, to x: CGFloat, atY: CGFloat = 0.47, fromX: CGFloat = 0.006,
                                     velocity: XCUIGestureVelocity, hold: TimeInterval) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: fromX, dy: atY))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: atY))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: velocity, thenHoldForDuration: hold)
    }
}
