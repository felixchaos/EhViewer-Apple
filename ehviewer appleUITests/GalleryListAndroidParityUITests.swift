import XCTest

/// GalleryListScene and EhTopListScene behaviours ported from Android, on synthetic fixtures.
final class GalleryListAndroidParityUITests: XCTestCase {
    /// SearchLayout SEARCH_MODE_IMAGE: 图片搜索 swaps the panel for ImageSearchLayout; without a
    /// picture 请先选择图片 keeps it open; with one the upload carries the checked options.
    @MainActor func testImageSearchUploadsPickedImageWithOptions() {
        continueAfterFailure = false
        let app = launch(["EH_FIXTURE_IMAGE_SEARCH": "1"])
        app.openListSearchPanel()
        let toggle = app.topScene.buttons["search-image-toggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        toggle.tap()
        XCTAssertTrue(app.topScene.descendants(matching: .any)["image-search-title"].firstMatch
            .waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(toggle.label, "关键字搜索")
        app.runListSearch()
        XCTAssertTrue(app.waitForToast("请先选择图片"), app.debugDescription)
        XCTAssertTrue(app.topScene.descendants(matching: .any)["search-layout"].firstMatch.exists)

        let similar = app.topScene.buttons["image-search-uss"].firstMatch
        XCTAssertTrue(similar.isSelected, "使用相似搜索 is checked by default.")
        app.topScene.buttons["image-search-select"].firstMatch.tap()
        XCTAssertTrue(app.topScene.descendants(matching: .any)["image-search-preview"].firstMatch
            .waitForExistence(timeout: 5), app.debugDescription)
        app.topScene.buttons["image-search-osc"].firstMatch.tap()
        app.runListSearch()
        XCTAssertTrue(app.topScene.labelled("Image match uss=1 osc=1 se=0 jpeg=1")
            .waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(app.topScene.buttons["search-bar-title"].firstMatch.label, "搜索")
    }

    /// showAddQuickSearchDialog: an image search cannot become a bookmark.
    @MainActor func testImageSearchCannotBeBookmarked() {
        continueAfterFailure = false
        let app = launch(["EH_FIXTURE_IMAGE_SEARCH": "1"])
        app.openListSearchPanel()
        app.topScene.buttons["search-image-toggle"].firstMatch.tap()
        let select = app.topScene.buttons["image-search-select"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        select.tap()
        app.runListSearch()
        XCTAssertTrue(app.topScene.labelled("Image match uss=1 osc=0 se=0 jpeg=1")
            .waitForExistence(timeout: 8), app.debugDescription)
        app.openListRightDrawer()
        let add = app.buttons["quick-search-save-current"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 6), app.debugDescription)
        add.tap()
        XCTAssertTrue(app.waitForToast("无法添加图片搜索为书签"), app.debugDescription)
    }

    /// GalleryListScene.onTagClick: a tag from a row's item dialog rewrites this list in place
    /// (ListUrlBuilder.set(tag), MODE_TAG); no new scene is pushed.
    @MainActor func testRowTagRewritesTheListInPlace() {
        continueAfterFailure = false
        let app = launch(["EH_FIXTURE_IMAGE_SEARCH": "1"])
        app.openListSearchPanel()
        app.topScene.buttons["search-image-toggle"].firstMatch.tap()
        let select = app.topScene.buttons["image-search-select"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        select.tap()
        app.runListSearch()
        let row = app.topScene.labelled("Image match uss=1 osc=0 se=0 jpeg=1")
        XCTAssertTrue(row.waitForExistence(timeout: 8), app.debugDescription)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "results settle")], timeout: 1.5)
        row.press(forDuration: 1.0)
        let chip = app.buttons["image match artist"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), app.debugDescription)
        chip.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.topScene.labelled("Synthetic Gallery").waitForExistence(timeout: 8),
                      app.debugDescription)
        XCTAssertFalse(app.topScene.buttons["scene-back"].firstMatch.exists, "The tag must not push a new list.")
    }

    /// DownloadManager.startDownload → EhDB.putHistoryInfo: adding a download records the
    /// gallery in 历史 without opening it.
    @MainActor func testAddingADownloadRecordsHistory() {
        continueAfterFailure = false
        let app = launch(["EH_FIXTURE_IMAGE_SEARCH": "1"])
        app.openListSearchPanel()
        app.topScene.buttons["search-image-toggle"].firstMatch.tap()
        let select = app.topScene.buttons["image-search-select"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        select.tap()
        app.topScene.buttons["image-search-se"].firstMatch.tap()
        app.runListSearch()
        let title = "Image match uss=1 osc=0 se=1 jpeg=1"
        let row = app.topScene.labelled(title)
        XCTAssertTrue(row.waitForExistence(timeout: 8), app.debugDescription)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "results settle")], timeout: 1.5)
        row.press(forDuration: 1.0)
        let download = app.buttons["gallery-row-download"].firstMatch
        XCTAssertTrue(download.waitForExistence(timeout: 5), app.debugDescription)
        download.tap()
        // Without labels the download starts at once (CommonOperations.startDownload) and its
        // short toast can be gone before a wait for the label dialog ends, so wait for either.
        let defaultLabel = app.buttons["download-label-dialog-item-0"].firstMatch
        let added = app.staticTexts["已添加至下载列表"].firstMatch
        let registered = app.images["gallery-row-download-registration"].firstMatch
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, !added.exists, !registered.exists, !defaultLabel.exists {}
        if defaultLabel.exists { defaultLabel.tap() }
        XCTAssertTrue(added.exists || registered.waitForExistence(timeout: 5), app.debugDescription)
        app.openDrawerDestination("history")
        XCTAssertTrue(app.topScene.labelled(title).waitForExistence(timeout: 8), app.debugDescription)
    }

    /// Settings.getQuickSearchTip: 读我 comes before the name dialog; a checked 知道了 stops it.
    @MainActor func testQuickSearchTipPrecedesNameDialogUntilAcknowledged() {
        continueAfterFailure = false
        let app = launch(["EH_FIXTURE_QUICK_SEARCH_TIP": "1"])
        app.searchList("tipkeyword")
        app.openListRightDrawer()
        let add = app.buttons["quick-search-save-current"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 6), app.debugDescription)
        add.tap()
        XCTAssertTrue(app.staticTexts["画廊列表的状态将被保存为书签。如果你想保存搜索面板的状态，请先执行搜索。"].firstMatch
            .waitForExistence(timeout: 5), app.debugDescription)
        let check = app.buttons["quick-search-tip-check"].firstMatch
        XCTAssertFalse(check.isSelected)
        check.tap()
        app.buttons["quick-search-tip-confirm"].firstMatch.tap()
        let nameField = app.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), "确定 goes on to the name dialog.")
        app.tapOutsideDialog()
        XCTAssertTrue(nameField.waitForNonExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["quick-search-tip-confirm"].firstMatch.exists, "知道了 was remembered.")
    }

    /// A dialog takes the window's touches, as Android's dialog window does: a tap on the 读我
    /// dialog where it lies over the open drawer's scrim is not the scrim's, so the drawer stays.
    @MainActor func testDialogOverTheOpenRightDrawerKeepsItsTouches() {
        continueAfterFailure = false
        let app = launch(["EH_FIXTURE_QUICK_SEARCH_TIP": "1"])
        app.searchList("tipkeyword")
        app.openListRightDrawer()
        let add = app.buttons["quick-search-save-current"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 6), app.debugDescription)
        let scrim = app.buttons["gallery-right-drawer-scrim"].firstMatch
        XCTAssertTrue(scrim.waitForExistence(timeout: 3), app.debugDescription)
        let drawerEdge = scrim.frame.maxX
        add.tap()
        let tip = app.staticTexts["画廊列表的状态将被保存为书签。如果你想保存搜索面板的状态，请先执行搜索。"].firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 5), app.debugDescription)
        // The message itself: no control of the dialog's is there to take the tap.
        let x = tip.frame.minX + 12
        XCTAssertLessThan(x, drawerEdge, "The dialog's message lies over the drawer's scrim.")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: tip.frame.midY)).tap()
        XCTAssertTrue(tip.exists, "A tap on the message leaves the dialog up.")
        app.tapOutsideDialog()
        XCTAssertTrue(tip.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(add.waitForExistence(timeout: 3) && add.isHittable,
                      "The drawer stayed out under the dialog.\n\(app.debugDescription)")
    }

    /// guideQuickSearch: the list's first run shows 书签栏; 知道了 opens the right drawer.
    @MainActor func testQuickSearchGuideOpensRightDrawer() {
        continueAfterFailure = false
        let app = launch(["EH_FIXTURE_QUICK_SEARCH_GUIDE": "1"], waitsForList: false)
        XCTAssertTrue(app.staticTexts["从右侧滑动打开书签栏面板"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        let dismiss = app.buttons["quick-search-guide-got-it"].firstMatch
        XCTAssertTrue(dismiss.exists, app.debugDescription)
        dismiss.tap()
        XCTAssertTrue(app.buttons["quick-search-save-current"].firstMatch.waitForExistence(timeout: 6), app.debugDescription)
    }

    /// EhTopListScene: the spinner picks one of seven lists; each shows 昨天 … 有史以来; only the
    /// gallery list's period titles open a list, and another list's entry is an uploader search.
    @MainActor func testTopListTypeSpinnerSwitchesListsAndOpensUploaderSearch() {
        continueAfterFailure = false
        let app = launch([:])
        app.openDrawerDestination("toplist")
        let spinner = app.topScene.buttons["top-list-type"].firstMatch
        XCTAssertTrue(spinner.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(spinner.label, "画廊 排行榜")
        XCTAssertTrue(app.topScene.labelled("L0 Yesterday #1").waitForExistence(timeout: 5))
        let titles = ["top-list-period-15", "top-list-period-13", "top-list-period-12", "top-list-period-11"]
            .map { app.topScene.buttons[$0].firstMatch }
        XCTAssertTrue(titles.allSatisfy(\.exists), app.debugDescription)
        XCTAssertEqual(titles.map(\.label), ["昨天", "过去一个月", "过去一年", "有史以来"])
        XCTAssertLessThan(titles[0].frame.minY, titles[1].frame.minY)

        spinner.tap()
        let uploader = app.labelled("上传 排行榜")
        XCTAssertTrue(uploader.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.labelled("等级&审核 排行榜").exists)
        uploader.tap()
        XCTAssertTrue(app.topScene.labelled("L1 Yesterday #1").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(spinner.label, "上传 排行榜")
        XCTAssertFalse(app.topScene.buttons["top-list-period-15"].firstMatch.exists)
        XCTAssertTrue(app.topScene.labelled("昨天").exists)

        app.topScene.buttons["top-list-entry-15-0"].firstMatch.tap()
        let title = app.topScene.labelled("L1 Yesterday #1")
        XCTAssertTrue(app.topScene.buttons["scene-back"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
    }

    /// GalleryListScene.onThumbItemClick (list mode): the thumbnail opens the PopupWindow of the
    /// gallery's list tags beside it (card width less the thumbnail, thumbnail high); the same
    /// thumbnail closes it; a tag searches it in place; a touch elsewhere dismisses the popup
    /// and still reaches what it touched.
    @MainActor func testThumbnailOpensTheTagPopup() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["EH_FIXTURE_LIST_ROWS": "1"], waitsForList: false)
        let thumb = app.topScene.buttons["gallery-list-thumb-900010000400"].firstMatch
        let card = app.topScene.descendants(matching: .any)["gallery-list-card-900010000400"].firstMatch
        let popup = app.descendants(matching: .any)["gallery-thumb-tag-popup"].firstMatch
        XCTAssertTrue(thumb.waitForExistence(timeout: 8), app.debugDescription)

        thumb.tap()
        XCTAssertTrue(popup.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["gallery-thumb-tag-female:fixture tag"].firstMatch.exists)
        XCTAssertTrue(app.buttons["gallery-thumb-tag-language:english"].firstMatch.exists)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "popup slides in")], timeout: 0.5)
        XCTAssertEqual(popup.frame.minX, thumb.frame.maxX, accuracy: 1.5)
        XCTAssertEqual(popup.frame.minY, thumb.frame.minY, accuracy: 1.5)
        XCTAssertEqual(popup.frame.height, thumb.frame.height, accuracy: 1.5)
        // The card element includes CardView's 2dp margin and compat padding around the card.
        XCTAssertEqual(popup.frame.maxX, card.frame.maxX - 4.6, accuracy: 2)

        // The thumbnail that opened it closes it.
        thumb.tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5), app.debugDescription)

        // A tag rewrites the list in place (onTagClick) and dismisses the popup.
        thumb.tap()
        XCTAssertTrue(popup.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["gallery-thumb-tag-language:english"].firstMatch.tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5), app.debugDescription)
        let title = app.topScene.buttons["search-bar-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let tagged = NSPredicate(format: "label == %@", "language:english")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: tagged, object: title)], timeout: 8),
                       .completed, title.label)
        XCTAssertFalse(app.topScene.buttons["scene-back"].firstMatch.exists, "The tag must not push a new list.")

        // A touch outside the popup dismisses it and reaches the card under it.
        XCTAssertTrue(thumb.waitForExistence(timeout: 8), app.debugDescription)
        thumb.tap()
        XCTAssertTrue(popup.waitForExistence(timeout: 5), app.debugDescription)
        let next = app.topScene.descendants(matching: .any)["gallery-list-card-900010000401"].firstMatch
        XCTAssertTrue(next.exists, app.debugDescription)
        next.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.topScene.buttons["gallery-detail-back"].waitForExistence(timeout: 8), app.debugDescription)
    }

    @MainActor private func launch(_ environment: [String: String], waitsForList: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_SEARCH_SCOPE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ADVANCED_SEARCH"] = "1"
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launchArguments += ["-list_mode", "0"]
        app.launch()
        if waitsForList {
            XCTAssertTrue(app.topScene.labelled("Synthetic Gallery").waitForExistence(timeout: 8), app.debugDescription)
        }
        return app
    }
}

extension XCUIElement {
    /// The first element under this one whose label is `label`: a gallery title is a row's
    /// label in one list mode and a text in another.
    func labelled(_ label: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }
}
