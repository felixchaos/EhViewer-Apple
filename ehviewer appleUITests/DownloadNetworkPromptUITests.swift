import XCTest

final class DownloadNetworkPromptUITests: XCTestCase {
    /// MainActivity.checkCellularNetwork: with 移动网络警告 on, a launch on a mobile network says
    /// 正在使用移动网络; a download then starts without asking (CommonOperations.startDownload).
    @MainActor func testMeteredLaunchWarnsOnceAndDownloadAsksNothing() {
        continueAfterFailure = false
        let app = launchHistory(metered: true)
        XCTAssertTrue(app.waitForToast("正在使用移动网络"), app.debugDescription)
        let history = app.staticTexts["Synthetic tag history item"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        openHistoryDownload(in: app, history: history)
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2))
        XCTAssertFalse(app.descendants(matching: .any)["download-label-dialog"].firstMatch.exists)
    }

    /// startDownload's 下载 dialog: 默认 and the labels, 记住下载标签 under them. A tap outside
    /// starts nothing and remembers nothing; a remembered label skips the dialog afterwards.
    @MainActor func testLabelDialogCancelsOrRemembersTheChosenLabel() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchHistory(metered: false, groupChoice: true)
        let history = app.staticTexts["Group fixture detail entry"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        openHistoryDownload(in: app, history: history)
        let dialog = app.descendants(matching: .any)["download-label-dialog"].firstMatch
        let group = app.buttons["Fixture Download Group"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(app.buttons["download-label-dialog-item-0"].firstMatch.label, "默认")
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))

        history.tap()
        let detail = app.buttons["gallery-detail-download"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 6))
        detail.tap()
        XCTAssertTrue(group.waitForExistence(timeout: 6), "Cancel must not remember a label or start the download.")
        let remember = app.buttons["download-label-remember"].firstMatch
        XCTAssertFalse(remember.isSelected)
        remember.tap()
        group.tap()
        XCTAssertTrue(app.waitForToast("已添加至下载列表"), app.debugDescription)
        XCTAssertFalse(dialog.exists)
        app.popScene()

        let other = app.staticTexts["Group fixture history entry"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 6))
        openHistoryDownload(in: app, history: other)
        XCTAssertTrue(app.waitForToast("已添加至下载列表"), app.debugDescription)
        XCTAssertFalse(dialog.exists, "The remembered label starts the download at once.")

        // The chosen group is a 下载标签 of 下载, listed in its drawer.
        app.openDrawerDestination("downloads")
        app.showDownloadLabel("downloads-label-Fixture Download Group", count: 2)
        let grid = app.downloadsGrid
        XCTAssertTrue(grid.staticTexts["Group fixture detail entry"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(grid.staticTexts["Group fixture history entry"].firstMatch.waitForExistence(timeout: 8),
                      "Both new downloads must carry the same label.")
        XCTAssertEqual(app.sceneTitle.label, "Fixture Download Group(2)")
    }

    /// The default quality lives in Settings only; its page has Android's Toolbar.
    @MainActor func testSettingsDefaultQualityPageKeepsTheChoice() {
        continueAfterFailure = false
        let app = launchHistory(metered: false)
        app.openSettingsPage("downloads")
        let defaultEntry = app.buttons["download-default-quality-entry"].firstMatch
        XCTAssertTrue(defaultEntry.waitForExistence(timeout: 6))
        defaultEntry.tap()
        let defaultQuality = app.buttons["download-quality-1600"]
        XCTAssertTrue(defaultQuality.waitForExistence(timeout: 6))
        defaultQuality.tap()
        XCTAssertTrue(defaultQuality.isSelected)
        XCTAssertTrue(app.activityTitle("默认下载清晰度").exists, app.debugDescription)
        app.activityBack()
        XCTAssertTrue(defaultEntry.waitForExistence(timeout: 5))
        defaultEntry.tap()
        XCTAssertTrue(defaultQuality.waitForExistence(timeout: 6))
        XCTAssertTrue(defaultQuality.isSelected, "The saved default is kept.")
    }

    @MainActor func testRetainedFilesBlockNewQualityAndCanBeRestoredFromSettings() {
        continueAfterFailure = false
        let app = launchHistory(metered: false, retainedFiles: true, quality: "original")
        let history = app.topScene.staticTexts["Retained quality fixture"].firstMatch
        // History has no search (Android HistoryScene); earlier tests can leave newer cards above.
        let historyGrid = app.topScene.scrollViews["history-grid"].firstMatch
        XCTAssertTrue(historyGrid.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<12 where !history.exists || !history.isHittable { historyGrid.swipeUp(velocity: .slow) }
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        openHistoryDownload(in: app, history: history)
        // 默认 when the label dialog asks; then the kept files' quality blocks the start.
        let label = app.buttons["download-label-dialog-item-0"].firstMatch
        let retained = app.staticTexts["本地图片已保留。可在下载设置中恢复原任务。"].firstMatch
        let deadline = Date().addingTimeInterval(8)
        var reported = false
        repeat {
            if retained.exists { reported = true; break }
            if label.exists { label.tap() }
        } while Date() < deadline
        XCTAssertTrue(reported, app.debugDescription)
        XCTAssertFalse(app.alerts.firstMatch.exists)

        app.openSettingsPage("downloads")
        let entry = app.buttons["download-default-quality-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 6))
        let restore = app.buttons["settings-restore-downloads"]
        for _ in 0..<8 where !restore.isHittable { app.swipeUp() }
        XCTAssertTrue(restore.isHittable)
        restore.tap()
        let result = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "成功恢复")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        app.settingsBack()
        app.closeSettings()
        app.openDrawerDestination("downloads")
        // The restored download carries no label; the simulator keeps other tests' downloads.
        app.showDownloadLabel("downloads-label-default")
        app.searchDownloads("Retained quality fixture")
        XCTAssertTrue(app.downloadsGrid.staticTexts["Retained quality fixture"].firstMatch.waitForExistence(timeout: 8))
        // Downloads was pushed over History; Back returns to the mounted History page.
        let back = app.sceneBackButton
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        app.popScene()
        XCTAssertTrue(history.waitForExistence(timeout: 8))
    }

    @MainActor func testMaintenanceOnlyRemovesPreviewedFoldersAndRestoresLaterDownload() throws {
        XCUIDevice.shared.orientation = .portrait
        continueAfterFailure = false
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        let id = UUID().uuidString
        let suffix = String(id.prefix(8))
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_MAINTENANCE"] = id
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "3"
        app.launch()
        app.openSettingsPage("downloads")
        let clean = app.buttons["settings-clean-redundancy"].firstMatch
        for _ in 0..<8 where !clean.isHittable { app.swipeUp() }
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

        let restore = app.buttons["settings-restore-downloads"].firstMatch
        let removed = app.staticTexts["完成冗余清理，共清理 1 项"].firstMatch
        XCTAssertTrue(removed.waitForExistence(timeout: 5), app.debugDescription)
        for _ in 0..<5 where !restore.isHittable { app.swipeDown() }
        XCTAssertTrue(restore.isHittable)
        restore.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "成功恢复 1 项"))
            .firstMatch.waitForExistence(timeout: 6))

        app.settingsBack()
        app.closeSettings()
        app.openDrawerDestination("downloads")
        // Restoring does not change the remembered label, and the restored download
        // carries none: show 默认 and search, so other tests' downloads cannot hide it.
        app.showDownloadLabel("downloads-label-default")
        app.searchDownloads("maintenance fixture \(suffix)")
        let restored = app.downloadsGrid.staticTexts["Later maintenance fixture \(suffix)"].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 8))
        XCTAssertFalse(app.downloadsGrid.staticTexts["Earlier maintenance fixture \(suffix)"].firstMatch.exists)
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

    @MainActor private func launchHistory(metered: Bool, retainedFiles: Bool = false, groupChoice: Bool = false,
                                          quality: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_METERED_NETWORK"] = metered ? "1" : "0"
        if let quality { app.launchArguments += ["-default_download_quality", quality] }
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
}
