import XCTest
import UIKit

final class ReaderPageDirectoryUITests: XCTestCase {
    @MainActor func testUncachedLatePageUsesActualPreviewBatchAndRendersAfterJump() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launchEnvironment["EH_FIXTURE_DEEP_READER_DIRECTORY"] = "1"
        app.launchEnvironment["EH_FIXTURE_PREVIEW_ROUTE_TEST"] = "1"
        app.launchArguments += ["-reading_direction", "0"]
        app.launch()

        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        app.tapToPushScene(gallery)
        let read = app.topScene.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 7))
        read.tap()

        func expectVisibleArtwork(_ page: Int) {
            let image = app.staticTexts["reader-zoom-page-\(page)"].firstMatch
            let shown = NSPredicate { _, _ in image.exists && image.isHittable }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)],
                                          timeout: 9), .completed, "Expected decoded artwork for page \(page).")
        }
        expectVisibleArtwork(29)
        let directory = app.buttons["reader-pages"]
        if !directory.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60)).tap() }
        XCTAssertTrue(directory.waitForExistence(timeout: 5))
        directory.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 29 页"].waitForExistence(timeout: 5))
        let nextBatch = app.buttons["34"].firstMatch
        for _ in 0..<5 where !nextBatch.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(nextBatch.isHittable)
        nextBatch.tap()
        expectVisibleArtwork(34)

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.50)).tap()
        expectVisibleArtwork(33)
    }

    @MainActor func testPreviewGridsResizeAndKeepWideAndBoundaryImagesUncropped() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        func open(_ size: Int) -> (XCUIApplication, CGFloat, CGFloat) {
            let app = XCUIApplication()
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
            // Short held drags: a swipe's momentum carries tall previews past the link above them.
            for _ in 0..<16 where !detailFirst.isHittable || !all.isHittable {
                let up = !all.exists || all.frame.minY > app.frame.midY
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 : 0.4))
                    .press(forDuration: 0.05,
                           thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.5 : 0.6)),
                           withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            XCTAssertTrue(detailFirst.isHittable, app.debugDescription)
            XCTAssertTrue(all.isHittable)
            let detailWidth = detailFirst.frame.width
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
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_READER_GESTURES"] = "1"
        app.launchEnvironment["EH_FIXTURE_DEEP_READER_DIRECTORY"] = "1"
        app.launchEnvironment["EH_FIXTURE_PREVIEW_ROUTE_TEST"] = "1"
        app.launchEnvironment["EH_FIXTURE_GRID_DIRECT_JUMP"] = "1"
        app.launchEnvironment["EH_FIXTURE_GRID_READER_HANDOFF"] = "1"
        app.launchArguments += ["-reading_direction", "0"]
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
            let alert = app.alerts["跳转至预览页"]
            XCTAssertTrue(alert.waitForExistence(timeout: 5))
            let field = alert.textFields.firstMatch
            field.tap()
            field.typeText(page)
            alert.buttons["跳转"].tap()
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
        let image = app.staticTexts["reader-zoom-page-34"].firstMatch
        let shown = NSPredicate { _, _ in image.exists && image.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)],
                                      timeout: 9), .completed)
        let close = app.buttons["reader-close"]
        if !close.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60)).tap() }
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertTrue(target.isHittable)
    }

    @MainActor func testGalleryPreviewBatchJumpCancelAndOpenExactImage() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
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
        let cancel = app.buttons["gallery-preview-batch-cancel"]
        open.tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: 1)
        cancel.tap()
        XCTAssertTrue(first.isHittable, "Cancelling the draft cannot move the original grid.")
        open.tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: 1)
        apply.tap()
        let page33 = app.buttons["gallery-preview-image-33"]
        XCTAssertTrue(page33.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(page33.isHittable)
        XCTAssertFalse(first.exists)
        open.tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        XCTAssertEqual(slider.value as? String, "第 5 批")
        cancel.tap()
        page33.tap()

        let directory = app.buttons["reader-pages"]
        if !directory.waitForExistence(timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.65)).tap()
        }
        XCTAssertTrue(directory.waitForExistence(timeout: 4))
        directory.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 33 页"].waitForExistence(timeout: 5))
        app.buttons["完成"].firstMatch.tap()
        let close = app.buttons["reader-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(page33.waitForExistence(timeout: 5))
        XCTAssertTrue(page33.isHittable)
        XCTAssertTrue(app.sceneTitle.label.hasPrefix("预览"), app.debugDescription)
        app.popScene()
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(all.isHittable, app.debugDescription)
        XCTAssertEqual(all.frame.minY, detailAnchor, accuracy: 3)
        app.tapToPushScene(all)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.isHittable)
    }

    @MainActor func testDirectoryUsesLocalThumbnailsAndJumpsInsideTheSameReader() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        // Offer the gallery's preview assets too: a real downloaded page must take precedence.
        app.launchEnvironment["EH_FIXTURE_STATIC_PREVIEWS"] = "1"
        app.launch()
        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        app.tapToPushScene(gallery)
        let read = app.buttons["gallery-detail-read"]
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.tap()

        let directory = app.buttons["reader-pages"]
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.65))
        if !directory.waitForExistence(timeout: 4) { center.tap() }
        XCTAssertTrue(directory.waitForExistence(timeout: 4))
        directory.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 1 页"].waitForExistence(timeout: 5))

        let second = app.buttons["2"].firstMatch
        let drawsLocalThumb = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "本地缩略图"), object: second
        )
        XCTAssertEqual(XCTWaiter.wait(for: [drawsLocalThumb], timeout: 8), .completed)
        XCTAssertTrue(second.isHittable)
        second.tap()

        if !directory.waitForExistence(timeout: 3) { center.tap() }
        XCTAssertTrue(directory.waitForExistence(timeout: 4))
        directory.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForExistence(timeout: 5))
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 2 页"].waitForNonExistence(timeout: 5))
        let close = app.buttons["reader-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(read.waitForExistence(timeout: 6))
    }

    @MainActor func testLaterDirectoryBatchCanBeClosedWithoutJumpingAndReopened() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LOCAL_READER"] = "1"
        app.launchEnvironment["EH_FIXTURE_STATIC_PREVIEWS"] = "1"
        app.launchEnvironment["EH_FIXTURE_DEEP_READER_DIRECTORY"] = "1"
        app.launch()
        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        app.tapToPushScene(gallery)
        let read = app.buttons["gallery-detail-read"]
        XCTAssertTrue(read.waitForExistence(timeout: 6))
        read.tap()

        let directory = app.buttons["reader-pages"]
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.65))
        func openDirectory(on page: Int) {
            if !directory.waitForExistence(timeout: 3) { center.tap() }
            XCTAssertTrue(directory.waitForExistence(timeout: 4))
            directory.tap()
            XCTAssertTrue(app.navigationBars["跳转到第 \(page) 页"].waitForExistence(timeout: 5))
        }

        openDirectory(on: 29)
        let current = app.buttons["29"].firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 4))
        XCTAssertTrue(current.isHittable, "Opening the directory should scroll to the current page")
        XCTAssertEqual(current.value as? String, "等待缩略图")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["跳转到第 29 页"].waitForNonExistence(timeout: 5))

        openDirectory(on: 29)
        let next = app.buttons["30"].firstMatch
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "目录预览已定位"), object: next)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 8), .completed)
        XCTAssertTrue(next.isHittable)
        next.tap()
        openDirectory(on: 30)
    }
}
