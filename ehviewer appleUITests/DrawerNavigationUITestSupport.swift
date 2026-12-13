import XCTest

/// The iOS shell has no bottom tab bar: like Android EhViewer, every top-level page is reached
/// from the left drawer, which each scene's header opens (`scene-drawer`). Profile is reached
/// from the drawer's account header. See docs/ios-shell-architecture.md.
extension XCUIApplication {
    /// The scene on top of the stack. Covered scenes stay mounted (they are the back stack)
    /// and XCTest lists their elements even though they are hidden from VoiceOver, so
    /// neither `exists` nor `isHittable` tells which scene is on top: scope queries to this.
    @MainActor var topScene: XCUIElement {
        descendants(matching: .any).matching(identifier: "scene-top").firstMatch
    }

    /// A gallery list cell in the top scene (row, grid card or wide card) by its title.
    /// Home's 继续阅读 card repeats a title and opens the reader, so open galleries
    /// through this, not by title text.
    @MainActor func galleryRow(titled title: String) -> XCUIElement {
        topScene.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'gallery-row-' OR identifier BEGINSWITH 'gallery-grid-' OR identifier BEGINSWITH 'gallery-list-card-'"))
            .containing(NSPredicate(format: "label == %@", title))
            .firstMatch
    }

    /// Waits for a toast (Android's 2 s tip). XCTest's own wait checks once a second, and only
    /// after the tap's idle wait, so a toast can come and go between two of its checks.
    @MainActor func waitForToast(_ text: String, timeout: TimeInterval = 6) -> Bool {
        let toast = staticTexts[text].firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if toast.exists { return true }
        } while Date() < deadline
        return false
    }

    /// Taps a control, or a waterfall cell by its cover. A cell's accessibility frame spans
    /// its whole row, so its centre can be bare list between covers, which opens nothing.
    @MainActor func tapGalleryCell(_ element: XCUIElement) {
        let cover = element.children(matching: .any).firstMatch
        if element.identifier.hasPrefix("gallery-grid-"), cover.exists, !cover.frame.isEmpty {
            cover.tap()
        } else {
            element.tap()
        }
    }

    /// Taps `element` and waits until the scene it pushes has slid into place. The shell
    /// animates its layers with SwiftUI, which XCTest's idle wait does not cover: a query made
    /// mid-slide finds the new scene's controls offscreen ("Activation point invalid").
    @MainActor func tapToPushScene(_ element: XCUIElement, timeout: TimeInterval = 8,
                                   file: StaticString = #filePath, line: UInt = #line) {
        // The tapped control belongs to the scene being covered; once the new scene is on
        // top it is no longer found there. (A pop still sliding out may leave an extra
        // covered layer for a moment, so counting layers is not enough.)
        let identifier = element.identifier
        let covered = descendants(matching: .any).matching(identifier: "scene-covered")
        let before = covered.count
        tapGalleryCell(element)
        let pushed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let top = self.topScene
            let left = identifier.isEmpty
                ? covered.count > before
                : !top.descendants(matching: .any).matching(identifier: identifier).firstMatch.exists
            return left && abs(top.frame.minX) < 0.5
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [pushed], timeout: timeout), .completed,
                       "No scene was pushed: \(debugDescription)", file: file, line: line)
    }

    /// Waits until no layer is sliding: the top scene sits at the leading edge and a popped
    /// scene has finished leaving (it slides out to the right before it is removed).
    @MainActor func waitForSceneToSettle(timeout: TimeInterval = 8,
                                         file: StaticString = #filePath, line: UInt = #line) {
        let covered = descendants(matching: .any).matching(identifier: "scene-covered")
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let top = self.topScene
            guard top.exists, abs(top.frame.minX) < 0.5 else { return false }
            return !covered.allElementsBoundByIndex.contains { $0.frame.minX > 0.5 }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: timeout), .completed,
                       "The scene stack did not settle: \(debugDescription)", file: file, line: line)
    }

    /// Taps the top scene's Back and waits for the pop (or the page-local back) to finish.
    @MainActor func popScene(file: StaticString = #filePath, line: UInt = #line) {
        let back = sceneBackButton
        XCTAssertTrue(back.waitForExistence(timeout: 8), debugDescription, file: file, line: line)
        back.tap()
        waitForSceneToSettle(file: file, line: line)
    }

    /// The title of the scene on top, as its one header shows it (`EhPageHeader`).
    @MainActor var sceneTitle: XCUIElement {
        topScene.staticTexts.matching(identifier: "scene-title").firstMatch
    }

    /// Waits until the scene on top is the page titled `title`.
    @MainActor func waitForScene(titled title: String, timeout: TimeInterval = 8) -> Bool {
        let titled = topScene.staticTexts.matching(NSPredicate(format: "identifier == 'scene-title' AND label == %@", title))
            .firstMatch
        return titled.waitForExistence(timeout: timeout)
    }

    /// The drawer button of the scene on top.
    @MainActor var sceneDrawerButton: XCUIElement {
        topScene.buttons.matching(identifier: "scene-drawer").firstMatch
    }

    /// The back button of the scene on top (pushed scenes only; detail floats its own).
    @MainActor var sceneBackButton: XCUIElement {
        topScene.buttons.matching(NSPredicate(format: "identifier IN %@", ["scene-back", "gallery-detail-back"]))
            .firstMatch
    }

    @MainActor func openNavigationDrawer(file: StaticString = #filePath, line: UInt = #line) {
        // A pushed Toolbar scene (History, Downloads, detail's pages) shows Android's back arrow
        // only, so the drawer is opened from the scene Back returns to.
        for _ in 0..<6 where !sceneDrawerButton.waitForExistence(timeout: 2) && sceneBackButton.exists {
            popScene(file: file, line: line)
        }
        let menu = sceneDrawerButton
        XCTAssertTrue(menu.waitForExistence(timeout: 8), debugDescription, file: file, line: line)
        menu.tap()
        XCTAssertTrue(descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch.waitForExistence(timeout: 5),
                      debugDescription, file: file, line: line)
    }

    /// Opens a drawer destination by its `MainTab` case name: home, subscription, popular,
    /// toplist, favorites, history, downloads, settings.
    @MainActor func openDrawerDestination(_ destination: String,
                                          file: StaticString = #filePath, line: UInt = #line) {
        openNavigationDrawer(file: file, line: line)
        let drawer = descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch
        let item = buttons["adaptive-tab-sidebar-item-\(destination)"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        for _ in 0..<3 where !item.isHittable { drawer.swipeUp() }
        if item.isSelected {
            // Already there (Back led to it): MainActivity ignores a checked item and leaves
            // the drawer open, so close it by its scrim.
            coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        } else {
            item.tap()
        }
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5), debugDescription, file: file, line: line)
    }

    /// Opens a page of Settings (Android SettingsActivity), reached from the drawer:
    /// eh, reading, downloads, privacy, advanced, about.
    ///
    /// Where the former 我的 tab's entries live now: 账号资料与配额, 我的标签, 屏蔽画廊, 主题,
    /// list and thumbnail rows are on `eh`; 代理, hosts, caches and backups on `advanced`;
    /// 阅读 on `reading`; 下载 on `downloads`; 关于与更新 on `about`.
    @MainActor func openSettingsPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        openDrawerDestination("settings", file: file, line: line)
        let entry = buttons["drawer-settings-\(page)"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        entry.tap()
    }

    /// Returns from a settings page to the headers list with the page's toolbar back arrow.
    @MainActor func settingsBack(file: StaticString = #filePath, line: UInt = #line) {
        let back = buttons["settings-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        back.tap()
    }

    /// The Android Toolbar activity on top (`ehToolbarActivity`): a screen settings, the account
    /// page or sign-in opens (黑名单, 屏蔽画廊, 我的标签, 开源许可, 网页登录…), or a sheet such
    /// as 侧栏背景. A covered stack page leaves the hierarchy, so the activity listed is the top one.
    @MainActor var toolbarActivity: XCUIElement {
        descendants(matching: .any).matching(identifier: "toolbar-activity").firstMatch
    }

    /// The Toolbar's back arrow of the activity on top.
    @MainActor var activityBackButton: XCUIElement {
        toolbarActivity.buttons.matching(identifier: "scene-back").firstMatch
    }

    /// The activity's Toolbar title, when it reads `title`.
    @MainActor func activityTitle(_ title: String) -> XCUIElement {
        toolbarActivity.staticTexts
            .matching(NSPredicate(format: "identifier == 'scene-title' AND label == %@", title)).firstMatch
    }

    /// Leaves the Toolbar activity on top with its back arrow (Android's Up).
    @MainActor func activityBack(file: StaticString = #filePath, line: UInt = #line) {
        let back = activityBackButton
        XCTAssertTrue(back.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        back.tap()
    }

    /// Opens a list setting (`settings-picker-<key>`) and picks `entry` in its dialog.
    @MainActor func chooseSetting(_ key: String, _ entry: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let row = descendants(matching: .any)["settings-picker-\(key)"].firstMatch
        scrollUntilHittable(row, maxSwipes: 12, file: file, line: line)
        row.tap()
        let option = buttons.matching(NSPredicate(format: "label == %@", entry)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        option.tap()
    }

    /// Closes Settings back to the scene it covered.
    @MainActor func closeSettings(file: StaticString = #filePath, line: UInt = #line) {
        let back = buttons["drawer-settings-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        back.tap()
    }

    /// Scrolls the frontmost list until `element` is hittable and on screen as a whole. A long
    /// Settings page creates its rows lazily, so a row below the fold may not exist until it has
    /// been scrolled near.
    @MainActor func scrollUntilHittable(_ element: XCUIElement, maxSwipes: Int = 10,
                                        file: StaticString = #filePath, line: UInt = #line) {
        // Let a page that is still being pushed settle before scrolling it.
        _ = element.waitForExistence(timeout: 3)
        // isHittable holds as soon as a sliver of a row shows at the screen's bottom edge, but
        // callers tap the row's centre or its switch, which is then still below the screen.
        func reachable() -> Bool {
            guard element.isHittable else { return false }
            let row = element.frame, screen = frame
            return row.height > screen.height || (row.minY >= screen.minY - 1 && row.maxY <= screen.maxY + 1)
        }
        // Drag and hold rather than swipe: a swipe's fling can carry a row from below the fold
        // to under the toolbar in one go. A row that did end up above the middle is brought
        // back down.
        for _ in 0..<maxSwipes where !reachable() {
            let above = element.exists && !element.frame.isEmpty && element.frame.midY < frame.midY
            let low = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let high = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            (above ? high : low).press(forDuration: 0.05, thenDragTo: above ? low : high,
                                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(reachable(), debugDescription, file: file, line: line)
    }

    /// Pops pushed scenes (drawer visits such as Favorites, History and Downloads, tag
    /// searches, detail) until the root scene, which has no back button, is on top. The
    /// root's list is the one that stayed mounted underneath, like a former bottom tab.
    @MainActor func popToRootScene(file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<6 {
            let back = sceneBackButton
            guard back.waitForExistence(timeout: 2) else { return }
            back.tap()
        }
        XCTAssertFalse(sceneBackButton.waitForExistence(timeout: 2), debugDescription, file: file, line: line)
    }

    /// Opens the account page (the former 我的 tab) from the drawer's account header.
    /// Only a signed-in account has one; signed out, the header opens login (Android).
    @MainActor func openProfile(file: StaticString = #filePath, line: UInt = #line) {
        openNavigationDrawer(file: file, line: line)
        let account = buttons["android-drawer-account-name"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 5), debugDescription, file: file, line: line)
        account.tap()
        XCTAssertTrue(descendants(matching: .any)["adaptive-tab-sidebar"].firstMatch.waitForNonExistence(timeout: 5),
                      debugDescription, file: file, line: line)
    }
}
