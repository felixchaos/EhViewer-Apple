import XCTest

final class ProfileBottomSettingsUITests: XCTestCase {
    @MainActor func testAppearanceSwitchChangesWhenItsLabelIsTappedAndStaysChangedOnReturn() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launch()
        // 显示画廊页数 is on Settings > EH (eh_settings.xml).
        app.openSettingsPage("eh")
        let appearance = app.buttons["drawer-settings-eh"].firstMatch
        let pages = app.switches["显示画廊页数"].firstMatch
        app.scrollUntilHittable(pages, maxSwipes: 12)
        let original = try XCTUnwrap(pages.value as? String)
        let label = pages.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5))
        label.tap()
        let changed = try XCTUnwrap(pages.value as? String)
        XCTAssertNotEqual(changed, original)
        app.settingsBack()
        XCTAssertTrue(appearance.waitForExistence(timeout: 5))
        appearance.tap()
        app.scrollUntilHittable(pages, maxSwipes: 12)
        XCTAssertEqual(pages.value as? String, changed)
        let indicator = pages.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5))
        indicator.tap()
        XCTAssertEqual(pages.value as? String, original)
    }
}
