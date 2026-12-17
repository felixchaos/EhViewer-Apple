import XCTest

/// A steady scroll through the card list for a sampling profiler on the host. Runs only when
/// `EH_PROFILE_DIR` names a host directory (pass `TEST_RUNNER_EH_PROFILE_DIR`). The app scrolls
/// itself (`EH_FIXTURE_AUTOSCROLL`, 12 s after launch, for 12 s), so XCTest asks nothing of the
/// app while it scrolls. The test writes `ready` (counts before) into that directory, waits for
/// the host's `go-next` once the sample is taken, and writes `done` (counts after).
/// Nothing is asserted beyond the list being there.
final class ListScrollProfileUITests: XCTestCase {
    private var directory: URL?

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["EH_PROFILE_DIR"], !path.isEmpty else {
            throw XCTSkip("EH_PROFILE_DIR is not set: this scenario runs under the host profiler only")
        }
        directory = URL(fileURLWithPath: path)
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    @MainActor func testProfileCardListScroll() throws {
        continueAfterFailure = false
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_BODY_COUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_LEGACY_CHROME_SCROLL"] = "1"
        app.launchEnvironment["EH_FIXTURE_PLACEHOLDER_COVERS"] = "1"
        app.launchEnvironment["EH_FIXTURE_LONG_LIST"] = "400"
        app.launchEnvironment["EH_FIXTURE_AUTOSCROLL"] = ProcessInfo.processInfo.environment["EH_PROFILE_SPEED"] ?? "1200"
        app.launchArguments += ["-list_mode", "0"]
        app.launch()

        XCTAssertTrue(app.galleryRow(titled: "Synthetic Gallery").waitForExistence(timeout: 15))
        try write("ready", counts(app))
        waitFor("go-next", timeout: 120)
        try write("done", counts(app))
    }

    /// What a detail push and Back (a detail with tags and sprite previews), and the left
    /// drawer's open and close, cost the main thread,
    /// measured by the app itself (`EH_FIXTURE_AUTONAV`): XCTest leaves the app alone until the
    /// app has published its numbers, which go into `autonav` in the profile directory.
    @MainActor func testProfileNavigationCycles() throws {
        continueAfterFailure = false
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        let cycles = Int(ProcessInfo.processInfo.environment["EH_PROFILE_CYCLES"] ?? "") ?? 5
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_AUTONAV"] = "\(cycles)"
        app.launchEnvironment["EH_FIXTURE_RICH_DETAIL"] = "1"
        app.launchEnvironment["EH_FIXTURE_AUTONAV_DIR"] = directory?.path ?? ""
        // `EH_PROFILE_LONG_LIST=<n>`: the same steps over a list of n cards.
        if let long = ProcessInfo.processInfo.environment["EH_PROFILE_LONG_LIST"] {
            app.launchEnvironment["EH_FIXTURE_LONG_LIST"] = long
            app.launchEnvironment["EH_FIXTURE_PLACEHOLDER_COVERS"] = "1"
        }
        app.launchArguments += ["-list_mode", "0"]
        app.launch()
        // Delay, idle stretch, warm-up and measured cycles of the three kinds, at 2 × 1.2 s a cycle,
        // and a detail page standing still for as many 1.2 s steps.
        Thread.sleep(forTimeInterval: 8 + Double(5 * cycles + 3) * 2.4 + Double(cycles + 3) * 1.2 + 3)
        let result = app.descendants(matching: .any)["fixture-autonav-result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 30), app.debugDescription)
        let text = (result.value as? String) ?? ""
        print("AUTONAV \(text)")
        let attachment = XCTAttachment(string: text)
        attachment.name = "autonav"
        attachment.lifetime = .keepAlways
        add(attachment)
        try write("autonav", text)
    }

    /// Holds the simulator in landscape while the host launches the app itself, without XCTest
    /// attached to it, and samples it (the host writes `go-next` when it is done).
    @MainActor func testHoldLandscapeForHostProfile() throws {
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        try write("ready", "")
        waitFor("go-next", timeout: 1200)
    }

    /// Screenshots of the card list for a before/after comparison, written as PNGs into the
    /// profile directory: every card field (EH_FIXTURE_LIST_ROWS), the generated covers of the
    /// long list, the thumbnail's tag popup, and the same card in History and Favorites.
    @MainActor func testCaptureListScreens() throws {
        continueAfterFailure = false
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if pad { XCUIDevice.shared.orientation = .landscapeLeft }
        for (name, environment) in [("rows", ["EH_FIXTURE_LIST_ROWS": "1"]),
                                    ("covers", ["EH_FIXTURE_PLACEHOLDER_COVERS": "1", "EH_FIXTURE_LONG_LIST": "40"])] {
            let app = XCUIApplication()
            app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
            for (key, value) in environment { app.launchEnvironment[key] = value }
            app.launchArguments += ["-list_mode", "0"]
            app.launch()
            let card = app.topScene.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'gallery-list-card-'")).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 15), app.debugDescription)
            // Covers fade in and the status probes settle.
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "covers load")], timeout: 4)
            try save(XCUIScreen.main.screenshot(), "\(name)-\(pad ? "pad" : "phone")")
            if name == "rows" {
                let thumb = app.topScene.buttons["gallery-list-thumb-900010000400"].firstMatch
                XCTAssertTrue(thumb.waitForExistence(timeout: 5))
                thumb.tap()
                XCTAssertTrue(app.descendants(matching: .any)["gallery-thumb-tag-popup"].firstMatch
                    .waitForExistence(timeout: 5))
                _ = XCTWaiter.wait(for: [XCTestExpectation(description: "popup slides in")], timeout: 1)
                try save(XCUIScreen.main.screenshot(), "popup-\(pad ? "pad" : "phone")")
            }
            app.terminate()
        }
        // History and Favorites draw the same card, in portrait.
        XCUIDevice.shared.orientation = .portrait
        for (name, environment) in [("history", ["EH_FIXTURE_HISTORY_WIDE": "1"]),
                                    ("favorites", ["EH_FIXTURE_FAST_LIBRARY": "1", "EH_FIXTURE_LAUNCH_PAGE": "3"])] {
            let app = XCUIApplication()
            app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
            for (key, value) in environment { app.launchEnvironment[key] = value }
            app.launch()
            if name == "history" {
                app.openDrawerDestination("history")
                XCTAssertTrue(app.topScene.descendants(matching: .any)["history-card-900010019000"].firstMatch
                    .waitForExistence(timeout: 8), app.debugDescription)
            } else {
                // The first cloud folder, from the right drawer.
                XCTAssertTrue(app.topScene.buttons["fab-primary"].firstMatch.waitForExistence(timeout: 8))
                app.openListRightDrawer()
                let slot = app.topScene.buttons["favorites-slot-0"].firstMatch
                XCTAssertTrue(slot.waitForExistence(timeout: 5), app.debugDescription)
                let shown = slot.isSelected
                slot.tap()
                if shown {
                    app.topScene.buttons["gallery-right-drawer-scrim"].firstMatch
                        .coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
                }
                XCTAssertTrue(app.topScene.buttons["gallery-right-drawer-scrim"].firstMatch.waitForNonExistence(timeout: 5))
                XCTAssertTrue(app.topScene.staticTexts["Cloud Favorite route item 0"].firstMatch
                    .waitForExistence(timeout: 12), app.debugDescription)
            }
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "covers load")], timeout: 4)
            try save(XCUIScreen.main.screenshot(), "\(name)-\(pad ? "pad" : "phone")")
            app.terminate()
        }
    }

    /// Screenshots of the navigation steps for a before/after comparison: the list, a list card's
    /// long-press dialog, the detail page (tags, then scrolled down to its sprite previews), the
    /// open left drawer signed out and with the fixture's account and avatar, and the left drawer
    /// held half-way by an edge drag (`EH_FIXTURE_DRAWER_HOLD`). The iPad runs in landscape; the
    /// phone in portrait, or in landscape with `EH_CAPTURE_LANDSCAPE=1` (files named `-phoneland`).
    @MainActor func testCaptureNavigationScreens() throws {
        continueAfterFailure = false
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let landscape = pad || ProcessInfo.processInfo.environment["EH_CAPTURE_LANDSCAPE"] == "1"
        if landscape { XCUIDevice.shared.orientation = .landscapeLeft }
        let suffix = pad ? "pad" : (landscape ? "phoneland" : "phone")
        for step in ["list", "dialog", "detail", "drawer", "drawer-account", "drawer-mid"] {
            let app = XCUIApplication()
            app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
            app.launchEnvironment["EH_FIXTURE_RICH_DETAIL"] = "1"
            if step == "drawer-account" { app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1" }
            if step == "drawer-mid" { app.launchEnvironment["EH_FIXTURE_DRAWER_HOLD"] = "0.5" }
            app.launchArguments += ["-list_mode", "0"]
            app.launch()
            let row = app.galleryRow(titled: "Synthetic Gallery")
            XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
            switch step {
            case "dialog":
                row.press(forDuration: 1)
                XCTAssertTrue(app.descendants(matching: .any)["gallery-row-dialog"].firstMatch
                    .waitForExistence(timeout: 5), app.debugDescription)
            case "detail":
                app.tapToPushScene(row)
                XCTAssertTrue(app.topScene.buttons["gallery-detail-back"].firstMatch.waitForExistence(timeout: 8))
            case "drawer":
                app.sceneDrawerButton.tap()
                XCTAssertTrue(app.buttons["android-navigation-scrim"].firstMatch.waitForExistence(timeout: 6))
            case "drawer-account":
                app.sceneDrawerButton.tap()
                XCTAssertTrue(app.buttons["android-navigation-scrim"].firstMatch.waitForExistence(timeout: 6))
                app.buttons["测试 A"].firstMatch.tap()
                XCTAssertTrue(app.buttons["android-drawer-account-name"].firstMatch.waitForExistence(timeout: 6))
                app.buttons["测试头像"].firstMatch.tap()
                let named = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                             "android-drawer-account-name", "Fixture account A"))
                XCTAssertTrue(named.firstMatch.waitForExistence(timeout: 6), app.debugDescription)
            case "drawer-mid":
                // The fixture begins its held drag two seconds after the shell appears.
                _ = XCTWaiter.wait(for: [XCTestExpectation(description: "drag held")], timeout: 3)
            default:
                break
            }
            // Covers and previews load, slides and fades end.
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "screen settles")], timeout: 4)
            try save(XCUIScreen.main.screenshot(), "\(step)-\(suffix)")
            if step == "detail" {
                // Down to the sprite previews.
                for _ in 0..<3 { app.topScene.swipeUp() }
                _ = XCTWaiter.wait(for: [XCTestExpectation(description: "previews load")], timeout: 3)
                try save(XCUIScreen.main.screenshot(), "previews-\(suffix)")
            }
            app.terminate()
        }
    }

    private func save(_ screenshot: XCUIScreenshot, _ name: String) throws {
        guard let directory else { return }
        try screenshot.pngRepresentation.write(to: directory.appendingPathComponent("\(name).png"))
    }

    private func write(_ name: String, _ text: String) throws {
        guard let directory else { return }
        try text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func waitFor(_ name: String, timeout: TimeInterval = 60) {
        guard let directory else { return }
        let path = directory.appendingPathComponent(name).path
        let deadline = Date().addingTimeInterval(timeout)
        while !FileManager.default.fileExists(atPath: path), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: path), "no \(name) marker from the host")
    }

    @MainActor private func counts(_ app: XCUIApplication) -> String {
        let probe = app.descendants(matching: .any)["fixture-body-counts"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        return (probe.value as? String) ?? ""
    }
}
