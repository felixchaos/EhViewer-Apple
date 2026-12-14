import XCTest
#if os(iOS)
import UIKit
#endif

final class TabletSidebarUITests: XCTestCase {
    @MainActor func testDrawerBackgroundPersistsWithoutChangingAccountOrGallery() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DRAWER_BACKDROP"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchArguments = ["-list_mode", "2"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        let tile = app.buttons["gallery-grid-900010000152"].firstMatch
        let menu = app.sceneDrawerButton
        let background = app.buttons["android-drawer-background"].firstMatch
        let avatar = app.buttons["android-drawer-account-avatar"].firstMatch
        let account = app.buttons["android-drawer-account-name"].firstMatch
        let sample = app.buttons["drawer-background-sample"].firstMatch
        let reset = app.buttons["drawer-background-reset"].firstMatch
        // 侧栏背景 is a Toolbar activity in its sheet: its back arrow closes it.
        let close = app.activityBackButton
        let scrim = app.buttons["android-navigation-scrim"].firstMatch

        func openEditor() throws {
            let frame = background.frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.minX + frame.width * 0.78 - app.frame.minX,
                                     dy: frame.minY + frame.height * 0.31 - app.frame.minY)).tap()
            XCTAssertTrue(sample.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertFalse(app.buttons["account-avatar-photo"].exists)
        }
        XCTAssertTrue(tile.waitForExistence(timeout: 8))
        let anchor = tile.frame
        try tapCenter(of: menu, in: app)
        XCTAssertTrue(background.waitForExistence(timeout: 5))
        try openEditor()
        if reset.exists { reset.tap() }
        close.tap()
        XCTAssertEqual(background.value as? String, "默认背景")
        let defaultPixels = background.screenshot().pngRepresentation
        try openEditor()
        sample.tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        app.buttons["drawer-background-file"].firstMatch.tap()
        let picker = app.descendants(matching: .any)["Browse View (Picker)"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8), app.debugDescription)
        NativeFilesPickerRegression.cancel(in: app, picker: picker)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertEqual(background.value as? String, "本地背景")
        XCTAssertNotEqual(defaultPixels, background.screenshot().pngRepresentation)
        XCTAssertFalse(account.exists, "Signed out, the header shows no name.")
        XCTAssertEqual(avatar.value as? String, "默认头像")
        try tapCenter(of: scrim, in: app)
        XCTAssertEqual(tile.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(tile.frame.minY, anchor.minY, accuracy: 2)

        app.terminate()
        app.launch()
        try tapCenter(of: menu, in: app)
        XCTAssertTrue(background.waitForExistence(timeout: 5))
        XCTAssertEqual(background.value as? String, "本地背景")
        try openEditor()
        reset.tap()
        close.tap()
        XCTAssertEqual(background.value as? String, "默认背景")
        #else
        throw XCTSkip("Requires wide iOS drawer")
        #endif
    }

    @MainActor func testStartupWarningRejectionDoesNotAdvanceOrAcceptOnRelaunch() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchSiteStartupFixture(admission: true)
        let warning = app.staticTexts["startup-warning-title"].firstMatch
        let decline = app.buttons["startup-warning-reject"].firstMatch
        let accept = app.buttons["startup-warning-accept"].firstMatch
        let rejected = app.staticTexts["startup-warning-rejected"].firstMatch
        let lock = app.staticTexts["startup-lock-title"].firstMatch
        let site = app.staticTexts["select-site-title"].firstMatch
        let login = app.textFields["account-login-username"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        XCTAssertTrue(decline.isHittable && accept.isHittable)
        decline.tap()
        XCTAssertTrue(rejected.waitForExistence(timeout: 6))
        XCTAssertFalse(lock.exists || site.exists || login.exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        XCTAssertTrue(accept.isHittable)
        XCTAssertFalse(rejected.exists || lock.exists)
        #else
        throw XCTSkip("Requires iOS startup")
        #endif
    }

    @MainActor func testStartupWarningThenLockCancelAndSuccessfulAuthentication() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchSiteStartupFixture(admission: true)
        let warning = app.staticTexts["startup-warning-title"].firstMatch
        let lock = app.staticTexts["startup-lock-title"].firstMatch
        let unlock = app.buttons["startup-lock-passcode"].firstMatch
        let site = app.staticTexts["select-site-title"].firstMatch
        let login = app.textFields["account-login-username"].firstMatch
        let tabs = app.sceneDrawerButton
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        app.buttons["startup-warning-accept"].firstMatch.tap()
        XCTAssertTrue(lock.waitForExistence(timeout: 6))
        XCTAssertFalse(site.exists || login.exists || tabs.exists)
        XCTAssertTrue(unlock.isHittable)
        unlock.tap()
        let error = app.staticTexts["startup-lock-error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertEqual(error.label, "认证已取消")
        XCTAssertTrue(lock.isHittable)
        XCTAssertFalse(site.exists || login.exists || tabs.exists)

        XCUIDevice.shared.orientation = .portrait
        let narrow = NSPredicate { _, _ in app.frame.width < 600 && unlock.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: narrow, object: nil)],
                                     timeout: 6), .completed)
        XCTAssertTrue(error.exists)
        try tapCenter(of: unlock, in: app)
        XCTAssertTrue(site.waitForExistence(timeout: 8))
        XCTAssertFalse(warning.exists || lock.exists || login.exists || tabs.exists)
        app.buttons["select-site-public"].firstMatch.tap()
        app.buttons["select-site-confirm"].firstMatch.tap()
        XCTAssertTrue(login.waitForExistence(timeout: 6))
        XCTAssertFalse(tabs.exists)
        app.buttons["account-login-guest"].firstMatch.tap()
        XCTAssertTrue(tabs.waitForExistence(timeout: 8))

        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(lock.waitForExistence(timeout: 8), "The zero-delay lock must return on foregrounding.")
        XCTAssertFalse(tabs.exists)
        XCTAssertTrue(unlock.isHittable)

        app.terminate()
        app.launch()
        XCTAssertTrue(lock.waitForExistence(timeout: 8), "Acceptance persists; authentication does not.")
        XCTAssertFalse(warning.exists || site.exists || login.exists || tabs.exists)
        #else
        throw XCTSkip("Requires iOS startup")
        #endif
    }

    @MainActor func testStartupSiteSelectionRequiresConfirmationAndPersistsThroughLogin() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchSiteStartupFixture()
        let title = app.staticTexts["select-site-title"].firstMatch
        let confirm = app.buttons["select-site-confirm"].firstMatch
        let publicSite = app.buttons["select-site-public"].firstMatch
        let privateSite = app.buttons["select-site-restricted"].firstMatch
        let saved = app.staticTexts["startup-fixture-committed-site"].firstMatch
        let username = app.textFields["account-login-username"].firstMatch
        let tabs = app.sceneDrawerButton

        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertFalse(publicSite.isSelected)
        XCTAssertFalse(privateSite.isSelected)
        XCTAssertFalse(tabs.exists)
        confirm.tap()
        XCTAssertTrue(app.staticTexts["select-site-required"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(title.isHittable)
        XCTAssertFalse(username.exists)

        privateSite.tap()
        XCTAssertTrue(privateSite.isSelected)
        XCTAssertFalse(publicSite.isSelected)
        XCTAssertEqual(saved.label, "E-Hentai", "Changing the radio choice must not save it.")
        confirm.tap()
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        XCTAssertFalse(title.exists)
        XCTAssertFalse(tabs.exists)
        XCTAssertEqual(saved.label, "ExHentai", "Pending sign-in must not replace the explicit default site.")

        app.terminate()
        app.launch()
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        XCTAssertFalse(title.exists)
        XCTAssertEqual(saved.label, "ExHentai")
        XCTAssertFalse(tabs.exists)
        app.buttons["account-login-guest"].firstMatch.tap()
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        XCTAssertEqual(saved.label, "E-Hentai", "Guest mode always uses the public site.")
        #else
        throw XCTSkip("Requires iOS startup")
        #endif
    }

    /// 画廊站点 lists Android's entries, e-hentai and exhentai.
    @MainActor func testSettingsSiteSelectionUsesCurrentAccount() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchDrawerStackFixture(launch: false)
        let sitePicker = app.descendants(matching: .any)["settings-default-site"].firstMatch

        func openSiteSettings() throws {
            try selectDrawerDestination("settings", in: app)
            app.buttons["drawer-settings-eh"].tap()
            XCTAssertTrue(sitePicker.waitForExistence(timeout: 6), app.debugDescription)
        }

        func select(_ site: String) {
            sitePicker.tap()
            let option = app.buttons.matching(NSPredicate(format: "label == %@", site))
                .allElementsBoundByIndex.last(where: \.isHittable)
            XCTAssertNotNil(option, app.debugDescription)
            option?.tap()
        }

        func displays(_ site: String) -> Bool {
            (sitePicker.value as? String) == site || sitePicker.staticTexts[site].exists
        }

        app.launch()
        try openSiteSettings()
        XCTAssertTrue(displays("e-hentai"), app.debugDescription)
        select("exhentai")
        XCTAssertTrue(displays("e-hentai"), "A guest cannot change the running site.")

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_ACCOUNT_PROFILE"] = "1"
        app.launch()
        try openSiteSettings()
        select("exhentai")
        XCTAssertTrue(displays("exhentai"), "A signed-in user may make the first request without an access token.")
        select("e-hentai")
        XCTAssertTrue(displays("e-hentai"))
        #endif
    }

    @MainActor func testWideStartupSiteChoiceSurvivesRotationAndEntersLogin() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchSiteStartupFixture()
        let title = app.staticTexts["select-site-title"].firstMatch
        let confirm = app.buttons["select-site-confirm"].firstMatch
        let publicSite = app.buttons["select-site-public"].firstMatch
        let privateSite = app.buttons["select-site-restricted"].firstMatch
        let saved = app.staticTexts["startup-fixture-committed-site"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertTrue(publicSite.isHittable)
        XCTAssertTrue(privateSite.isHittable)
        XCTAssertTrue(confirm.isHittable)
        privateSite.tap()
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(privateSite.isSelected)
        XCTAssertEqual(saved.label, "E-Hentai")
        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = NSPredicate { _, _ in app.frame.width >= 800 && publicSite.isHittable && confirm.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wide, object: nil)],
                                     timeout: 7), .completed)
        XCTAssertTrue(privateSite.isSelected)
        // The accessibility activation point can lag a rotation even though
        // the button's displayed row has settled.
        try tapCenter(of: publicSite, in: app)
        let selected = NSPredicate { _, _ in publicSite.isSelected && !privateSite.isSelected }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: nil)],
                                     timeout: 5), .completed)
        try tapCenter(of: confirm, in: app)
        XCTAssertTrue(app.textFields["account-login-username"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(saved.label, "E-Hentai")
        XCTAssertFalse(app.buttons["scene-drawer"].firstMatch.exists)
        #else
        throw XCTSkip("Requires iOS startup")
        #endif
    }

    #if os(iOS)
    @MainActor private func launchSiteStartupFixture(admission: Bool = false) -> XCUIApplication {
        let app = launchDrawerStackFixture(launch: false)
        app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_INLINE_LOGIN_FLOW"] = "1"
        app.launchEnvironment["EH_FIXTURE_SITE_STARTUP"] = UUID().uuidString
        if admission { app.launchEnvironment["EH_FIXTURE_ADMISSION"] = "1" }
        app.launch()
        return app
    }
    #endif

    @MainActor func testClosingWebLoginRejectsLateSnapshotFromPreviousAttempt() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchDrawerStackFixture(launch: false)
        app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_INLINE_LOGIN_FLOW"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOGIN_STARTUP"] = "1"
        app.launchEnvironment["EH_FIXTURE_DELAYED_WEB_LOGIN"] = "1"
        app.launch()
        let web = app.buttons["account-login-method-web"].firstMatch
        let hold = app.buttons["fixture-web-login-hold"].firstMatch
        let deliver = app.buttons["fixture-web-login-release"].firstMatch
        let tabs = app.sceneDrawerButton

        XCTAssertTrue(web.waitForExistence(timeout: 8))
        web.tap()
        XCTAssertTrue(hold.waitForExistence(timeout: 6))
        hold.tap()
        app.activityBack()
        XCTAssertTrue(web.waitForExistence(timeout: 6))
        web.tap()
        XCTAssertTrue(hold.waitForExistence(timeout: 6))
        hold.tap()
        deliver.tap()
        XCTAssertFalse(tabs.waitForExistence(timeout: 2), "Attempt A completed after being closed.")
        XCTAssertEqual(app.staticTexts["fixture-web-login-account-events"].firstMatch.label, "none / 0",
                       "A late callback must not update the account or send a session event.")
        XCTAssertTrue(deliver.isHittable)
        deliver.tap()
        XCTAssertTrue(tabs.waitForExistence(timeout: 9))
        XCTAssertTrue(hold.waitForNonExistence(timeout: 5))
        try tapCenter(of: app.sceneDrawerButton, in: app)
        let name = app.buttons["android-drawer-account-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.label, "Fixture account B")
        #else
        throw XCTSkip("Requires iOS login navigation")
        #endif
    }

    @MainActor func testRestrictedSiteReauthenticationIgnoresRetainedAccountRefresh() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchDrawerStackFixture(launch: false)
        app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_INLINE_LOGIN_FLOW"] = "1"
        app.launchEnvironment["EH_FIXTURE_COOKIE_LOGIN_FLOW"] = "1"
        app.launchEnvironment["EH_FIXTURE_REAUTHENTICATION"] = "1"
        app.launch()

        let mainTabs = app.sceneDrawerButton
        let reject = app.buttons["fixture-reject-current-site"].firstMatch
        let site = app.staticTexts["startup-fixture-committed-site"].firstMatch
        XCTAssertTrue(mainTabs.waitForExistence(timeout: 9))
        XCTAssertEqual(site.label, "ExHentai")
        reject.tap()
        let relogin = app.buttons["root-sad-panda-login"].firstMatch
        XCTAssertTrue(app.staticTexts["ExHentai 访问失效"].waitForExistence(timeout: 5))
        XCTAssertTrue(relogin.waitForExistence(timeout: 5))
        relogin.tap()

        let username = app.textFields["account-login-username"].firstMatch
        XCTAssertTrue(username.waitForExistence(timeout: 7))
        XCTAssertEqual(site.label, "E-Hentai")
        app.buttons["fixture-refresh-retained-account"].firstMatch.tap()
        XCTAssertFalse(mainTabs.waitForExistence(timeout: 2), "Retained public identity is not a completed re-login.")
        XCTAssertTrue(username.exists)

        app.buttons["account-login-method-cookie"].firstMatch.tap()
        let member = app.textFields["cookie-login-member"].firstMatch
        XCTAssertTrue(member.waitForExistence(timeout: 6))
        try fillCookieEditor(in: app, with: #"[{"name":"igneous","value":"neutral-fixture"},{"name":"ipb_member_id","value":"970021"},{"name":"ipb_pass_hash","value":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]"#)
        XCTAssertTrue(app.staticTexts["cookie-login-import-status"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(mainTabs.exists)
        app.buttons["cookie-login-confirm"].firstMatch.tap()
        XCTAssertTrue(mainTabs.waitForExistence(timeout: 8))
        XCTAssertTrue(member.waitForNonExistence(timeout: 5))
        XCTAssertEqual(site.label, "E-Hentai")
        #else
        throw XCTSkip("Requires iOS startup")
        #endif
    }

    @MainActor func testStartupLoginKeepsGateUntilGuestIsExplicit() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchDrawerStackFixture(launch: false)
        app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_INLINE_LOGIN_FLOW"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOGIN_STARTUP"] = "1"
        app.launch()
        let username = app.textFields["account-login-username"].firstMatch
        let secret = app.secureTextFields["account-login-password"].firstMatch
        let submit = app.buttons["account-login-submit"].firstMatch
        let cookie = app.buttons["account-login-method-cookie"].firstMatch
        let mainTabs = app.sceneDrawerButton

        XCTAssertTrue(username.waitForExistence(timeout: 8))
        XCTAssertTrue(secret.exists)
        XCTAssertFalse(mainTabs.exists)
        submit.tap()
        XCTAssertTrue(app.staticTexts["account-login-username-required"].firstMatch.waitForExistence(timeout: 5))
        username.typeText("fixture-user")
        submit.tap()
        XCTAssertTrue(app.staticTexts["account-login-password-required"].firstMatch.waitForExistence(timeout: 5))

        cookie.tap()
        XCTAssertTrue(app.textFields["cookie-login-member"].firstMatch.waitForExistence(timeout: 7))
        app.activityBack()
        XCTAssertTrue(username.waitForExistence(timeout: 7))
        XCTAssertEqual(username.value as? String, "fixture-user")
        XCTAssertFalse(mainTabs.exists)
        XCTAssertFalse(app.buttons["account-login-close"].firstMatch.exists)

        app.buttons["account-login-guest"].firstMatch.tap()
        XCTAssertTrue(mainTabs.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(username.waitForNonExistence(timeout: 6))
        #else
        throw XCTSkip("Requires iOS login")
        #endif
    }

    @MainActor func testDrawerInlineLoginKeyboardSubmitAndRetryKeepGallery() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture(launch: false)
        app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_INLINE_LOGIN_FLOW"] = "1"
        app.launchArguments += ["-show_eh_limits", "NO"]
        app.launch()
        let gallery = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        let anchor = gallery.frame
        try tapCenter(of: app.sceneDrawerButton, in: app)
        let name = app.buttons["android-drawer-account-name"].firstMatch
        let avatar = app.buttons["android-drawer-account-avatar"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        XCTAssertFalse(name.exists, "Signed out, the header shows no name.")
        try tapCenter(of: avatar, in: app)
        let username = app.textFields["account-login-username"].firstMatch
        XCTAssertTrue(username.waitForExistence(timeout: 7))
        username.tap()
        username.typeText("fixture-user")
        let web = app.buttons["account-login-method-web"].firstMatch
        web.tap()
        let offlineWeb = app.staticTexts["account-login-local-web"].firstMatch
        XCTAssertTrue(offlineWeb.waitForExistence(timeout: 6))
        app.activityBack()
        XCTAssertTrue(username.waitForExistence(timeout: 6))
        XCTAssertEqual(username.value as? String, "fixture-user")

        let secret = app.secureTextFields["account-login-password"].firstMatch
        let submit = app.buttons["account-login-submit"].firstMatch
        let progress = app.descendants(matching: .any)["account-login-progress"].firstMatch
        let error = app.staticTexts["account-login-error"].firstMatch
        secret.tap()
        secret.typeText("fixture-password\n")
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertFalse(submit.isEnabled)
        XCTAssertTrue(error.waitForExistence(timeout: 8))
        XCTAssertEqual(error.value as? String, "1")
        XCTAssertTrue(submit.isEnabled)
        XCTAssertTrue(progress.waitForNonExistence(timeout: 5))

        submit.tap()
        let retried = NSPredicate(format: "exists == true AND value == %@", "2")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: retried, object: error)],
                                     timeout: 8), .completed)
        let fallback = app.buttons["account-login-web-fallback"].firstMatch
        XCTAssertTrue(fallback.exists)
        fallback.tap()
        XCTAssertTrue(offlineWeb.waitForExistence(timeout: 6))
        app.activityBack()
        app.buttons["account-login-close"].firstMatch.tap()
        XCTAssertTrue(avatar.waitForExistence(timeout: 6))
        XCTAssertFalse(name.exists)
        try tapCenter(of: app.buttons["android-navigation-scrim"].firstMatch, in: app)
        XCTAssertTrue(gallery.isHittable)
        XCTAssertEqual(gallery.frame.minY, anchor.minY, accuracy: 3)
        #else
        throw XCTSkip("Requires wide iOS login")
        #endif
    }

    @MainActor func testDrawerCookieLoginRejectsIncompleteImportAndDoesNotChangeAccountOnBack() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerCookieFixture()
        let gallery = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        let anchor = gallery.frame
        try tapCenter(of: app.sceneDrawerButton, in: app)
        let name = app.buttons["android-drawer-account-name"].firstMatch
        let avatar = app.buttons["android-drawer-account-avatar"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        XCTAssertFalse(name.exists, "Signed out, the header shows no name.")
        try tapCenter(of: avatar, in: app)
        let route = app.buttons["account-login-method-cookie"].firstMatch
        XCTAssertTrue(route.waitForExistence(timeout: 6))
        route.tap()

        let member = app.textFields["cookie-login-member"].firstMatch
        XCTAssertTrue(member.waitForExistence(timeout: 6))
        // scene_cookie_sign_in.xml: plain text fields (`inputType="text"`).
        XCTAssertTrue(app.textFields["cookie-login-hash"].firstMatch.exists)
        let submit = app.buttons["cookie-login-confirm"].firstMatch
        XCTAssertTrue(submit.exists)
        XCTAssertFalse(submit.isEnabled)
        try fillCookieEditor(in: app, with: "ipb_member_id=970021")
        let status = app.staticTexts["cookie-login-import-status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 6))
        XCTAssertTrue(status.label.hasPrefix("未识别到完整"))
        XCTAssertFalse(submit.isEnabled)
        XCTAssertNotEqual(member.value as? String, "970021")
        XCTAssertTrue(app.activityTitle("Cookie 登录").exists, app.debugDescription)
        let back = app.activityBackButton
        XCTAssertTrue(back.exists)
        back.tap()
        XCTAssertTrue(route.waitForExistence(timeout: 6))
        app.buttons["account-login-close"].firstMatch.tap()
        XCTAssertTrue(avatar.waitForExistence(timeout: 6))
        XCTAssertFalse(name.exists)
        try tapCenter(of: app.buttons["android-navigation-scrim"].firstMatch, in: app)
        XCTAssertTrue(gallery.isHittable)
        XCTAssertEqual(gallery.frame.minY, anchor.minY, accuracy: 3)
        #else
        throw XCTSkip("Requires wide iOS drawer")
        #endif
    }

    @MainActor func testDrawerCookieLoginRecognizesBrowserJSONAndRequiresConfirmation() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerCookieFixture()
        let gallery = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        let anchor = gallery.frame
        try tapCenter(of: app.sceneDrawerButton, in: app)
        let name = app.buttons["android-drawer-account-name"].firstMatch
        let avatar = app.buttons["android-drawer-account-avatar"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        XCTAssertFalse(name.exists, "Signed out, the header shows no name.")
        try tapCenter(of: avatar, in: app)
        let route = app.buttons["account-login-method-cookie"].firstMatch
        XCTAssertTrue(route.waitForExistence(timeout: 6))
        route.tap()
        let member = app.textFields["cookie-login-member"].firstMatch
        XCTAssertTrue(member.waitForExistence(timeout: 6))
        let json = #"[{"value":"neutral-fixture","path":"/","name":"igneous"},{"name":"ipb_member_id","httpOnly":false,"value":"970021"},{"name":"ipb_pass_hash","secure":false,"value":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]"#
        try fillCookieEditor(in: app, with: json)
        let status = app.staticTexts["cookie-login-import-status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 6))
        XCTAssertEqual(status.label, "Cookie 已填入，尚未保存。")
        XCTAssertEqual(member.value as? String, "970021")
        let submit = app.buttons["cookie-login-confirm"].firstMatch
        XCTAssertTrue(submit.isEnabled)
        XCTAssertTrue(route.waitForNonExistence(timeout: 2), "The import page is still open.")

        submit.tap()
        let updated = NSPredicate(format: "exists == true AND label == %@", "Fixture account A")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: updated, object: name)], timeout: 8), .completed)
        XCTAssertTrue(submit.waitForNonExistence(timeout: 6))
        try tapCenter(of: app.buttons["android-navigation-scrim"].firstMatch, in: app)
        XCTAssertTrue(gallery.isHittable)
        XCTAssertEqual(gallery.frame.minY, anchor.minY, accuracy: 3)
        #else
        throw XCTSkip("Requires wide iOS drawer")
        #endif
    }

    #if os(iOS)
    @MainActor private func launchDrawerCookieFixture() -> XCUIApplication {
        let app = launchDrawerStackFixture(launch: false)
        app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_COOKIE_LOGIN_FLOW"] = "1"
        app.launchArguments += ["-show_eh_limits", "NO"]
        app.launch()
        return app
    }

    @MainActor private func fillCookieEditor(in app: XCUIApplication, with raw: String) throws {
        let textEntry = app.buttons["cookie-login-show-text"].firstMatch
        let scroll = app.scrollViews["cookie-login-scroll"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        for _ in 0..<4 {
            let rect = textEntry.frame
            if rect.midY < scroll.frame.maxY - 20, rect.midY > scroll.frame.minY { break }
            scroll.swipeUp(velocity: .slow)
        }
        textEntry.tap()
        let editor = app.textViews["cookie-login-text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        editor.tap()
        editor.typeText(raw)
        let detect = app.buttons["cookie-login-detect"].firstMatch
        XCTAssertTrue(detect.waitForExistence(timeout: 5))
        // A landscape phone keeps little room above the keyboard: bring the button above it.
        let keyboard = app.keyboards.firstMatch
        for _ in 0..<3 where detect.frame.minY < scroll.frame.minY {
            scroll.swipeDown(velocity: .slow)
        }
        for _ in 0..<3 where keyboard.exists && detect.frame.maxY > keyboard.frame.minY && scroll.frame.height > 60 {
            scroll.swipeUp(velocity: .slow)
        }
        detect.tap()
    }
    #endif

    @MainActor func testDrawerAccountIdentityAndAvatarEditorKeepGallery() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchArguments = ["-list_mode", "2", "-show_eh_limits", "NO"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        let gallery = app.buttons["gallery-grid-900010000152"].firstMatch
        let menu = app.sceneDrawerButton
        let name = app.buttons["android-drawer-account-name"].firstMatch
        let avatar = app.buttons["android-drawer-account-avatar"].firstMatch
        // 头像 is a Toolbar activity in its sheet: its back arrow closes it.
        let close = app.activityBackButton
        let scrim = app.buttons["android-navigation-scrim"].firstMatch
        let edit = app.buttons["account-avatar-photo"].firstMatch

        func expectName(_ label: String?) {
            guard let label else {
                // Signed out, the header shows no name.
                XCTAssertTrue(name.waitForNonExistence(timeout: 5))
                return
            }
            let updated = NSPredicate(format: "exists == true AND label == %@", label)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: updated, object: name)],
                                         timeout: 5), .completed)
        }
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        let anchor = gallery.frame
        try tapCenter(of: menu, in: app)
        expectName(nil)
        XCTAssertEqual(avatar.label, "登录")
        XCTAssertEqual(avatar.value as? String, "默认头像")

        app.buttons["测试 A"].tap()
        expectName("Fixture account A")
        app.buttons["测试头像"].tap()
        XCTAssertEqual(avatar.value as? String, "本地头像")
        let avatarA = avatar.screenshot().pngRepresentation
        try tapCenter(of: avatar, in: app)
        XCTAssertTrue(edit.waitForExistence(timeout: 5), app.debugDescription)
        let fromFile = app.buttons["account-avatar-file"].firstMatch
        XCTAssertTrue(fromFile.exists)
        fromFile.tap()
        let picker = app.descendants(matching: .any)["Browse View (Picker)"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8), app.debugDescription)
        NativeFilesPickerRegression.cancel(in: app, picker: picker)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(edit.waitForExistence(timeout: 6))
        close.tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5))
        XCTAssertEqual(avatar.value as? String, "本地头像")

        app.buttons["测试 B"].tap()
        expectName("Fixture account B")
        app.buttons["测试头像"].tap()
        XCTAssertEqual(avatar.value as? String, "本地头像")
        XCTAssertNotEqual(avatarA, avatar.screenshot().pngRepresentation)
        app.buttons["测试访客"].tap()
        expectName(nil)
        XCTAssertEqual(avatar.value as? String, "默认头像")
        app.buttons["测试 A"].tap()
        expectName("Fixture account A")
        XCTAssertEqual(avatar.value as? String, "本地头像")
        XCTAssertEqual(avatarA, avatar.screenshot().pngRepresentation)
        try tapCenter(of: scrim, in: app)
        XCTAssertTrue(gallery.isHittable)
        XCTAssertEqual(gallery.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(gallery.frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires wide iOS drawer")
        #endif
    }

    @MainActor func testDrawerQuotaCachesRefreshAndRejectsUnavailable() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ACCOUNT_PROFILE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DRAWER_QUOTA"] = "1"
        app.launchArguments = ["-show_eh_limits", "YES"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        let gallery = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        let anchor = gallery.frame
        let menu = app.sceneDrawerButton
        let quota = app.buttons["android-drawer-quota"].firstMatch
        let refresh = app.buttons["android-drawer-quota-refresh"].firstMatch
        let cost = app.staticTexts["android-drawer-quota-reset-cost"].firstMatch
        func source(_ id: String) -> XCUIElement {
            app.staticTexts["android-drawer-quota-source-\(id)"].firstMatch
        }
        let missing = app.staticTexts["android-drawer-quota-sources-unavailable"].firstMatch
        let theme = app.buttons["android-navigation-theme"].firstMatch
        let close = app.buttons["android-navigation-scrim"].firstMatch
        func expect(_ label: String) {
            let predicate = NSPredicate(format: "exists == true AND label == %@", label)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: quota)],
                                         timeout: 6), .completed)
        }
        try tapCenter(of: menu, in: app)
        expect("图片配额 0 / 5000")
        XCTAssertLessThan(quota.frame.midY, theme.frame.midY)
        try tapCenter(of: quota, in: app)
        XCTAssertTrue(cost.waitForExistence(timeout: 4))
        XCTAssertEqual(cost.label, "花费 25 GP 重置")
        XCTAssertEqual(source("gallery").label, "1200 GP 来自画廊浏览")
        XCTAssertEqual(source("torrent").label, "0 GP 来自种子下载")
        XCTAssertEqual(source("archive").label, "25 GP 来自内容下载")
        XCTAssertEqual(source("hath").label, "6 GP 来自Hentai@Home")
        XCTAssertFalse(missing.exists)
        try tapCenter(of: close, in: app)
        XCTAssertTrue(quota.waitForNonExistence(timeout: 4))
        XCTAssertEqual(gallery.frame.minY, anchor.minY, accuracy: 2)
        try tapCenter(of: menu, in: app)
        expect("图片配额 0 / 5000")
        XCTAssertFalse(cost.exists)
        try tapCenter(of: refresh, in: app)
        expect("图片配额 31 / 5000")
        try tapCenter(of: quota, in: app)
        XCTAssertTrue(missing.waitForExistence(timeout: 4))
        XCTAssertFalse(source("gallery").exists)
        XCTAssertEqual(cost.label, "花费 30 GP 重置")
        try tapCenter(of: refresh, in: app)
        expect("图片配额暂不可用")
        XCTAssertFalse(cost.exists)
        XCTAssertFalse(missing.exists)
        try tapCenter(of: close, in: app)
        XCTAssertEqual(gallery.frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires wide iOS drawer")
        #endif
    }

    @MainActor func testDrawerQuotaHiddenWhenDisabledOrSignedOut() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DRAWER_QUOTA"] = "1"
        for (account, setting) in [("1", "NO"), ("0", "YES")] {
            app.launchEnvironment["EH_FIXTURE_ACCOUNT_PROFILE"] = account
            app.launchArguments = ["-show_eh_limits", setting]
            app.launch()
            try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
            try tapCenter(of: app.sceneDrawerButton, in: app)
            XCTAssertTrue(app.buttons["android-navigation-theme"].firstMatch.waitForExistence(timeout: 6))
            XCTAssertFalse(app.buttons["android-drawer-quota"].exists)
            app.terminate()
        }
        #else
        throw XCTSkip("Requires wide iOS drawer")
        #endif
    }

    @MainActor func testDrawerThemeCycleAndDownloadsPosition() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_THEME_LIGHT"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        // Downloads as the launch page is the root scene: a Toolbar scene there keeps the drawer
        // button (a pushed Downloads shows only the back arrow, HistoryScene/DownloadsScene).
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchArguments = ["-download_list_pagination", "YES", "-download_page_size", "50"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        XCTAssertFalse(app.topScene.buttons["scene-back"].exists)
        let page2 = app.buttons["downloads-page-number-2"].firstMatch
        XCTAssertTrue(page2.waitForExistence(timeout: 14))
        page2.tap()
        let row = app.staticTexts["Pagination fixture 51"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 7))
        let anchor = row.frame
        try tapCenter(of: app.sceneDrawerButton, in: app)
        let theme = app.buttons["android-navigation-theme"].firstMatch
        func assertTheme(_ label: String, pixel: Int) throws {
            let state = NSPredicate(format: "exists == true AND label == %@", label)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: state, object: theme)],
                                         timeout: 5), .completed)
            let screenshot = theme.screenshot()
            let swatch = screenshot.image
            let normalized = UIGraphicsImageRenderer(size: swatch.size).image { _ in
                swatch.draw(in: CGRect(origin: .zero, size: swatch.size))
            }
            let image = try XCTUnwrap(normalized.cgImage)
            let sample = try XCTUnwrap(image.cropping(to: CGRect(x: Double(image.width) * 0.84,
                 y: Double(image.height) * 0.50, width: 1, height: 1).integral))
            var rgba = [UInt8](repeating: 0, count: 4)
            try rgba.withUnsafeMutableBytes { bytes in
                let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            if rgba.prefix(3).contains(where: { abs(Int($0) - pixel) > 5 }) {
                add(XCTAttachment(screenshot: screenshot))
                add(XCTAttachment(screenshot: app.screenshot()))
                XCTFail("Theme \(label): \(rgba), expected \(pixel)")
            }
        }
        try assertTheme("亮色主题", pixel: 255)
        try tapCenter(of: theme, in: app)
        try assertTheme("暗色主题", pixel: 50)
        try tapCenter(of: theme, in: app)
        try assertTheme("黑色主题", pixel: 0)
        try tapCenter(of: theme, in: app)
        try assertTheme("亮色主题", pixel: 255)
        try tapCenter(of: app.buttons["android-navigation-scrim"].firstMatch, in: app)
        XCTAssertTrue(row.isHittable)
        XCTAssertEqual(anchor.minY, row.frame.minY, accuracy: 2)
        XCTAssertEqual(app.staticTexts["downloads-page-indicator"].firstMatch.value as? String, "第 2 / 11 页")
        #else
        throw XCTSkip("Requires wide iOS navigation")
        #endif
    }

    @MainActor func testCardWidthPickerAndBackupKeepOpenWorkspaces() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DETAIL_CARD_WIDTH"] = "1"
        app.launchEnvironment["EH_FIXTURE_DETAIL_COVER"] = "1"
        app.launchEnvironment["EH_FIXTURE_HISTORY_WIDE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_PAGINATION"] = "1"
        // History as the launch page is the root scene, which keeps the drawer button; Settings
        // and Downloads are opened from it, so History stays mounted under them.
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launchArguments = ["-download_list_pagination", "YES", "-download_page_size", "50"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        XCTAssertFalse(app.topScene.buttons["scene-back"].exists)

        // History is one card grid at every width (HistoryScene); the cards follow 详情卡片宽度.
        let history = app.topScene.scrollViews["history-grid"].firstMatch
        func historyTitle(_ index: Int) -> XCUIElement { history.staticTexts["Wide history fixture \(index)"].firstMatch }
        let h0 = historyTitle(0)
        let h1 = historyTitle(1)
        XCTAssertTrue(h0.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(h0.frame.minX, h1.frame.minX, accuracy: 3)
        h0.tap()
        let cover = app.buttons["gallery-detail-open-cover"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 8))
        let originalCoverWidth = cover.frame.width
        XCTAssertEqual(originalCoverWidth, 128, accuracy: 1, "Android draws the detail cover at 128x192 (gallery_detail_header.xml).")
        app.popScene()

        try selectDrawerDestination("settings", in: app)
        app.buttons["drawer-settings-eh"].firstMatch.tap()
        let density = app.descendants(matching: .any)["settings-picker-detail-card-width"].firstMatch
        let settingsFrom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.82))
        let settingsTo = app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.47))
        for _ in 0..<10 where !density.isHittable {
            settingsFrom.press(forDuration: 0.06, thenDragTo: settingsTo, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(density.isHittable, app.debugDescription)
        density.tap()
        let compact = app.buttons.matching(NSPredicate(format: "label == %@", "短")).firstMatch
        XCTAssertTrue(compact.waitForExistence(timeout: 6), app.debugDescription)
        compact.tap()
        app.settingsBack()
        app.buttons["drawer-settings-back"].tap()
        XCTAssertTrue(h0.waitForExistence(timeout: 7))
        XCTAssertGreaterThan(h1.frame.minX, h0.frame.maxX)
        XCTAssertEqual(h0.frame.minY, h1.frame.minY, accuracy: 3)

        let start = history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
        for _ in 0..<5 where h0.isHittable {
            start.press(forDuration: 0.03, thenDragTo: history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.37)),
                        withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        XCTAssertFalse(h0.isHittable)
        let index = try XCTUnwrap((2..<10).first { n in
            let title = historyTitle(n)
            return title.isHittable && history.frame.insetBy(dx: 0, dy: 12).contains(title.frame)
        })

        try selectDrawerDestination("downloads", in: app)
        let page2 = app.buttons["downloads-page-number-2"].firstMatch
        XCTAssertTrue(page2.waitForExistence(timeout: 14), app.debugDescription)
        page2.tap()
        let downloads = app.topScene.scrollViews["downloads-grid"].firstMatch
        let d1 = downloads.staticTexts["Pagination fixture 51"].firstMatch
        let d2 = downloads.staticTexts["Pagination fixture 52"].firstMatch
        let indicator = app.staticTexts["downloads-page-indicator"].firstMatch
        XCTAssertTrue(d1.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(d2.frame.minX, d1.frame.maxX)
        XCTAssertEqual(indicator.value as? String, "第 2 / 11 页")

        app.buttons["offline-restore-detail-card-width"].firstMatch.tap()
        let reflow = NSPredicate { _, _ in d1.isHittable && d2.exists && abs(d2.frame.minX - d1.frame.minX) < 3 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: reflow, object: nil)], timeout: 6), .completed)
        XCTAssertEqual(indicator.value as? String, "第 2 / 11 页")
        try popDrawerVisit(in: app)

        let retained = historyTitle(index)
        XCTAssertTrue(retained.isHittable, app.debugDescription)
        XCTAssertFalse(h0.isHittable, "The restored density must not reopen History at the beginning.")
        retained.tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 8))
        XCTAssertEqual(cover.frame.width, originalCoverWidth, accuracy: 2)
        #endif
    }

    @MainActor func testWideHistoryUsesDetailSizeAndPutsTheOpenedGalleryFirst() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_HISTORY_WIDE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.startsFromReaderDefaults()

        func title(_ index: Int) -> XCUIElement { app.staticTexts["Wide history fixture \(index)"].firstMatch }
        func launch(_ size: String) {
            app.launchArguments = ["-detail_card_width", size]
            app.launch()
            XCTAssertTrue(title(0).waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertTrue(title(1).isHittable, app.debugDescription)
        }

        launch("0")
        XCTAssertEqual(title(0).frame.minX, title(1).frame.minX, accuracy: 3)
        XCTAssertGreaterThan(title(1).frame.minY, title(0).frame.maxY)
        launch("1")
        XCTAssertGreaterThan(title(1).frame.minX, title(0).frame.maxX)
        XCTAssertEqual(title(1).frame.minY, title(0).frame.minY, accuracy: 3)
        XCTAssertTrue(app.staticTexts["Neutral Uploader 0"].firstMatch.isHittable)

        let firstCard = title(0).frame
        title(1).tap()
        let detailBack = app.sceneBackButton
        XCTAssertTrue(detailBack.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.topScene.buttons["gallery-detail-copy-title"].firstMatch.label.contains("fixture 1"))
        app.popScene()
        // Detail records history when it loads, and Android requeries History when the scene
        // comes back (HistoryScene.onCreateView3), so the opened gallery is now the first card.
        XCTAssertTrue(title(1).isHittable)
        XCTAssertEqual(title(1).frame.minX, firstCard.minX, accuracy: 3)
        XCTAssertEqual(title(1).frame.minY, firstCard.minY, accuracy: 3)

        // HistoryScene has no resume button: the reader opens from the detail's 阅读. The reader
        // records no history of its own, so the opened gallery stays first.
        app.tapToPushScene(title(1))
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8), app.debugDescription)
        read.tap()
        XCTAssertTrue(app.waitForReader(), app.debugDescription)
        app.closeReader()
        app.popScene()
        XCTAssertTrue(title(1).waitForExistence(timeout: 8))
        XCTAssertTrue(title(1).isHittable)
        XCTAssertEqual(title(1).frame.minX, firstCard.minX, accuracy: 3)
        XCTAssertEqual(title(1).frame.minY, firstCard.minY, accuracy: 3)

        let card = app.topScene.descendants(matching: .any)["history-card-900010019001"].firstMatch
        XCTAssertTrue(card.exists, app.debugDescription)
        let y = min(0.23, 23 / card.frame.height)
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: y))
        start.press(forDuration: 0.03, thenDragTo: card.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: y)))
        XCTAssertTrue(title(1).waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(title(0).isHittable)
        XCTAssertTrue(title(2).isHittable)

        let grid = app.topScene.scrollViews["history-grid"].firstMatch
        XCTAssertTrue(grid.exists)
        let touch = grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.83))
        for _ in 0..<4 where title(0).isHittable {
            touch.press(forDuration: 0.03,
                        thenDragTo: grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)),
                        withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        XCTAssertFalse(title(0).isHittable, "Vertical scrolling must move past the first history row.")
        let visible = (2..<12).filter { index in
            let item = title(index)
            return item.exists && item.isHittable && grid.frame.insetBy(dx: 0, dy: 16).contains(item.frame)
        }
        // Open the last visible card; the first visible one marks the place.
        guard let keptID = visible.first, let openedID = visible.last, keptID != openedID else {
            XCTFail("Expected two visible later cards after scrolling: \(app.debugDescription)")
            return
        }
        let kept = title(keptID)
        let opened = title(openedID)
        app.tapToPushScene(opened)
        XCTAssertTrue(detailBack.waitForExistence(timeout: 8))
        app.popScene()
        // Back keeps the list where it was, with the opened gallery moved to the front.
        XCTAssertTrue(kept.waitForExistence(timeout: 5))
        XCTAssertTrue(kept.isHittable, app.debugDescription)
        XCTAssertFalse(title(0).isHittable)
        for _ in 0..<6 where !title(0).isHittable { grid.swipeDown(velocity: .fast) }
        XCTAssertTrue(title(0).isHittable)
        let front = opened.frame, next = title(0).frame
        XCTAssertTrue(abs(front.minY - next.minY) < 3 ? front.minX < next.minX : front.minY < next.minY,
                      "The opened gallery is now the newest record.")
    }

    @MainActor func testCompactMenuExitsSearchThenOpensDownloadsAndReturnsToBrowse() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SORT"] = "1"
        // The sort downloads are seeded by the local reader fixture, not left by another test.
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchArguments = ["-launch_page", "0", "-list_mode", "0"]
        app.launch()
        try XCTSkipUnless(app.frame.width < 500, "Requires a compact phone viewport.")

        let menu = app.sceneDrawerButton
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        let first = app.staticTexts["Resume list filler 0"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        let scrollStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.77))
        let scrollEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
        scrollStart.press(forDuration: 0.1, thenDragTo: scrollEnd, withVelocity: .slow, thenHoldForDuration: 0.1)
        let downStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
        let downEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.53))
        downStart.press(forDuration: 0.08, thenDragTo: downEnd, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(menu.isHittable)
        XCTAssertFalse(first.isHittable)
        let anchor = try XCTUnwrap(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Resume list filler "))
            .allElementsBoundByIndex.filter { $0.isHittable && $0.frame.midY < app.frame.maxY * 0.8 }
            .min { abs($0.frame.midY - app.frame.midY) < abs($1.frame.midY - app.frame.midY) })
        let anchorY = anchor.frame.minY

        let editor = app.beginListSearch()
        if (editor.value(forKey: "hasKeyboardFocus") as? Bool) != true { editor.tap() }
        editor.typeText("synthetic draft")
        app.exitListSearch()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        XCTAssertFalse(drawer.exists)
        XCTAssertEqual(menu.label, "打开导航菜单")
        XCTAssertNotEqual(app.topScene.buttons["search-bar-title"].firstMatch.label, "synthetic draft")
        XCTAssertTrue(anchor.isHittable)
        XCTAssertEqual(anchor.frame.minY, anchorY, accuracy: 4)

        menu.tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        try tapCenter(of: app.buttons["android-navigation-scrim"].firstMatch, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertEqual(anchor.frame.minY, anchorY, accuracy: 4)

        try selectDrawerDestination("downloads", in: app)
        XCTAssertTrue(app.topScene.buttons["fab-primary"].firstMatch.waitForExistence(timeout: 8))
        // The sort fixture's downloads carry no label; earlier tests can leave 下载 on another one.
        if !app.sceneTitle.label.hasPrefix("默认(") { app.showDownloadLabel("downloads-label-default") }
        // 下载's primary FAB enters and leaves selection (DownloadsScene.onClickPrimaryFab).
        app.setDownloadSelection(true)
        let zebra = app.downloadsGrid.staticTexts["Sort Fixture Zebra"].firstMatch
        XCTAssertTrue(zebra.waitForExistence(timeout: 5))
        zebra.tap()
        XCTAssertTrue(app.downloadCard(titled: "Sort Fixture Zebra").isSelected)
        XCTAssertTrue(app.topScene.buttons["fab-delete"].firstMatch.isHittable)
        app.setDownloadSelection(false)
        XCTAssertFalse(app.downloadCard(titled: "Sort Fixture Zebra").isSelected)

        let back = app.sceneBackButton
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        app.popScene()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertTrue(anchor.isHittable)
        XCTAssertEqual(anchor.frame.minY, anchorY, accuracy: 4)
        #else
        throw XCTSkip("Requires iOS compact navigation.")
        #endif
    }

    /// Favorites over Home: back, the drawer button, the title and the magnifier share the
    /// SearchBar row. An applied keyword survives the navigation drawer; another 收藏夹 drops
    /// it, and Back leaves choice mode before it pops the scene.
    @MainActor func testCompactFavoritesKeepsAppliedSearchAcrossDrawerAndBack() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_WORKSPACES"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = "empty"
        app.launchArguments = ["-launch_page", "0", "-list_mode", "0"]
        app.launch()
        try XCTSkipUnless(app.frame.width < 500, "Requires compact navigation.")
        let home = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        let homeY = home.frame.minY
        try selectDrawerDestination("favorites", in: app)

        let menu = app.sceneDrawerButton
        let back = app.sceneBackButton
        let title = app.topScene.buttons["search-bar-title"].firstMatch
        let magnifier = app.topScene.buttons["search-bar-action"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 7), app.debugDescription)
        chooseFavoritesSlot(-2, in: app)
        let visit = app.topScene.staticTexts["Workspace local favorite"].firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 7))
        XCTAssertTrue(back.isHittable)
        XCTAssertTrue(menu.isHittable)
        XCTAssertLessThan(back.frame.midX, menu.frame.midX)
        XCTAssertLessThan(menu.frame.midX, title.frame.midX)
        XCTAssertLessThan(title.frame.midX, magnifier.frame.midX)
        XCTAssertEqual(menu.frame.midY, back.frame.midY, accuracy: 3)
        XCTAssertEqual(magnifier.frame.midY, back.frame.midY, accuracy: 3)
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch

        app.searchList("Workspace")
        XCTAssertTrue(waitForFavoritesTitle("本地收藏 - Workspace", in: app), app.debugDescription)
        XCTAssertTrue(visit.isHittable)
        let position = visit.frame.minY

        // Editing the keyword and leaving search keeps the applied one.
        app.searchList(" never-match", submit: false)
        let field = app.topScene.textFields["browse-query-field"].firstMatch
        app.exitListSearch()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertFalse(drawer.exists)
        XCTAssertTrue(waitForFavoritesTitle("本地收藏 - Workspace", in: app), app.debugDescription)
        XCTAssertTrue(visit.isHittable)
        XCTAssertEqual(visit.frame.minY, position, accuracy: 3)
        menu.tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        try tapCenter(of: app.buttons["android-navigation-scrim"].firstMatch, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertEqual(visit.frame.minY, position, accuracy: 3)

        // Another 收藏夹 drops the keyword (FavoritesScene.onItemClick in the drawer).
        chooseFavoritesSlot(0, in: app)
        XCTAssertFalse(drawer.exists)
        let cloud = app.topScene.descendants(matching: .any)["favorites-card-900010010120"].firstMatch
        XCTAssertTrue(cloud.waitForExistence(timeout: 7), app.debugDescription)
        XCTAssertFalse(title.label.contains(" - "), title.label)

        // A long press starts choice mode, which locks the drawer button and the SearchBar.
        cloud.press(forDuration: 0.8)
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: cloud)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed, app.debugDescription)
        XCTAssertFalse(menu.isEnabled)
        XCTAssertFalse(title.isEnabled)
        app.popScene()
        let unselected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == false"), object: cloud)
        XCTAssertEqual(XCTWaiter.wait(for: [unselected], timeout: 5), .completed, "Back leaves choice mode first.")
        XCTAssertTrue(cloud.isHittable)
        XCTAssertTrue(back.isHittable)
        app.popScene()
        XCTAssertTrue(home.waitForExistence(timeout: 6))
        XCTAssertTrue(home.isHittable)
        XCTAssertEqual(home.frame.minY, homeY, accuracy: 3)
        #else
        throw XCTSkip("Requires compact navigation.")
        #endif
    }

    @MainActor func testFavoritesSearchDraftAndAppliedFilterSurviveWidthChanges() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_WORKSPACES"] = "1"
        app.launchEnvironment["EH_FIXTURE_CLOUD"] = "empty"
        app.launchArguments = ["-launch_page", "0", "-list_mode", "0"]
        app.launch()
        try XCTSkipUnless(app.frame.width < 500, "Requires an iPhone viewport.")
        try selectDrawerDestination("favorites", in: app)
        chooseFavoritesSlot(-2, in: app)

        let row = app.topScene.staticTexts["Workspace local favorite"].firstMatch
        let exit = app.topScene.buttons["search-bar-exit"].firstMatch
        let submit = app.topScene.buttons["search-bar-submit"].firstMatch
        let field = app.topScene.textFields["browse-query-field"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.searchList("Workspace")
        XCTAssertTrue(waitForFavoritesTitle("本地收藏 - Workspace", in: app), app.debugDescription)

        app.searchList(" never-match", submit: false)
        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width > 800 }, object: nil)
        wait(for: [wide], timeout: 8)
        let wideEditor = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in exit.isHittable && submit.isHittable }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [wideEditor], timeout: 8), .completed, app.debugDescription)
        XCTAssertEqual(field.value as? String, "Workspace never-match")

        // Leaving search keeps the applied keyword, and the SearchBar keeps the typed draft:
        // FavoritesScene.exitSearchMode only sets STATE_NORMAL and never resets the EditText.
        exit.tap()
        XCTAssertTrue(waitForFavoritesTitle("本地收藏 - Workspace", in: app), app.debugDescription)
        let rowBack = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [rowBack], timeout: 5), .completed, app.debugDescription)
        let reopened = app.beginListSearch()
        XCTAssertEqual(reopened.value as? String, "Workspace never-match")
        if (reopened.value(forKey: "hasKeyboardFocus") as? Bool) != true { reopened.tap() }
        reopened.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: " never-match".count) + " local")
        XCUIDevice.shared.orientation = .portrait
        let narrow = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width < 500 }, object: nil)
        wait(for: [narrow], timeout: 8)
        let narrowEditor = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in submit.isHittable }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [narrowEditor], timeout: 8), .completed, app.debugDescription)
        XCTAssertEqual(field.value as? String, "Workspace local")
        submit.tap()
        XCTAssertTrue(waitForFavoritesTitle("本地收藏 - Workspace local", in: app), app.debugDescription)
        XCTAssertTrue(row.isHittable)
        #else
        throw XCTSkip("Requires iOS window resizing.")
        #endif
    }

    #if os(iOS)
    /// Picks a 收藏夹 in Favorites' right drawer, which opens from the right edge (Android has
    /// no button for it). Picking the one already shown leaves the drawer open; close it then.
    @MainActor private func chooseFavoritesSlot(_ slot: Int, in app: XCUIApplication,
                                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.topScene.buttons["fab-primary"].firstMatch.waitForExistence(timeout: 8),
                      app.debugDescription, file: file, line: line)
        app.openListRightDrawer()
        let target = app.topScene.buttons["favorites-slot-\(slot)"].firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in target.exists && target.isHittable },
                                              object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 6), .completed, app.debugDescription, file: file, line: line)
        let shown = target.isSelected
        target.tap()
        let scrim = app.topScene.buttons["gallery-right-drawer-scrim"].firstMatch
        if shown { scrim.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap() }
        XCTAssertTrue(scrim.waitForNonExistence(timeout: 5), app.debugDescription, file: file, line: line)
    }

    /// Waits for Favorites' SearchBar title: the 收藏夹, then " - " and the applied keyword.
    @MainActor private func waitForFavoritesTitle(_ label: String, in app: XCUIApplication) -> Bool {
        let title = app.topScene.buttons["search-bar-title"].firstMatch
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: title)
        return XCTWaiter.wait(for: [match], timeout: 6) == .completed
    }
    #endif

    @MainActor func testWideGalleryMenuSharesSearchRowAndExitsDraftBeforeOpeningDrawer() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")

        let menus = app.buttons.matching(identifier: "scene-drawer")
        let menu = menus.firstMatch
        // Android's SearchBar card: ☰, the title and + share one row.
        let title = app.topScene.buttons["search-bar-title"].firstMatch
        let advanced = app.topScene.buttons["search-bar-action"].firstMatch
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertTrue(title.isHittable && menu.isHittable && advanced.isHittable)
        XCTAssertEqual(menus.allElementsBoundByIndex.filter { $0.isHittable }.count, 1)
        XCTAssertEqual(menu.frame.midY, title.frame.midY, accuracy: 3)
        XCTAssertEqual(advanced.frame.midY, title.frame.midY, accuracy: 3)
        XCTAssertLessThanOrEqual(menu.frame.maxX, title.frame.minX)

        let search = app.beginListSearch()
        if (search.value(forKey: "hasKeyboardFocus") as? Bool) != true { search.tap() }
        search.typeText("unsaved fixture draft")
        // Like Android's DrawerArrow, the leading slot becomes "exit editing" while typing.
        let exit = app.topScene.buttons["search-bar-exit"].firstMatch
        XCTAssertTrue(exit.waitForExistence(timeout: 3))
        XCTAssertFalse(menu.exists)
        XCTAssertEqual(exit.frame.midY, search.frame.midY, accuracy: 3)
        try tapCenter(of: exit, in: app)
        XCTAssertTrue(advanced.waitForExistence(timeout: 5))
        XCTAssertFalse(drawer.exists)
        XCTAssertNotEqual(title.label, "unsaved fixture draft")
        XCTAssertEqual(menu.label, "打开导航菜单")

        try tapCenter(of: menu, in: app)
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        try tapCenter(of: app.buttons["android-navigation-scrim"].firstMatch, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(title.isHittable)
        XCTAssertEqual(menu.frame.midY, title.frame.midY, accuracy: 3)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    @MainActor func testNavigationDrawerOverlaysPageAndDismissesAfterSelection() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launch()
        try XCTSkipUnless(app.frame.width >= 696, "Requires wide navigation.")

        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        let menu = app.sceneDrawerButton
        let gallery = app.staticTexts["Synthetic Gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        XCTAssertFalse(drawer.exists)
        let anchor = gallery.frame

        menu.tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        let history = app.buttons["adaptive-tab-sidebar-item-history"]
        let downloads = app.buttons["adaptive-tab-sidebar-item-downloads"]
        XCTAssertTrue(history.exists, app.debugDescription)
        XCTAssertTrue(downloads.exists)
        XCTAssertLessThan(history.frame.minY, downloads.frame.minY)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.50)).tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        let uncovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: gallery)
        XCTAssertEqual(XCTWaiter.wait(for: [uncovered], timeout: 5), .completed, app.debugDescription)
        XCTAssertEqual(gallery.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(gallery.frame.minY, anchor.minY, accuracy: 2)

        menu.tap()
        let subscription = app.buttons["adaptive-tab-sidebar-item-subscription"]
        XCTAssertTrue(subscription.waitForExistence(timeout: 5))
        try tapCenter(of: subscription, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        menu.tap()
        XCTAssertTrue(subscription.waitForExistence(timeout: 5))
        XCTAssertTrue(subscription.isSelected)

        try tapCenter(of: subscription, in: app)
        XCTAssertTrue(drawer.exists, "Re-selecting the active destination must leave the drawer open.")
        XCTAssertTrue(subscription.isSelected)

        if history.frame.midY >= app.buttons["android-navigation-theme"].firstMatch.frame.minY {
            drawer.swipeUp()
        }
        try tapCenter(of: history, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["历史"].firstMatch.waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    /// Android closes an open drawer before Back leaves the scene. The drawer opens from a scene
    /// that has the drawer button, here a tag's gallery list over a detail over History (the
    /// launch page): the first Back closes only the drawer, the next ones walk the detail stack.
    @MainActor func testDrawerBackClosesBeforeDetailNavigation() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture(historyTag: true, launchPage: 5)
        try XCTSkipUnless(app.frame.width >= 696, "Requires wide navigation.")

        let item = app.topScene.staticTexts["Synthetic tag history item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(item.isHittable)
        let anchor = item.frame
        openHistoryTagList(in: app)
        let tagList = tagListTitle(in: app)
        let sceneBack = app.sceneBackButton
        XCTAssertTrue(sceneBack.isHittable)

        try tapCenter(of: app.sceneDrawerButton, in: app)
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        // Derive the gesture from the actual rendered drawer.
        let leadingX = drawer.frame.minX - app.frame.minX + 8
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let y = drawer.frame.midY - app.frame.minY
        let start = origin.withOffset(CGVector(dx: leadingX, dy: y))
        let short = origin.withOffset(CGVector(dx: leadingX + 40, dy: y))
        let long = origin.withOffset(CGVector(dx: leadingX + 180, dy: y))
        start.press(forDuration: 0.05, thenDragTo: short, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertTrue(drawer.exists, "An incomplete Back swipe must not close the drawer.")
        start.press(forDuration: 0.05, thenDragTo: long, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5),
                      "Unconsumed drawer edge: panel \(drawer.frame), window \(app.frame), start (\(leadingX), \(y))")
        XCTAssertTrue(tagList.isHittable, "The first Back action must leave the same scene open.")
        XCTAssertTrue(sceneBack.isHittable)

        app.popScene()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].firstMatch.waitForExistence(timeout: 5),
                      app.debugDescription)
        app.popScene()
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        XCTAssertTrue(item.isHittable)
        XCTAssertEqual(item.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(item.frame.minY, anchor.minY, accuracy: 2)
        XCTAssertFalse(app.topScene.buttons["scene-back"].exists)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    /// Android closes an open drawer before Back leaves the scene. On iOS the same Back is the
    /// leading-edge swipe; it must close the drawer and keep the pushed scene underneath.
    @MainActor func testDrawerBackClosesBeforePoppingScene() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture()
        try XCTSkipUnless(app.frame.width >= 696, "Requires wide navigation.")

        let card = app.descendants(matching: .any)["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let anchor = card.frame
        try selectDrawerDestination("favorites", in: app)
        // Favorites' SearchBar title: the fixture opens it on 云端收藏.
        let favorites = app.topScene.buttons.matching(
            NSPredicate(format: "identifier == 'search-bar-title' AND label == %@", "云端收藏")).firstMatch
        let sceneBack = app.sceneBackButton
        XCTAssertTrue(favorites.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(sceneBack.isHittable)

        try tapCenter(of: app.sceneDrawerButton, in: app)
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        // Derive the gesture from the actual rendered drawer.
        let leadingX = drawer.frame.minX - app.frame.minX + 8
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let y = drawer.frame.midY - app.frame.minY
        let start = origin.withOffset(CGVector(dx: leadingX, dy: y))
        let short = origin.withOffset(CGVector(dx: leadingX + 40, dy: y))
        let long = origin.withOffset(CGVector(dx: leadingX + 180, dy: y))
        start.press(forDuration: 0.05, thenDragTo: short, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertTrue(drawer.exists, "An incomplete Back swipe must not close the drawer.")
        start.press(forDuration: 0.05, thenDragTo: long, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5),
                      "Unconsumed drawer edge: panel \(drawer.frame), window \(app.frame), start (\(leadingX), \(y))")
        XCTAssertTrue(favorites.exists, "The first Back must only close the drawer.")
        XCTAssertTrue(sceneBack.isHittable)

        try tapCenter(of: sceneBack, in: app)
        XCTAssertTrue(sceneBack.waitForNonExistence(timeout: 5))
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(card.frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    /// Home, Popular and Top List start with `startSceneFirstly`: the whole back stack closes. The
    /// drawer is opened from the tag's gallery list over a detail (detail has no drawer button).
    @MainActor func testExplicitRootFromDetailDoesNotKeepOldBackStack() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture(historyTag: true, launchPage: 5)
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")

        let item = app.topScene.staticTexts["Synthetic tag history item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8), app.debugDescription)
        openHistoryTagList(in: app)
        let detailRead = app.topScene.buttons["gallery-detail-read"].firstMatch
        try selectDrawerDestination("popular", in: app)
        let popular = app.buttons["gallery-grid-900010000004"].firstMatch
        XCTAssertTrue(popular.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(popular.isHittable)
        XCTAssertFalse(app.sceneBackButton.exists)
        XCTAssertFalse(tagListTitle(in: app).exists)
        XCTAssertFalse(detailRead.exists)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "scene-covered").count, 0,
                       app.debugDescription)
        try selectDrawerDestination("home", in: app)
        let gallery = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        XCTAssertTrue(gallery.isHittable, "Reopening Home must show its list, not the old detail.")
        XCTAssertFalse(app.sceneBackButton.exists)
        XCTAssertFalse(detailRead.exists)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    @MainActor func testExplicitRootClosesTagWorkspaceButHistoryVisitKeepsIt() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_HISTORY_TAG"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")

        // History (the launch page) → detail → the tag's gallery list, which has the drawer button.
        openHistoryTagList(in: app)
        // XCTest lists covered scenes too: ask whether the tag scene is the one on top.
        let workspaceBack = app.topScene.buttons["scene-back"].firstMatch
        let tags = tagListTitle(in: app)
        XCTAssertTrue(workspaceBack.waitForExistence(timeout: 8), app.debugDescription)
        try selectDrawerDestination("downloads", in: app)
        XCTAssertFalse(tags.exists, app.debugDescription)
        try popDrawerVisit(in: app)
        app.waitForSceneToSettle()
        XCTAssertTrue(tags.waitForExistence(timeout: 5), "Returning from an ordinary destination must retain the tag workspace.")
        XCTAssertTrue(app.topScene.staticTexts["Synthetic history tag result"].firstMatch.exists)
        XCTAssertTrue(workspaceBack.isHittable)
        try selectDrawerDestination("toplist", in: app)
        XCTAssertTrue(app.topScene.buttons["top-list-type"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(workspaceBack.exists)
        XCTAssertFalse(tags.exists)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    /// FavoritesScene is singleTask: picked again from a scene above an earlier Favorites, that
    /// Favorites comes back and every scene over it closes. Favorites → (its drawer) History →
    /// detail → the tag's gallery list → (its drawer) Favorites, then Back is Home again.
    @MainActor func testDrawerReusesEarlierFavoritesAndPreservesHomeAnchor() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture(historyTag: true)
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        let card = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.isHittable)
        let anchor = card.frame

        try selectDrawerDestination("favorites", in: app)
        try selectDrawerDestination("history", in: app)
        openHistoryTagList(in: app)
        try selectDrawerDestination("favorites", in: app)
        XCTAssertFalse(tagListTitle(in: app).exists, app.debugDescription)
        try popDrawerVisit(in: app)
        app.waitForSceneToSettle()
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(card.frame.minY, anchor.minY, accuracy: 2)
        XCTAssertFalse(app.topScene.buttons["scene-back"].exists)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    /// MainActivity's launch modes: HistoryScene is singleTop, so picking History from a scene
    /// above an earlier History pushes a new one; DownloadsScene is singleTask, so picking it
    /// again brings back the earlier Downloads and closes what lies over it. The drawer opens
    /// only from scenes with the button: gallery lists, Favorites and a root Toolbar scene.
    @MainActor func testDrawerHistoryPushesAgainWhileDownloadsReusesEarlierVisit() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture(historyTag: true)
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        let card = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))

        try selectDrawerDestination("history", in: app)
        openHistoryTagList(in: app)
        try selectDrawerDestination("history", in: app)
        XCTAssertTrue(app.topScene.buttons["history-clear-all"].waitForExistence(timeout: 5), app.debugDescription)
        try popDrawerVisit(in: app)
        app.waitForSceneToSettle()

        // If History had reused the lower scene, the tag list and detail would be gone.
        XCTAssertTrue(tagListTitle(in: app).waitForExistence(timeout: 5), app.debugDescription)
        app.popScene()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].firstMatch.waitForExistence(timeout: 5),
                      app.debugDescription)
        app.popScene()
        // Back on the first History, pushed over Home: a Toolbar scene with only the back arrow.
        XCTAssertTrue(app.topScene.buttons["history-clear-all"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.sceneDrawerButton.exists)
        try popDrawerVisit(in: app)
        app.waitForSceneToSettle()
        XCTAssertTrue(card.isHittable)
        XCTAssertFalse(app.topScene.buttons["scene-back"].exists)

        // Downloads as the launch page is the root, a Toolbar scene with the drawer button.
        app.terminate()
        let downloads = launchDrawerStackFixture(launchPage: 4)
        // Favorites' SearchBar title; Downloads has a Toolbar instead.
        let favorites = downloads.topScene.buttons["search-bar-title"].firstMatch
        XCTAssertTrue(downloads.sceneDrawerButton.waitForExistence(timeout: 8), downloads.debugDescription)
        XCTAssertFalse(downloads.topScene.buttons["scene-back"].exists)
        try selectDrawerDestination("favorites", in: downloads)
        XCTAssertTrue(favorites.waitForExistence(timeout: 5), downloads.debugDescription)
        XCTAssertTrue(downloads.sceneBackButton.exists)
        try selectDrawerDestination("downloads", in: downloads)
        XCTAssertFalse(favorites.exists, "Reopening the earlier Downloads must close the Favorites over it.")
        XCTAssertFalse(downloads.topScene.buttons["scene-back"].exists, downloads.debugDescription)
        try assertCheckedDrawerDestination("downloads", in: downloads)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    @MainActor func testSettingsThemeChangesDrawerWithoutMovingGallery() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        let card = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let anchor = card.frame
        try selectDrawerDestination("settings", in: app)
        // Android's 主题 list is on the EH page; 黑色 is the drawer's 纯黑.
        app.buttons["drawer-settings-eh"].tap()
        let picker = app.buttons["settings-picker-theme"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5), app.debugDescription)
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.81))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.28))
        for _ in 0..<8 where !picker.isHittable {
            lower.press(forDuration: 0.08, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0)
        }
        picker.tap()
        let black = app.buttons.matching(NSPredicate(format: "label == %@", "黑色")).firstMatch
        XCTAssertTrue(black.waitForExistence(timeout: 5), app.debugDescription)
        black.tap()
        XCTAssertTrue(black.waitForNonExistence(timeout: 5))
        app.settingsBack()
        app.buttons["drawer-settings-back"].tap()
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(card.frame.minY, anchor.minY, accuracy: 2)
        try tapCenter(of: app.sceneDrawerButton, in: app)
        let theme = app.buttons["android-navigation-theme"].firstMatch
        XCTAssertTrue(theme.waitForExistence(timeout: 5))
        XCTAssertEqual(theme.label, "黑色主题")
        #else
        throw XCTSkip("Requires wide iOS navigation")
        #endif
    }

    @MainActor func testSettingsBackKeepsTheOriginalScrolledGallery() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchDrawerStackFixture()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        let card = app.buttons["gallery-grid-900010000152"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.isHittable)
        let anchor = card.frame

        try selectDrawerDestination("settings", in: app)
        for section in ["eh", "reading", "downloads", "privacy", "advanced", "about"] {
            XCTAssertTrue(app.buttons["drawer-settings-\(section)"].exists)
        }
        let reading = app.buttons["drawer-settings-reading"]
        reading.tap()
        let scale = app.descendants(matching: .any)["settings-picker-page-scaling"].firstMatch
        XCTAssertTrue(scale.waitForExistence(timeout: 5), app.debugDescription)
        let back = app.buttons["settings-back"].firstMatch
        XCTAssertTrue(back.exists)
        back.tap()
        XCTAssertTrue(reading.waitForExistence(timeout: 5))
        app.buttons["drawer-settings-back"].tap()
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(card.frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    @MainActor func testSettingsThumbnailSizeChangesGalleryAndPersists() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_PREVIEW_THUMB_SIZE"] = "1"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        let card = app.buttons["gallery-grid-900010000001"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.isHittable)
        // The waterfall cover follows the thumbnail size; the card's button spans the row.
        let cover = card.descendants(matching: .other).firstMatch
        let width = cover.frame.width

        func openThumbnailPicker() throws -> XCUIElement {
            try selectDrawerDestination("settings", in: app)
            app.buttons["drawer-settings-eh"].tap()
            let size = app.descendants(matching: .any)["settings-picker-thumbnail-size"].firstMatch
            // Start inside the form, below the landscape navigation bar
            // and above the Home indicator, instead of using a screen-edge swipe.
            let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.81))
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.28))
            for _ in 0..<9 where !size.isHittable {
                bottom.press(forDuration: 0.08, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0)
            }
            XCTAssertTrue(size.isHittable, app.debugDescription)
            return size
        }
        func optionSelected(_ label: String, by size: XCUIElement) -> Bool {
            (size.value as? String)?.contains(label) == true || size.staticTexts[label].exists
                || size.label.replacingOccurrences(of: "缩略图大小", with: "").contains(label)
        }

        let size = try openThumbnailPicker()
        let target = "小"
        size.tap()
        let option = app.buttons.matching(NSPredicate(format: "label == %@", target)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), app.debugDescription)
        option.tap()
        XCTAssertTrue(optionSelected(target, by: size))
        app.settingsBack()
        app.buttons["drawer-settings-back"].tap()

        let geometryChanged = NSPredicate { _, _ in
            guard card.isHittable else { return false }
            return cover.frame.width < width - 10
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: geometryChanged, object: nil)], timeout: 8), .completed)
        XCTAssertTrue(optionSelected(target, by: try openThumbnailPicker()))
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    @MainActor func testReadingSettingsPreserveCustomFilterAcrossCompactAndWideRoutes() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_READING_FILTER"] = "1"
        app.launch()

        app.openSettingsPage("reading")
        let strength = app.descendants(matching: .any)["settings-reading-filter-strength"].firstMatch

        func revealStrength(at x: CGFloat) {
            let lower = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.81))
            let upper = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.28))
            for _ in 0..<12 where !strength.isHittable {
                lower.press(forDuration: 0.08, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0)
            }
            XCTAssertTrue(strength.isHittable, app.debugDescription)
        }

        func hasValue(_ value: String) -> Bool {
            (strength.value as? String)?.hasSuffix(value) == true
                || strength.label.hasSuffix(value)
                || strength.staticTexts.containing(NSPredicate(format: "label ENDSWITH %@", value)).firstMatch.exists
        }

        revealStrength(at: 0.5)
        XCTAssertTrue(hasValue("自定（50%）"), strength.debugDescription)
        strength.tap()
        let strong = app.buttons.matching(NSPredicate(format: "label == %@", "强")).firstMatch
        XCTAssertTrue(strong.waitForExistence(timeout: 5), app.debugDescription)
        strong.tap()
        XCTAssertTrue(hasValue("强"), strength.debugDescription)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "EH_FIXTURE_READING_FILTER")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        try selectDrawerDestination("settings", in: app)
        let wideReading = app.buttons["drawer-settings-reading"]
        XCTAssertTrue(wideReading.waitForExistence(timeout: 5))
        wideReading.tap()
        revealStrength(at: 0.74)
        XCTAssertTrue(hasValue("强"), strength.debugDescription)
        let filter = app.switches["色彩滤镜 (护眼)"].firstMatch
        XCTAssertTrue(filter.isHittable)
        filter.tap()
        XCTAssertTrue(strength.waitForNonExistence(timeout: 5))
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testSettingsBackupShareCancelsAndExportsCurrentSnapshot() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SETTINGS_BACKUP"] = "1"
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide navigation")
        try selectDrawerDestination("settings", in: app)
        app.buttons["drawer-settings-advanced"].tap()
        let row = app.buttons["settings-backup-share"].firstMatch
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.81))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.28))
        for _ in 0..<14 where !row.isHittable {
            lower.press(forDuration: 0.08, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0)
        }
        XCTAssertTrue(row.isHittable, app.debugDescription)
        let activity = app.otherElements["ActivityListView"].firstMatch
        let file = activity.descendants(matching: .any)["LP.CaptionBar.TopCaption"].firstMatch

        row.tap()
        XCTAssertTrue(activity.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        XCTAssertTrue(file.label.contains("ehviewer_settings"), file.label)
        let close = activity.buttons["header.closeButton"].firstMatch
        if close.exists {
            close.tap()
        } else {
            // Regular-width popovers can be dismissed from outside.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.18)).tap()
        }
        XCTAssertTrue(activity.waitForNonExistence(timeout: 6))
        XCTAssertTrue(row.isHittable)

        row.tap()
        XCTAssertTrue(activity.waitForExistence(timeout: 8))
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        let save = activity.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ OR label == %@ OR label == %@ OR label == %@",
                        "Save to Files", "保存到“文件”", "储存到“文件”", "存储到“文件”")
        ).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 6), app.debugDescription)
        save.tap()
        let saveDocument = app.buttons.matching(NSPredicate(format: "label IN %@", ["Save", "存储", "储存", "保存"])).firstMatch
        XCTAssertTrue(saveDocument.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(saveDocument.isEnabled, app.debugDescription)
        // The picker's folder outlives the run on a reused simulator, and Save does not finish
        // over the file an earlier run left there: save under a name of this run's own.
        let filename = app.textFields["DOCPicker.filenameTextField"].firstMatch
        XCTAssertTrue(filename.waitForExistence(timeout: 3), app.debugDescription)
        filename.tap()
        filename.typeText("_\(Int(Date().timeIntervalSince1970))")
        XCTAssertTrue(saveDocument.isEnabled, app.debugDescription)
        saveDocument.tap()
        XCTAssertTrue(saveDocument.waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(row.isHittable)
        #else
        throw XCTSkip("Requires iOS wide navigation")
        #endif
    }

    #if os(iOS)
    @MainActor private func launchDrawerStackFixture(launch: Bool = true, historyTag: Bool = false,
                                                     launchPage: Int? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DIRECT_COLD"] = "scrolled-reset"
        if historyTag { app.launchEnvironment["EH_FIXTURE_HISTORY_TAG"] = "1" }
        if let launchPage { app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "\(launchPage)" }
        app.launchArguments += ["-list_mode", "2"]
        if launch { app.launch() }
        return app
    }

    /// History → the fixture's tagged gallery → its `route fixture` tag: the gallery list scene
    /// GalleryDetailScene.onTagClick starts, which has the drawer button.
    @MainActor private func openHistoryTagList(in app: XCUIApplication,
                                               file: StaticString = #filePath, line: UInt = #line) {
        let item = app.topScene.staticTexts["Synthetic tag history item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8), app.debugDescription, file: file, line: line)
        app.tapToPushScene(item, file: file, line: line)
        let tag = app.topScene.buttons["route fixture"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 8), app.debugDescription, file: file, line: line)
        app.tapToPushScene(tag, file: file, line: line)
        XCTAssertTrue(tagListTitle(in: app).waitForExistence(timeout: 8), app.debugDescription, file: file, line: line)
        XCTAssertTrue(app.sceneDrawerButton.exists, app.debugDescription, file: file, line: line)
    }

    @MainActor private func tagListTitle(in app: XCUIApplication) -> XCUIElement {
        app.topScene.buttons.matching(
            NSPredicate(format: "identifier == 'search-bar-title' AND label == %@", "artist:route fixture")).firstMatch
    }

    @MainActor private func popDrawerVisit(in app: XCUIApplication) throws {
        try tapCenter(of: app.sceneBackButton, in: app)
    }

    @MainActor private func assertCheckedDrawerDestination(_ destination: String, in app: XCUIApplication) throws {
        try tapCenter(of: app.sceneDrawerButton, in: app)
        let item = app.buttons["adaptive-tab-sidebar-item-\(destination)"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        XCTAssertTrue(item.isSelected)
        try tapCenter(of: app.buttons["android-navigation-scrim"].firstMatch, in: app)
    }

    @MainActor private func selectDrawerDestination(_ destination: String, in app: XCUIApplication) throws {
        // Covered scenes stay in XCTest's hierarchy; the top scene's menu is the live one.
        let menu = app.sceneDrawerButton
        XCTAssertTrue(menu.waitForExistence(timeout: 6), app.debugDescription)
        try tapCenter(of: menu, in: app)
        let drawer = app.descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 5), app.debugDescription)
        let item = app.buttons["adaptive-tab-sidebar-item-\(destination)"].firstMatch
        let footer = app.buttons["android-navigation-theme"].firstMatch
        XCTAssertTrue(footer.exists)
        for _ in 0..<2 where item.exists && item.frame.midY > min(footer.frame.minY, app.frame.maxY) - 8 {
            drawer.swipeUp()
        }
        try tapCenter(of: item, in: app)
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5), app.debugDescription)
        app.waitForSceneToSettle()
    }
    #endif

    #if os(iOS)
    @MainActor private func tapCenter(of element: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        let frame = element.frame
        XCTAssertFalse(frame.isEmpty, "Navigation item has no on-screen geometry")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY))
            .tap()
    }
    #endif
}
