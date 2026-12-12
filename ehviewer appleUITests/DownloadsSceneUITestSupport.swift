import XCTest

/// 下载 as ported from Android DownloadsScene (docs/android-spec/library.md §B): a Toolbar titled
/// "<标签 or 默认>(<条数>)" with the sort-filter menu (`downloads-sort-filter`), 全部开始, and the
/// overflow menu (`downloads-overflow`, which holds 全部停止 below 500pt); cards `download-card-<gid>` in `downloads-grid`
/// (tap reads, the cover `download-cover-<gid>` opens detail, a long press selects); a FAB whose
/// primary enters and leaves selection, its mini column showing only while selecting; and the
/// 下载标签 drawer, which only a swipe in from the right edge opens.
extension XCUIApplication {
    /// The download card in the top scene whose title contains `title` (imports carry 📦 / 📁).
    @MainActor func downloadCard(titled title: String) -> XCUIElement {
        topScene.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier MATCHES %@", "download-card--?[0-9]+"))
            .containing(NSPredicate(format: "label CONTAINS %@", title))
            .firstMatch
    }

    /// The download grid of the top scene.
    @MainActor var downloadsGrid: XCUIElement {
        topScene.scrollViews["downloads-grid"].firstMatch
    }

    // MARK: Selection (the primary FAB)

    /// Whether 下载 is selecting: the primary FAB reads 收起操作 while its column is open.
    @MainActor var isSelectingDownloads: Bool {
        topScene.buttons["fab-primary"].firstMatch.label == "收起操作"
    }

    /// Enters or leaves selection with the primary FAB (DownloadsScene.onClickPrimaryFab).
    @MainActor func setDownloadSelection(_ selecting: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let primary = topScene.buttons["fab-primary"].firstMatch
        XCTAssertTrue(primary.waitForExistence(timeout: 8), debugDescription, file: file, line: line)
        guard isSelectingDownloads != selecting else { return }
        primary.tap()
        let label = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", selecting ? "收起操作" : "批量操作"),
                                              object: primary)
        XCTAssertEqual(XCTWaiter.wait(for: [label], timeout: 3), .completed, debugDescription, file: file, line: line)
        // The minis take touches once the primary's morph and the column's fade are done.
        if selecting { _ = XCTWaiter.wait(for: [XCTestExpectation(description: "FAB column animation")], timeout: 0.8) }
    }

    // MARK: 下载标签 drawer

    /// Swipes in from the right edge of 下载, the only way Android opens 下载标签. The FAB sits
    /// 3 pt in from that edge (corner_fab_margin_download_right); the swipe stays above it.
    @MainActor func swipeInDownloadLabels() {
        let fab = topScene.buttons["fab-primary"].firstMatch
        let trailing = fab.exists && fab.frame.width > 0 ? min(frame.maxX, fab.frame.maxX + 3) : frame.maxX
        let origin = coordinate(withNormalizedOffset: .zero)
        // Mid-height: below the header, above the FAB, and clear of the fast-scroll thumb at the top.
        let y = frame.height * 0.5
        let start = origin.withOffset(CGVector(dx: trailing - frame.minX - 6, dy: y))
        let end = origin.withOffset(CGVector(dx: trailing - frame.minX - 220, dy: y))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.1)
    }

    @MainActor func openDownloadLabels(file: StaticString = #filePath, line: UInt = #line) {
        let defaultRow = buttons["downloads-label-default"].firstMatch
        if !defaultRow.exists {
            XCTAssertTrue(topScene.buttons["fab-primary"].firstMatch.waitForExistence(timeout: 10),
                          debugDescription, file: file, line: line)
            swipeInDownloadLabels()
        }
        XCTAssertTrue(defaultRow.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: defaultRow)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 3), .completed, debugDescription, file: file, line: line)
    }

    /// Closes the drawer with a tap on the scrim beside it.
    @MainActor func closeDownloadLabels(file: StaticString = #filePath, line: UInt = #line) {
        let scrim = buttons["gallery-right-drawer-scrim"].firstMatch
        XCTAssertTrue(scrim.waitForExistence(timeout: 3), debugDescription, file: file, line: line)
        scrim.tap()
        XCTAssertTrue(buttons["downloads-label-default"].firstMatch.waitForNonExistence(timeout: 5),
                      debugDescription, file: file, line: line)
    }

    /// Shows a label's downloads from the drawer: `downloads-label-default` (默认) or
    /// `downloads-label-<name>`. `count` checks the number the row shows.
    @MainActor func showDownloadLabel(_ id: String, count: Int? = nil,
                                      file: StaticString = #filePath, line: UInt = #line) {
        openDownloadLabels(file: file, line: line)
        let row = buttons[id].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        // A reused simulator keeps earlier tests' labels; scroll the drawer, stopping on lift.
        let column = buttons["downloads-label-default"].firstMatch.frame.midX - frame.minX
        let origin = coordinate(withNormalizedOffset: .zero)
        for _ in 0..<12 where !row.isHittable {
            origin.withOffset(CGVector(dx: column, dy: frame.height * 0.8))
                .press(forDuration: 0.08, thenDragTo: origin.withOffset(CGVector(dx: column, dy: frame.height * 0.3)),
                       withVelocity: .slow, thenHoldForDuration: 0.18)
        }
        XCTAssertTrue(row.isHittable, debugDescription, file: file, line: line)
        if let count {
            XCTAssertTrue(row.label.hasSuffix(count.formatted()), row.label, file: file, line: line)
        }
        // The shown label's row does nothing (DownloadLabelDraw); the scrim closes instead.
        if row.isSelected {
            closeDownloadLabels(file: file, line: line)
        } else {
            row.tap()
            XCTAssertTrue(buttons["gallery-right-drawer-scrim"].firstMatch.waitForNonExistence(timeout: 6),
                          debugDescription, file: file, line: line)
        }
    }

    /// Opens the drawer's gear, 下载标签 settings (DownloadLabelsScene), as a scene of its own.
    @MainActor func openDownloadLabelSettings(file: StaticString = #filePath, line: UInt = #line) {
        openDownloadLabels(file: file, line: line)
        buttons["downloads-manage-labels"].firstMatch.tap()
        XCTAssertTrue(topScene.buttons["download-label-manager-add"].firstMatch.waitForExistence(timeout: 6),
                      debugDescription, file: file, line: line)
    }

    /// A row button of 下载标签 settings, scrolled into reach: `manage-download-label-<name>`
    /// renames, `manage-download-label-delete-<name>` deletes.
    @MainActor func downloadLabelSetting(_ id: String) -> XCUIElement {
        let button = topScene.buttons[id].firstMatch
        let list = topScene.descendants(matching: .any)["download-labels-list"].firstMatch
        for _ in 0..<12 where !(button.exists && button.isHittable) { list.swipeUp(velocity: .slow) }
        return button
    }

    // MARK: Header menus

    /// A header menu item, found by its identifier or by its title. Picker choices have no
    /// identifier; pass "" to find them by title alone.
    @MainActor func downloadsMenuItem(_ identifier: String, _ title: String) -> XCUIElement {
        let match = identifier.isEmpty
            ? NSPredicate(format: "label == %@", title)
            : NSPredicate(format: "identifier == %@ OR label == %@", identifier, title)
        return buttons.matching(match).firstMatch
    }

    /// Opens a header menu (`downloads-sort-filter`, `downloads-overflow`) and taps `items` in
    /// turn: submenus, then the choice, each as (identifier, title).
    @MainActor func pickDownloadsMenu(_ menu: String, _ items: [(String, String)],
                                      file: StaticString = #filePath, line: UInt = #line) {
        let button = topScene.buttons[menu].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8), debugDescription, file: file, line: line)
        button.tap()
        for (identifier, title) in items {
            let item = downloadsMenuItem(identifier, title)
            XCTAssertTrue(item.waitForExistence(timeout: 5), "Missing 下载 menu item \(title): \(debugDescription)",
                          file: file, line: line)
            item.tap()
        }
    }

    // MARK: 搜索画廊 (download_search_dialog)

    /// Opens the overflow's 搜索画廊 dialog: 确定 applies, 取消 clears the search
    /// (DownloadSearchController.gotoSearch). The field holds the applied search.
    @MainActor func openDownloadSearch(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        pickDownloadsMenu("downloads-overflow", [("downloads-search-open", "搜索画廊")], file: file, line: line)
        let dialog = descendants(matching: .any)["downloads-search-dialog"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        return dialog
    }

    /// Replaces the text of a dialog's field (搜索画廊, 新标签, 重命名标签) with `text`.
    @MainActor func replaceDownloadDialogText(_ text: String, in dialog: XCUIElement,
                                              file: StaticString = #filePath, line: UInt = #line) {
        let field = dialog.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3), debugDescription, file: file, line: line)
        // An empty field reports its placeholder; deleting that many characters is harmless.
        let current = field.value as? String ?? ""
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + text)
    }

    /// The 搜索画廊 SearchBar's resting title: the applied key, else 输入关键字.
    @MainActor func downloadSearchTitle(in dialog: XCUIElement) -> XCUIElement {
        dialog.buttons["downloads-search-title"].firstMatch
    }

    /// Taps the 搜索画廊 SearchBar's title, which turns it into the text field.
    @MainActor func editDownloadSearch(_ dialog: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let title = downloadSearchTitle(in: dialog)
        XCTAssertTrue(title.waitForExistence(timeout: 3), debugDescription, file: file, line: line)
        title.tap()
        XCTAssertTrue(dialog.textFields["downloads-search-field"].firstMatch.waitForExistence(timeout: 3),
                      debugDescription, file: file, line: line)
    }

    /// Applies `query` with the dialog's 确定.
    @MainActor func searchDownloads(_ query: String, file: StaticString = #filePath, line: UInt = #line) {
        let dialog = openDownloadSearch(file: file, line: line)
        editDownloadSearch(dialog, file: file, line: line)
        replaceDownloadDialogText(query, in: dialog, file: file, line: line)
        dialog.buttons["确定"].firstMatch.tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5), debugDescription, file: file, line: line)
    }

    // MARK: Android dialogs (EhAlertDialog)

    /// The 新标签 / 重命名标签 text dialog of 下载标签 settings, in the window's overlay layer
    /// above the scenes.
    @MainActor var downloadLabelDialog: XCUIElement {
        descendants(matching: .any)["download-label-dialog"].firstMatch
    }

    /// Cancels an Android dialog the way Android does: a tap on the dimmed window above it,
    /// over the toolbar (the status bar takes no taps).
    @MainActor func tapOutsideDialog() {
        coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09)).tap()
    }

    // MARK: 移除下载项 (删除所选)

    /// Taps 删除所选 in the FAB column (entering selection first if needed) and returns
    /// Android's dialog, which asks 从下载列表移除 N 项？.
    @MainActor func requestDownloadRemoval(count: Int, file: StaticString = #filePath,
                                           line: UInt = #line) -> XCUIElement {
        setDownloadSelection(true, file: file, line: line)
        // A long press that just began selection may still be opening the column.
        let delete = topScene.buttons["fab-delete"].firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: delete)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 3), .completed, debugDescription, file: file, line: line)
        delete.tap()
        let dialog = descendants(matching: .any)["downloads-remove-dialog"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        XCTAssertTrue(dialog.staticTexts["从下载列表移除 \(count) 项？"].exists, debugDescription, file: file, line: line)
        return dialog
    }

    /// Sets the dialog's 删除图片文件, which Android remembers (Settings.putRemoveImageFiles).
    @MainActor func setDownloadRemovalDeletesFiles(_ on: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let box = buttons["downloads-remove-files"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 3), debugDescription, file: file, line: line)
        if (box.value as? String == "已选中") != on { box.tap() }
        XCTAssertEqual(box.value as? String, on ? "已选中" : "未选中", file: file, line: line)
    }
}
