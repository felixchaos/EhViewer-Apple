import XCTest

/// Gallery lists follow Android GalleryListScene (docs/android-spec/gallery-list.md): the
/// header is a SearchBar card showing the list's title; tapping the title turns it into the
/// search field, and its + opens the search panel in place of the list. Go to, refresh and random live in the
/// FAB cluster in the bottom-right corner. The right drawer opens from the right edge.
extension XCUIApplication {
    /// The search field of the top scene's SearchBar, entering search first when the bar
    /// still shows its title. The field takes focus, so typing can follow directly.
    @MainActor func beginListSearch(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let field = topScene.textFields["browse-query-field"].firstMatch
        if field.exists { return field }
        let title = topScene.buttons["search-bar-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8), debugDescription, file: file, line: line)
        title.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        return field
    }

    /// Types `text` into the top scene's search and submits it unless `submit` is false.
    @MainActor func searchList(_ text: String, submit: Bool = true,
                               file: StaticString = #filePath, line: UInt = #line) {
        let field = beginListSearch(file: file, line: line)
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        field.typeText(submit ? text + "\n" : text)
    }

    /// Leaves search editing with the SearchBar's back arrow.
    @MainActor func exitListSearch(file: StaticString = #filePath, line: UInt = #line) {
        let exit = topScene.buttons["search-bar-exit"].firstMatch
        XCTAssertTrue(exit.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        exit.tap()
    }

    /// Opens the search panel (categories, search mode, advanced options) with the SearchBar's +.
    /// Android's STATE_SEARCH: the panel replaces the list under the SearchBar, which turns into
    /// the search field, and the search FAB takes the corner.
    @MainActor @discardableResult
    func openListSearchPanel(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let action = topScene.buttons["search-bar-action"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 8), debugDescription, file: file, line: line)
        action.tap()
        let panel = topScene.descendants(matching: .any)["search-layout"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        return panel
    }

    /// Runs the search from the search FAB (GalleryListScene `search_fab`).
    @MainActor func runListSearch(file: StaticString = #filePath, line: UInt = #line) {
        let fab = topScene.buttons["search-fab"].firstMatch
        XCTAssertTrue(fab.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        fab.tap()
    }

    /// Types into the SearchBar's field while the panel is open (STATE_SEARCH_SHOW_LIST).
    @MainActor func typeInListSearchField(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = topScene.textFields["browse-query-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        }
        let focused = topScene.textFields.matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        focused.typeText(text)
    }

    /// Runs one of the list's FAB actions (`go-to`, `refresh`, `random`): expands the
    /// cluster with the primary button, then taps the mini button.
    @MainActor func tapListFab(_ item: String, file: StaticString = #filePath, line: UInt = #line) {
        let mini = topScene.buttons["fab-\(item)"].firstMatch
        let primary = topScene.buttons["fab-primary"].firstMatch
        XCTAssertTrue(primary.waitForExistence(timeout: 8), debugDescription, file: file, line: line)
        // XCTest still lists the collapsed minis (accessibility-hidden, untouchable), so
        // the primary's label says whether the column is open: 更多操作 / 收起操作.
        if primary.label != "收起操作" {
            if !primary.isHittable { swipeDown(velocity: .slow) }
            primary.tap()
            let open = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "收起操作"), object: primary)
            XCTAssertEqual(XCTWaiter.wait(for: [open], timeout: 3), .completed, debugDescription, file: file, line: line)
            // XCTest reports the minis' final frames at once, but they only take touches once
            // the column has faded in: the primary's morph, then the column (EhFabMetrics, 2 × 0.3 s).
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "FAB column animation")], timeout: 0.8)
        }
        XCTAssertTrue(mini.isHittable, debugDescription, file: file, line: line)
        mini.tap()
    }

    /// Opens the right drawer (quick search, subscriptions) with a swipe in from the right
    /// edge of the list scene, which is narrower than the window in a split pane. Android
    /// has no button for it.
    @MainActor func openListRightDrawer() {
        let trailing = listPaneTrailingEdge
        let origin = coordinate(withNormalizedOffset: .zero)
        let y = frame.height * 0.55
        let start = origin.withOffset(CGVector(dx: trailing - 6, dy: y))
        let end = origin.withOffset(CGVector(dx: trailing - 220, dy: y))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.1)
    }

    /// The right edge of the list on screen. The top scene's own frame is no guide: it also
    /// spans the closed right drawer parked past the edge. The FAB sits corner_fab_margin
    /// (16) in from the edge; the SearchBar card's + is the fallback while it is away.
    @MainActor var listPaneTrailingEdge: CGFloat {
        let fab = topScene.buttons["fab-primary"].firstMatch
        if fab.exists, fab.frame.width > 0 { return min(frame.maxX, fab.frame.maxX + 16) }
        let action = topScene.buttons["search-bar-action"].firstMatch
        if action.exists, action.frame.width > 0 { return min(frame.maxX, action.frame.maxX + 8) }
        return frame.maxX
    }
}
