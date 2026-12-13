import XCTest

final class SettingsControlsRegressionUITests: XCTestCase {
    /// Android's 屏幕方向 belongs to the reader activity (reader.md B.6, G row 1): a restored
    /// or picked value turns the reader, while the rest of the app follows the device.
    @MainActor func testRestoredAndPickedScreenRotationApplyOnlyInTheReader() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch(localReader: true, rotationFixture: true)
        func waitForLandscape(_ landscape: Bool) {
            let geometry = NSPredicate { _, _ in
                (app.frame.width > app.frame.height) == landscape
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: geometry, object: nil)],
                                         timeout: 8), .completed, app.debugDescription)
        }
        func openRotationPicker() -> XCUIElement {
            open("reading", in: app)
            let rotation = picker("screen-rotation", in: app)
            for _ in 0..<6 where !rotation.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(rotation.isHittable, app.debugDescription)
            return rotation
        }
        waitForLandscape(false)
        let restore = app.buttons["fixture-restore-rotation"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()

        var rotation = openRotationPicker()
        XCTAssertTrue(reads(rotation, as: "横屏"))
        XCTAssertLessThan(app.frame.width, app.frame.height, "Outside the reader the app follows the device.")
        back(in: app)
        app.closeSettings()
        readDirectly(app)
        waitForLandscape(true)
        app.closeReader()
        waitForLandscape(false)

        app.openDrawerDestination("settings")
        rotation = openRotationPicker()
        rotation.tap()
        choose("竖屏", in: app)
        XCTAssertTrue(reads(rotation, as: "竖屏"))
        back(in: app)
        app.closeSettings()
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLandscape(true)
        readDirectly(app)
        waitForLandscape(false)
        app.closeReader()
        waitForLandscape(true)

        // Leave the shared simulator's preference neutral for other tests.
        app.openDrawerDestination("settings")
        rotation = openRotationPicker()
        rotation.tap()
        choose("系统默认", in: app)
        XCTAssertTrue(reads(rotation, as: "系统默认"))
    }

    @MainActor func testAppearancePickerChangesAndPersistsAfterReopening() {
        let app = launch()
        // Android's 主题 list is on the EH page.
        open("eh", in: app)
        let theme = picker("theme", in: app)
        app.scrollUntilHittable(theme)
        let original = (theme.value as? String) ?? theme.label
        let option = original.contains("暗色") ? "亮色" : "暗色"
        theme.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.5)).tap()
        choose(option, in: app)
        XCTAssertTrue(reads(theme, as: option))
        back(in: app)
        open("eh", in: app)
        app.scrollUntilHittable(theme)
        XCTAssertTrue(reads(theme, as: option))
    }

    @MainActor func testReadingPickerPersistsAfterReopening() {
        let app = launch()
        open("reading", in: app)
        let scale = picker("page-scaling", in: app)
        XCTAssertTrue(scale.waitForExistence(timeout: 5))
        let original = (scale.value as? String) ?? scale.label
        let option = original.contains("匹配宽度") ? "匹配长度" : "匹配宽度"
        scale.tap()
        choose(option, in: app)
        XCTAssertTrue(reads(scale, as: option))
        back(in: app)
        open("reading", in: app)
        XCTAssertTrue(reads(scale, as: option))
        // Back to Android's default for the other tests on this simulator.
        scale.tap()
        choose("匹配屏幕", in: app)
        XCTAssertTrue(reads(scale, as: "匹配屏幕"))
    }

    @MainActor func testAutomaticPageIntervalSliderPersistsInReadingSettings() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch()
        let slider = app.sliders["settings-auto-page-interval"]
        // Android's seek bar shows no value; the slider reports it.
        var value: String { slider.value as? String ?? "" }
        func reveal() {
            open("reading", in: app)
            for _ in 0..<7 where !slider.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(slider.isHittable, app.debugDescription)
        }
        reveal()
        slider.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(value.contains("15 秒"), value)
        back(in: app)
        reveal()
        XCTAssertTrue(value.contains("15 秒"), value)
        // Android's SeekBar starts at 0 (auto-turn then never turns).
        slider.adjust(toNormalizedSliderPosition: 0)
        XCTAssertTrue(value.hasPrefix("0 秒"), value)
        slider.adjust(toNormalizedSliderPosition: 2.0 / 15.0)
    }

    @MainActor func testDownloadTimeoutChoicesPersistAndCanDisableTheAppLimit() {
        let app = launch()
        let entry = app.buttons["drawer-settings-downloads"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let timeout = picker("download-timeout", in: app)
        for _ in 0..<4 where !timeout.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(timeout.isHittable)
        timeout.tap()
        choose("200", in: app)
        XCTAssertTrue(reads(timeout, as: "200 秒"))
        back(in: app)
        entry.tap()
        XCTAssertTrue(reads(timeout, as: "200 秒"))
        timeout.tap()
        choose("无上限", in: app)
        XCTAssertTrue(reads(timeout, as: "无上限"))
        back(in: app)
        entry.tap()
        XCTAssertTrue(reads(timeout, as: "无上限"))
    }

    @MainActor func testMountedDownloadSettingsReflectValidatedRestoreAndRemainEditable() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch(lowMemoryPreload: true, downloadRestoreFixture: true)
        let entry = app.buttons["drawer-settings-downloads"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()

        let pages = picker("preload-pages", in: app)
        let timeout = picker("download-timeout", in: app)
        for _ in 0..<4 where !timeout.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(timeout.isHittable)
        timeout.tap()
        choose("200", in: app)
        XCTAssertTrue(reads(timeout, as: "200 秒"))

        // The fixture button sits below the page's last row.
        let restore = app.buttons["fixture-restore-download-settings"].firstMatch
        app.scrollUntilHittable(restore)
        restore.tap()
        let restored = NSPredicate { _, _ in self.reads(timeout, as: "30 秒") }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: restored, object: nil)],
                                     timeout: 5), .completed, "The mounted timeout must change without reopening")
        XCTAssertTrue(reads(pages, as: "向后预载 3 张图片"))

        for _ in 0..<6 where !timeout.isHittable { app.swipeDown(velocity: .slow) }
        timeout.tap()
        choose("100", in: app)
        XCTAssertTrue(reads(timeout, as: "100 秒"))
        back(in: app)
        entry.tap()
        XCTAssertTrue(reads(picker("download-timeout", in: app), as: "100 秒"))
        XCTAssertTrue(reads(picker("preload-pages", in: app), as: "向后预载 3 张图片"))
    }

    @MainActor func testDownloadsPaginationSettingPersistsAfterReopening() {
        let app = launch()
        let entry = app.buttons["drawer-settings-downloads"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let setting = app.switches["settings-download-pagination"].firstMatch
        for _ in 0..<4 where !setting.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(setting.isHittable)
        let original = setting.value as? String
        setting.tap()
        let changed = setting.value as? String
        XCTAssertNotEqual(original, changed)
        back(in: app)
        entry.tap()
        for _ in 0..<4 where !setting.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertEqual(setting.value as? String, changed)
        XCTAssertTrue(setting.isHittable)
        setting.tap()
        XCTAssertEqual(setting.value as? String, original)
    }

    @MainActor func testBatchDownloadOrderPersistsAfterReopening() {
        let app = launch()
        let entry = app.buttons["drawer-settings-downloads"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let order = app.switches["settings-download-order"].firstMatch
        for _ in 0..<4 where !order.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(order.isHittable, app.debugDescription)
        let original = order.value as? String
        XCTAssertNotNil(original)
        order.tap()
        let changed = order.value as? String
        XCTAssertNotEqual(original, changed)
        back(in: app)
        entry.tap()
        for _ in 0..<4 where !order.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(order.isHittable)
        XCTAssertEqual(order.value as? String, changed)
        order.tap()
        XCTAssertEqual(order.value as? String, original)
    }

    @MainActor func testPreloadChangesEffectiveLimitAndPersistsOnLowMemoryDevice() {
        let app = launch(lowMemoryPreload: true)
        let entry = app.buttons["drawer-settings-downloads"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let pages = picker("preload-pages", in: app)
        app.scrollUntilHittable(pages)
        pages.tap()
        // The device limit (4) caps the choices.
        XCTAssertFalse(app.buttons["7"].exists)
        choose("3", in: app)
        XCTAssertEqual(pages.value as? String, "向后预载 3 张图片")

        pages.tap()
        choose("4", in: app)
        XCTAssertEqual(pages.value as? String, "向后预载 4 张图片")
        back(in: app)
        entry.tap()
        XCTAssertEqual(pages.value as? String, "向后预载 4 张图片")
    }

    @MainActor func testPrivacySwitchChangesImmediatelyAndPersistsAfterReopening() {
        let app = launch()
        open("privacy", in: app)
        let privacy = app.switches["切到后台时隐藏内容"].firstMatch
        XCTAssertTrue(privacy.waitForExistence(timeout: 5))
        let before = privacy.value as? String
        privacy.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.5)).tap()
        let after = privacy.value as? String
        XCTAssertNotEqual(before, after)
        back(in: app)
        open("privacy", in: app)
        XCTAssertEqual(privacy.value as? String, after)
        privacy.tap()
        XCTAssertEqual(privacy.value as? String, before)
    }

    /// Settings and the reader's 菜单 share 页面缩放 and 开页位置, and the page is laid out by them.
    @MainActor func testReadingScaleAndCenterMatchActualReaderAfterOpening() {
        let app = launch(localReader: true)
        open("reading", in: app)
        let scale = picker("page-scaling", in: app)
        scale.tap()
        choose("原始尺寸", in: app)
        XCTAssertTrue(reads(scale, as: "原始尺寸"))
        let position = picker("start-position", in: app)
        position.tap()
        choose("中心", in: app)
        XCTAssertTrue(reads(position, as: "中心"))
        back(in: app)
        // Settings covered the Browse list it was opened from.
        app.closeSettings()
        readDirectly(app)

        // 原始尺寸 shows one image pixel per screen pixel: the 360×540 px fixture page is
        // 120 pt wide, in the middle of the screen.
        let image = app.readerImage(1)
        XCTAssertTrue(image.waitForExistence(timeout: 8), app.debugDescription)
        func waitForWidth(_ condition: @escaping (CGFloat) -> Bool) -> Bool {
            let match = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition(image.frame.width) },
                                                  object: nil)
            return XCTWaiter.wait(for: [match], timeout: 5) == .completed
        }
        XCTAssertTrue(waitForWidth { abs($0 - 120) < 2 }, "\(image.frame)")
        XCTAssertEqual(image.frame.midX, app.frame.midX, accuracy: 3)
        XCTAssertEqual(image.frame.midY, app.frame.midY, accuracy: 3)

        app.openReaderMenu()
        XCTAssertTrue(app.buttons["reader-menu-page-scaling"].firstMatch.label.contains("原始尺寸"))
        XCTAssertTrue(app.buttons["reader-menu-start-position"].firstMatch.label.contains("中心"))
        // Back to Android's defaults, 匹配屏幕 and 右上角, for the other tests on this simulator.
        app.pickReaderMenu("page-scaling", "匹配屏幕")
        app.pickReaderMenu("start-position", "右上角")
        app.applyReaderMenu()
        XCTAssertTrue(waitForWidth { $0 > app.frame.width - 2 }, "匹配屏幕 fits the page's width: \(image.frame)")
    }

    @MainActor func testGalleryLayoutPickerChangesActualBrowseGeometry() {
        let app = launch(localReader: true, layoutFixture: true)

        func activeElement(_ query: XCUIElementQuery, description: String, timeout: TimeInterval = 7) -> XCUIElement {
            let active = NSPredicate { _, _ in query.allElementsBoundByIndex.contains(where: \.isHittable) }
            let observed = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: active, object: nil)], timeout: timeout)
            if observed != .completed {
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = description + " hierarchy"
                hierarchy.lifetime = .keepAlways
                add(hierarchy)
                let screenshot = XCTAttachment(screenshot: app.screenshot())
                screenshot.name = description + " screenshot"
                screenshot.lifetime = .keepAlways
                add(screenshot)
            }
            XCTAssertEqual(observed, .completed, description)
            return query.allElementsBoundByIndex.first(where: \.isHittable) ?? query.firstMatch
        }

        func setLayout(_ title: String) {
            open("eh", in: app)
            let layout = picker("gallery-list-mode", in: app)
            app.scrollUntilHittable(layout)
            layout.tap()
            choose(title, in: app)
            XCTAssertTrue(reads(layout, as: title))
            back(in: app)
            // Settings covered the mounted Browse list.
            app.closeSettings()
            XCTAssertTrue(app.sceneDrawerButton.waitForExistence(timeout: 6), app.debugDescription)
        }

        func rowSpacing() -> CGFloat {
            // Browse's rows are gallery-list cards in a lazy grid, not List cells.
            let cards = app.topScene.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'gallery-list-card-'"))
            let second = cards.containing(NSPredicate(format: "label == %@", "Second layout fixture")).firstMatch
            XCTAssertTrue(second.waitForExistence(timeout: 7), app.debugDescription)
            let secondY = second.frame.midY
            XCTAssertGreaterThan(secondY, app.frame.minY)
            XCTAssertLessThan(secondY, app.frame.maxY)
            // The resume card can carry the same title; use the list cell
            // directly above the next fixture rather than the first AX match.
            let first = cards.containing(NSPredicate(format: "label == %@", "Synthetic Gallery"))
                .allElementsBoundByIndex.filter { $0.frame.midY < secondY }
                .max { $0.frame.midY < $1.frame.midY }
            XCTAssertNotNil(first)
            let distance = secondY - (first?.frame.midY ?? secondY)
            XCTAssertGreaterThan(distance, 35, "Both gallery rows must occupy distinct vertical positions.")
            return distance
        }

        setLayout("详情")
        _ = rowSpacing()

        app.openDrawerDestination("settings")
        setLayout("缩略图")
        let firstCard = activeElement(app.descendants(matching: .any).matching(identifier: "gallery-grid-900010000001"),
                                      description: "First grid card")
        let secondCard = activeElement(app.descendants(matching: .any).matching(identifier: "gallery-grid-900010000145"),
                                       description: "Second grid card")
        XCTAssertEqual(firstCard.frame.midY, secondCard.frame.midY, accuracy: 6)
        XCTAssertLessThan(firstCard.frame.maxX, secondCard.frame.minX)
        let originalGridY = firstCard.frame.midY

        func confirmGridAnchor() {
            let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == YES"), object: firstCard)
            XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 6), .completed)
            XCTAssertEqual(firstCard.frame.midY, originalGridY, accuracy: 4,
                           "Returning must preserve the original grid row's vertical anchor.")
        }

        secondCard.tap()
        let detailRead = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(detailRead.waitForExistence(timeout: 8))
        XCTAssertEqual(app.topScene.buttons["gallery-detail-copy-title"].firstMatch.label, "Second layout fixture",
                       "The second card must open its own gallery, not the first card.")
        app.popScene()
        XCTAssertTrue(detailRead.waitForNonExistence(timeout: 5), "One Back must close the only gallery detail.")
        _ = activeElement(app.descendants(matching: .any).matching(identifier: "gallery-grid-900010000145"),
                          description: "Second grid card after one Back")
        confirmGridAnchor()

        // A card retains the item's existing long-press actions.
        firstCard.press(forDuration: 0.8)
        let read = app.buttons["gallery-row-read-directly"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForReader(timeout: 6), app.debugDescription)
        app.closeReader()
        confirmGridAnchor()
        XCTAssertEqual(firstCard.frame.midY, secondCard.frame.midY, accuracy: 6)

        // Keep the shared simulator's settings neutral for other tests.
        app.openDrawerDestination("settings")
        setLayout("详情")
    }

    @MainActor func testThumbnailSizePickerPersistsAfterReopening() {
        let app = launch()
        open("eh", in: app)
        let size = picker("thumbnail-size", in: app)
        app.scrollUntilHittable(size)
        let original = (size.value as? String) ?? size.label
        let option = original.contains("大") ? "小" : "大"
        size.tap()
        choose(option, in: app)
        XCTAssertTrue(reads(size, as: option))
        back(in: app)
        open("eh", in: app)
        app.scrollUntilHittable(size)
        XCTAssertTrue(reads(size, as: option))
    }

    /// 屏幕亮度 depends on 自定义屏幕亮度 (read_settings.xml): disabled, not hidden, while it is off.
    @MainActor func testBrightnessSwitchEnablesWorkingSliderAndPersists() {
        let app = launch()
        open("reading", in: app)
        let custom = app.switches["自定义屏幕亮度"].firstMatch
        let slider = app.sliders["settings-reading-brightness"].firstMatch
        app.scrollUntilHittable(custom)
        if (custom.value as? String) == "1" { custom.tap() }
        app.scrollUntilHittable(slider)
        XCTAssertFalse(slider.isEnabled)
        custom.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        XCTAssertEqual(custom.value as? String, "1")
        XCTAssertTrue(slider.isEnabled, "The slider must work without leaving Settings.")
        slider.adjust(toNormalizedSliderPosition: 0.81)
        let saved = slider.value as? String
        XCTAssertNotNil(saved)
        back(in: app)
        open("reading", in: app)
        app.scrollUntilHittable(slider)
        XCTAssertEqual(slider.value as? String, saved)
        custom.tap()
        XCTAssertFalse(slider.isEnabled)
    }

    /// advanced_settings.xml's 导出数据 and 导入数据, with Android's titles and summaries.
    @MainActor func testAdvancedPageOffersAndroidDataExportAndImport() {
        let app = launch()
        open("advanced", in: app)
        let export = app.buttons["settings-export-data"].firstMatch
        app.scrollUntilHittable(export, maxSwipes: 12)
        XCTAssertEqual(export.label, "导出数据")
        XCTAssertEqual(export.value as? String, "保存数据至外置存储器，例如下载列表，书签列表")
        let importer = app.buttons["settings-import-data"].firstMatch
        app.scrollUntilHittable(importer, maxSwipes: 4)
        XCTAssertEqual(importer.label, "导入数据")
        XCTAssertEqual(importer.value as? String, "从外置存储器导入数据")
        XCTAssertLessThan(export.frame.minY, importer.frame.minY, "导出数据 comes before 导入数据.")
    }

    /// Android's 代理 dialog: 取消 drops whatever was typed.
    @MainActor func testProxyDialogCancelDiscardsTheDraft() {
        let app = launch()
        open("advanced", in: app)
        let row = app.buttons["settings-proxy"].firstMatch
        app.scrollUntilHittable(row)
        XCTAssertEqual(row.value as? String, "系统代理")
        row.tap()
        chooseProxyType("HTTP", in: app)
        let host = app.textFields["settings-proxy-host"].firstMatch
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        host.tap()
        host.typeText("127.0.0.2")
        XCTAssertTrue((host.value as? String)?.contains("127.0.0.2") == true)
        // Only a draft: never apply a test proxy here.
        app.buttons["settings-proxy-cancel"].firstMatch.tap()
        XCTAssertTrue(host.waitForNonExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, "系统代理")
        row.tap()
        XCTAssertEqual(app.buttons["settings-proxy-type"].firstMatch.value as? String, "系统代理")
        XCTAssertFalse((host.value as? String)?.contains("127.0.0.2") == true)
        app.buttons["settings-proxy-cancel"].firstMatch.tap()
    }

    /// 确定 checks the fields as ProxyPreference does (文本为空, 无效的端口), keeps the dialog
    /// open on an error, and only an accepted proxy changes the setting.
    @MainActor func testProxyDialogRejectsBadInputAndPersistsOnlyAnAcceptedProxy() {
        let app = launch()
        let hostValue = "settings-test.invalid"
        let portValue = "8080"
        open("advanced", in: app)
        let row = app.buttons["settings-proxy"].firstMatch
        let host = app.textFields["settings-proxy-host"].firstMatch
        let port = app.textFields["settings-proxy-port"].firstMatch
        let ok = app.buttons["settings-proxy-ok"].firstMatch

        func replace(_ field: XCUIElement, with text: String) {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
            if let value = field.value as? String, !value.isEmpty, value != field.placeholderValue {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
            }
            field.typeText(text)
        }

        app.scrollUntilHittable(row)
        row.tap()
        chooseProxyType("HTTP", in: app)
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        replace(host, with: hostValue)
        replace(port, with: "65536")
        ok.tap()
        XCTAssertTrue(app.staticTexts["无效的端口"].waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertEqual(port.value as? String, "65536", "Validation must not overwrite the draft.")
        app.buttons["settings-proxy-cancel"].firstMatch.tap()
        XCTAssertTrue(host.waitForNonExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, "系统代理")

        row.tap()
        chooseProxyType("HTTP", in: app)
        replace(host, with: hostValue)
        replace(port, with: portValue)
        ok.tap()
        XCTAssertTrue(app.waitForToast("代理设置已应用。"))
        XCTAssertTrue(host.waitForNonExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, "HTTP \(hostValue):\(portValue)")

        app.terminate()
        app.launch()
        app.openDrawerDestination("settings")
        open("advanced", in: app)
        app.scrollUntilHittable(row)
        XCTAssertEqual(row.value as? String, "HTTP \(hostValue):\(portValue)")

        // Restore the neutral simulator preferences for unrelated scenarios.
        row.tap()
        chooseProxyType("系统代理", in: app)
        ok.tap()
        XCTAssertTrue(app.waitForToast("代理设置已应用。"))
        XCTAssertEqual(row.value as? String, "系统代理")
    }

    @MainActor private func chooseProxyType(_ type: String, in app: XCUIApplication) {
        let menu = app.buttons["settings-proxy-type"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), app.debugDescription)
        guard (menu.value as? String) != type else { return }
        menu.tap()
        let option = app.buttons[type].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 4), app.debugDescription)
        option.tap()
        XCTAssertEqual(menu.value as? String, type)
    }

    @MainActor private func launch(localReader: Bool = false, layoutFixture: Bool = false, lowMemoryPreload: Bool = false, rotationFixture: Bool = false, downloadRestoreFixture: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        // A previous test on this simulator may have left it in landscape.
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        if rotationFixture { app.launchEnvironment["EH_FIXTURE_SCREEN_ROTATION"] = "1" }
        if downloadRestoreFixture { app.launchEnvironment["EH_FIXTURE_RESTORE_DOWNLOAD_SETTINGS"] = "1" }
        if lowMemoryPreload { app.launchEnvironment["EH_FIXTURE_LOW_MEMORY_PRELOAD"] = "1" }
        if localReader { app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1" }
        if layoutFixture { app.launchEnvironment["EH_FIXTURE_LIST_PRESENTATION"] = "1" }
        app.launch()
        app.openDrawerDestination("settings")
        return app
    }

    /// Opens the reader on the fixture gallery with its row's long-press 直接阅读.
    @MainActor private func readDirectly(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8), file: file, line: line)
        row.press(forDuration: 0.8)
        let direct = app.buttons["gallery-row-read-directly"].firstMatch
        XCTAssertTrue(direct.waitForExistence(timeout: 6), file: file, line: line)
        direct.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForReader(), app.debugDescription, file: file, line: line)
    }

    @MainActor private func picker(_ key: String, in app: XCUIApplication) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: "settings-picker-"+key).firstMatch
        if !element.waitForExistence(timeout: 4) { print(app.debugDescription) }
        return element
    }

    @MainActor private func reads(_ picker: XCUIElement, as name: String) -> Bool {
        if (picker.value as? String)?.contains(name) == true || picker.label.contains(name) { return true }
        return picker.staticTexts[name].exists
    }

    @MainActor private func choose(_ title: String, in app: XCUIApplication) {
        let option = app.buttons.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex.last { $0.isHittable }
        if let option {
            option.tap()
        } else {
            let label = app.staticTexts[title].firstMatch
            if !label.waitForExistence(timeout: 4) { print(app.debugDescription) }
            XCTAssertTrue(label.exists, title + " not available")
            label.tap()
        }
    }

    /// Opens a page of the Settings screen `launch()` presents from the drawer:
    /// eh, reading, downloads, privacy, advanced or about. `back(in:)` returns to its list.
    @MainActor private func open(_ page: String, in app: XCUIApplication) {
        let button = app.buttons["drawer-settings-\(page)"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), page + " does not open")
        button.tap()
    }

    @MainActor private func back(in app: XCUIApplication) {
        app.settingsBack()
    }
}
