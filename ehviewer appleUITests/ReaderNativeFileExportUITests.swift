import XCTest

final class ReaderNativeFileExportUITests: XCTestCase {
    /// The page menu's 保存到 … (reader.md D.4) hands the page's original file to Files.
    @MainActor func testJPEGPageFilePickerCancelsThenSavesOriginal() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EH_RUN_NATIVE_FILE_SMOKE"] == "1",
                          "Run native Files export explicitly with synthetic offline data.")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let id = try XCTUnwrap(ProcessInfo.processInfo.environment["EH_FIXTURE_EXPORT_DESTINATION"])
        XCTAssertNotNil(UUID(uuidString: id))
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        // Left to right and 匹配屏幕. Plist values: a plain "0" reaches the app as a
        // string, which the reader settings ignore.
        app.launchArguments += ["-reading_direction", "<integer>0</integer>", "-page_scaling", "<integer>3</integer>"]
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_ENCODED_EXPORT"] = "1"
        app.launchEnvironment["EH_FIXTURE_NATIVE_EXPORT_TRACE"] = "1"
        app.launchEnvironment["EH_FIXTURE_EXPORT_DESTINATION"] = id
        app.launch()
        XCTAssertLessThan(app.frame.width, app.frame.height)
        let row = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.tapToPushScene(row)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8))
        read.tap()
        // Page 1 is the fixture's JPEG.
        XCTAssertTrue(app.waitForReaderPage("1/3", timeout: 8), app.debugDescription)
        XCTAssertTrue(app.readerImage(1).waitForExistence(timeout: 8))

        func showPicker() {
            app.openReaderPageMenu(at: CGVector(dx: 0.55, dy: 0.5))
            XCTAssertTrue(app.staticTexts["第 1 页"].exists)
            let save = app.buttons["保存到 …"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 6))
            save.tap()
            let filename = app.descendants(matching: .any).matching(NSPredicate(
                format: "value CONTAINS %@ OR label CONTAINS %@", "900010000031-1", "900010000031-1"
            )).firstMatch
            XCTAssertTrue(filename.waitForExistence(timeout: 8))
        }

        showPicker()
        let picker = app.descendants(matching: .any)["Browse View (Picker)"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        NativeFilesPickerRegression.cancel(in: app, picker: picker)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Fixture Files cancellations: 1"].waitForExistence(timeout: 5))
        // Cancelling hands the taps back to the reader.
        app.tapReaderRight()
        XCTAssertTrue(app.waitForReaderPage("2/3"), app.debugDescription)
        app.tapReaderLeft()
        XCTAssertTrue(app.waitForReaderPage("1/3"), app.debugDescription)
        showPicker()

        let back = app.buttons["BackButton"].firstMatch
        let historyBack = app.buttons["DOC.navBarButton.backInHistory"].firstMatch
        let local = app.cells.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND (label CONTAINS[c] %@ OR label CONTAINS[c] %@)",
            "DOC.sidebar.item.", "iPhone", "iPad")).firstMatch
        let inAppFolder = app.navigationBars.buttons.matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "EhViewer,")).firstMatch
        for _ in 0..<5 {
            if inAppFolder.exists || local.waitForExistence(timeout: 1) { break }
            if back.isHittable, back.isEnabled { back.tap() }
            else if historyBack.isHittable, historyBack.isEnabled { historyBack.tap() }
        }
        if !inAppFolder.exists {
            XCTAssertTrue(local.waitForExistence(timeout: 5))
            local.tap()
            let appFolder = app.cells.matching(NSPredicate(format: "label CONTAINS[c] %@", "EhViewer")).firstMatch
            XCTAssertTrue(appFolder.waitForExistence(timeout: 6))
            appFolder.tap()
        }
        let destination = app.cells.matching(NSPredicate(
            format: "label CONTAINS[c] %@", "export-fixture-" + id)).firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 8))
        let visible = (app.frame.height * 0.24)...(app.frame.height * 0.78)
        for _ in 0..<8 {
            let y = destination.frame.minY + destination.frame.height * 0.27
            if visible.contains(y) { break }
            if y > visible.upperBound { app.swipeUp() } else { app.swipeDown() }
        }
        XCTAssertTrue(visible.contains(destination.frame.minY + destination.frame.height * 0.27))
        destination.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.27)).tap()
        let selected = app.navigationBars.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "export-fixture-" + id)).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 6), "Files must enter the isolated destination before saving.")
        let save = app.buttons["DOCPicker.actionButton"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.tap()

        XCTAssertTrue(picker.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Fixture Files cancellations: 1"].exists, "Saving is not a cancellation.")
        XCTAssertEqual(app.readerProgressText, "1/3")
        showPanelOnceTheReaderTakesTaps(app)
        app.closeReader()
        XCTAssertTrue(read.waitForExistence(timeout: 5))
    }

    /// The export holds the reader's taps until Files reports back; retry the bottom-centre
    /// tap until the seek panel (and Back with it) shows.
    @MainActor private func showPanelOnceTheReaderTakesTaps(_ app: XCUIApplication) {
        let slider = app.sliders["reader-seek-slider"]
        for _ in 0..<3 where !slider.exists {
            app.tapReader(0.5, 0.8)
            _ = slider.waitForExistence(timeout: 2)
        }
        XCTAssertTrue(slider.exists, "The reader takes taps again after the export.")
    }
}

@MainActor enum NativeFilesPickerRegression {
    static func openLocalAppFolder(_ app: XCUIApplication) {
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

    static func tapVisibleFile(_ item: XCUIElement, in app: XCUIApplication) {
        let picker = app.descendants(matching: .any)["Browse View (Picker)"].firstMatch
        let collection = picker.collectionViews.firstMatch
        // Files only exposes a few rows at a time. A seeded item may be below
        // those rows when earlier tests have left other synthetic inputs.
        let grid = collection.exists ? collection : picker
        for _ in 0..<10 where !item.exists {
            let lower = grid.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.81))
            let upper = grid.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.30))
            lower.press(forDuration: 0.06, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTAssertTrue(item.waitForExistence(timeout: 8), app.debugDescription)
        let frame = app.frame
        let visible = (frame.height * 0.24)...(frame.height * 0.79)
        for _ in 0..<8 {
            let y = item.frame.minY + item.frame.height * 0.27
            if visible.contains(y) { break }
            let upward = y > visible.upperBound
            let start = grid.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: upward ? 0.76 : 0.29))
            let end = grid.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: upward ? 0.40 : 0.62))
            start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.18)
        }
        let y = item.frame.minY + item.frame.height * 0.27
        XCTAssertTrue(visible.contains(y), "The selected tile is not clear of the Files tab bar.")
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.27)).tap()
    }

    static func cancel(in app: XCUIApplication, picker: XCUIElement) {
        // Files remembers its last directory. The exposed Cancel proxy may
        // be behind folder navigation, so prefer the native Browse button.
        let cancellation = NSPredicate(format: "label IN %@", ["取消", "Cancel"])
        let browseCancel = picker.navigationBars.buttons.matching(cancellation).firstMatch
        let shellCancel = app.buttons.matching(cancellation).firstMatch
        // iOS 27 exposes the picker's Cancel as a plain element, not a button.
        let elementCancel = app.otherElements.matching(cancellation).firstMatch
        let back = picker.buttons["BackButton"].firstMatch
        let historyBack = picker.buttons["DOC.navBarButton.backInHistory"].firstMatch
        func usable(_ button: XCUIElement) -> Bool {
            button.exists && button.isEnabled && button.isHittable
        }
        let accessibleControl = NSPredicate { _, _ in
            (browseCancel.exists && browseCancel.isEnabled)
                || [shellCancel, back, historyBack].contains(where: usable)
                || (elementCancel.exists && !elementCancel.frame.isEmpty)
        }
        for _ in 0..<6 {
            // Folder transitions may expose the next Back button in the tree
            // before it has a usable target; wait for the native UI to settle.
            let ready = XCTNSPredicateExpectation(predicate: accessibleControl, object: nil)
            guard XCTWaiter.wait(for: [ready], timeout: 4) == .completed else { break }
            if browseCancel.exists, browseCancel.isEnabled {
                browseCancel.tap()
                return
            }
            if usable(shellCancel) {
                shellCancel.tap()
                return
            }
            if elementCancel.exists, !elementCancel.frame.isEmpty {
                tapRemoteCancel(elementCancel, in: app)
                return
            }
            guard let previous = [back, historyBack].first(where: usable) else { break }
            previous.tap()
        }
        if elementCancel.exists, !elementCancel.frame.isEmpty {
            tapRemoteCancel(elementCancel, in: app)
            return
        }
        if picker.exists {
            // Swiping the sheet away cancels the picker the same way its Cancel does.
            let top = picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02))
            top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            if picker.waitForNonExistence(timeout: 4) { return }
        }
        XCTFail("No native Files Cancel action: \(app.debugDescription)")
    }

    /// The picker's Cancel lives in its remote view, which XCTest cannot hit-test. At compact
    /// width iOS 27 folds it into the view-options menu: the control opens that menu, whose
    /// last item (an xmark) is the actual Cancel. Without it the menu and picker stay open.
    private static func tapRemoteCancel(_ control: XCUIElement, in app: XCUIApplication) {
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let menuCancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"]))
            .containing(.image, identifier: "xmark").firstMatch
        if menuCancel.waitForExistence(timeout: 2), !menuCancel.frame.isEmpty {
            menuCancel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }
}
