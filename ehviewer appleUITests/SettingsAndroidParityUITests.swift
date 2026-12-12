import XCTest

/// Settings rows ported from Android: 评论黑名单, 启动页 订阅, proxy 直接连接 / SOCKS,
/// 清空无效的下载项 and 应用崩溃时保存错误日志.
final class SettingsAndroidParityUITests: XCTestCase {
    @MainActor private func launch(_ environment: [String: String] = [:],
                                   arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launchArguments += arguments
        app.launch()
        return app
    }

    @MainActor private func openBlacklist(_ app: XCUIApplication) {
        app.openSettingsPage("eh")
        let row = app.buttons["settings-blacklist"].firstMatch
        app.scrollUntilHittable(row, maxSwipes: 12)
        XCTAssertEqual(row.value as? String, "根据账号名称屏蔽他人评论")
        row.tap()
    }

    /// BlackListActivity: the empty tip, 添加 with an empty name refused (文本为空), a name
    /// added and listed, then 删除 after the confirmation empties the list again.
    @MainActor func testCommentBlacklistAddsAndDeletesUsers() {
        let app = launch()
        openBlacklist(app)
        let empty = app.descendants(matching: .any)["blacklist-empty"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.staticTexts["这里是黑名单"].exists)

        app.buttons["blacklist-add"].firstMatch.tap()
        let confirm = app.buttons["blacklist-add-confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["添加屏蔽用户"].exists)
        confirm.tap()
        XCTAssertTrue(app.staticTexts["文本为空"].waitForExistence(timeout: 4), app.debugDescription)
        let field = app.textFields["blacklist-add-text"].firstMatch
        field.tap()
        field.typeText("Fixture parity user")
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))

        let row = app.descendants(matching: .any)["blacklist-row-Fixture parity user"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(empty.exists)
        app.buttons["blacklist-delete-Fixture parity user"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["取消屏蔽用户“Fixture parity user”？"].waitForExistence(timeout: 5),
                      app.debugDescription)
        app.buttons["blacklist-delete-confirm"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
    }

    /// BlackListActivity draws the standard Toolbar (back arrow, 黑名单 at the start, 添加 and
    /// 提示 as plain icons), never the system navigation bar; its back arrow and the leading-edge
    /// swipe both finish it, and the swipe also leaves the EH page for the headers list.
    @MainActor func testBlacklistUsesTheAndroidToolbarAndGoesBack() {
        let app = launch()
        openBlacklist(app)
        let title = app.activityTitle("黑名单")
        XCTAssertTrue(title.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertFalse(app.navigationBars.firstMatch.exists, "BlackListActivity's Toolbar, not a system bar.")
        let back = app.activityBackButton
        let add = app.toolbarActivity.buttons["blacklist-add"].firstMatch
        let tip = app.toolbarActivity.buttons["blacklist-tip"].firstMatch
        XCTAssertTrue(back.exists && add.exists && tip.exists, app.debugDescription)
        // contentInsetStartWithNavigation: the title follows the 56 pt arrow, left-aligned.
        XCTAssertLessThanOrEqual(back.frame.maxX, title.frame.minX)
        XCTAssertLessThan(title.frame.midX, app.frame.midX, "The Toolbar title is not centred.")
        XCTAssertLessThan(add.frame.maxX, tip.frame.minX + 1, "添加 then 提示, in menu order.")
        XCTAssertEqual(add.frame.midY, title.frame.midY, accuracy: 2)

        let row = app.buttons["settings-blacklist"].firstMatch
        app.activityBack()
        XCTAssertTrue(app.toolbarActivity.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(row.waitForExistence(timeout: 5))

        func swipeFromLeadingEdge() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.55))
                .press(forDuration: 0.05,
                       thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.55)),
                       withVelocity: .default, thenHoldForDuration: 0)
        }
        row.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 6), app.debugDescription)
        swipeFromLeadingEdge()
        XCTAssertTrue(app.toolbarActivity.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        swipeFromLeadingEdge()
        XCTAssertTrue(app.buttons["drawer-settings-eh"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["settings-back"].firstMatch.waitForNonExistence(timeout: 5))
    }

    /// GalleryCommentsScene 加入黑名单: the comment goes at once and its author is listed in
    /// 评论黑名单 with the comment as the reason.
    @MainActor func testCommentBlacklistActionHidesCommentAndListsTheAuthor() {
        let app = launch(["EH_FIXTURE_COMMENTS": "refresh", "EH_FIXTURE_DRAWER_ACCOUNTS": "1",
                          "EH_FIXTURE_COMMENT_AUTH": "signed-in"],
                         arguments: ["-show_gallery_comment", "YES", "-list_mode", "0"])
        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        app.tapToPushScene(gallery)
        let detail = app.buttons["gallery-detail-comments"].firstMatch
        for _ in 0..<4 where !detail.isHittable { app.swipeUp(velocity: .slow) }
        detail.tap()
        let load = app.buttons["gallery-comments-load-all"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 6))
        load.tap()
        let second = app.buttons["gallery-comment-row-602"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        second.tap()
        let action = app.buttons["加入黑名单"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5), app.debugDescription)
        action.tap()
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["gallery-comment-row-601"].firstMatch.exists)

        app.popToRootScene()
        openBlacklist(app)
        XCTAssertTrue(app.descendants(matching: .any)["blacklist-row-Fixture next author"].firstMatch
            .waitForExistence(timeout: 6), app.debugDescription)
    }

    /// 启动页 订阅 opens the watched list.
    @MainActor func testLaunchPageSubscriptionOpensTheWatchedList() {
        let app = launch(["EH_FIXTURE_LAUNCH_PAGE": "6"])
        XCTAssertTrue(app.staticTexts["Synthetic subscription launch"].firstMatch.waitForExistence(timeout: 8),
                      app.debugDescription)
        app.openSettingsPage("eh")
        let row = app.descendants(matching: .any)["settings-picker-launch-page"].firstMatch
        app.scrollUntilHittable(row, maxSwipes: 12)
        XCTAssertTrue(row.label.contains("订阅") || (row.value as? String) == "订阅", row.label)
        // Back to 主页 for the other scenarios on this simulator.
        app.chooseSetting("launch-page", "主页")
    }

    /// 直接连接 and SOCKS: SOCKS takes and keeps an endpoint, 直接连接 needs none.
    @MainActor func testProxyDirectAndSocksPersist() {
        let app = launch()
        app.openSettingsPage("advanced")
        let row = app.buttons["settings-proxy"].firstMatch
        let host = app.textFields["settings-proxy-host"].firstMatch
        let port = app.textFields["settings-proxy-port"].firstMatch
        let ok = app.buttons["settings-proxy-ok"].firstMatch
        func choose(_ type: String) {
            let menu = app.buttons["settings-proxy-type"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 5), app.debugDescription)
            guard (menu.value as? String) != type else { return }
            menu.tap()
            let option = app.buttons[type].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 4), app.debugDescription)
            option.tap()
            XCTAssertEqual(menu.value as? String, type)
        }
        func replace(_ field: XCUIElement, with text: String) {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
            if let value = field.value as? String, !value.isEmpty, value != field.placeholderValue {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
            }
            field.typeText(text)
        }

        app.scrollUntilHittable(row)
        row.tap()
        choose("SOCKS")
        replace(host, with: "socks-test.invalid")
        replace(port, with: "1080")
        ok.tap()
        XCTAssertTrue(app.waitForToast("代理设置已应用。"))
        XCTAssertEqual(row.value as? String, "SOCKS socks-test.invalid:1080")

        app.terminate()
        app.launch()
        app.openSettingsPage("advanced")
        app.scrollUntilHittable(row)
        XCTAssertEqual(row.value as? String, "SOCKS socks-test.invalid:1080")

        row.tap()
        choose("直接连接")
        XCTAssertFalse(host.isEnabled)
        ok.tap()
        XCTAssertTrue(app.waitForToast("代理设置已应用。"))
        XCTAssertEqual(row.value as? String, "直接连接")

        row.tap()
        choose("系统代理")
        ok.tap()
        XCTAssertTrue(app.waitForToast("代理设置已应用。"))
        XCTAssertEqual(row.value as? String, "系统代理")
    }

    /// 清空无效的下载项: after the confirmation the incomplete download and the empty folder
    /// are cleaned, and a second run finds nothing.
    @MainActor func testCleanInvalidDownloadsReportsWhatItCleaned() {
        let app = launch(["EH_FIXTURE_INVALID_DOWNLOAD": UUID().uuidString])
        app.openSettingsPage("downloads")
        let row = app.buttons["settings-clean-invalid-downloads"].firstMatch
        app.scrollUntilHittable(row, maxSwipes: 12)
        row.tap()
        XCTAssertTrue(app.staticTexts["确定清空无效的下载项？"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["确定清空无效的下载项？"].waitForNonExistence(timeout: 5))

        row.tap()
        app.buttons["settings-clean-invalid-ok"].firstMatch.tap()
        // The fixture's two items; other tests' leftovers on this simulator may add more.
        let cleaned = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "完成清理 ")).firstMatch
        XCTAssertTrue(cleaned.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(cleaned.waitForNonExistence(timeout: 8))

        row.tap()
        app.buttons["settings-clean-invalid-ok"].firstMatch.tap()
        XCTAssertTrue(app.waitForToast("没有需要清空的下载项", timeout: 8), app.debugDescription)
    }

    /// 应用崩溃时保存错误日志 is stored: it reads back after leaving the page.
    @MainActor func testSaveCrashLogSwitchPersists() {
        let app = launch()
        app.openSettingsPage("advanced")
        let toggle = app.switches["settings-save-crash-log"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(toggle.label, "应用崩溃时保存错误日志")
        let original = toggle.value as? String
        toggle.tap()
        let changed = toggle.value as? String
        XCTAssertNotEqual(original, changed)
        app.settingsBack()
        app.buttons["drawer-settings-advanced"].firstMatch.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, changed)
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, original)
    }
}
