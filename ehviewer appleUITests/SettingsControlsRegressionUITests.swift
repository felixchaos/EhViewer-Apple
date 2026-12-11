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
        XCTAssertTrue(reads(rotation, as: "横屏锁定"))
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
        choose("竖屏锁定", in: app)
        XCTAssertTrue(reads(rotation, as: "竖屏锁定"))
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
        choose("跟随系统", in: app)
        XCTAssertTrue(reads(rotation, as: "跟随系统"))
    }

    @MainActor func testAppearancePickerChangesAndPersistsAfterReopening() {
        let app = launch()
        open("advanced", in: app)
        let theme = picker("theme", in: app)
        XCTAssertTrue(theme.waitForExistence(timeout: 5))
        let original = (theme.value as? String) ?? theme.label
        let option = original.contains("深色") ? "浅色" : "深色"
        theme.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.5)).tap()
        choose(option, in: app)
        XCTAssertTrue(reads(theme, as: option))
        back(in: app)
        open("advanced", in: app)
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
        let value = app.staticTexts["settings-auto-page-interval-label"]
        func reveal() {
            open("reading", in: app)
            for _ in 0..<7 where !slider.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(slider.isHittable, app.debugDescription)
        }
        reveal()
        slider.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(value.label.contains("15 秒"))
        back(in: app)
        reveal()
        XCTAssertTrue(value.label.contains("15 秒"))
        slider.adjust(toNormalizedSliderPosition: 0)
        XCTAssertTrue(value.label.contains("1 秒"))
        slider.adjust(toNormalizedSliderPosition: 1.0 / 14.0)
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
        choose("200 秒", in: app)
        XCTAssertTrue(reads(timeout, as: "200 秒"))
        back(in: app)
        entry.tap()
        XCTAssertTrue(reads(timeout, as: "200 秒"))
        timeout.tap()
        choose("不设时限", in: app)
        XCTAssertTrue(reads(timeout, as: "不设时限"))
        back(in: app)
        entry.tap()
        XCTAssertTrue(reads(timeout, as: "不设时限"))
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
        choose("200 秒", in: app)
        XCTAssertTrue(reads(timeout, as: "200 秒"))

        let restore = app.buttons["fixture-restore-download-settings"].firstMatch
        XCTAssertTrue(restore.isHittable)
        restore.tap()
        let restored = NSPredicate { _, _ in self.reads(timeout, as: "30 秒") }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: restored, object: nil)],
                                     timeout: 5), .completed, "The mounted timeout must change without reopening")
        XCTAssertTrue(reads(pages, as: "3 页"))
        XCTAssertEqual(app.staticTexts["settings-preload-effective"].firstMatch.label,
                       "沿阅读方向预加载 3 页，设备上限 4 页。")

        timeout.tap()
        choose("100 秒", in: app)
        XCTAssertTrue(reads(timeout, as: "100 秒"))
        back(in: app)
        entry.tap()
        XCTAssertTrue(reads(picker("download-timeout", in: app), as: "100 秒"))
        XCTAssertTrue(reads(picker("preload-pages", in: app), as: "3 页"))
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
        XCTAssertTrue(pages.isHittable)
        let summary = app.staticTexts["settings-preload-effective"].firstMatch
        pages.tap()
        XCTAssertFalse(app.buttons["7 页"].exists)
        choose("3 页", in: app)
        XCTAssertTrue(reads(pages, as: "3 页"))
        XCTAssertEqual(summary.label, "沿阅读方向预加载 3 页，设备上限 4 页。")

        pages.tap()
        choose("4 页", in: app)
        XCTAssertEqual(summary.label, "沿阅读方向预加载 4 页，设备上限 4 页。")
        back(in: app)
        entry.tap()
        XCTAssertTrue(reads(pages, as: "4 页"))
        XCTAssertEqual(summary.label, "沿阅读方向预加载 4 页，设备上限 4 页。")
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
            // 列表与缩略图 is a section of Settings > EH.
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
            let second = app.cells.containing(.staticText, identifier: "Second layout fixture").firstMatch
            XCTAssertTrue(second.waitForExistence(timeout: 7))
            let secondY = second.frame.midY
            XCTAssertGreaterThan(secondY, app.frame.minY)
            XCTAssertLessThan(secondY, app.frame.maxY)
            // The resume card can carry the same title; use the list cell
            // directly above the next fixture rather than the first AX match.
            let first = app.cells.containing(.staticText, identifier: "Synthetic Gallery")
                .allElementsBoundByIndex.filter { $0.frame.midY < secondY }
                .max { $0.frame.midY < $1.frame.midY }
            XCTAssertNotNil(first)
            let distance = secondY - (first?.frame.midY ?? secondY)
            XCTAssertGreaterThan(distance, 35, "Both gallery rows must occupy distinct vertical positions.")
            return distance
        }

        setLayout("列表")
        let normalSpacing = rowSpacing()
        app.openDrawerDestination("settings")
        setLayout("紧凑")
        XCTAssertLessThan(rowSpacing(), normalSpacing - 15)

        app.openDrawerDestination("settings")
        setLayout("网格")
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
        setLayout("列表")
    }

    @MainActor func testThumbnailSizePickerPersistsAfterReopening() {
        let app = launch()
        // 列表与缩略图 is a section of Settings > EH.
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

    @MainActor func testBrightnessSwitchRevealsWorkingSliderAndPersists() {
        let app = launch()
        open("reading", in: app)
        let custom = app.switches["自定义亮度"].firstMatch
        for _ in 0..<6 where !custom.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(custom.isHittable)
        if (custom.value as? String) == "1" { custom.tap() }
        let slider = app.sliders["settings-reading-brightness"].firstMatch
        XCTAssertFalse(slider.exists)
        // Move the toggle clear of the navigation bars, then use the
        // settings-label area as well as the switch in the other tests.
        if custom.frame.midY > app.frame.height * 0.78 { app.swipeUp(velocity: .slow) }
        custom.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        XCTAssertEqual(custom.value as? String, "1")
        for _ in 0..<3 where !slider.isHittable { app.swipeUp(velocity: .slow) }
        if !slider.isHittable { print(app.debugDescription) }
        XCTAssertTrue(slider.isHittable, "Slider must become reachable without leaving Settings.")
        slider.adjust(toNormalizedSliderPosition: 0.81)
        let saved = slider.value as? String
        XCTAssertNotNil(saved)
        back(in: app)
        open("reading", in: app)
        for _ in 0..<6 where !slider.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(slider.isHittable)
        XCTAssertEqual(slider.value as? String, saved)
        custom.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
    }

    @MainActor func testNetworkSegmentAndTextInputProduceUnappliedDraft() {
        let app = launch()
        // 网络 is a section of Settings > 高级, below 外观.
        open("advanced", in: app)
        let mode = app.buttons["手动 HTTP"].firstMatch
        app.scrollUntilHittable(mode)
        mode.tap()
        let address = app.textFields["127.0.0.1"].firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("127.0.0.2")
        XCTAssertTrue((address.value as? String)?.contains("127.0.0.2") == true)
        let apply = app.buttons["应用代理设置"].firstMatch
        XCTAssertTrue(apply.exists && apply.isEnabled)
        // This is only a local draft. Never apply a test proxy.
        back(in: app)
        open("advanced", in: app)
        let system = app.buttons["跟随系统"].firstMatch
        app.scrollUntilHittable(system)
        XCTAssertFalse(address.exists)
        XCTAssertTrue(system.isSelected)
    }

    @MainActor func testNetworkProxyRejectsBadDraftAndPersistsOnlyExplicitApply() {
        let app = launch()
        let hostValue = "settings-test.invalid"
        let portValue = "8080"
        // 网络 is a section of Settings > 高级, below 外观.
        open("advanced", in: app)
        let manual = app.buttons["手动 HTTP"].firstMatch
        let system = app.buttons["跟随系统"].firstMatch
        let apply = app.buttons["应用代理设置"].firstMatch
        let cancel = app.buttons["取消修改"].firstMatch
        // Settings covers the browse scene, whose search field stays mounted underneath.
        let host = app.textFields["settings-proxy-host"].firstMatch
        let port = app.textFields["settings-proxy-port"].firstMatch

        func clear(_ field: XCUIElement, placeholder: String) {
            // The previous field's keyboard can cover this one: scroll it into view first.
            let keyboard = app.keyboards.firstMatch
            for _ in 0..<3 where keyboard.exists && field.frame.maxY > keyboard.frame.minY - 8 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.45))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.25)))
            }
            // The fields are trailing aligned. Tap after the existing text
            // so deletion works even if the previous run left a saved draft.
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
            // iOS 27 reports an empty field as "", so a value equal to the placeholder is real
            // text left by an earlier run. Older systems report the placeholder; deleting it is a no-op.
            if let value = field.value as? String, !value.isEmpty {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
            }
            // An empty field reports its placeholder, or nothing (iOS 27).
            let value = field.value as? String ?? ""
            XCTAssertTrue(value.isEmpty || value == placeholder, value)
        }
        func enter(_ hostText: String, port portText: String) {
            manual.tap()
            XCTAssertTrue(host.waitForExistence(timeout: 5))
            XCTAssertTrue(port.waitForExistence(timeout: 5))
            clear(host, placeholder: "127.0.0.1")
            host.typeText(hostText)
            clear(port, placeholder: "7890")
            port.typeText(portText)
            XCTAssertEqual(host.value as? String, hostText)
            XCTAssertEqual(port.value as? String, portText)
        }
        func tapVisible(_ element: XCUIElement) {
            for _ in 0..<4 where !element.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(element.isHittable, app.debugDescription)
            element.tap()
        }

        app.scrollUntilHittable(manual)
        XCTAssertTrue(system.isSelected)
        enter(hostValue, port: "65536")
        tapVisible(apply)
        let warning = app.staticTexts["手动代理需要有效地址和 1–65535 范围内的端口。"]
        XCTAssertTrue(warning.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertEqual(port.value as? String, "65536", "Validation must not overwrite the draft.")
        XCTAssertTrue(apply.isEnabled)
        tapVisible(cancel)
        XCTAssertTrue(host.waitForNonExistence(timeout: 5))
        XCTAssertTrue(system.isSelected)
        XCTAssertFalse(apply.isEnabled)

        enter(hostValue, port: portValue)
        tapVisible(apply)
        XCTAssertTrue(app.staticTexts["代理设置已应用。"].waitForExistence(timeout: 4))
        XCTAssertFalse(apply.isEnabled)
        XCTAssertFalse(cancel.exists)

        app.terminate()
        app.launch()
        app.openDrawerDestination("settings")
        open("advanced", in: app)
        app.scrollUntilHittable(manual)
        XCTAssertTrue(manual.isSelected)
        XCTAssertEqual(host.value as? String, hostValue)
        XCTAssertEqual(port.value as? String, portValue)

        system.tap()
        XCTAssertTrue(host.waitForNonExistence(timeout: 5))
        tapVisible(cancel)
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        XCTAssertTrue(manual.isSelected)
        XCTAssertEqual(host.value as? String, hostValue)
        XCTAssertEqual(port.value as? String, portValue)

        // Restore the neutral simulator preferences for unrelated scenarios.
        clear(host, placeholder: "127.0.0.1")
        clear(port, placeholder: "7890")
        tapVisible(system)
        tapVisible(apply)
        XCTAssertTrue(app.staticTexts["代理设置已应用。"].waitForExistence(timeout: 4))
        XCTAssertTrue(system.isSelected)
        XCTAssertFalse(apply.isEnabled)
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
        let button = app.navigationBars.firstMatch.buttons.firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }
}
