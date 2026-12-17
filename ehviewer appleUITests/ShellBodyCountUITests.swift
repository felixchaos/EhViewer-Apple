import XCTest

/// What the shell re-evaluates on a navigation step, read from the app's own body counters
/// (`EhFixtureProbe`). Nothing about a list row changes when a scene or the drawer
/// covers the list, so neither a push and pop nor opening and closing the drawer may run a
/// covered row's body again. The device log once showed every visible row's body running
/// eight times for one tap-back-tap.
final class ShellBodyCountUITests: XCTestCase {
    private struct Counts: CustomStringConvertible {
        let values: [String: Int]
        var description: String { values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ") }
        subscript(_ name: String) -> Int { values[name, default: 0] }
    }

    @MainActor private func launch(_ environment: [String: String] = [:]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_BODY_COUNTS"] = "1"
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launchArguments += ["-list_mode", "0"]
        app.launch()
        return app
    }

    @MainActor private func readCounts(_ app: XCUIApplication) -> Counts {
        let probe = app.descendants(matching: .any)["fixture-body-counts"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 5), app.debugDescription)
        var values: [String: Int] = [:]
        for pair in ((probe.value as? String) ?? "").split(separator: " ") {
            let parts = pair.split(separator: "=")
            guard parts.count == 2 else { continue }
            let number = parts[1].prefix { $0.isNumber }
            values[String(parts[0])] = Int(number) ?? 0
        }
        return Counts(values: values)
    }

    /// The counts once they have stood still for a second: the launch, a slide or a fade has ended.
    @MainActor private func settledCounts(_ app: XCUIApplication, file: StaticString = #filePath,
                                          line: UInt = #line) -> Counts {
        var last = readCounts(app)
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "counters stand still")], timeout: 1)
            let next = readCounts(app)
            if next.values == last.values { return next }
            last = next
        }
        XCTFail("The body counters never stood still: \(last)", file: file, line: line)
        return last
    }

    @MainActor private func assertCoveredListUntouched(from before: Counts, to after: Counts, step: String,
                                                       file: StaticString = #filePath, line: UInt = #line) {
        let summary = "\(step): before \(before), after \(after)"
        record(summary)
        XCTAssertEqual(after["GalleryRow"] - before["GalleryRow"], 0, summary, file: file, line: line)
        XCTAssertEqual(after["EhGalleryListCard"] - before["EhGalleryListCard"], 0, summary, file: file, line: line)
        // Opening and closing are two steps; the list may see each of them once (the layer's
        // active flag), never again for the slide or the shell's own passes.
        XCTAssertLessThanOrEqual(after["GalleryListView"] - before["GalleryListView"], 4, summary, file: file, line: line)
    }

    /// The left drawer is built when it comes out, once: the shell's passes for the slide, a
    /// drag's frames and closing it run neither its panel's body nor its header's again, and a
    /// push and pop with the drawer in build nothing of it. `openings` is how often it came out.
    @MainActor private func assertDrawerBuiltOnce(from before: Counts, to after: Counts, openings: Int, step: String,
                                                  file: StaticString = #filePath, line: UInt = #line) {
        let summary = "\(step): before \(before), after \(after)"
        XCTAssertLessThanOrEqual(after["NavigationDrawerPanel"] - before["NavigationDrawerPanel"], openings, summary,
                                 file: file, line: line)
        XCTAssertLessThanOrEqual(after["DrawerAccountHeader"] - before["DrawerAccountHeader"], openings, summary,
                                 file: file, line: line)
    }

    /// Keeps the numbers in the result bundle, where a passing run can be read too.
    @MainActor private func record(_ summary: String) {
        let attachment = XCTAttachment(string: summary)
        attachment.name = "Body counts"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testPushAndPopLeaveTheCoveredListRowsAlone() {
        let app = launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        let before = settledCounts(app)

        app.tapToPushScene(row)
        let back = app.topScene.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)
        let pushed = settledCounts(app)
        record("push: before \(before), after \(pushed)")
        back.tap()
        app.waitForSceneToSettle()
        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 6), app.debugDescription)
        let after = settledCounts(app)

        assertCoveredListUntouched(from: before, to: after, step: "push and pop")
        assertDrawerBuiltOnce(from: before, to: after, openings: 0, step: "push and pop")
        XCTAssertLessThanOrEqual(pushed["GalleryListView"] - before["GalleryListView"], 2,
                                 "push: before \(before), after \(pushed)")
    }

    /// A push and Back lay the detail page out once per step, not once per safe-area modifier
    /// around its layer: those measured the whole scroll content again at every level, and a
    /// detail with six tag groups ran its tag rows' layout over six thousand times per push and
    /// Back on the iPad (166 on the phone). The first push and Back load the page; the second
    /// is counted.
    @MainActor func testDetailPushAndBackLayTheTagsOutOnce() {
        let app = launch(["EH_FIXTURE_RICH_DETAIL": "1"])
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if pad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        func pushAndBack() {
            app.tapToPushScene(app.galleryRow(titled: "Synthetic Gallery"))
            let back = app.topScene.buttons["gallery-detail-back"].firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)
            _ = settledCounts(app)
            back.tap()
            app.waitForSceneToSettle()
            XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 6), app.debugDescription)
        }
        pushAndBack()
        let before = settledCounts(app)
        pushAndBack()
        let after = settledCounts(app)
        let summary = "push and back: before \(before), after \(after)"
        record(summary)
        XCTAssertLessThanOrEqual(after["GalleryTagFlowLayout"] - before["GalleryTagFlowLayout"], pad ? 400 : 80, summary)
    }

    /// Opens the left drawer from the scene's button and closes it by its scrim.
    @MainActor private func openAndCloseDrawer(_ app: XCUIApplication) {
        let drawerButton = app.sceneDrawerButton
        XCTAssertTrue(drawerButton.waitForExistence(timeout: 6), app.debugDescription)
        drawerButton.tap()
        let scrim = app.buttons["android-navigation-scrim"].firstMatch
        XCTAssertTrue(scrim.waitForExistence(timeout: 6), app.debugDescription)
        _ = settledCounts(app)
        scrim.tap()
        XCTAssertTrue(scrim.waitForNonExistence(timeout: 6), app.debugDescription)
    }

    @MainActor func testDrawerLeavesTheListRowsAlone() {
        let app = launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        let before = settledCounts(app)
        openAndCloseDrawer(app)
        let first = settledCounts(app)
        assertCoveredListUntouched(from: before, to: first, step: "drawer open and close")

        // The first opening also measures the window for the drawer (its status bar inset and edge);
        // from the second on, the shell keeps what it measured.
        openAndCloseDrawer(app)
        let after = settledCounts(app)
        assertCoveredListUntouched(from: first, to: after, step: "drawer open and close again")
        assertDrawerBuiltOnce(from: first, to: after, openings: 1, step: "drawer open and close again")
        // The drawer coming out and going changes no state of the shell's own.
        XCTAssertEqual(after["MainTabView"] - first["MainTabView"], 0, "drawer open and close again: before \(first), after \(after)")
    }

    /// A finger drag moves only the drawer: neither the list nor the shell runs its body on the
    /// drag's frames, only when it begins and when it settles.
    @MainActor func testDrawerDragsLeaveTheListAndTheShellAlone() {
        let app = launch()
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        // The drawer's first opening, which also measures the window for it, is not the drag's.
        openAndCloseDrawer(app)
        let before = settledCounts(app)
        let y = app.frame.height * 0.5

        func drag(from x: CGFloat, by dx: CGFloat) {
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        drag(from: 2, by: 200)
        let scrim = app.buttons["android-navigation-scrim"].firstMatch
        XCTAssertTrue(scrim.waitForExistence(timeout: 6), app.debugDescription)
        let opened = settledCounts(app)
        drag(from: 200, by: -170)
        XCTAssertTrue(scrim.waitForNonExistence(timeout: 6), app.debugDescription)
        let after = settledCounts(app)

        assertCoveredListUntouched(from: before, to: after, step: "drawer dragged open and closed")
        assertDrawerBuiltOnce(from: before, to: after, openings: 1, step: "drawer dragged open and closed")
        // Each slow drag spans dozens of frames; the shell may run for its begin and its settle.
        record("shell: before \(before["MainTabView"]), opened \(opened["MainTabView"]), after \(after["MainTabView"])")
        XCTAssertLessThanOrEqual(opened["MainTabView"] - before["MainTabView"], 2, "drag open: before \(before), after \(opened)")
        XCTAssertLessThanOrEqual(after["MainTabView"] - opened["MainTabView"], 2, "drag close: before \(opened), after \(after)")
    }
}
