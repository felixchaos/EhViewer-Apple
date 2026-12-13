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
        let mainMenu = app.buttons["scene-drawer"].firstMatch
        XCTAssertTrue(mainMenu.waitForExistence(timeout: 8))
        mainMenu.tap()
        let settings = app.buttons["adaptive-tab-sidebar-item-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let advanced = app.buttons["drawer-settings-advanced"].firstMatch
        XCTAssertTrue(advanced.waitForExistence(timeout: 5))
        advanced.tap()

        // Scrolls the settings page toward `item`, wherever it is. XCTest cannot compute an
        // activation point for a row scrolled wholly outside the window (it fails the test
        // instead of answering false), so hittability is asked only once the row is inside it.
        func reveal(_ item: XCUIElement) {
            let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.81))
            let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.24))
            func shown() -> Bool {
                guard item.exists else { return false }
                return app.windows.firstMatch.frame.contains(item.frame) && item.isHittable
            }
            for _ in 0..<14 where !shown() {
                if item.exists, item.frame.maxY < app.windows.firstMatch.frame.midY {
                    upper.press(forDuration: 0.08, thenDragTo: lower, withVelocity: .slow, thenHoldForDuration: 0)
                } else {
                    lower.press(forDuration: 0.08, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0)
                }
            }
            XCTAssertTrue(shown(), app.debugDescription)
        }

        let importer = app.descendants(matching: .any)["settings-backup-import"].firstMatch
        reveal(importer)
        importer.tap()
        XCUIDevice.shared.orientation = .portrait
        NativeFilesPickerRegression.openLocalAppFolder(app)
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
        NativeFilesPickerRegression.tapVisibleFile(file, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["Browse View (Picker)"].firstMatch.waitForNonExistence(timeout: 8))
        XCUIDevice.shared.orientation = .landscapeLeft
        // The import row's summary reports the outcome.
        reveal(importer)
        XCTAssertTrue((importer.value as? String)?.contains("已导入 3 项设置。") == true, app.debugDescription)

        // 阅读缓存大小 is on 高级 too (advanced_settings.xml).
        let capacity = app.descendants(matching: .any)["settings-reader-cache-capacity"].firstMatch
        let usage = app.staticTexts["settings-reader-cache-usage"].firstMatch
        reveal(capacity)
        XCTAssertTrue((capacity.value as? String)?.contains("40 MB") == true)
        reveal(usage)
        let trimmed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "0"),
                                                object: usage)
        XCTAssertEqual(XCTWaiter.wait(for: [trimmed], timeout: 8), .completed,
                       "Import must apply the new capacity to disk without restarting; observed: \(usage.label)")

        app.settingsBack()
        let downloads = app.buttons["drawer-settings-downloads"].firstMatch
        XCTAssertTrue(downloads.waitForExistence(timeout: 5))
        downloads.tap()
        let pagination = app.switches["settings-download-pagination"].firstMatch
        reveal(pagination)
        XCTAssertEqual(pagination.value as? String, "1", app.debugDescription)
    }

    /// An import shows itself: 下载 clears a type filter that would hide it (导入本地压缩包 in
    /// the overflow menu). Android's reader writes no history, so it resumes from 下载.
    @MainActor func testNativeCBZPickerRevealsImportUnderFiltersThenReopenResumes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_NATIVE_FILE_SMOKE"] == "1",
                          "Run the real Files picker as a separate native smoke test.")
        continueAfterFailure = false
        let id = UUID().uuidString
        let name = "image-fixture-" + id
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        // Left to right, so the right third is the next page. A plain "0" reaches the
        // app as a string, which the reader settings ignore.
        app.launchArguments += ["-reading_direction", "<integer>0</integer>"]
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_IMAGE_ARCHIVE"] = id
        app.launchEnvironment["EH_FIXTURE_DOWNLOAD_SORT"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Gallery"].firstMatch.waitForExistence(timeout: 8))

        app.openDrawerDestination("downloads")
        XCTAssertTrue(app.topScene.buttons["fab-primary"].firstMatch.waitForExistence(timeout: 6))
        // The sort fixture's downloads carry no label; earlier tests can leave 下载 on another one.
        if !app.sceneTitle.label.hasPrefix("默认(") { app.showDownloadLabel("downloads-label-default") }
        let grid = app.downloadsGrid
        let existing = grid.staticTexts["Sort Fixture Zebra"].firstMatch
        let misc = grid.staticTexts["Sort Fixture Apple"].firstMatch
        XCTAssertTrue(existing.waitForExistence(timeout: 8))
        app.pickDownloadsMenu("downloads-sort-filter", [("downloads-sort-order", "对内容排序"), ("", "按文件大小降序")])
        app.pickDownloadsMenu("downloads-sort-filter", [("downloads-filter-kind", "根据类型过滤"), ("", "MANGA")])
        XCTAssertTrue(misc.waitForNonExistence(timeout: 5))
        XCTAssertTrue(existing.exists)
        app.pickDownloadsMenu("downloads-overflow", [("downloads-import-archive", "导入本地压缩包")])
        NativeFilesPickerRegression.openLocalAppFolder(app)
        let file = app.cells.matching(NSPredicate(format: "identifier CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                                 name, name)).firstMatch
        NativeFilesPickerRegression.tapVisibleFile(file, in: app)

        // The card's title starts with 📦 for an imported archive.
        let gallery = grid.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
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
        XCTAssertTrue(misc.waitForExistence(timeout: 5), "The type filter that hid the import is cleared.")
        for _ in 0..<3 where gallery.frame.midY > app.frame.height * 0.82 { grid.swipeUp() }
        gallery.tap()
        XCTAssertTrue(app.waitForReaderPage("1/2", timeout: 8), app.debugDescription)
        app.tapReaderRight()
        XCTAssertTrue(app.waitForReaderPage("2/2"), app.debugDescription)
        app.closeReader()

        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        gallery.tap()
        XCTAssertTrue(app.waitForReaderPage("2/2", timeout: 8), "The reader resumes on the saved page.")
        app.closeReader()
    }
    /// GalleryActivity's ACTION_VIEW: a CBZ opened from another app goes straight to the
    /// reader. iOS reads it after importing it into 下载 (the fixture hands the seeded file to
    /// the app as onOpenURL would); opening the same file again reopens that gallery.
    @MainActor func testArchiveOpenedFromAnotherAppReadsInTheReader() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let id = UUID().uuidString
        let name = "image-fixture-" + id
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchArguments += ["-reading_direction", "<integer>0</integer>"]
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_IMAGE_ARCHIVE"] = id
        app.launchEnvironment["EH_FIXTURE_OPEN_ARCHIVE"] = "1"
        app.launch()
        XCTAssertTrue(app.waitForReaderPage("1/2", timeout: 15), app.debugDescription)
        XCTAssertTrue(app.readerImage(1).waitForExistence(timeout: 8))
        app.tapReaderRight()
        XCTAssertTrue(app.waitForReaderPage("2/2"), app.debugDescription)
        app.closeReader()

        // The import is an unlabelled 📦 download.
        app.openDrawerDestination("downloads")
        XCTAssertTrue(app.topScene.buttons["fab-primary"].firstMatch.waitForExistence(timeout: 6))
        if !app.sceneTitle.label.hasPrefix("默认(") { app.showDownloadLabel("downloads-label-default") }
        let gallery = app.downloadsGrid.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(gallery.label.hasPrefix("📦"), gallery.label)

        // The same file again: no second import, the reader resumes that gallery.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.waitForReaderPage("2/2", timeout: 15), app.debugDescription)
        app.closeReader()
        app.openDrawerDestination("downloads")
        XCTAssertTrue(gallery.waitForExistence(timeout: 8), app.debugDescription)
        let copies = app.downloadsGrid.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name))
        XCTAssertEqual(copies.count, 1, app.debugDescription)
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
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_IMAGE_ARCHIVE"] = id
        app.launchEnvironment["EH_FIXTURE_IMAGE_ARCHIVE_CHUNKS"] = rawCount
        for index in 0..<count {
            app.launchEnvironment["EH_FIXTURE_IMAGE_ARCHIVE_PART_\(index)"] =
                try XCTUnwrap(environment["EH_TABLET_QA_ARCHIVE_PART_\(index)"])
        }
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "4"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        // 显示进度 on: the pages are checked in the reader's N/M header. A plist value,
        // since a plain "true" reaches the app as a string.
        app.launchArguments += ["-gallery_show_progress", "<true/>"]
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        app.pickDownloadsMenu("downloads-overflow", [("downloads-import-archive", "导入本地压缩包")])
        NativeFilesPickerRegression.openLocalAppFolder(app)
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

        // The card's title starts with 📦 for an imported archive.
        let gallery = app.downloadsGrid.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 8), app.debugDescription)

        func expectPage(_ number: Int) {
            XCTAssertTrue(app.waitForReaderPage("\(number)/6", timeout: 8), "Expected page \(number) of six.")
            XCTAssertTrue(app.readerImage(number).waitForExistence(timeout: 8), "Expected page \(number) to render.")
        }

        // The gesture fixture reads left to right: the right third is the next page.
        gallery.tap()
        expectPage(1)
        app.tapReaderRight()
        expectPage(2)
        app.tapReaderRight()
        expectPage(3)

        // A pinch zooms the tall page; vertical drags pan it and never turn the page.
        let tall = app.readerImage(3)
        let fitted = tall.frame
        app.pinch(withScale: 1.85, velocity: 0.8)
        func waitForFrame(_ matches: @escaping (CGRect) -> Bool) {
            let predicate = NSPredicate { _, _ in matches(tall.frame) }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)],
                                          timeout: 6), .completed, "\(tall.frame)")
        }
        waitForFrame { $0.height > fitted.height * 1.4 && $0.height > app.frame.height + 60 }
        let start = tall.frame
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.76))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.24))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0)
        waitForFrame { $0.minY < start.minY - 60 }
        let moved = tall.frame
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0)
        waitForFrame { $0.minY > moved.minY + 60 }
        expectPage(3)

        app.tapReaderRight()
        expectPage(4)
        XCUIDevice.shared.orientation = .landscapeLeft
        // Check the screen's pixels: the wide page fills the middle of the rotated viewport.
        let wideArtwork = NSPredicate { _, _ in
            Self.hasNeutralWidePagePixels(XCUIScreen.main.screenshot().pngRepresentation)
        }
        let orientationResult = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wideArtwork, object: nil)], timeout: 8)
        if orientationResult != .completed {
            add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
        }
        XCTAssertEqual(orientationResult, .completed, "Rotated viewport must display the violet wide page.")
        XCTAssertEqual(app.readerProgressText, "4/6", "Rotation keeps the page.")
        XCUIDevice.shared.orientation = .portrait
        expectPage(4)
        app.closeReader()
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
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_IMAGE_FOLDER"] = id
        app.launch()
        app.openDrawerDestination("downloads")
        func showPicker() {
            app.pickDownloadsMenu("downloads-overflow", [("downloads-import-album", "导入本地相册")])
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
        XCTAssertFalse(app.downloadCard(titled: name).exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)

        showPicker()
        NativeFilesPickerRegression.openLocalAppFolder(app)
        let folder = app.cells.matching(NSPredicate(format: "identifier CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                                   name, name)).firstMatch
        NativeFilesPickerRegression.tapVisibleFile(folder, in: app)
        // Open applies to the folder in the navigation bar. Never confirm
        // merely because the parent directory's Open button is present.
        let breadcrumb = sheet.navigationBars.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch
        if !breadcrumb.waitForExistence(timeout: 3) && folder.isHittable { folder.tap() }
        XCTAssertTrue(breadcrumb.waitForExistence(timeout: 5), app.debugDescription)
        let open = sheet.buttons["DOCPicker.actionButton"].firstMatch
        XCTAssertTrue(open.isHittable, app.debugDescription)
        open.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 6), app.debugDescription)

        // The card's title starts with 📁 for an imported folder.
        let gallery = app.downloadCard(titled: name)
        if !gallery.waitForExistence(timeout: 8) {
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Native folder selection outcome"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            XCTFail("The Files picker did not produce the synthetic folder gallery.")
            return
        }
        XCTAssertTrue(gallery.staticTexts["已完成"].exists)
        gallery.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.tap()
        // Both images are pages of the gallery.
        XCTAssertTrue(app.waitForReaderPage("1/2", timeout: 8), app.debugDescription)
        XCTAssertTrue(app.readerImage(1).waitForExistence(timeout: 8))
    }
}
