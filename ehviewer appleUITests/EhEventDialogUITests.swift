import XCTest

/// 显示E站事件: SplashActivity requests news.php at launch and EhApplication.showEventPane
/// shows its `#eventpane` in an AlertDialog with tappable links, only when the setting is on
/// and an account is signed in (Settings.getShowEhEvents). The fixture serves news.php.
final class EhEventDialogUITests: XCTestCase {
    @MainActor private func launch(showEvents: Bool, signedIn: Bool = true) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_EH_EVENT"] = "1"
        if signedIn { app.launchEnvironment["EH_FIXTURE_ACCOUNT_PROFILE"] = "1" }
        // A plist value: a plain YES reaches the app as a string.
        app.launchArguments += ["-show_eh_events", showEvents ? "<true/>" : "<false/>"]
        app.launch()
        return app
    }

    @MainActor func testLaunchShowsTheEventPaneWithItsLink() {
        let app = launch(showEvents: true)
        let dialog = app.descendants(matching: .any)["eh-event-dialog"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 10), app.debugDescription)
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "It is the dawn of a new day!"))
            .firstMatch
        XCTAssertTrue(message.exists, app.debugDescription)
        XCTAssertTrue(message.label.contains("You gain 30 EXP, 10,393 Credits!"), message.label)
        // Html.fromHtml: one paragraph per line pair, no tags or inline styles left over.
        XCTAssertFalse(message.label.contains("<"), message.label)
        XCTAssertTrue(app.buttons["eh-event-ok"].firstMatch.isHittable)
        XCTAssertEqual(app.buttons["eh-event-ok"].firstMatch.label, "确定")

        // LinkMovementMethod: the link is tappable and the dialog stays.
        let link = app.links["Read the news"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5), app.debugDescription)
        link.tap()
        let opened = app.staticTexts["eh-event-fixture-opened"].firstMatch
        XCTAssertTrue(opened.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(opened.label, "https://e-hentai.org/news.php?fixture=event")
        XCTAssertTrue(dialog.exists)

        app.buttons["eh-event-ok"].firstMatch.tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["scene-drawer"].firstMatch.isHittable)
    }

    @MainActor func testNoEventPaneWithTheSettingOff() {
        let app = launch(showEvents: false)
        XCTAssertTrue(app.buttons["scene-drawer"].firstMatch.waitForExistence(timeout: 10))
        let dialog = app.descendants(matching: .any)["eh-event-dialog"].firstMatch
        XCTAssertFalse(dialog.waitForExistence(timeout: 4), app.debugDescription)
    }

    @MainActor func testNoEventPaneForAGuest() {
        let app = launch(showEvents: true, signedIn: false)
        XCTAssertTrue(app.buttons["scene-drawer"].firstMatch.waitForExistence(timeout: 10))
        let dialog = app.descendants(matching: .any)["eh-event-dialog"].firstMatch
        XCTAssertFalse(dialog.waitForExistence(timeout: 4), app.debugDescription)
    }
}
