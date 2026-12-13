import XCTest

final class DetailTagLayoutUITests: XCTestCase {
    @MainActor func testVisibleCommentsRetireWhenAccountSessionChanges() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("detail-session")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        app.tapToPushScene(home)
        let comments = app.buttons["gallery-detail-comments"].firstMatch
        let detailScroll = app.scrollViews.firstMatch
        for _ in 0..<5 where !comments.isHittable { detailScroll.swipeUp() }
        XCTAssertTrue(comments.isHittable, app.debugDescription)
        comments.tap()
        XCTAssertTrue(app.staticTexts["Old comments only"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["gallery-comments-fixture-switch-session"].firstMatch.tap()
        let ended = app.staticTexts["gallery-comments-session-ended"]
        XCTAssertTrue(ended.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Old comments only"].exists)
        XCTAssertFalse(app.buttons["gallery-comments-compose"].exists)
        app.popScene()

        let title = app.topScene.buttons["gallery-detail-copy-title"].firstMatch
        waitForLabel(title, fragment: "Atlas in the New Session")
        for _ in 0..<5 where !comments.isHittable { detailScroll.swipeUp() }
        XCTAssertTrue(comments.isHittable, app.debugDescription)
        comments.tap()
        XCTAssertTrue(app.staticTexts["Current comments only"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(ended.exists)
        XCTAssertFalse(app.staticTexts["Old comments only"].exists)
    }

    @MainActor func testCommentActionsFollowTheAccountNotLegacyLoginDefaults() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_GALLERY_INFO"] = "detail-session"
        app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"

        func openComments() {
            let home = app.buttons["gallery-grid-900010019001"].firstMatch
            XCTAssertTrue(home.waitForExistence(timeout: 8))
            app.tapToPushScene(home)
            let comments = app.buttons["gallery-detail-comments"].firstMatch
            let scroll = app.scrollViews.firstMatch
            for _ in 0..<5 where !comments.isHittable { scroll.swipeUp() }
            XCTAssertTrue(comments.isHittable, app.debugDescription)
            comments.tap()
            XCTAssertTrue(app.staticTexts["Old comments only"].waitForExistence(timeout: 5), app.debugDescription)
        }

        let compose = app.buttons["gallery-comments-compose"].firstMatch
        app.launchArguments = ["-list_mode", "2", "-is_login", "YES"]
        app.launch()
        openComments()
        XCTAssertFalse(compose.exists, "Legacy true must not grant a guest comment access")

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_COMMENT_AUTH"] = "signed-in"
        app.launchArguments = ["-list_mode", "2", "-is_login", "NO"]
        app.launch()
        openComments()
        XCTAssertTrue(compose.waitForExistence(timeout: 5), "Committed identity must not depend on a legacy false")
        compose.tap()
        let input = app.textViews["gallery-comment-input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("Neutral draft")
        let switchSession = app.buttons["gallery-comments-fixture-switch-session"].firstMatch
        XCTAssertTrue(switchSession.isHittable)
        switchSession.tap()
        XCTAssertTrue(app.staticTexts["gallery-comments-session-ended"].waitForExistence(timeout: 5))
        XCTAssertFalse(input.exists)
        XCTAssertFalse(compose.exists)
    }

    @MainActor func testEmptyCommentsOpenAndInlineComposerReturnsToTheSameDetail() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_COMMENTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_COMMENT_AUTH"] = "signed-in"
        app.launchArguments += ["-show_gallery_comment", "YES", "-list_mode", "0"]
        app.launch()

        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        app.tapToPushScene(gallery)
        let detail = app.buttons["gallery-detail-comments"].firstMatch
        for _ in 0..<4 where !detail.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(detail.isHittable, app.debugDescription)
        XCTAssertTrue(detail.label.contains("暂无评论"))
        detail.tap()

        let compose = app.buttons["gallery-comments-compose"].firstMatch
        // Back closes the composer first (Android GalleryCommentsScene.onBackPressed).
        let composerBack = app.sceneBackButton
        let input = app.textViews["gallery-comment-input"].firstMatch
        XCTAssertTrue(compose.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.staticTexts["暂时没有评论"].exists)

        compose.tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("Discarded neutral draft")
        app.popScene()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        XCTAssertTrue(compose.isHittable)
        XCTAssertTrue(app.staticTexts["暂时没有评论"].exists)
        XCTAssertFalse(app.topScene.buttons["gallery-detail-comments"].exists, "Back only closed the panel.")

        compose.tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertTrue((input.value as? String ?? "").contains("Discarded neutral draft"),
                      "Back hides the panel but keeps the text (GalleryCommentsScene.onBackPressed).")
        input.tap()
        input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30))
        input.typeText("Fixture posted comment")
        let submit = app.buttons["gallery-comment-submit"].firstMatch
        XCTAssertTrue(submit.isHittable)
        submit.tap()
        let posted = app.buttons["gallery-comment-row-501"].firstMatch
        XCTAssertTrue(posted.waitForExistence(timeout: 6))
        XCTAssertTrue(posted.label.contains("Fixture posted comment"))
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        posted.tap()
        let edit = app.buttons["修改评论"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        let original = NSPredicate { _, _ in (input.value as? String) == "[b]Fixture original[/b]" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: original, object: nil)], timeout: 6), .completed)
        XCTAssertTrue(posted.exists, "Editing remains in the comments screen rather than opening a sheet.")
        app.popScene()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        XCTAssertTrue(posted.exists)
        app.popScene()
        XCTAssertTrue(detail.waitForExistence(timeout: 6))
        XCTAssertTrue(detail.isHittable)
        XCTAssertTrue(detail.label.contains("Fixture posted comment"))
        XCTAssertTrue(app.sceneBackButton.isHittable)
    }

    @MainActor func testCommentMenuVoteAndLoadAllKeepDetailInSync() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_COMMENTS"] = "refresh"
        app.launchEnvironment["EH_FIXTURE_DRAWER_ACCOUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_COMMENT_AUTH"] = "signed-in"
        app.launchArguments += ["-show_gallery_comment", "YES", "-list_mode", "0"]
        app.launch()

        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        app.tapToPushScene(gallery)
        let detail = app.buttons["gallery-detail-comments"].firstMatch
        for _ in 0..<4 where !detail.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(detail.isHittable)
        XCTAssertFalse(detail.label.contains("Fixture newly loaded reply"))
        detail.tap()

        let load = app.buttons["gallery-comments-load-all"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 6))
        load.tap()
        let second = app.buttons["gallery-comment-row-602"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        XCTAssertFalse(load.exists)
        let first = app.buttons["gallery-comment-row-601"].firstMatch
        first.tap()
        let vote = app.buttons["深表赞同"].firstMatch
        XCTAssertTrue(vote.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["垃圾评论"].exists)
        XCTAssertFalse(app.buttons["修改评论"].exists)
        vote.tap()

        let scored = NSPredicate { _, _ in first.label.contains("+4") }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: scored, object: nil)], timeout: 6), .completed)
        app.popScene()
        XCTAssertTrue(detail.waitForExistence(timeout: 6))
        XCTAssertTrue(detail.label.contains("Fixture newly loaded reply"))

        detail.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertTrue(second.exists)
        XCTAssertFalse(load.exists)
        first.tap()
        let undo = app.buttons["不再深表赞同"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        let scoreCleared = NSPredicate { _, _ in first.exists && !first.label.contains("+4") }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: scoreCleared, object: nil)], timeout: 6), .completed)
        app.popScene()
        XCTAssertTrue(detail.waitForExistence(timeout: 6))
        XCTAssertTrue(detail.label.contains("Fixture newly loaded reply"))
    }

    @MainActor func testDetailCoverFitsScreenAndClosesFromImageOrBackground() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DETAIL_COVER"] = "1"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide gallery")
        let card = app.buttons["gallery-grid-900010000001"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        app.tapGalleryCell(card)

        let cover = app.buttons["gallery-detail-open-cover"].firstMatch
        let exit = app.buttons["gallery-cover-preview-close"].firstMatch
        let image = app.images["gallery-cover-preview-image"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 8))
        let anchor = cover.frame
        cover.tap()
        XCTAssertTrue(exit.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(image.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(image.frame.width / image.frame.height, 0.60, accuracy: 0.025)
        XCTAssertGreaterThan(image.frame.height, app.frame.height * 0.88)
        XCTAssertEqual(image.frame.midX, app.frame.midX, accuracy: 3)
        XCTAssertEqual(image.frame.midY, app.frame.midY, accuracy: 3)

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50)).tap()
        XCTAssertTrue(exit.waitForNonExistence(timeout: 6))
        XCTAssertTrue(cover.isHittable)
        XCTAssertEqual(cover.frame.minY, anchor.minY, accuracy: 2)

        cover.tap()
        XCTAssertTrue(image.waitForExistence(timeout: 6))
        // Rotate the presented preview, not the device behind an already closed screen.
        XCUIDevice.shared.orientation = .portrait
        let portrait = NSPredicate { _, _ in
            app.frame.width < app.frame.height && abs(image.frame.midY - app.frame.midY) < 3
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: portrait, object: nil)], timeout: 7), .completed)
        XCTAssertEqual(image.frame.width / image.frame.height, 0.60, accuracy: 0.025)
        XCTAssertEqual(image.frame.midX, app.frame.midX, accuracy: 3)

        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = NSPredicate { _, _ in app.frame.width > app.frame.height }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: landscape, object: nil)], timeout: 7), .completed)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.50)).tap()
        XCTAssertTrue(exit.waitForNonExistence(timeout: 6))
        XCTAssertTrue(cover.isHittable)
        XCTAssertEqual(cover.frame.minY, anchor.minY, accuracy: 2)
        XCTAssertFalse(app.readerProgress.exists)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor private func verifySimilarity(mode: String, id: Int, resultIDs: [Int], landscape: Bool = true) {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }

        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SIMILAR_GALLERY"] = mode
        app.launchArguments += ["-list_mode", "2", "-show_jpn_title", "YES"]
        app.launch()
        let home = app.buttons["gallery-grid-\(id)"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8), app.debugDescription)
        let anchor = home.frame
        app.tapToPushScene(home)

        let similar = app.buttons["gallery-detail-similar"]
        XCTAssertTrue(similar.waitForExistence(timeout: 8), app.debugDescription)
        if mode == "title" {
            let title = app.buttons["gallery-detail-copy-title"]
            XCTAssertEqual(title.label, "表示タイトル")
            title.tap()
            XCTAssertTrue(app.waitForToast("已复制到剪切板"))
        }
        let detailBack = app.sceneBackButton
        if resultIDs.isEmpty {
            XCTAssertFalse(similar.isEnabled, "No unrelated list should open when metadata is missing.")
        } else {
            for _ in 0..<3 where !similar.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(similar.isHittable, app.debugDescription)
            similar.tap()
            // The results are a pushed list scene over the detail.
            XCTAssertTrue(app.topScene.buttons["scene-back"].waitForExistence(timeout: 8), app.debugDescription)
            for resultID in resultIDs {
                XCTAssertTrue(app.buttons["gallery-grid-\(resultID)"].firstMatch.waitForExistence(timeout: 8),
                              "Each page must use the expected typed request.")
            }
            app.popScene()
            XCTAssertTrue(similar.waitForExistence(timeout: 8))
        }
        app.popScene()
        XCTAssertTrue(home.isHittable)
        XCTAssertEqual(home.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(home.frame.minY, anchor.minY, accuracy: 2)
    }

    @MainActor func testSimilarityPrefersQuotedRegularTitleOverArtistAndUploader() {
        verifySimilarity(mode: "title", id: 900010018001, resultIDs: [900010018010], landscape: false)
    }

    @MainActor func testSimilarityPaginatesFirstArtistAndRestoresParent() {
        verifySimilarity(mode: "artist", id: 900010018002, resultIDs: [900010018011, 900010018012])
    }

    @MainActor func testSimilarityFallsBackToUploader() {
        verifySimilarity(mode: "uploader", id: 900010018003, resultIDs: [900010018013])
    }

    @MainActor func testSimilarityDoesNotOpenUnrelatedResultsWithoutMetadata() {
        verifySimilarity(mode: "missing", id: 900010018004, resultIDs: [])
    }

    @MainActor func testGalleryInformationCopiesValuesAndReturnsFromParent() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("parent")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8), app.debugDescription)
        let homeAnchor = home.frame
        app.tapToPushScene(home)
        let more = app.buttons["gallery-detail-more-information"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        let detailAnchor = more.frame
        more.tap()

        XCTAssertTrue(app.waitForScene(titled: "画廊信息", timeout: 8), app.debugDescription)
        let scroll = app.scrollViews["gallery-info-scroll"].firstMatch
        XCTAssertTrue(scroll.exists)
        let gid = app.buttons["gallery-info-gid"].firstMatch
        let token = app.buttons["gallery-info-token"].firstMatch
        let link = app.buttons["gallery-info-url"].firstMatch
        let title = app.buttons["gallery-info-title"].firstMatch
        XCTAssertEqual(gid.value as? String, "900010019001")
        XCTAssertEqual(token.value as? String, "aabbccddee")
        XCTAssertLessThan(gid.frame.minY, token.frame.minY)
        XCTAssertLessThan(token.frame.minY, link.frame.minY)
        XCTAssertLessThan(link.frame.minY, title.frame.minY)
        let copied = app.staticTexts["gallery-info-fixture-copied"].firstMatch
        link.tap()
        XCTAssertTrue(copied.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(copied.label, "https://e-hentai.org/g/900010019001/aabbccddee/")
        title.tap()
        XCTAssertEqual(copied.label, "Field Atlas [Spring] & Sky+")
        XCTAssertFalse(app.buttons["gallery-info-thumb"].exists, "An absent thumbnail must not copy.")
        let parent = app.buttons["gallery-info-parent"].firstMatch
        for _ in 0..<5 where !parent.isHittable { scroll.swipeUp() }
        XCTAssertTrue(parent.isHittable, app.debugDescription)
        let parentAnchor = parent.frame.minY
        parent.tap()
        let original = app.topScene.buttons["gallery-detail-copy-title"].firstMatch
        let originalTitle = NSPredicate(format: "label == %@", "Original Atlas")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: originalTitle, object: original)], timeout: 8), .completed,
                       app.debugDescription)
        app.popScene()
        XCTAssertTrue(parent.isHittable, app.debugDescription)
        XCTAssertEqual(parent.frame.minY, parentAnchor, accuracy: 3)
        app.popScene()
        XCTAssertTrue(more.isHittable)
        XCTAssertEqual(more.frame.minY, detailAnchor.minY, accuracy: 3)
        app.popScene()
        XCTAssertTrue(home.isHittable)
        XCTAssertEqual(home.frame.minY, homeAnchor.minY, accuracy: 3)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testWideGalleryInformationRejectsForeignParentAndShowsTailRows() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchGalleryInformation("unsafe")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        app.tapToPushScene(home)
        let more = app.buttons["gallery-detail-more-information"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        XCTAssertTrue(app.waitForScene(titled: "画廊信息", timeout: 8))
        let scroll = app.scrollViews["gallery-info-scroll"].firstMatch
        for _ in 0..<6 where !app.descendants(matching: .any)["gallery-info-parent"].firstMatch.isHittable {
            scroll.swipeUp()
        }
        XCTAssertTrue(app.descendants(matching: .any)["gallery-info-parent"].firstMatch.isHittable)
        XCTAssertFalse(app.buttons["gallery-info-parent"].exists)
        let tail = app.buttons["gallery-info-favorite-name"].firstMatch
        for _ in 0..<8 where !tail.isHittable { scroll.swipeUp() }
        XCTAssertTrue(tail.isHittable, app.debugDescription)
        XCTAssertEqual(tail.value as? String, "Field Notes")
        XCTAssertEqual(app.buttons["gallery-info-torrent-count"].firstMatch.value as? String, "2")
        XCTAssertEqual(app.buttons["gallery-info-rating-count"].firstMatch.value as? String, "17")
        tail.tap()
        XCTAssertEqual(app.staticTexts["gallery-info-fixture-copied"].firstMatch.label, "Field Notes")
        app.popScene()
        XCTAssertTrue(more.isHittable)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testHalfStarRatingCancelFailureRetryAndPersistsAcrossDetail() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("rating-retry")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        app.tapToPushScene(home)
        let rate = app.buttons["gallery-detail-rate"].firstMatch
        let score = app.staticTexts["gallery-detail-rating-text"].firstMatch
        let draft = app.staticTexts["gallery-rating-draft"].firstMatch
        let stars = app.descendants(matching: .any)["gallery-rating-stars"].firstMatch
        let cancel = app.buttons["gallery-rating-cancel"].firstMatch
        let confirm = app.buttons["gallery-rating-confirm"].firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout: 8))
        rate.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        XCTAssertEqual(stars.value as? String, "4.5")
        stars.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5)).tap()
        XCTAssertEqual(stars.value as? String, "0.5")
        cancel.tap()
        XCTAssertTrue(draft.waitForNonExistence(timeout: 7))
        XCTAssertTrue(score.label.contains("4.25"))
        rate.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        XCTAssertEqual(stars.value as? String, "4.5")
        stars.coordinate(withNormalizedOffset: CGVector(dx: 0.43, dy: 0.5)).tap()
        XCTAssertEqual(stars.value as? String, "2.5")
        confirm.tap()
        XCTAssertTrue(app.waitForToast("评分失败"), app.debugDescription)
        XCTAssertTrue(score.label.contains("4.25"))
        XCTAssertTrue(score.label.contains("17"))

        rate.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        stars.coordinate(withNormalizedOffset: CGVector(dx: 0.43, dy: 0.5)).tap()
        confirm.tap()
        waitForLabel(score, fragment: "4.18")
        XCTAssertTrue(score.label.contains("18"))
        let more = app.buttons["gallery-detail-more-information"].firstMatch
        more.tap()
        XCTAssertTrue(app.waitForScene(titled: "画廊信息", timeout: 8))
        let scroll = app.scrollViews["gallery-info-scroll"].firstMatch
        let row = app.buttons["gallery-info-rating"].firstMatch
        for _ in 0..<6 where !row.isHittable { scroll.swipeUp() }
        XCTAssertEqual(row.value as? String, "4.18")
        XCTAssertEqual(app.buttons["gallery-info-rating-count"].firstMatch.value as? String, "18")
        app.popScene()
        app.popScene()
        XCTAssertTrue(home.isHittable)
        app.tapToPushScene(home)
        waitForLabel(score, fragment: "4.18")
        XCTAssertTrue(score.label.contains("18"))
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testWideGalleryRatingDragAndGuestGate() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchGalleryInformation("rating-guest")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        app.tapToPushScene(home)
        let rate = app.buttons["gallery-detail-rate"].firstMatch
        let score = app.staticTexts["gallery-detail-rating-text"].firstMatch
        let draft = app.staticTexts["gallery-rating-draft"].firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout: 8))
        rate.tap()
        XCTAssertTrue(app.staticTexts["请先登录"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(draft.exists)

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_GALLERY_INFO"] = "rating-wide"
        app.launch()
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        app.tapToPushScene(home)
        XCTAssertTrue(rate.waitForExistence(timeout: 8))
        rate.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        let stars = app.descendants(matching: .any)["gallery-rating-stars"].firstMatch
        let start = stars.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        let end = stars.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertEqual(stars.value as? String, "1.0")
        app.buttons["gallery-rating-confirm"].firstMatch.tap()
        waitForLabel(score, fragment: "3.93")
        XCTAssertTrue(score.label.contains("18"))
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testRatingDraftClosesOnSessionSwitchAndCanReopen() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("rating-session")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        app.tapToPushScene(home)
        let rate = app.buttons["gallery-detail-rate"].firstMatch
        let score = app.staticTexts["gallery-detail-rating-text"].firstMatch
        waitForLabel(score, fragment: "4.25")
        rate.tap()
        let draft = app.staticTexts["gallery-rating-draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        let stars = app.descendants(matching: .any)["gallery-rating-stars"].firstMatch
        stars.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5)).tap()
        XCTAssertEqual(stars.value as? String, "0.5")
        app.buttons["gallery-rating-fixture-switch-session"].firstMatch.tap()
        XCTAssertTrue(draft.waitForNonExistence(timeout: 8))
        waitForLabel(score, fragment: "3.75")
        rate.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        XCTAssertEqual(stars.value as? String, "4.0")
        app.buttons["gallery-rating-confirm"].firstMatch.tap()
        waitForLabel(score, fragment: "3.81")
        XCTAssertTrue(score.label.contains("22"))
    }

    @MainActor private func waitForLabel(_ element: XCUIElement, fragment: String,
                                               file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", fragment),
                                                    object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed, file: file, line: line)
    }

    @MainActor func testGalleryResourcesOpenSeparateRoutesAndReturn() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("resource-signed")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        app.tapToPushScene(home)
        let share = app.buttons["gallery-detail-share"].firstMatch
        let torrent = app.buttons["gallery-detail-torrents"].firstMatch
        let archive = app.buttons["gallery-detail-archive"].firstMatch
        let hath = app.buttons["gallery-detail-hath"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 8))
        XCTAssertTrue(torrent.isHittable)
        XCTAssertTrue(archive.isHittable)
        let actions = app.scrollViews["gallery-detail-actions"].firstMatch
        for _ in 0..<3 where actions.exists && hath.frame.maxX > app.frame.maxX { actions.swipeLeft() }
        XCTAssertTrue(hath.isHittable, app.debugDescription)
        XCTAssertLessThan(share.frame.minX, torrent.frame.minX)
        XCTAssertLessThan(torrent.frame.minX, archive.frame.minX)
        XCTAssertLessThan(archive.frame.minX, hath.frame.minX)
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["gallery-detail-download"].firstMatch.isHittable)
        let anchor = torrent.frame.minY

        // Android's resource dialogs close by a tap outside (no buttons).
        torrent.tap()
        let torrentDialog = app.descendants(matching: .any)["gallery-torrent-dialog"].firstMatch
        XCTAssertTrue(torrentDialog.waitForExistence(timeout: 8), app.debugDescription)
        // The fixture's first request fails: the dialog shows the readable error instead of rows.
        XCTAssertTrue(app.descendants(matching: .any)["gallery-torrent-message"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["gallery-torrent-item-0"].exists)
        app.tapOutsideDialog()
        XCTAssertTrue(torrentDialog.waitForNonExistence(timeout: 5))
        // Opening it again requests the list again (TorrentDownloadController.showTorrentList).
        torrent.tap()
        let torrentRow = app.buttons["gallery-torrent-item-0"].firstMatch
        XCTAssertTrue(torrentRow.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(torrentRow.label.contains("Field Atlas fixture"))
        XCTAssertTrue(torrentRow.label.contains("上传时间: 2025-05-06"))
        XCTAssertTrue(torrentRow.isHittable)
        app.tapOutsideDialog()
        XCTAssertTrue(torrentDialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(torrent.isHittable)
        XCTAssertEqual(torrent.frame.minY, anchor, accuracy: 3)

        archive.tap()
        let archiver = app.descendants(matching: .any)["gallery-archiver-dialog"].firstMatch
        XCTAssertTrue(archiver.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["下载花费:  12 GP"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["预计大小:  24 MB"].firstMatch.exists)
        XCTAssertTrue(app.buttons["gallery-archiver-original"].firstMatch.exists)
        XCTAssertFalse(app.buttons["gallery-hath-item-0"].exists)
        app.tapOutsideDialog()
        XCTAssertTrue(archiver.waitForNonExistence(timeout: 5))
        for _ in 0..<3 where actions.exists && hath.frame.maxX > app.frame.maxX { actions.swipeLeft() }
        XCTAssertTrue(hath.isHittable)

        hath.tap()
        let hathDialog = app.descendants(matching: .any)["gallery-hath-dialog"].firstMatch
        XCTAssertTrue(hathDialog.waitForExistence(timeout: 8), app.debugDescription)
        let hathRow = app.buttons["gallery-hath-item-0"].firstMatch
        XCTAssertTrue(hathRow.waitForExistence(timeout: 8))
        XCTAssertEqual(hathRow.label, "1280 px · 14 MB")
        XCTAssertFalse(app.staticTexts["下载花费:  12 GP"].exists)
        app.tapOutsideDialog()
        XCTAssertTrue(hathDialog.waitForNonExistence(timeout: 5))
        for _ in 0..<3 where actions.exists && share.frame.minX < app.frame.minX { actions.swipeRight() }
        XCTAssertTrue(torrent.isHittable)
        XCTAssertEqual(torrent.frame.minY, anchor, accuracy: 3)

        share.tap()
        let activity = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(activity.waitForExistence(timeout: 10), app.debugDescription)
        let close = activity.buttons["header.closeButton"].firstMatch
        if close.isHittable {
            close.tap()
        } else {
            // Dismiss the native sheet without choosing a destination or copying.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.18)).tap()
        }
        XCTAssertTrue(activity.waitForNonExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(share.isHittable)
        XCTAssertEqual(share.frame.minY, anchor, accuracy: 3)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    /// TorrentDownloadController: a row saves the .torrent in the torrent folder under a status
    /// dialog. The fixture's first file request fails (状态: 失败, 再试一次 reopens the list it
    /// already has), the second saves the file (状态: 已完成, 打开目录 opens Files there).
    @MainActor func testTorrentRowDownloadsTheFileWithStatusAndRetry() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("resource-torrent")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        app.tapToPushScene(home)
        let torrent = app.buttons["gallery-detail-torrents"].firstMatch
        XCTAssertTrue(torrent.waitForExistence(timeout: 8))
        torrent.tap()
        let listDialog = app.descendants(matching: .any)["gallery-torrent-dialog"].firstMatch
        let row = app.buttons["gallery-torrent-item-0"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), app.debugDescription)
        row.tap()

        let status = app.descendants(matching: .any)["gallery-torrent-download-dialog"].firstMatch
        let progress = app.descendants(matching: .any)["gallery-torrent-download-progress"].firstMatch
        let name = app.staticTexts["gallery-torrent-download-name"].firstMatch
        let path = app.staticTexts["gallery-torrent-download-path"].firstMatch
        let state = app.staticTexts["gallery-torrent-download-state"].firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(status.exists)
        XCTAssertFalse(listDialog.exists)
        XCTAssertEqual(progress.label, "0%")
        XCTAssertEqual(name.label, "Field Atlas fixture.torrent")
        // Not cancelable while it downloads.
        app.tapOutsideDialog()
        XCTAssertTrue(status.exists)

        XCTAssertTrue(state.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(state.label, "状态: 失败")
        XCTAssertEqual(path.label, "路径: https://fixture.invalid/atlas.torrent")
        XCTAssertTrue(app.buttons["gallery-torrent-download-ok"].firstMatch.isHittable)
        let retry = app.buttons["gallery-torrent-download-retry"].firstMatch
        XCTAssertEqual(retry.label, "再试一次")
        retry.tap()
        XCTAssertTrue(status.waitForNonExistence(timeout: 5))
        // The list comes back from memory: its row is there at once, without loading.
        XCTAssertTrue(listDialog.waitForExistence(timeout: 5))
        XCTAssertTrue(row.exists, app.debugDescription)
        row.tap()

        XCTAssertTrue(progress.waitForExistence(timeout: 5), app.debugDescription)
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "状态: 已完成"), object: state)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 8), .completed, app.debugDescription)
        XCTAssertTrue(path.label.hasPrefix("路径: "), path.label)
        XCTAssertTrue(path.label.hasSuffix("/Torrent/Field Atlas fixture.torrent"), path.label)
        let file = app.staticTexts["gallery-torrent-fixture-file"].firstMatch
        XCTAssertTrue(file.exists)
        XCTAssertEqual(file.label, "91 bytes")
        XCTAssertFalse(app.buttons["gallery-torrent-download-retry"].exists)
        app.buttons["gallery-torrent-download-ok"].firstMatch.tap()
        XCTAssertTrue(status.waitForNonExistence(timeout: 5))

        // The saved file answers at once the next time, with no request.
        torrent.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(state.label, "状态: 已完成")
        XCTAssertFalse(progress.exists)
        let open = app.buttons["gallery-torrent-download-open"].firstMatch
        XCTAssertEqual(open.label, "打开目录")
        open.tap()
        XCTAssertTrue(status.waitForNonExistence(timeout: 5))
        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        XCTAssertTrue(files.wait(for: .runningForeground, timeout: 10), "打开目录 opens the folder in Files")
        app.activate()
        XCTAssertTrue(torrent.waitForExistence(timeout: 8))
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testWideGalleryResourcesHandleGuestAndEmptyTorrents() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchGalleryInformation("resource-empty")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        app.tapToPushScene(home)
        let torrent = app.buttons["gallery-detail-torrents"].firstMatch
        let archive = app.buttons["gallery-detail-archive"].firstMatch
        let hath = app.buttons["gallery-detail-hath"].firstMatch
        let detailScroll = app.scrollViews.firstMatch
        XCTAssertTrue(torrent.waitForExistence(timeout: 8))
        for _ in 0..<4 where !torrent.isHittable { detailScroll.swipeUp() }
        XCTAssertTrue(torrent.isHittable, app.debugDescription)
        XCTAssertTrue(torrent.label.contains("0"))
        torrent.tap()
        let torrentDialog = app.descendants(matching: .any)["gallery-torrent-dialog"].firstMatch
        let empty = app.descendants(matching: .any)["gallery-torrent-message"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(empty.label, "没有种子")
        XCTAssertFalse(app.buttons["gallery-torrent-item-0"].exists)
        app.tapOutsideDialog()
        XCTAssertTrue(torrentDialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(archive.isHittable, app.debugDescription)
        archive.tap()
        let login = app.staticTexts["请先登录"].firstMatch
        XCTAssertTrue(app.waitForToast("请先登录"))
        XCTAssertFalse(app.descendants(matching: .any)["gallery-archiver-dialog"].exists)
        XCTAssertTrue(login.waitForNonExistence(timeout: 5))
        let actions = app.scrollViews["gallery-detail-actions"].firstMatch
        for _ in 0..<3 where actions.exists && hath.frame.maxX > app.frame.maxX { actions.swipeLeft() }
        hath.tap()
        XCTAssertTrue(app.waitForToast("请先登录"))
        XCTAssertFalse(app.descendants(matching: .any)["gallery-hath-dialog"].exists)
        XCTAssertTrue(torrent.exists)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    /// action_refresh shows the page spinner; a failure is STATE_FAILED, the readable error in
    /// the page tip, and a tap on the tip requests again (GalleryDetailScene.onClick mTip).
    @MainActor func testGalleryMenuRefreshFailureShowsTheTipWhichRetries() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("refresh-retry")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        app.tapToPushScene(home)
        let title = app.topScene.buttons["gallery-detail-copy-title"].firstMatch
        let menu = app.topScene.buttons["gallery-detail-menu-compact"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertTrue(menu.isHittable)
        let y = title.frame.minY
        let refresh = app.buttons["gallery-detail-refresh"].firstMatch
        menu.tap()
        XCTAssertTrue(refresh.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["gallery-detail-browser"].firstMatch.exists)
        refresh.tap()
        let tip = app.topScene.descendants(matching: .any)["gallery-detail-tip"].firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.staticTexts["刷新失败"].exists)
        XCTAssertTrue(app.topScene.buttons["gallery-detail-back"].firstMatch.isHittable)

        tip.tap()
        waitForLabel(title, fragment: "Fresh Atlas & Sky+")
        XCTAssertTrue(tip.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["gallery-detail-more-information"].firstMatch.isHittable)
        XCTAssertEqual(title.frame.minY, y, accuracy: 3)
        XCTAssertTrue(app.staticTexts["0/32P"].firstMatch.exists)

        app.popScene()
        XCTAssertTrue(home.isHittable)
        app.tapToPushScene(home)
        waitForLabel(title, fragment: "Fresh Atlas & Sky+")
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    /// Detail is a scene with no navigation bar (Android has no toolbar on GalleryDetailScene):
    /// wide or compact, its menu floats over the header block.
    @MainActor func testWideGalleryMenuRefreshesFromFloatingChrome() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchGalleryInformation("refresh-wide")
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        app.tapToPushScene(home)
        let menu = app.topScene.buttons["gallery-detail-menu-compact"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(menu.isHittable)
        XCTAssertFalse(app.navigationBars.firstMatch.exists, "One header per scene: no system bar over detail.")
        menu.tap()
        let refresh = app.buttons["gallery-detail-refresh"].firstMatch
        XCTAssertTrue(refresh.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["gallery-detail-browser"].firstMatch.exists)
        refresh.tap()
        waitForLabel(app.topScene.buttons["gallery-detail-copy-title"].firstMatch, fragment: "Fresh Atlas & Sky+")
        XCTAssertTrue(menu.isHittable)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testCoverSearchRetriesPaginatesAndReturnsToOriginalDetail() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("cover-search-retry")
        let entry = try openCoverSearchDetail(app)
        let anchor = entry.frame.minY
        entry.tap()
        XCTAssertTrue(app.waitForScene(titled: "封面搜索", timeout: 8))
        let retry = app.buttons["cover-search-retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["封面搜索失败"].exists)
        retry.tap()
        let first = app.buttons["cover-search-result-900010019003"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8), app.debugDescription)
        let next = app.buttons["cover-search-next"].firstMatch
        XCTAssertTrue(next.isHittable)
        next.tap()
        XCTAssertTrue(app.staticTexts["无法加载下一页"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(first.isHittable)
        next.tap()
        let second = app.buttons["cover-search-result-900010019004"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertFalse(next.exists, "A returned repeat cursor must not loop.")
        XCTAssertEqual(app.buttons.matching(identifier: "cover-search-result-900010019003").count, 1)

        let resultAnchor = second.frame.minY
        second.tap()
        let title = app.topScene.buttons["gallery-detail-copy-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(title.label, "Second botanical match")
        app.popScene()
        XCTAssertTrue(second.isHittable)
        XCTAssertEqual(second.frame.minY, resultAnchor, accuracy: 3)
        app.popScene()
        XCTAssertTrue(entry.isHittable)
        XCTAssertEqual(entry.frame.minY, anchor, accuracy: 3)
        XCTAssertEqual(app.topScene.buttons["gallery-detail-copy-title"].firstMatch.label, "Field Atlas [Spring] & Sky+")
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testCoverSearchUsesTheDisplayedFallbackAfterPreferredCacheArrives() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("cover-search-fallback")
        let entry = try openCoverSearchDetail(app)
        entry.tap()
        let match = app.buttons["cover-search-result-900010019003"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 8), app.debugDescription)
        app.popScene()
        XCTAssertTrue(entry.isHittable)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testCoverSearchRetiresPendingPaginationOnAccountSwitch() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("cover-search-session")
        let entry = try openCoverSearchDetail(app)
        entry.tap()

        let original = app.buttons["cover-search-result-900010019003"].firstMatch
        let fresh = app.buttons["cover-search-result-900010019004"].firstMatch
        let next = app.buttons["cover-search-next"].firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 8))
        next.tap()
        let change = app.buttons["cover-search-fixture-switch-session"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 3))
        change.tap()
        let ended = app.descendants(matching: .any)["cover-search-session-ended"].firstMatch
        XCTAssertTrue(ended.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertFalse(original.exists)
        XCTAssertFalse(next.exists)
        XCTAssertTrue(ended.isHittable)

        app.popScene()
        XCTAssertTrue(entry.isHittable)
        waitForCoverSearchEnablement(entry)
        entry.tap()
        XCTAssertTrue(fresh.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(original.exists)
        XCTAssertFalse(next.exists)
    }

    @MainActor func testWideCoverSearchRejectsForeignCursorAndHandlesMissingCache() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchGalleryInformation("cover-search-untrusted")
        var entry = try openCoverSearchDetail(app)
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        let selectedAnchor = entry.frame.minY
        entry.tap()
        XCTAssertTrue(app.waitForScene(titled: "封面搜索", timeout: 8))
        XCTAssertTrue(app.buttons["cover-search-result-900010019003"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["cover-search-next"].exists)
        app.popScene()
        XCTAssertTrue(entry.isHittable, app.debugDescription)
        XCTAssertEqual(entry.frame.minY, selectedAnchor, accuracy: 3)

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_GALLERY_INFO"] = "cover-search-missing"
        app.launch()
        entry = try openCoverSearchDetail(app)
        entry.tap()
        XCTAssertTrue(app.waitForScene(titled: "封面搜索", timeout: 8))
        XCTAssertTrue(app.staticTexts["封面缓存不可用"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.buttons["cover-search-next"].exists)
        app.popScene()
        XCTAssertTrue(entry.isHittable, app.debugDescription)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor private func openCoverSearchDetail(_ app: XCUIApplication) throws -> XCUIElement {
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        app.tapToPushScene(home)
        let entry = app.buttons["gallery-detail-cover-search"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        // 搜索封面 is the last action; a phone scrolls the action row sideways (A.6).
        let actions = app.scrollViews["gallery-detail-actions"].firstMatch
        // isHittable throws for an element scrolled outside the window: compare frames.
        let scroll = app.topScene.scrollViews.firstMatch
        for _ in 0..<6 where actions.frame.maxY > app.frame.maxY - 20 { scroll.swipeUp(velocity: .slow) }
        for _ in 0..<4 where actions.exists && entry.frame.maxX > app.frame.maxX { actions.swipeLeft() }
        XCTAssertTrue(entry.isHittable, app.debugDescription)
        waitForCoverSearchEnablement(entry)
        return entry
    }

    @MainActor private func waitForCoverSearchEnablement(_ entry: XCUIElement) {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: entry)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 8), .completed)
    }

    @MainActor func testGalleryVersionSheetCancelAndOpenPreserveOriginal() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchGalleryInformation("gallery-versions")
        let entry = openGalleryVersionDetail(app)
        let entryY = entry.frame.minY
        entry.tap()
        // GalleryUpdateDialog: 新版本, one single-choice row per newer version, a tap outside cancels.
        let dialog = app.descendants(matching: .any)["gallery-versions"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 8), app.debugDescription)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'gallery-versions-item-'"))
        let first = app.buttons["gallery-versions-item-0"].firstMatch
        let second = app.buttons["gallery-versions-item-1"].firstMatch
        XCTAssertTrue(first.label.contains("Atlas Revised"))
        XCTAssertTrue(first.label.contains("2026-01-02 12:00"))
        XCTAssertTrue(second.label.contains("Atlas Field Edition"))
        XCTAssertTrue(second.label.contains("2026-03-04 13:00"))
        XCTAssertLessThan(first.frame.minY, second.frame.minY)
        // Only the newer versions: not the gallery itself, nor the version listed twice.
        XCTAssertEqual(rows.count, 2, app.debugDescription)
        app.tapOutsideDialog()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 8))
        let title = app.topScene.buttons["gallery-detail-copy-title"].firstMatch
        XCTAssertEqual(title.label, "Field Atlas [Spring] & Sky+")
        XCTAssertEqual(entry.frame.minY, entryY, accuracy: 3)

        entry.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        second.tap()
        waitForLabel(title, fragment: "Atlas Field Edition")
        XCTAssertFalse(app.topScene.buttons["gallery-detail-new-versions"].exists)
        XCTAssertTrue(app.topScene.buttons["gallery-detail-read"].firstMatch.isHittable)
        app.popScene()
        XCTAssertEqual(title.label, "Field Atlas [Spring] & Sky+")
        XCTAssertTrue(entry.isHittable)
        XCTAssertEqual(entry.frame.minY, entryY, accuracy: 3)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testWideGalleryVersionSelectionAndMissingVersionList() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchGalleryInformation("gallery-versions")
        let entry = openGalleryVersionDetail(app)
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        entry.tap()
        let row = app.buttons["gallery-versions-item-0"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("Atlas Revised"))
        XCTAssertTrue(row.isHittable)
        row.tap()
        let title = app.topScene.buttons["gallery-detail-copy-title"].firstMatch
        waitForLabel(title, fragment: "Atlas Revised")
        XCTAssertFalse(app.topScene.buttons["gallery-detail-new-versions"].exists)
        app.popScene()
        XCTAssertTrue(entry.isHittable)
        XCTAssertEqual(title.label, "Field Atlas [Spring] & Sky+")
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor private func openGalleryVersionDetail(_ app: XCUIApplication) -> XCUIElement {
        let home = app.buttons["gallery-grid-900010019001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        app.tapToPushScene(home)
        let entry = app.buttons["gallery-detail-new-versions"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8), app.debugDescription)
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<4 where !entry.isHittable { scroll.swipeUp() }
        XCTAssertTrue(entry.isHittable, app.debugDescription)
        return entry
    }

    @MainActor private func launchGalleryInformation(_ mode: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_GALLERY_INFO"] = mode
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        return app
    }

    @MainActor func testDetailUploaderAndCategoryOpenIndependentListsAndReturn() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_DETAIL_LINKS"] = "1"
        app.launchArguments += ["-list_mode", "2"]
        app.launch()
        try XCTSkipUnless(app.frame.width >= 800, "Requires wide gallery")
        let home = app.buttons["gallery-grid-900010000001"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        let anchor = home.frame
        app.tapToPushScene(home)

        let uploader = app.buttons["gallery-detail-uploader"].firstMatch
        let category = app.buttons["gallery-detail-category"].firstMatch
        XCTAssertTrue(uploader.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(category.isHittable)
        uploader.tap()
        XCTAssertTrue(app.topScene.buttons["scene-back"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["gallery-grid-900010012001"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["gallery-grid-900010012002"].firstMatch.waitForExistence(timeout: 8),
                      "Pagination must keep the same uploader endpoint.")
        app.popScene()
        XCTAssertTrue(uploader.waitForExistence(timeout: 8))
        XCTAssertTrue(uploader.isHittable)

        category.tap()
        XCTAssertTrue(app.topScene.buttons["scene-back"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["gallery-grid-900010012003"].firstMatch.waitForExistence(timeout: 8),
                      "A category-only search must remain valid without a keyword.")
        XCTAssertFalse(app.buttons["gallery-grid-900010012001"].firstMatch.isHittable)
        app.popScene()
        XCTAssertTrue(category.waitForExistence(timeout: 8))
        XCTAssertTrue(category.isHittable)
        app.popScene()
        XCTAssertTrue(home.isHittable)
        XCTAssertEqual(home.frame.minX, anchor.minX, accuracy: 2)
        XCTAssertEqual(home.frame.minY, anchor.minY, accuracy: 2)
        #else
        throw XCTSkip("Requires iOS")
        #endif
    }

    @MainActor func testBlockingDetailTagUpdatesMountedBrowseAndSettingsCanUndoIt() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_GALLERY_FILTER"] = "detail"
        app.launchArguments += ["-list_mode", "0"]
        app.launch()
        let atlas = app.staticTexts["Filterable Atlas"].firstMatch
        let trail = app.staticTexts["Unrelated Trail Guide"].firstMatch
        XCTAssertTrue(atlas.waitForExistence(timeout: 8))
        XCTAssertTrue(trail.exists)
        atlas.tap()
        let back = app.sceneBackButton
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        let chip = app.buttons["field map fixture"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 8))
        chip.press(forDuration: 0.8)
        // The tag dialog's 添加屏蔽项 row (GalleryListSceneDialog.showTagLongPressDialog).
        let block = app.buttons["gallery-tag-dialog-item-1"].firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 6), app.debugDescription)
        block.tap()
        let confirm = app.buttons["gallery-filter-confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        app.popScene()
        XCTAssertTrue(trail.waitForExistence(timeout: 6))
        XCTAssertTrue(atlas.waitForNonExistence(timeout: 6), "The loaded list must immediately reflect the stored rule.")

        // Settings > EH > 屏蔽画廊 is the profile page's former 过滤器 entry (FilterView).
        app.openSettingsPage("eh")
        let filters = app.buttons["settings-filter"].firstMatch
        app.scrollUntilHittable(filters)
        filters.tap()
        // item_filter.xml: a tap on the rule's text turns it off (struck through).
        let rule = app.buttons["gallery-filter-rule-artist:field map fixture"].firstMatch
        XCTAssertTrue(rule.waitForExistence(timeout: 6), app.debugDescription)
        // isHittable is unreliable on the shadowed card: compare frames instead.
        XCTAssertTrue(app.frame.contains(rule.frame), app.debugDescription)
        XCTAssertEqual(rule.value as? String, "已启用")
        rule.tap()
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "已停用"), object: rule)
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 5), .completed, app.debugDescription)
        XCTAssertTrue(app.activityTitle("屏蔽画廊").exists, app.debugDescription)
        app.activityBack()
        app.settingsBack()
        // Settings covered the mounted Browse list.
        app.closeSettings()
        XCTAssertTrue(atlas.waitForExistence(timeout: 6))
        XCTAssertTrue(trail.exists)
    }

    @MainActor func testAnEntireFilteredPageCanAdvanceToTheNextCursor() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_GALLERY_FILTER"] = "paging"
        app.launchArguments += ["-list_mode", "0"]
        app.launch()
        let next = app.buttons["gallery-filter-next-page"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Filterable Atlas"].exists)
        next.tap()
        XCTAssertTrue(app.staticTexts["Unrelated Trail Guide"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Filterable Atlas"].exists)
        XCTAssertTrue(next.waitForNonExistence(timeout: 6))
    }

    @MainActor func testLongGalleryTagStaysOnOneLineWithinViewport() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_LONG_DETAIL_TAGS"] = "1"
        app.launch()

        let gallery = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        app.tapToPushScene(gallery)
        XCTAssertTrue(app.buttons["gallery-detail-read"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["gallery-detail-open-cover"].exists, "Missing cover URLs must not open an empty preview.")

        let previous = app.buttons["fixture before long tag"].firstMatch
        let longTag = String(repeating: "fixture long tag ", count: 8) + "end"
        let oversized = app.buttons.matching(NSPredicate(format: "label == %@", longTag)).firstMatch
        let following = app.buttons["fixture after long tag"].firstMatch
        XCTAssertTrue(previous.waitForExistence(timeout: 8))
        XCTAssertTrue(oversized.waitForExistence(timeout: 8))
        XCTAssertTrue(following.waitForExistence(timeout: 8))

        let viewport = app.frame
        for chip in [previous, oversized, following] {
            XCTAssertGreaterThanOrEqual(chip.frame.minX, viewport.minX)
            XCTAssertLessThanOrEqual(chip.frame.maxX, viewport.maxX + 1)
        }
        XCTAssertEqual(oversized.frame.height, previous.frame.height, accuracy: 1,
                       "A tag chip is one line (item_gallery_tag), ellipsized when too long.")
        XCTAssertGreaterThanOrEqual(following.frame.minY + 1, oversized.frame.maxY,
                                    "The long chip takes its own row; the next tag wraps below it.")
    }
}
