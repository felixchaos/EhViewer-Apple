import XCTest

final class AboutUpdatesUITests: XCTestCase {
    @MainActor func testShowsInstalledHighlightsAndChecksNewerRelease() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_PUBLIC_UPDATES"] = "1"
        app.launch()
        openAbout(in: app)

        let highlights = app.buttons["about-whats-new"]
        XCTAssertTrue(highlights.waitForExistence(timeout: 8))
        highlights.tap()
        XCTAssertTrue(app.staticTexts["Synthetic installed-release highlights"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Synthetic next release"].exists)
        app.navigationBars.firstMatch.buttons.firstMatch.tap()

        let check = app.buttons["about-check-for-updates"]
        XCTAssertTrue(check.waitForExistence(timeout: 8))
        check.tap()
        XCTAssertTrue(app.staticTexts["发现新版本 v99.0.0"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["未能确认最低系统版本。安装前请核对发行说明。"].exists)
        XCTAssertTrue(app.buttons["查看发行说明"].exists)
    }

    @MainActor func testManualUpdateRecoversAfterOfflineAndKeepsSeparateReleaseNotes() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_PUBLIC_UPDATES"] = "retry"
        // Keep the first attempted fetch attributable to the visible manual button.
        app.launchArguments += ["-last_update_check_time", "2147483647"]
        app.launch()
        openAbout(in: app)

        let check = app.buttons["about-check-for-updates"]
        let error = app.staticTexts["无法检查更新。请检查网络后重试。"]
        let offer = app.staticTexts["发现新版本 v99.0.0"]
        XCTAssertTrue(check.waitForExistence(timeout: 8))
        check.tap()
        XCTAssertTrue(error.waitForExistence(timeout: 8))
        XCTAssertFalse(offer.exists)
        XCTAssertTrue(check.isEnabled)

        check.tap()
        XCTAssertTrue(offer.waitForExistence(timeout: 8))
        XCTAssertFalse(error.exists)
        let newNotes = app.buttons["查看发行说明"]
        XCTAssertTrue(newNotes.isHittable)
        newNotes.tap()
        XCTAssertTrue(app.staticTexts["Synthetic next release"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Synthetic installed-release highlights"].exists)
        let releaseNavigation = app.navigationBars["发行说明"]
        XCTAssertTrue(releaseNavigation.exists)
        releaseNavigation.buttons.firstMatch.tap()

        let highlights = app.buttons["about-whats-new"]
        XCTAssertTrue(highlights.waitForExistence(timeout: 8), app.debugDescription)
        let assetOpened = app.staticTexts["Fixture update asset links: 1"]
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Fixture update asset links:")).firstMatch.exists,
                       "Viewing notes must not invoke the asset URL.")
        let asset = app.descendants(matching: .any)["about-download-update-asset"].firstMatch
        XCTAssertTrue(asset.isHittable)
        asset.tap()
        XCTAssertTrue(assetOpened.waitForExistence(timeout: 4), "Only the explicit download row may open the URL.")
        XCTAssertFalse(releaseNavigation.exists, "Downloading must not also navigate to release notes.")
        XCTAssertTrue(highlights.isHittable)
        highlights.tap()
        XCTAssertTrue(app.staticTexts["Synthetic installed-release highlights"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Synthetic next release"].exists)
    }

    @MainActor private func openAbout(in app: XCUIApplication) {
        let profile = app.buttons["我的"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        profile.tap()
        let about = app.buttons["关于与更新"].firstMatch
        for _ in 0..<4 {
            if about.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(about.isHittable)
        about.tap()
    }
}
