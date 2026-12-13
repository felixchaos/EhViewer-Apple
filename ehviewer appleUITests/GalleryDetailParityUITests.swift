import XCTest

/// Behaviour of GalleryDetailScene and GalleryCommentsScene that the layout tests do not cover.
final class GalleryDetailParityUITests: XCTestCase {
    @MainActor private func launch(_ environment: [String: String], signedIn: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        for (key, value) in environment { app.launchEnvironment[key] = value }
        if signedIn {
            app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"
            app.launchEnvironment["EH_FIXTURE_COMMENT_AUTH"] = "signed-in"
        }
        app.launchArguments += ["-show_gallery_comment", "YES", "-list_mode", "0"]
        app.launch()
        return app
    }

    /// Opens Synthetic Gallery's detail and returns its comments block.
    @MainActor private func openDetailComments(_ app: XCUIApplication) -> XCUIElement {
        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 8), app.debugDescription)
        app.tapToPushScene(gallery)
        let block = app.topScene.buttons["gallery-detail-comments"].firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<4 where !block.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(block.isHittable, app.debugDescription)
        return block
    }

    @MainActor private func waitForToast(_ app: XCUIApplication, prefix: String, timeout: TimeInterval = 6) -> Bool {
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if toast.exists { return true }
        } while Date() < deadline
        return false
    }

    /// 加入黑名单 stores the commenter (EhDB.insertBlackList) and drops the row; the stored user's
    /// comments stay hidden when the detail is loaded again, after a relaunch too.
    @MainActor func testCommentBlacklistHidesTheCommenterAcrossLaunches() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        var app = launch(["EH_FIXTURE_COMMENTS": "refresh"])
        var block = openDetailComments(app)
        XCTAssertTrue(block.label.contains("Fixture votable comment"), block.label)
        block.tap()

        let row = app.buttons["gallery-comment-row-601"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()
        let item = app.buttons["加入黑名单"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["复制评论文字"].firstMatch.exists)
        item.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        // updateView: no comment left shows the tip (no_one_comments_gallery).
        XCTAssertTrue(app.staticTexts["暂时没有评论"].waitForExistence(timeout: 5), app.debugDescription)
        app.popScene()
        XCTAssertTrue(block.waitForExistence(timeout: 6))
        XCTAssertTrue(block.label.contains("暂无评论"), block.label)

        app.terminate()
        app = launch(["EH_FIXTURE_COMMENTS": "refresh", "EH_FIXTURE_KEEP_BLACKLIST": "1"])
        block = openDetailComments(app)
        XCTAssertTrue(block.label.contains("暂无评论"), "A blocked user's comment stays hidden: \(block.label)")
        XCTAssertFalse(block.label.contains("Fixture votable comment"))

        app.terminate()
        app = launch(["EH_FIXTURE_COMMENTS": "refresh"])
        block = openDetailComments(app)
        XCTAssertTrue(block.label.contains("Fixture votable comment"), "The fixture clears its own entries: \(block.label)")
    }

    /// GalleryCommentsScene.onItemClick: a link in a comment opens (a gallery link as that
    /// gallery's detail); a tap elsewhere on a row opens the item dialog.
    @MainActor func testCommentLinkOpensGalleryAndRowTapOpensTheMenu() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["EH_FIXTURE_COMMENTS": "refresh"])
        openDetailComments(app).tap()
        let load = app.buttons["gallery-comments-load-all"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 6))
        load.tap()
        let linkRow = app.buttons["gallery-comment-row-604"].firstMatch
        XCTAssertTrue(linkRow.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(linkRow.label.contains("Fixture gallery link"), linkRow.label)

        let plainRow = app.buttons["gallery-comment-row-603"].firstMatch
        plainRow.tap()
        let dialog = app.descendants(matching: .any)["gallery-comment-dialog"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["复制评论文字"].firstMatch.exists)
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))

        // The body line is the row's last: 8pt padding under a 14pt line.
        linkRow.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 40, dy: linkRow.frame.height - 17)).tap()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-back"].waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertFalse(dialog.exists, "A link tap does not open the item dialog.")
    }

    /// 复制评论文字: ClipData.newPlainText(null, comment.comment), the comment as stored (HTML).
    /// The clipboard is read back by pasting it into the comment field.
    @MainActor func testCopyCommentPutsTheStoredCommentOnTheClipboard() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["EH_FIXTURE_COMMENTS": "refresh"], signedIn: true)
        openDetailComments(app).tap()
        let load = app.buttons["gallery-comments-load-all"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 6))
        load.tap()
        let row = app.buttons["gallery-comment-row-605"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6), app.debugDescription)
        // The user line, away from the link.
        row.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: 14)).tap()
        let copy = app.buttons["复制评论文字"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5), app.debugDescription)
        copy.tap()
        XCTAssertTrue(app.waitForToast("已复制到剪切板"))

        app.buttons["gallery-comments-compose"].firstMatch.tap()
        let input = app.textViews["gallery-comment-input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.press(forDuration: 1.2)
        let paste = app.menuItems.matching(NSPredicate(format: "label IN %@", ["Paste", "粘贴"])).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), app.debugDescription)
        paste.tap()
        let stored = #"<a href="https://e-hentai.org/s/0a1b2c3d4e/900010019002-3">Fixture page link</a><br>Fixture &amp; more"#
        let pasted = NSPredicate { _, _ in (input.value as? String) == stored }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: pasted, object: nil)], timeout: 5),
                       .completed, String(describing: input.value))
    }

    /// EhUrlOpener.parseUrl: an image page link opens ProgressScene, which finds the gallery's
    /// token and opens that gallery's detail in the app.
    @MainActor func testCommentPageLinkOpensItsGalleryInTheApp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["EH_FIXTURE_COMMENTS": "refresh"])
        openDetailComments(app).tap()
        let load = app.buttons["gallery-comments-load-all"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 6))
        load.tap()
        let row = app.buttons["gallery-comment-row-605"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(row.label.contains("Fixture page link"), row.label)
        // The body's first line, above "Fixture & more": 8pt padding under two 14pt lines.
        row.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 40, dy: row.frame.height - 34)).tap()
        XCTAssertTrue(app.topScene.buttons["gallery-detail-back"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["gallery-comment-dialog"].exists)
    }

    /// EhUrlOpener.parseUrl: a gallery list link (GalleryListUrlParser) opens a GalleryListScene
    /// with its ListUrlBuilder in the app, here the /tag/ list, instead of the browser.
    @MainActor func testCommentListLinkOpensTheGalleryListInTheApp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["EH_FIXTURE_COMMENTS": "refresh"])
        openDetailComments(app).tap()
        let load = app.buttons["gallery-comments-load-all"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 6))
        load.tap()
        let row = app.buttons["gallery-comment-row-606"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6), app.debugDescription)
        app.scrollUntilHittable(row)
        XCTAssertTrue(row.label.contains("Fixture list link"), row.label)
        // The body line is the row's last: 8pt padding under a 14pt line.
        row.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 40, dy: row.frame.height - 17)).tap()
        let result = app.topScene.staticTexts["Drawer tag first page"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(app.topScene.buttons["search-bar-title"].firstMatch.label, "artist:drawer fixture")
        XCTAssertFalse(app.descendants(matching: .any)["gallery-comment-dialog"].exists)
        // Back returns to the comments.
        app.sceneBackButton.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 6), app.debugDescription)
    }

    /// GetEditCommentListener and RefreshCommentListener failures: 修改评论失败 with the reason;
    /// a failed 点击加载更多评论 turns back into that row without a message.
    @MainActor func testCommentFailuresFollowAndroid() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        var app = launch(["EH_FIXTURE_COMMENTS": "1", "EH_FIXTURE_COMMENT_FAILURES": "1"], signedIn: true)
        openDetailComments(app).tap()
        let compose = app.buttons["gallery-comments-compose"].firstMatch
        XCTAssertTrue(compose.waitForExistence(timeout: 6))
        compose.tap()
        let input = app.textViews["gallery-comment-input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("Fixture posted comment")
        app.buttons["gallery-comment-submit"].firstMatch.tap()
        XCTAssertTrue(app.waitForToast("评论成功"))
        let posted = app.buttons["gallery-comment-row-501"].firstMatch
        XCTAssertTrue(posted.waitForExistence(timeout: 6))
        posted.tap()
        let edit = app.buttons["修改评论"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(waitForToast(app, prefix: "修改评论失败\n"), app.debugDescription)
        XCTAssertFalse(input.exists, "The panel stays closed when the original text cannot be read.")

        app.terminate()
        app = launch(["EH_FIXTURE_COMMENTS": "refresh", "EH_FIXTURE_COMMENT_FAILURES": "1"])
        openDetailComments(app).tap()
        let load = app.buttons["gallery-comments-load-all"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 6))
        load.tap()
        let deadline = Date().addingTimeInterval(2.5)
        repeat {
            XCTAssertFalse(app.staticTexts["评论加载失败"].exists)
        } while Date() < deadline
        XCTAssertTrue(load.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["gallery-comment-row-602"].exists)
    }

    /// showFilterUploaderDialog: 屏蔽上传者“%s”？ with OK only; a tap outside cancels.
    @MainActor func testUploaderFilterDialogOffersOnlyOK() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["EH_FIXTURE_DETAIL_LINKS": "1"])
        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        app.tapToPushScene(gallery)
        let uploader = app.topScene.buttons["gallery-detail-uploader"].firstMatch
        XCTAssertTrue(uploader.waitForExistence(timeout: 8), app.debugDescription)
        uploader.press(forDuration: 1.0)
        let dialog = app.descendants(matching: .any)["gallery-filter-dialog"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["屏蔽上传者“Fixture Artist”？"].firstMatch.exists)
        XCTAssertTrue(app.buttons["gallery-filter-confirm"].firstMatch.exists)
        XCTAssertFalse(dialog.buttons["取消"].exists)
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(uploader.exists)
    }
}
