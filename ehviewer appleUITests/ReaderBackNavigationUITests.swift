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
        let detailBack = app.sceneBackButton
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
        app.popScene()
        XCTAssertTrue(detailBack.waitForNonExistence(timeout: 6))
        XCTAssertEqual(row.frame.midY, rowY, accuracy: 4)
    }

    @MainActor func testReaderButtonReturnsToTheSameDetail() throws {
        let app = try launch()
        openReader(app, read: enterDetail(app))
        app.closeReader()
        assertDetailCanReturnToList(app)
    }

    @MainActor func testReaderEdgeRetreatCancelsThenReturnsToDetail() throws {
        let app = try launch()
        openReader(app, read: enterDetail(app))
        edgeDrag(in: app, to: 0.17, velocity: .slow, hold: 0.4)
        XCTAssertTrue(waitForShownPage(app, 1), "A short edge drag should not close the reader.")
        edgeDrag(in: app, to: 0.78, velocity: .fast, hold: 0)
        XCTAssertTrue(waitForReaderClosed(app), "A completed leading-edge drag closes the reader.")
        assertDetailCanReturnToList(app)
    }

    @MainActor func testReaderBackWorksAfterDraggingToTheNextPage() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try launch()
        openReader(app, read: enterDetail(app))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(waitForShownPage(app, 2), "A drag past the page gap turns to page 2 before testing Back.")
        edgeDrag(in: app, to: 0.17, velocity: .slow, hold: 0.4)
        XCTAssertTrue(waitForShownPage(app, 2), "Cancelling Back must stay on the same page.")
        XCTAssertFalse(app.buttons["reader-close"].exists, "Cancelling Back must not show the seek panel.")
        edgeDrag(in: app, to: 0.78, velocity: .fast, hold: 0)
        XCTAssertTrue(waitForReaderClosed(app), "Back must work with the seek panel hidden.")
        assertDetailCanReturnToList(app)
    }

    @MainActor func testLandscapeReaderBackAcceptsTheUsableLeadingEdge() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try launch()
        let menu = app.sceneDrawerButton
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        // Target the safe-area edge beside the physical cutout rather than
        // the first 24 points of the entire screen.
        let usableLeading = menu.frame.minX - app.frame.minX
        try XCTSkipUnless(usableLeading > 24, "Requires a landscape display with a leading inset.")
        let fromX = (usableLeading + 2) / app.frame.width
        openReader(app, read: enterDetail(app))
        edgeDrag(in: app, to: fromX + 0.037, atY: 0.38, fromX: fromX, velocity: .slow, hold: 0.4)
        XCTAssertTrue(waitForShownPage(app, 1), "A short held drag from the usable edge must cancel.")
        edgeDrag(in: app, to: 0.78, atY: 0.38, fromX: fromX, velocity: .fast, hold: 0)
        XCTAssertTrue(waitForReaderClosed(app), "The same usable edge must commit a deliberate drag.")
        XCTAssertTrue(waitForHit(app.sceneBackButton))
    }

    @MainActor func testLeftEdgeStillScrollsVerticallyWithControlsVisible() throws {
        let app = try launch(vertical: true)
        openReader(app, read: enterDetail(app))
        // 从上至下: page 1 of the fixture is taller than the screen, so it stays in the strip.
        let page = app.readerImage(1)
        // The seek panel and Back are up while dragging at the Back edge.
        app.showReaderPanel()
        var offsets: [CGFloat] = []
        for x in [0.025, 0.5] {
            let before = try XCTUnwrap(settledFrame(of: page)).minY
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.71))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.28))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
            XCTAssertTrue(app.readerProgress.exists, "A vertical drag must not dismiss the reader.")
            let after = try XCTUnwrap(settledFrame(of: page)).minY
            offsets.append(before - after)
        }
        XCTAssertGreaterThan(offsets[1], 150, "A centre drag must scroll.")
        XCTAssertGreaterThan(offsets[0], 150, "A vertical drag inside the back edge must scroll, not go Back.")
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
        // The list header (and its drawer button) collapses while the list scrolls.
        let menu = app.sceneDrawerButton
        let startedWithChrome = menu.isHittable
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8)
        let read = app.buttons["直接阅读"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertTrue(waitForShownPage(app, 1), "直接阅读 opens the reader on page 1.")
        edgeDrag(in: app, to: 0.78, velocity: .fast, hold: 0)
        XCTAssertTrue(waitForReaderClosed(app))
        XCTAssertTrue(waitForHit(row))
        XCTAssertEqual(row.frame.midY, rowY, accuracy: 4)
        XCTAssertFalse(app.sceneBackButton.exists, "Direct entry goes straight back to the list.")
        if startedWithChrome {
            XCTAssertTrue(waitForHit(menu))
        } else {
            XCTAssertFalse(menu.isHittable, "Returning should preserve the pre-reader immersive state.")
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.43))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.58))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
            XCTAssertTrue(waitForHit(menu), "A downward drag must still reveal navigation after returning.")
        }
    }

    @MainActor func testResumeReaderButtonReturnsToHistory() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_GESTURES"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "reset"
        app.launch()
        // Android resumes from History; the list has no resume card.
        app.openDrawerDestination("history")
        let resume = app.buttons["history-resume-900010000031"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8), app.debugDescription)
        resume.tap()
        XCTAssertTrue(waitForShownPage(app, 1), "The resume button opens the reader.")
        // Back shows with the seek panel, where Android shows the navigation bar.
        app.showReaderPanel()
        let close = app.buttons["reader-close"]
        XCTAssertTrue(waitForHit(close))
        XCTAssertEqual(close.label, "返回", "The screen reader must not announce a destination that was never opened.")
        close.tap()
        XCTAssertTrue(waitForReaderClosed(app))
        XCTAssertTrue(waitForHit(resume))
        XCTAssertEqual(app.sceneTitle.label, "历史")
        XCTAssertTrue(app.sceneBackButton.exists, "History was pushed over Home.")
    }

    /// Waits until `page` of the three-page fixture is current and its image is on screen.
    @MainActor private func waitForShownPage(_ app: XCUIApplication, _ page: Int, of total: Int = 3) -> Bool {
        let image = app.readerImage(page)
        let shown = NSPredicate { _, _ in
            app.readerProgressText == "\(page)/\(total)" && image.exists
                && (image.value as? String) == "已加载" && image.isHittable
        }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 8) == .completed
    }

    @MainActor private func waitForReaderClosed(_ app: XCUIApplication) -> Bool {
        app.anyReaderImage.waitForNonExistence(timeout: 6) && app.readerProgress.waitForNonExistence(timeout: 2)
    }

    /// The element's frame once it has stopped moving between two samples.
    @MainActor private func settledFrame(of element: XCUIElement) -> CGRect? {
        var last: CGRect?
        let deadline = Date().addingTimeInterval(6)
        repeat {
            if element.exists {
                let frame = element.frame
                if let last, abs(last.minX - frame.minX) < 1, abs(last.minY - frame.minY) < 1,
                   abs(last.width - frame.width) < 1 { return frame }
                last = frame
            } else {
                last = nil
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return nil
    }

    @MainActor private func waitForHit(_ element: XCUIElement) -> Bool {
        let hit = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: element)
        return XCTWaiter.wait(for: [hit], timeout: 6) == .completed
    }

    @MainActor private func assertDetailCanReturnToList(_ app: XCUIApplication) {
        let back = app.sceneBackButton
        XCTAssertTrue(waitForHit(back), "The original detail's back button must be real and interactive.")
        XCTAssertGreaterThanOrEqual(back.frame.width, 44)
        XCTAssertGreaterThanOrEqual(back.frame.height, 44)
        app.popScene()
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
        XCTAssertTrue(waitForHit(app.sceneDrawerButton))
    }

    @MainActor private func launch(scrolled: Bool = false, vertical: Bool = false) throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_READER_GESTURES"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        if scrolled { app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset" }
        else {
            app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
            app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        }
        if vertical { app.launchEnvironment["EH_FIXTURE_VERTICAL_GESTURES"] = "1" }
        app.launch()
        return app
    }

    @MainActor private func enterDetail(_ app: XCUIApplication) -> XCUIElement {
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let detail = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 7))
        return detail
    }

    /// The reader opens with nothing over the page (Android GalleryActivity).
    @MainActor private func openReader(_ app: XCUIApplication, read: XCUIElement) {
        read.tap()
        XCTAssertTrue(waitForShownPage(app, 1), app.debugDescription)
        XCTAssertFalse(app.buttons["reader-close"].exists)
    }

    @MainActor private func edgeDrag(in app: XCUIApplication, to x: CGFloat, atY: CGFloat = 0.47, fromX: CGFloat = 0.006,
                                     velocity: XCUIGestureVelocity, hold: TimeInterval) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: fromX, dy: atY))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: atY))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: velocity, thenHoldForDuration: hold)
    }
}
