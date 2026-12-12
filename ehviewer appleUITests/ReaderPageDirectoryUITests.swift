import XCTest
import UIKit

final class ReaderPageDirectoryUITests: XCTestCase {
    @MainActor func testUncachedLatePageUsesActualPreviewBatchAndRendersAfterJump() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launchEnvironment["EH_FIXTURE_DEEP_READER_DIRECTORY"] = "1"
        app.launchEnvironment["EH_FIXTURE_PREVIEW_ROUTE_TEST"] = "1"
        app.launchArguments += ["-reading_direction", "<integer>0</integer>"]
        app.launch()

        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        app.tapToPushScene(gallery)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 7))
        read.tap()

        // 阅读 resumes on the saved page 29 of 40.
        XCTAssertTrue(waitForShownPage(app, 29), "Expected decoded artwork for page 29.")
        // The seek bar is Android's only jump. Page 40 is in the last preview batch (eight a batch here).
        app.seekReader(to: 1)
        XCTAssertTrue(waitForShownPage(app, 40), "Expected decoded artwork for page 40.")

        app.tapReaderLeft()
        XCTAssertTrue(waitForShownPage(app, 39), "Expected decoded artwork for page 39.")
    }

    @MainActor func testPreviewGridsResizeAndKeepWideAndBoundaryImagesUncropped() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        func open(_ size: Int) -> (XCUIApplication, CGFloat, CGFloat) {
            let app = XCUIApplication()
            app.startsFromReaderDefaults()
            app.launchEnvironment["EH_FIXTURE_PREVIEW_THUMB_SIZE"] = String(size)
            app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
            app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
            app.launchEnvironment["EH_FIXTURE_DEEP_READER_DIRECTORY"] = "1"
            app.launchEnvironment["EH_FIXTURE_PREVIEW_ASPECT"] = "1"
            app.launch()
            let gallery = app.galleryRow(titled: "Synthetic Gallery")
            XCTAssertTrue(gallery.waitForExistence(timeout: 10))
            app.tapToPushScene(gallery)
            let all = app.buttons["gallery-detail-all-previews"].firstMatch
            let detailFirst = app.buttons["gallery-detail-preview-1"].firstMatch
            // Short held drags. Android's only 查看更多预览 is the footer under the grid
            // (gallery_detail_previews.xml), so measure the first cell before reaching it.
            func drag() {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                    .press(forDuration: 0.05,
                           thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                           withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            for _ in 0..<8 where !detailFirst.isHittable { drag() }
            XCTAssertTrue(detailFirst.isHittable, app.debugDescription)
            let detailWidth = detailFirst.frame.width
            for _ in 0..<16 where !all.isHittable { drag() }
            XCTAssertTrue(all.isHittable, app.debugDescription)
            app.tapToPushScene(all)
            let fullFirst = app.buttons["gallery-preview-image-1"]
            XCTAssertTrue(fullFirst.waitForExistence(timeout: 6))
            XCTAssertTrue(fullFirst.isHittable)
            return (app, detailWidth, fullFirst.frame.width)
        }
        let (large, detailLarge, fullLarge) = open(2)
        large.terminate()
        let (small, detailSmall, fullSmall) = open(0)
        XCTAssertGreaterThan(detailLarge, detailSmall * 1.3)
        XCTAssertGreaterThan(fullLarge, fullSmall * 1.3)

        let wide = small.buttons["gallery-preview-image-1"].frame
        let portrait = small.buttons["gallery-preview-image-2"].frame
        let boundary = small.buttons["gallery-preview-image-3"].frame
        let screenshotSize = small.frame.size
        func pixel(_ image: CGImage, _ tile: CGRect, y: CGFloat) -> (UInt8, UInt8, UInt8)? {
            // All three are in the top row. A cropped image can extend its
            // button's AX frame outside the visible clip; use the fitted
            // tile's row origin as the shared visual boundary.
            let point = CGPoint(x: tile.midX, y: wide.minY + wide.width / 0.667 * y)
            guard let crop = image.cropping(to: CGRect(
                x: floor(point.x * CGFloat(image.width) / screenshotSize.width),
                y: floor(point.y * CGFloat(image.height) / screenshotSize.height), width: 1, height: 1
            )) else { return nil }
            var rgba = [UInt8](repeating: 0, count: 4)
            let success = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                              bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            return success ? (rgba[0], rgba[1], rgba[2]) : nil
        }
        func cyan(_ rgb: (UInt8, UInt8, UInt8)?) -> Bool {
            guard let (r, g, b) = rgb else { return false }
            return r < 45 && g > 185 && b > 185
        }
        func green(_ rgb: (UInt8, UInt8, UInt8)?) -> Bool {
            guard let (r, g, b) = rgb else { return false }
            return r < 45 && g > 185 && b < 60
        }
        func blue(_ rgb: (UInt8, UInt8, UInt8)?) -> Bool {
            guard let (r, g, b) = rgb else { return false }
            return r < 45 && g < 65 && b > 185
        }
        var sampled: CGImage?
        for _ in 0..<8 {
            let image = UIImage(data: small.screenshot().pngRepresentation)?.cgImage
            if let image, cyan(pixel(image, wide, y: 0.5)),
               green(pixel(image, portrait, y: 0.5)), blue(pixel(image, boundary, y: 0.5)) {
                sampled = image
                break
            }
        }
        let image = try XCTUnwrap(sampled, "The offline images must actually render before sampling.")
        XCTAssertFalse(cyan(pixel(image, wide, y: 0.08)), "Wide art must fit the cell instead of filling it.")
        let portraitEdge = pixel(image, portrait, y: 0.035)
        XCTAssertTrue(green(portraitEdge), "Center-crop must remove the thin red edge: \(String(describing: portraitEdge)).")
        XCTAssertFalse(blue(pixel(image, boundary, y: 0.035)), "The exact 0.8 boundary must fit.")
    }

    @MainActor func testGalleryNumericJumpSkipsUnavailableBatchesAndOpensCorrectArtwork() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launchEnvironment["EH_FIXTURE_DEEP_READER_DIRECTORY"] = "1"
        app.launchEnvironment["EH_FIXTURE_PREVIEW_ROUTE_TEST"] = "1"
        app.launchEnvironment["EH_FIXTURE_GRID_DIRECT_JUMP"] = "1"
        app.launchEnvironment["EH_FIXTURE_GRID_READER_HANDOFF"] = "1"
        app.launchArguments += ["-reading_direction", "<integer>0</integer>"]
        app.launch()

        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        app.tapToPushScene(gallery)
        let all = app.buttons["gallery-detail-all-previews"].firstMatch
        for _ in 0..<8 where !all.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(all.isHittable, app.debugDescription)
        app.tapToPushScene(all)
        let first = app.buttons["gallery-preview-image-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 7))
        let anchor = first.frame.minY

        func jump(to page: String) {
            app.buttons["gallery-preview-image-open"].tap()
            // The app's one AlertDialog family (EhTextFieldDialog), focused when it opens.
            let field = app.textFields["gallery-preview-image-field"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.typeText(page)
            app.buttons["gallery-preview-image-jump"].firstMatch.tap()
        }

        // Batch 4 (one-based) is deliberately slow on its first request.
        jump(to: "25")
        let dismiss = app.buttons["gallery-preview-jump-dismiss"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 5))
        XCTAssertEqual(dismiss.label, "取消")
        dismiss.tap()
        XCTAssertTrue(first.isHittable)
        XCTAssertEqual(first.frame.minY, anchor, accuracy: 3)

        // The intervening batches are unavailable. Batches must not be scanned.
        jump(to: "34")
        let target = app.buttons["gallery-preview-image-34"]
        XCTAssertTrue(target.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(target.isHittable)
        target.tap()
        XCTAssertTrue(waitForShownPage(app, 34), "A preview thumbnail opens the reader at its page.")
        app.closeReader()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertTrue(target.isHittable)
    }

    @MainActor func testGalleryPreviewBatchJumpCancelAndOpenExactImage() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.startsFromReaderDefaults()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_DEEP_READER_DIRECTORY"] = "1"
        app.launch()
        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 10), app.debugDescription)
        app.tapToPushScene(gallery)
        let all = app.buttons["gallery-detail-all-previews"].firstMatch
        for _ in 0..<8 where !all.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(all.isHittable, app.debugDescription)
        let detailAnchor = all.frame.minY
        app.tapToPushScene(all)
        let first = app.buttons["gallery-preview-image-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 7))
        let open = app.buttons["gallery-preview-batch-open"]
        let slider = app.sliders["gallery-preview-batch-slider"]
        let apply = app.buttons["gallery-preview-batch-apply"]
        // The 跳页 AlertDialog has only OK; a tap outside it cancels (GalleryPreviewsScene).
        let cancel = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
        open.tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: 1)
        cancel.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
        XCTAssertTrue(first.isHittable, "Cancelling the draft cannot move the original grid.")
        open.tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: 1)
        apply.tap()
        let page33 = app.buttons["gallery-preview-image-33"]
        XCTAssertTrue(page33.waitForExistence(timeout: 8), app.debugDescription)
        // The jump scrolls with an animation once the batch arrives; the tap below proves it is live.
        let shown = NSPredicate { _, _ in page33.frame.minY >= 0 && page33.frame.maxY <= app.frame.maxY }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 5),
                       .completed, app.debugDescription)
        XCTAssertFalse(first.exists)
        open.tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        XCTAssertEqual(slider.value as? String, "第 5 批")
        cancel.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 5))
        page33.tap()
        XCTAssertTrue(waitForShownPage(app, 33), "A preview thumbnail opens the reader at its page.")
        app.closeReader()
        XCTAssertTrue(page33.waitForExistence(timeout: 5))
        XCTAssertTrue(page33.isHittable)
        XCTAssertEqual(app.sceneTitle.label, "画廊预览", app.debugDescription)
        app.popScene()
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(all.isHittable, app.debugDescription)
        XCTAssertEqual(all.frame.minY, detailAnchor, accuracy: 3)
        app.tapToPushScene(all)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.isHittable)
    }

    /// Waits until `page` of the 40-page fixture is current, loaded and on screen.
    @MainActor private func waitForShownPage(_ app: XCUIApplication, _ page: Int) -> Bool {
        let image = app.readerImage(page)
        let shown = NSPredicate { _, _ in
            app.readerProgressText == "\(page)/40" && image.exists
                && (image.value as? String) == "已加载" && image.isHittable
        }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 9) == .completed
    }
}
