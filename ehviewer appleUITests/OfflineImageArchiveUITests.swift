import XCTest
import ImageIO

final class OfflineImageArchiveUITests: XCTestCase {
    @MainActor func testNativeSettingsJSONImportUpdatesDownloadPagination() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_NATIVE_FILE_SMOKE"] == "1",
                          "Run the real Files picker as a separate native smoke test.")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let id = UUID().uuidString
        let name = "settings-fixture-" + id
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SETTINGS_FILE"] = id
        app.launchEnvironment["EH_FIXTURE_READ_CACHE_LIMIT"] = "1"
        app.launch()
        let mainMenu = app.buttons["adaptive-tab-sidebar-toggle"].firstMatch
        XCTAssertTrue(mainMenu.waitForExistence(timeout: 8))
        mainMenu.tap()
        let settings = app.buttons["adaptive-tab-sidebar-item-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let advanced = app.buttons["drawer-settings-advanced"].firstMatch
        XCTAssertTrue(advanced.waitForExistence(timeout: 5))
        advanced.tap()

        func reveal(_ item: XCUIElement) {
            let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.81))
            let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.24))
            for _ in 0..<14 where !item.isHittable {
                lower.press(forDuration: 0.08, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0)
            }
            XCTAssertTrue(item.isHittable, app.debugDescription)
        }

        let importer = app.descendants(matching: .any)["settings-backup-import"].firstMatch
        reveal(importer)
        importer.tap()
        XCUIDevice.shared.orientation = .portrait
        openLocalAppFolder(app)
        let file = app.cells.matching(NSPredicate(format: "identifier CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                                 name, name)).firstMatch
        if !file.waitForExistence(timeout: 3) {
            let search = try XCTUnwrap(app.searchFields.allElementsBoundByIndex.last(where: \.isHittable),
                                       app.debugDescription)
            search.tap()
            search.typeText("settings-fixture")
            let submit = app.keyboards.buttons["Search"].firstMatch
            if submit.exists { submit.tap() }
        }
        XCTAssertTrue(file.waitForExistence(timeout: 8), app.debugDescription)
        tapVisibleFile(file, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["Browse View (Picker)"].firstMatch.waitForNonExistence(timeout: 8))
        XCUIDevice.shared.orientation = .landscapeLeft
        reveal(app.staticTexts["已导入 3 项设置。"].firstMatch)
        app.navigationBars["高级"].buttons.firstMatch.tap()
        let downloads = app.buttons["drawer-settings-downloads"].firstMatch
        XCTAssertTrue(downloads.waitForExistence(timeout: 5))
        downloads.tap()
        let pagination = app.switches["settings-download-pagination"].firstMatch
        reveal(pagination)
        XCTAssertEqual(pagination.value as? String, "1", app.debugDescription)

        let capacity = app.descendants(matching: .any)["settings-reader-cache-capacity"].firstMatch
        reveal(capacity)
        XCTAssertTrue((capacity.value as? String)?.contains("40 MB") == true ||
                      capacity.label.contains("40 MB") || capacity.staticTexts["40 MB"].exists)
        let usage = app.staticTexts["settings-reader-cache-usage"].firstMatch
        reveal(usage)
        let trimmed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "0"),
                                                object: usage)
        XCTAssertEqual(XCTWaiter.wait(for: [trimmed], timeout: 8), .completed,
                       "Import must apply the new capacity to disk without restarting; observed: \(usage.label)")
    }

    @MainActor func testNativeCBZPickerRevealsAndMeasuresImportThenHistoryResumes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_NATIVE_FILE_SMOKE"] == "1",
                          "Run the real Files picker as a separate native smoke test.")
        continueAfterFailure = false
        let id = UUID().uuidString
        let name = "image-fixture-" + id
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_IMAGE_ARCHIVE"] = id
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SORT"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))

        func selectTab(_ title: String) throws {
            let candidates = app.buttons.matching(NSPredicate(format: "label == %@", title))
            try XCTUnwrap(candidates.allElementsBoundByIndex.first(where: \.isHittable)).tap()
        }
        try selectTab("下载")
        let actions = app.buttons["downloads-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 6))
        func tapMenu(_ name: String) {
            let action = app.buttons[name].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 5), "Missing Downloads menu item: " + name)
            action.tap()
        }
        let existing = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sort Fixture Zebra")).firstMatch
        let bytePattern = "[0-9]+([.,][0-9]+)? (B|KB|MB|GB)"
        let measured = NSPredicate(format: "label MATCHES %@", ".*" + bytePattern + ".*")
        let initialMeasurement = XCTNSPredicateExpectation(predicate: measured, object: existing)
        XCTAssertEqual(XCTWaiter.wait(for: [initialMeasurement], timeout: 8), .completed)
        actions.tap()
        tapMenu("排序：默认顺序")
        if app.buttons["排序依据"].firstMatch.isHittable { app.buttons["排序依据"].firstMatch.tap() }
        tapMenu("占用空间")
        actions.tap()
        tapMenu("排序：占用空间")
        if app.buttons["方向"].firstMatch.isHittable { app.buttons["方向"].firstMatch.tap() }
        tapMenu("降序")
        actions.tap()
        let category = app.buttons["downloads-category"].firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: 5))
        category.tap()
        if app.buttons["画廊分类"].firstMatch.isHittable { app.buttons["画廊分类"].firstMatch.tap() }
        tapMenu("Manga")
        XCTAssertTrue(app.staticTexts["Sort Fixture Apple"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(existing.exists)
        if app.buttons["Manga"].firstMatch.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.10)).tap()
        }
        actions.tap()
        let archive = app.buttons["导入 ZIP / CBZ"].firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: 5))
        archive.tap()
        openLocalAppFolder(app)
        let file = app.cells.matching(NSPredicate(format: "identifier CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                                 name, name)).firstMatch
        tapVisibleFile(file, in: app)

        let gallery = app.staticTexts[name].firstMatch
        let status = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            gallery.exists || app.alerts.firstMatch.exists
        }, object: nil)
        if XCTWaiter.wait(for: [status], timeout: 8) != .completed || !gallery.exists {
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Files selection or import outcome"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = "Synthetic Files selection outcome"
            image.lifetime = .keepAlways
            add(image)
            XCTFail("The native picker did not produce the synthetic gallery.")
            return
        }
        let measuredImport = app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label MATCHES %@", name, ".*" + bytePattern + ".*"
        )).firstMatch
        XCTAssertTrue(measuredImport.waitForExistence(timeout: 8), "Imported row must receive a size without manual refresh")
        for _ in 0..<3 where gallery.frame.midY > app.frame.height * 0.82 { app.swipeUp() }
        gallery.tap()
        let pages = app.buttons["reader-pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 8))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 5))
        app.buttons["2"].tap()
        revealToolsOnPageTwo(app)
        let close = app.buttons["reader-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()

        try selectTab("历史")
        let historyGallery = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                               name, "本地图片")).firstMatch
        XCTAssertTrue(historyGallery.waitForExistence(timeout: 8))
        historyGallery.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.34)).tap()
        revealToolsOnPageTwo(app)
        XCTAssertTrue(pages.waitForExistence(timeout: 5))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
    }
    @MainActor func testNeutralSixPageArchiveImportsAndResumesAfterRelaunch() throws {
        let environment = ProcessInfo.processInfo.environment
        let rawCount = environment["EH_TABLET_QA_ARCHIVE_CHUNKS"]
        try XCTSkipUnless(rawCount != nil, "Requires a verified six-page synthetic CBZ.")
        let count = try XCTUnwrap(rawCount.flatMap(Int.init))
        XCTAssertTrue((1...16).contains(count))
        let id = UUID().uuidString
        let name = "image-fixture-" + id
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_IMAGE_ARCHIVE"] = id
        app.launchEnvironment["EH_FIXTURE_IMAGE_ARCHIVE_CHUNKS"] = rawCount
        for index in 0..<count {
            app.launchEnvironment["EH_FIXTURE_IMAGE_ARCHIVE_PART_\(index)"] =
                try XCTUnwrap(environment["EH_TABLET_QA_ARCHIVE_PART_\(index)"])
        }
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launchArguments += ["-gallery_show_progress", "true"]
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        let actions = app.buttons["downloads-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 8))
        actions.tap()
        let archive = app.buttons["导入 ZIP / CBZ"].firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: 5))
        archive.tap()
        openLocalAppFolder(app)
        let fixtureFolder = app.cells.matching(NSPredicate(format: "label CONTAINS[c] %@",
                                                          "00-Reader-QA-Offline")).firstMatch
        XCTAssertTrue(fixtureFolder.waitForExistence(timeout: 8), app.debugDescription)
        fixtureFolder.tap()
        let file = app.cells.matching(NSPredicate(format: "identifier CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                                 name, name)).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 8), app.debugDescription)
        let fileSheet = app.descendants(matching: .any)["Browse View (Picker)"].firstMatch
        file.tap()
        XCTAssertTrue(fileSheet.waitForNonExistence(timeout: 8), app.debugDescription)

        let gallery = app.staticTexts[name].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8), app.debugDescription)
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.62))
        let pages = app.buttons["reader-pages"].firstMatch
        let close = app.buttons["reader-close"].firstMatch

        func showToolbar() {
            if !pages.isHittable { center.tap() }
            XCTAssertTrue(pages.waitForExistence(timeout: 6))
        }

        func expectPage(_ number: Int) {
            let zoom = app.staticTexts["reader-zoom-page-\(number)"].firstMatch
            let draw = app.descendants(matching: .any)["reader-drawn-page-\(number)"].firstMatch
            let predicate = NSPredicate { _, _ in
                (zoom.exists && zoom.isHittable) ||
                    (draw.exists && draw.frame.contains(CGPoint(x: app.frame.midX, y: app.frame.midY)))
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 8),
                           .completed, "Expected page \(number) to render.")
        }

        gallery.tap()
        expectPage(1)
        showToolbar()
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["6"].waitForExistence(timeout: 6), "All six real archive pages must be registered.")
        app.buttons["3"].tap()
        expectPage(3)

        // Panning within the tall page must remain on page 3.
        if close.isHittable { center.tap() }
        let tall = app.staticTexts["reader-zoom-page-3"].firstMatch
        app.pinch(withScale: 1.85, velocity: 0.8)
        func pan() -> (Int, Int)? {
            guard let value = tall.value as? String else { return nil }
            let parts = value.split(separator: "|").compactMap { Int($0) }
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
        func waitForPan(_ matches: @escaping ((Int, Int)) -> Bool) {
            let predicate = NSPredicate { _, _ in pan().map(matches) ?? false }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)],
                                          timeout: 6), .completed)
        }
        waitForPan { $0.0 > 1250 }
        let start = try XCTUnwrap(pan())
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.76))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.24))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0)
        waitForPan { $0.1 < start.1 - 60 }
        let moved = try XCTUnwrap(pan())
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0)
        waitForPan { $0.1 > moved.1 + 60 }
        expectPage(3)

        showToolbar()
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 3 页"].waitForExistence(timeout: 5))
        app.buttons["4"].tap()
        expectPage(4)
        XCUIDevice.shared.orientation = .landscapeLeft
        // Native spread canvases can expose several prefetched accessibility
        // elements during rotation. Verify pixels in the visible viewport.
        let wideArtwork = NSPredicate { _, _ in
            Self.hasNeutralWidePagePixels(XCUIScreen.main.screenshot().pngRepresentation)
        }
        let orientationResult = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wideArtwork, object: nil)], timeout: 8)
        if orientationResult != .completed {
            add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
        }
        XCTAssertEqual(orientationResult, .completed, "Rotated viewport must display the violet wide page.")
        XCUIDevice.shared.orientation = .portrait
        expectPage(4)
        showToolbar()
        close.tap()
        XCTAssertTrue(gallery.waitForExistence(timeout: 6))

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "EH_FIXTURE_IMAGE_ARCHIVE")
        app.launchEnvironment.removeValue(forKey: "EH_FIXTURE_IMAGE_ARCHIVE_CHUNKS")
        for index in 0..<count { app.launchEnvironment.removeValue(forKey: "EH_FIXTURE_IMAGE_ARCHIVE_PART_\(index)") }
        app.launch() // The archive is not reimported and there are no decoded images in memory.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        gallery.tap()
        expectPage(4)
    }


    private static func hasNeutralWidePagePixels(_ screenshot: Data) -> Bool {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 160
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(screenshot as CFData, nil),
              let raster = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              raster.width > raster.height,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
        let side = 80
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        return rgba.withUnsafeMutableBytes { pixels in
            guard let context = CGContext(data: pixels.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: 4 * side,
                                          space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(raster, in: CGRect(x: 0, y: 0, width: side, height: side))
            let color = (r: 66, g: 69, b: 135)
            var matches = 0
            for y in 26..<54 {
                for x in 20..<60 {
                    let index = (y * side + x) * 4
                    if abs(Int(pixels[index]) - color.r) < 12 &&
                        abs(Int(pixels[index + 1]) - color.g) < 12 &&
                        abs(Int(pixels[index + 2]) - color.b) < 12 { matches += 1 }
                }
            }
            return matches > 112
        }
    }

    @MainActor func testNativeFolderPickerCancelsAndImportsTwoImages() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_NATIVE_FILE_SMOKE"] == "1")
        continueAfterFailure = false
        let id = UUID().uuidString
        let name = "folder-fixture-" + id
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_IMAGE_FOLDER"] = id
        app.launch()
        try XCTUnwrap(app.buttons.matching(NSPredicate(format: "label == %@", "下载"))
            .allElementsBoundByIndex.first(where: \.isHittable)).tap()
        let actions = app.buttons["downloads-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 6))
        func showPicker() {
            actions.tap()
            let importFolder = app.buttons["导入图片文件夹"].firstMatch
            XCTAssertTrue(importFolder.waitForExistence(timeout: 5))
            importFolder.tap()
            XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 8))
        }
        showPicker()
        // Dismiss through the system sheet rather than the remote picker's
        // accessory accessibility element, which can overlap the overflow menu.
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.08))
        let down = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60))
        top.press(forDuration: 0.05, thenDragTo: down, withVelocity: .fast, thenHoldForDuration: 0)
        let sheet = app.descendants(matching: .any)["Browse View (Picker)"].firstMatch
        let pickerClosed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                       object: sheet)
        XCTAssertEqual(XCTWaiter.wait(for: [pickerClosed], timeout: 6), .completed)
        XCTAssertFalse(app.staticTexts[name].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)

        showPicker()
        openLocalAppFolder(app)
        let folder = app.cells.matching(NSPredicate(format: "identifier CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                                   name, name)).firstMatch
        tapVisibleFile(folder, in: app)
        let open = app.buttons["DOCPicker.actionButton"].firstMatch
        if open.waitForExistence(timeout: 3) { open.tap() }

        let gallery = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                        name, "已完成")).firstMatch
        if !gallery.waitForExistence(timeout: 8) {
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Native folder selection outcome"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            XCTFail("The Files picker did not produce the synthetic folder gallery.")
            return
        }
        gallery.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.35)).tap()
        let pages = app.buttons["reader-pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 8))
        pages.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["2"].exists)
    }

    @MainActor private func openLocalAppFolder(_ app: XCUIApplication) {
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 8))
        // Recent items do not include a fresh file placed by the neutral fixture.
        // Navigate the actual Files location instead of searching the Recents index.
        let back = app.buttons["DOC.navBarButton.backInHistory"].firstMatch
        let local = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND (label CONTAINS[c] %@ OR label CONTAINS[c] %@)",
            "DOC.sidebar.item.", "iPhone", "iPad")).firstMatch
        let inAppFolder = app.navigationBars.buttons.matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "EhViewer,")).firstMatch
        for _ in 0..<4 {
            if inAppFolder.exists { return }
            if local.waitForExistence(timeout: 2) { break }
            if back.waitForExistence(timeout: 2), back.isEnabled { back.tap() }
        }
        XCTAssertTrue(local.waitForExistence(timeout: 6))
        local.tap()
        let appFolder = app.cells.matching(NSPredicate(format: "label CONTAINS[c] %@", "EhViewer")).firstMatch
        XCTAssertTrue(appFolder.waitForExistence(timeout: 8))
        appFolder.tap()
    }

    @MainActor private func tapVisibleFile(_ item: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        let frame = app.frame
        let visible = (frame.height * 0.24)...(frame.height * 0.79)
        for _ in 0..<8 {
            let y = item.frame.minY + item.frame.height * 0.27
            if visible.contains(y) { break }
            if y > visible.upperBound { app.swipeUp() } else { app.swipeDown() }
        }
        let y = item.frame.minY + item.frame.height * 0.27
        XCTAssertTrue(visible.contains(y), "The selected tile is not clear of the Files tab bar.")
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.27)).tap()
    }

    @MainActor private func revealToolsOnPageTwo(_ app: XCUIApplication) {
        if !app.buttons["reader-pages"].waitForExistence(timeout: 3) {
            XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 5))
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
        }
    }

}
