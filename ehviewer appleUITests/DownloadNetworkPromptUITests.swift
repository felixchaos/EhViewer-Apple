import XCTest

final class DownloadNetworkPromptUITests: XCTestCase {
    @MainActor func testHistoryAndDetailsShowInlineConsentWithoutEnqueueingOnBack() {
        continueAfterFailure = false
        let app = launchHistory(metered: true)
        let history = app.staticTexts["Synthetic tag history item"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        openHistoryDownload(in: app, history: history)
        cancelSetup(in: app, metered: true)
        XCTAssertTrue(history.isHittable)

        history.tap()
        let detailDownload = app.buttons["gallery-detail-download"].firstMatch
        XCTAssertTrue(detailDownload.waitForExistence(timeout: 8))
        XCTAssertTrue(detailDownload.isEnabled, "Cancellation must not enqueue the history download.")
        let enqueueLabel = detailDownload.label
        detailDownload.tap()
        cancelSetup(in: app, metered: true)
        XCTAssertTrue(detailDownload.isEnabled)
        XCTAssertEqual(detailDownload.label, enqueueLabel, "Cancellation must leave the same new-download action.")
    }

    @MainActor func testHistoryAndDetailShareGroupPlacementAndRememberedChoice() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchHistory(metered: false, groupChoice: true)
        let history = app.staticTexts["Group fixture detail entry"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        openHistoryDownload(in: app, history: history)
        let group = app.buttons["Fixture Download Group"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 6))
        group.tap()
        XCTAssertTrue(group.isSelected)
        cancelSetup(in: app, metered: false)

        history.tap()
        let detail = app.buttons["gallery-detail-download"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 6))
        detail.tap()
        XCTAssertTrue(group.waitForExistence(timeout: 6))
        XCTAssertFalse(group.isSelected, "Cancel must not remember the group or enqueue the gallery.")
        let oneTimeQuality = app.buttons["download-quality-780"].firstMatch
        XCTAssertTrue(oneTimeQuality.isHittable)
        oneTimeQuality.tap()
        XCTAssertTrue(oneTimeQuality.isSelected)
        group.tap()
        let remember = app.switches["记住下载分类"].firstMatch
        if !remember.isHittable { app.swipeUp() }
        XCTAssertTrue(remember.isHittable)
        remember.tap()
        let submit = app.buttons["download-setup-submit"]
        submit.tap()
        XCTAssertTrue(submit.waitForNonExistence(timeout: 6))
        let back = app.buttons["gallery-detail-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 6))
        back.tap()

        let other = app.staticTexts["Group fixture history entry"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 6))
        openHistoryDownload(in: app, history: other)
        XCTAssertTrue(submit.waitForExistence(timeout: 6))
        XCTAssertFalse(group.exists)
        XCTAssertTrue(app.buttons["download-quality-a"].firstMatch.isSelected,
                      "Submitting with a one-time resolution must not change the next download's default.")
        submit.tap()
        XCTAssertTrue(submit.waitForNonExistence(timeout: 6))

        app.buttons["下载"].firstMatch.tap()
        let actions = app.buttons["downloads-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 8))
        app.buttons["downloads-label-open"].firstMatch.tap()
        let groupFilter = app.buttons["downloads-label-custom-Fixture Download Group"].firstMatch
        XCTAssertTrue(groupFilter.waitForExistence(timeout: 6))
        XCTAssertTrue(groupFilter.label.hasSuffix("2"), "Both new downloads must be in the same named group.")
        app.buttons["downloads-label-close"].firstMatch.tap()
        let list = app.staticTexts["Group fixture detail entry"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        XCTAssertTrue(other.waitForExistence(timeout: 8))
    }

    @MainActor func testSettingsDefaultAndOneTimeSelectionAreIndependent() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchHistory(metered: false)
        let profile = app.buttons["我的"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        profile.tap()
        let download = app.buttons["下载"].firstMatch
        XCTAssertTrue(download.waitForExistence(timeout: 6))
        // The row also shares its name with the floating tab. Require the
        // settings destination rather than converting an AX tap into evidence.
        let rows = app.buttons.matching(NSPredicate(format: "label == %@", "下载")).allElementsBoundByIndex
        guard let settingsRow = rows.first(where: { $0.isHittable && $0.frame.midY < app.frame.maxY * 0.83 }) else {
            XCTFail("未找到下载设置入口")
            return
        }
        settingsRow.tap()
        let defaultEntry = app.buttons["download-default-quality-entry"].firstMatch
        XCTAssertTrue(defaultEntry.waitForExistence(timeout: 6))
        defaultEntry.tap()
        let defaultQuality = app.buttons["download-quality-1600"]
        XCTAssertTrue(defaultQuality.waitForExistence(timeout: 6))
        defaultQuality.tap()
        XCTAssertTrue(defaultQuality.isSelected)
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(defaultEntry.exists)
        app.navigationBars.firstMatch.buttons.firstMatch.tap()

        let historyTab = app.buttons["历史"].firstMatch
        XCTAssertTrue(historyTab.waitForExistence(timeout: 6))
        historyTab.tap()
        let history = app.staticTexts["Synthetic tag history item"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        openHistoryDownload(in: app, history: history)
        XCTAssertTrue(defaultQuality.waitForExistence(timeout: 6))
        XCTAssertTrue(defaultQuality.isSelected)
        let once = app.buttons["download-quality-780"]
        once.tap()
        XCTAssertTrue(once.isSelected)
        XCTAssertFalse(defaultQuality.isSelected)
        cancelSetup(in: app, metered: false)
        history.tap()
        let detailDownload = app.buttons["gallery-detail-download"].firstMatch
        XCTAssertTrue(detailDownload.waitForExistence(timeout: 8))
        let enqueueLabel = detailDownload.label
        detailDownload.tap()
        XCTAssertTrue(defaultQuality.waitForExistence(timeout: 6))
        XCTAssertTrue(defaultQuality.isSelected, "A one-time selection must not overwrite the saved default.")
        XCTAssertFalse(app.alerts.firstMatch.exists)

        once.tap()
        XCTAssertTrue(once.isSelected)
        XCUIDevice.shared.orientation = .landscapeLeft
        let back = app.buttons["download-setup-back"].firstMatch
        let wide = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in app.frame.width > 800 && back.isHittable }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [wide], timeout: 8), .completed)
        XCTAssertTrue(once.isSelected, "The same full-page editor must keep the pending choice across rotation.")
        XCTAssertTrue(app.buttons["download-setup-submit"].isHittable)
        cancelSetup(in: app, metered: false)
        XCUIDevice.shared.orientation = .portrait
        let narrow = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in app.frame.width < 500 && detailDownload.isHittable }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [narrow], timeout: 8), .completed)
        XCTAssertEqual(detailDownload.label, enqueueLabel)
        detailDownload.tap()
        XCTAssertTrue(defaultQuality.waitForExistence(timeout: 6))
        XCTAssertTrue(defaultQuality.isSelected)
        cancelSetup(in: app, metered: false)
    }

    @MainActor func testRetainedFilesBlockNewQualityAndCanBeRestoredFromSettings() {
        continueAfterFailure = false
        let app = launchHistory(metered: false, retainedFiles: true)
        let history = app.staticTexts["Retained quality fixture"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        app.buttons["history-search-toggle"].firstMatch.tap()
        let search = app.textFields["history-search-field"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("Retained quality fixture")
        search.typeText("\n")
        let badge = app.collectionViews["history-compact-list"].images["gallery-row-download-registration"].firstMatch
        XCTAssertFalse(badge.exists, "Retained files alone are not a registered download.")
        openHistoryDownload(in: app, history: history)
        let choice = app.buttons["download-quality-original"]
        XCTAssertTrue(choice.waitForExistence(timeout: 6))
        choice.tap()
        XCTAssertTrue(choice.isSelected)
        app.buttons["download-setup-submit"].tap()
        let conflict = app.descendants(matching: .any)["download-setup-retained-conflict"].firstMatch
        XCTAssertTrue(conflict.waitForExistence(timeout: 6))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["download-setup-back"].tap()

        app.buttons["我的"].firstMatch.tap()
        let rows = app.buttons.matching(NSPredicate(format: "label == %@", "下载")).allElementsBoundByIndex
        guard let settingsRow = rows.first(where: { $0.isHittable && $0.frame.midY < app.frame.maxY * 0.83 }) else {
            XCTFail("未找到下载设置入口")
            return
        }
        settingsRow.tap()
        let entry = app.buttons["download-default-quality-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 6))
        let restore = app.buttons["恢复下载项目"]
        for _ in 0..<4 where !restore.isHittable { app.swipeUp() }
        XCTAssertTrue(restore.isHittable)
        restore.tap()
        let result = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "成功恢复")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        let downloadTabs = app.buttons.matching(NSPredicate(format: "label == %@", "下载")).allElementsBoundByIndex
        guard let tab = downloadTabs.last(where: { $0.isHittable && $0.frame.midY > app.frame.maxY * 0.83 }) else {
            XCTFail("未找到下载底栏")
            return
        }
        tab.tap()
        XCTAssertTrue(app.staticTexts["Retained quality fixture"].firstMatch.waitForExistence(timeout: 8))
        let historyTab = app.buttons["历史"].firstMatch
        XCTAssertTrue(historyTab.isHittable)
        historyTab.tap()
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        XCTAssertTrue(badge.waitForExistence(timeout: 5),
                      "Restoring registration must update the already mounted History row.")
    }

    @MainActor func testMaintenanceOnlyRemovesPreviewedFoldersAndRestoresLaterDownload() throws {
        XCUIDevice.shared.orientation = .portrait
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        let id = UUID().uuidString
        let suffix = String(id.prefix(8))
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_MAINTENANCE"] = id
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "3"
        app.launch()
        let profile = app.buttons["我的"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        profile.tap()
        let entry = app.buttons["settings-downloads-entry"].firstMatch
        for _ in 0..<5 where !entry.isHittable { app.swipeUp() }
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        let clean = app.buttons["清除下载冗余数据"].firstMatch
        for _ in 0..<6 where !clean.isHittable { app.swipeUp() }
        XCTAssertTrue(clean.isHittable)
        clean.tap()
        let header = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "发现 1 个")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 7), app.debugDescription)
        let cancel = app.buttons["取消"].firstMatch
        if cancel.isHittable { cancel.tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.20)).tap() }
        XCTAssertTrue(header.waitForNonExistence(timeout: 5))
        clean.tap()
        XCTAssertTrue(header.waitForExistence(timeout: 5), "Cancel must keep the original directory.")
        let delete = app.buttons["删除"].firstMatch
        XCTAssertTrue(delete.isHittable)
        delete.tap()

        let restore = app.buttons["恢复下载项目"].firstMatch
        let removed = app.staticTexts["已清除 1 个冗余目录"].firstMatch
        XCTAssertTrue(removed.waitForExistence(timeout: 5), app.debugDescription)
        for _ in 0..<5 where !restore.isHittable { app.swipeDown() }
        XCTAssertTrue(restore.isHittable)
        restore.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "成功恢复 1 个"))
            .firstMatch.waitForExistence(timeout: 6))

        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        let tabs = app.buttons.matching(NSPredicate(format: "label == %@", "下载")).allElementsBoundByIndex
        let downloadTab = try XCTUnwrap(tabs.last(where: { $0.isHittable && $0.frame.midY > app.frame.maxY * 0.83 }))
        downloadTab.tap()
        // The restoration does not change the user's last group filter.
        // Select All so prior workflows cannot conceal this restored row.
        let groups = app.buttons["downloads-label-open"].firstMatch
        XCTAssertTrue(groups.waitForExistence(timeout: 6), app.debugDescription)
        groups.tap()
        let allGroups = app.buttons["downloads-label-all"].firstMatch
        let closeGroups = app.buttons["downloads-label-close"].firstMatch
        XCTAssertTrue(allGroups.waitForExistence(timeout: 5))
        if allGroups.isSelected { closeGroups.tap() } else { allGroups.tap() }
        XCTAssertTrue(closeGroups.waitForNonExistence(timeout: 6))
        let restored = app.staticTexts["Later maintenance fixture \(suffix)"].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Earlier maintenance fixture \(suffix)"].firstMatch.exists)
        restored.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        // The fixture has no network route for the restored gallery. A blue
        // pixel away from the controls proves its preserved file is rendered.
        let drewLocalImage = NSPredicate { _, _ in
            guard let image = UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage,
                  let pixel = image.cropping(to: CGRect(x: Int(Double(image.width) * 0.66),
                                                       y: Int(Double(image.height) * 0.43),
                                                       width: 1, height: 1)) else { return false }
            var rgba = [UInt8](repeating: 0, count: 4)
            return rgba.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                              bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                      let rgb = bytes.bindMemory(to: UInt8.self).baseAddress else { return false }
                context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return rgb[2] > 175 && Int(rgb[2]) > Int(rgb[0]) + 100 && Int(rgb[2]) > Int(rgb[1]) + 55
            }
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: drewLocalImage, object: nil)],
                                      timeout: 8), .completed, "The later download must render offline.")
    }

    @MainActor private func launchHistory(metered: Bool, retainedFiles: Bool = false, groupChoice: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_NETWORK_CONFIRMATION"] = metered ? "1" : "0"
        app.launchEnvironment["EH_FIXTURE_HISTORY_TAG"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_NETWORK_TEST"] = "1"
        if groupChoice {
            app.launchEnvironment["EH_FIXTURE_DOWNLOAD_ENTRY_GROUP"] = "1"
            app.launchEnvironment["EH_FIXTURE_DOWNLOAD_ENTRY_HISTORY"] = "1"
        }
        if retainedFiles { app.launchEnvironment["EH_FIXTURE_RETAINED_DOWNLOAD"] = "1" }
        app.launch()
        return app
    }

    @MainActor private func openHistoryDownload(in app: XCUIApplication, history: XCUIElement) {
        history.press(forDuration: 0.8)
        let download = app.buttons.matching(NSPredicate(format: "label == %@", "下载")).allElementsBoundByIndex
        guard let action = download.last(where: \.isHittable) else {
            XCTFail("History download context menu item is missing.")
            return
        }
        action.tap()
    }

    @MainActor private func cancelSetup(in app: XCUIApplication, metered: Bool) {
        let back = app.buttons["download-setup-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 6))
        XCTAssertTrue(back.isHittable)
        XCTAssertFalse(app.alerts["下载网络确认"].exists)
        XCTAssertFalse(app.otherElements["workspace-floating-tabs"].isHittable)
        if metered {
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Download settings with inline network consent"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
        XCTAssertEqual(app.buttons["download-setup-submit"].label, metered ? "继续下载" : "加入下载队列")
        if metered {
            XCTAssertTrue(app.staticTexts["当前使用蜂窝网络或受限网络。"].exists)
        }
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 6))
    }
}
