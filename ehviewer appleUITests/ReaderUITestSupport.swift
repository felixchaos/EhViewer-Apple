import XCTest

/// The reader as ported from Android GalleryActivity (docs/android-spec/reader.md).
///
/// It opens with nothing over the page. The info header (`reader-hud-progress`, "N/M")
/// is always there unless 显示进度 is off. Tap zones, by screen thirds:
/// - left / right third: turn the page at once (left is "next" only in RTL);
/// - top centre: 菜单 (`reader-menu`), whose changes apply only on 确定 (`reader-menu-ok`);
/// - bottom centre: the seek panel (`reader-seek-slider`), the auto-turn button
///   (`reader-auto-page-toggle`) and Back (`reader-close`); they hide after 3 s.
/// A long press opens "第 N 页" with 刷新 / 分享 / 保存 / 保存到 ….
/// Loaded pages are `reader-image-N` (1-based), with `reader-page-N` around each.
extension XCUIApplication {
    /// Starts this test's first launch from the reader's default settings (EhOfflineUIFixture.seed);
    /// relaunches of the same app object keep what the test changed.
    func startsFromReaderDefaults() {
        if launchEnvironment["EH_FIXTURE_READER_DEFAULTS"] == nil {
            launchEnvironment["EH_FIXTURE_READER_DEFAULTS"] = UUID().uuidString
        }
        // Temporary, with EhReaderBisect: `TEST_RUNNER_EH_CENSUS=1` runs the reader's tests with
        // the diagnostics' call census on and layout requests put off, as on a looping device.
        if ProcessInfo.processInfo.environment["EH_CENSUS"] == "1" {
            launchEnvironment["EH_FIXTURE_CENSUS"] = "1"
            launchEnvironment["EH_FIXTURE_DEFER_LAYOUT"] = "1"
        }
    }

    /// A loaded page image of the open reader (1-based).
    func readerImage(_ page: Int) -> XCUIElement {
        images["reader-image-\(page)"]
    }

    /// Any loaded page image of the open reader.
    var anyReaderImage: XCUIElement {
        images.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reader-image-")).firstMatch
    }

    /// The reader's always-on `N/M` header.
    var readerProgress: XCUIElement { staticTexts["reader-hud-progress"] }

    /// The current `N/M`, or nil while the header is hidden.
    var readerProgressText: String? {
        readerProgress.exists ? readerProgress.label : nil
    }

    /// Waits until a reader is on screen (its header shows a page count).
    @discardableResult
    func waitForReader(timeout: TimeInterval = 8) -> Bool {
        readerProgress.waitForExistence(timeout: timeout)
    }

    /// Waits for the header to read `text`, such as "2/3".
    @discardableResult
    func waitForReaderPage(_ text: String, timeout: TimeInterval = 5) -> Bool {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", text), object: readerProgress)
        return XCTWaiter.wait(for: [match], timeout: timeout) == .completed
    }

    /// Taps the reader at a normalized point of the window.
    func tapReader(_ x: CGFloat, _ y: CGFloat) {
        coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    /// Taps the right third (the next page left to right, the previous one right to left).
    func tapReaderRight() { tapReader(0.9, 0.5) }

    /// Taps the left third (the previous page left to right, the next one right to left).
    func tapReaderLeft() { tapReader(0.1, 0.5) }

    // MARK: Seek panel and Back

    /// Shows the seek panel (and Back with it) if it is hidden.
    func showReaderPanel(file: StaticString = #filePath, line: UInt = #line) {
        let slider = sliders["reader-seek-slider"]
        // A tap that stops a running page animation is not a tap (Android PLM:426-431), so a
        // tap right after a turn, settle or pinch can be spent; one more tap then shows it.
        for _ in 0..<2 where !slider.exists {
            tapReader(0.5, 0.8)
            if slider.waitForExistence(timeout: 2) { break }
        }
        XCTAssertTrue(slider.exists, "The bottom-centre tap shows the seek panel.", file: file, line: line)
    }

    /// Shows the panel with its whole 3 s ahead. One that is already up is left to hide on its
    /// own first: a tap near the end of its 3 s can land just after it hides and show it
    /// again, or hide it just as a later tap reaches for Back.
    func showFreshReaderPanel(file: StaticString = #filePath, line: UInt = #line) {
        let slider = sliders["reader-seek-slider"]
        if slider.exists {
            XCTAssertTrue(slider.waitForNonExistence(timeout: 4), "The panel hides after 3 s.", file: file, line: line)
        }
        showReaderPanel(file: file, line: line)
    }

    /// Drags the seek bar to a normalized position; the reader jumps on release.
    func seekReader(to position: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        showFreshReaderPanel(file: file, line: line)
        let slider = sliders["reader-seek-slider"]
        let currentLabel = staticTexts["reader-seek-current-page"]
        let lastLabel = staticTexts["reader-seek-last-page"]
        guard let current = Int(currentLabel.label), let total = Int(lastLabel.label), total > 1 else {
            slider.adjust(toNormalizedSliderPosition: position)
            return
        }
        let last = total - 1
        let target = Int((min(1, max(0, position)) * CGFloat(last)).rounded())
        guard target != current - 1 else { return }
        // Right to left the bar is mirrored (its 1 sits on the right). XCTest's adjust assumes a
        // left-to-right thumb and would press the bare track, which a slider ignores; drag the
        // thumb from where the current page puts it instead.
        let rtl = lastLabel.frame.midX < currentLabel.frame.midX
        let thumb: CGFloat = 14
        let width = slider.frame.width
        func x(_ value: Int) -> CGFloat {
            let ltr = thumb + (width - 2 * thumb) * CGFloat(value) / CGFloat(last)
            return rtl ? width - ltr : ltr
        }
        let origin = slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        origin.withOffset(CGVector(dx: x(current - 1), dy: 0))
            .press(forDuration: 0.2, thenDragTo: origin.withOffset(CGVector(dx: x(target), dy: 0)))
    }

    /// Closes the reader with its Back arrow, which shows with the seek panel.
    func closeReader(file: StaticString = #filePath, line: UInt = #line) {
        let close = buttons["reader-close"]
        showFreshReaderPanel(file: file, line: line)
        XCTAssertTrue(close.waitForExistence(timeout: 2), file: file, line: line)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6), "The reader closes.", file: file, line: line)
        XCTAssertTrue(readerProgress.waitForNonExistence(timeout: 6), "The reader closes.", file: file, line: line)
    }

    /// Closes the reader with a swipe from the leading screen edge.
    func swipeReaderClosed() {
        let start = coordinate(withNormalizedOffset: CGVector(dx: 0.006, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)),
                    withVelocity: .fast, thenHoldForDuration: 0)
    }

    // MARK: 菜单

    var readerMenu: XCUIElement { descendants(matching: .any)["reader-menu"].firstMatch }

    /// Opens 菜单 with the top-centre zone.
    func openReaderMenu(file: StaticString = #filePath, line: UInt = #line) {
        if !readerMenu.exists { tapReader(0.5, 0.2) }
        XCTAssertTrue(readerMenu.waitForExistence(timeout: 3), "The top-centre tap opens 菜单.", file: file, line: line)
    }

    /// Applies the menu with 确定.
    func applyReaderMenu(file: StaticString = #filePath, line: UInt = #line) {
        let ok = buttons["reader-menu-ok"]
        XCTAssertTrue(ok.waitForExistence(timeout: 3), file: file, line: line)
        revealInReaderMenu(ok, file: file, line: line)
        ok.tap()
        XCTAssertTrue(readerMenu.waitForNonExistence(timeout: 3), file: file, line: line)
    }

    /// Dismisses the menu without applying it (a tap outside the card).
    func dismissReaderMenu(file: StaticString = #filePath, line: UInt = #line) {
        tapReader(0.5, 0.97)
        XCTAssertTrue(readerMenu.waitForNonExistence(timeout: 3), file: file, line: line)
    }

    /// Scrolls 菜单's rows until `element` can be tapped. In landscape the dialog shows only a
    /// few rows (IndicatingScrollView), so it may take a dozen drags of half the card.
    func revealInReaderMenu(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        // isHittable is true for a row clipped by the scroll view, so compare frames: the row
        // must sit between the title and the button bar.
        let title = readerMenu.staticTexts["菜单"].firstMatch
        let ok = buttons["reader-menu-ok"].firstMatch
        func reachable() -> Bool {
            guard element.exists else { return false }
            if element.identifier == "reader-menu-ok" { return element.isHittable }
            let row = element.frame
            let top = title.exists ? title.frame.maxY : readerMenu.frame.minY
            let bottom = ok.exists ? ok.frame.minY : readerMenu.frame.maxY
            return row.minY >= top - 1 && row.maxY <= bottom + 1
        }
        for _ in 0..<12 where !reachable() {
            let card = readerMenu.frame
            let origin = coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: card.midX - frame.minX, dy: card.minY - frame.minY + card.height * 0.68))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -card.height * 0.45)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(reachable(), "\(element) is in the menu.", file: file, line: line)
    }

    /// A menu switch, by its id: keep-screen-on, show-clock, show-progress, show-battery,
    /// page-interval, volume-page, reverse-volume, fullscreen, custom-lightness.
    func readerMenuSwitch(_ id: String) -> XCUIElement {
        switches["reader-menu-\(id)"].firstMatch
    }

    /// Turns a menu switch on or off (the menu must be open; apply it afterwards).
    func setReaderMenuSwitch(_ id: String, _ on: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = readerMenuSwitch(id)
        XCTAssertTrue(toggle.waitForExistence(timeout: 3), file: file, line: line)
        revealInReaderMenu(toggle, file: file, line: line)
        func isOn() -> Bool { (toggle.value as? String) == "1" }
        if isOn() != on {
            // A SwiftUI Toggle's switch sits at its trailing edge.
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        let match = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in isOn() == on }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 2), .completed, "\(id) is \(on ? "on" : "off")",
                       file: file, line: line)
    }

    /// Picks an option of a menu picker (the menu must be open; apply it afterwards).
    /// Ids and options: screen-rotation (系统默认, 竖屏, 横屏), direction (从左至右, 从右至左, 从上至下),
    /// page-scaling (原始尺寸, 匹配宽度, 匹配长度, 匹配屏幕, 固定缩放),
    /// start-position (左上角, 右上角, 左下角, 右下角, 中心).
    func pickReaderMenu(_ id: String, _ option: String, file: StaticString = #filePath, line: UInt = #line) {
        let picker = buttons["reader-menu-\(id)"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 3), file: file, line: line)
        revealInReaderMenu(picker, file: file, line: line)
        if picker.label.contains(option) { return }
        picker.tap()
        let item = buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", option, "reader-menu-\(id)"))
            .firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3), "\(option) is offered for \(id).", file: file, line: line)
        item.tap()
        let picked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", option), object: picker)
        XCTAssertEqual(XCTWaiter.wait(for: [picked], timeout: 3), .completed, file: file, line: line)
    }

    /// Sets 自动翻页(秒), 0–15 (the menu must be open; apply it afterwards).
    func setReaderMenuAutoPageInterval(_ seconds: Int, file: StaticString = #filePath, line: UInt = #line) {
        let slider = sliders["reader-menu-auto-page-interval"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 3), file: file, line: line)
        revealInReaderMenu(slider, file: file, line: line)
        // XCTest lands a slider exactly only at its ends; in between it can be a step off.
        precondition(seconds == 0 || seconds == 15, "Use 0 or 15 seconds: only the slider's ends are exact.")
        slider.adjust(toNormalizedSliderPosition: seconds == 0 ? 0 : 1)
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", "\(seconds) "),
                                              object: slider)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 2), .completed,
                       "自动翻页 reads \(seconds) 秒, not \(String(describing: slider.value)).", file: file, line: line)
    }

    // MARK: Page menu

    /// Long-presses the page to open "第 N 页" (刷新 / 分享 / 保存 / 保存到 …).
    func openReaderPageMenu(at point: CGVector = CGVector(dx: 0.5, dy: 0.5),
                            file: StaticString = #filePath, line: UInt = #line) {
        coordinate(withNormalizedOffset: point).press(forDuration: 1)
        let title = staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "第 ", " 页"))
            .firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3), "A long press opens the page menu.", file: file, line: line)
    }
}
