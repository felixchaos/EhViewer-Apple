import XCTest

/// Each layer of the scene stack names its place (`scene-top` / `scene-covered`), and a
/// covered scene's content is never part of the top scene.
///
/// XCTest on iOS 27 lists accessibility-hidden SwiftUI elements (detail's resource buttons
/// show their hidden symbol images, GalleryResourceActions.swift), so this cannot check what
/// VoiceOver reads; the shell hides covered layers with `accessibilityHidden` for that.
final class SceneStackAccessibilityUITests: XCTestCase {
    @MainActor func testTopSceneHoldsOnlyItsOwnPage() throws {
        #if os(iOS)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_HISTORY_TAG"] = "1"
        app.launchEnvironment["EH_FIXTURE_LAUNCH_PAGE"] = "5"
        app.launch()

        let top = app.topScene
        let origin = top.staticTexts["Synthetic tag history item"].firstMatch
        XCTAssertTrue(origin.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(top.buttons["history-clear-all"].exists)
        XCTAssertFalse(top.buttons["scene-back"].exists, "The launch page is the root scene.")
        origin.tap()

        // Detail is a scene of its own, pushed over History.
        let read = top.buttons["gallery-detail-read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(top.buttons["history-clear-all"].exists, app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "scene-covered").count, 1)

        // A tag search from detail covers it in turn.
        let tag = top.buttons["route fixture"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 8), app.debugDescription)
        tag.tap()
        // GalleryDetailScene.onTagClick starts a GalleryListScene for the tag, wherever the detail
        // came from: the SearchBar titled with the tag, the result list, and no covered
        // scene's buttons.
        let searchTitle = top.buttons.matching(
            NSPredicate(format: "identifier == 'search-bar-title' AND label == %@", "artist:route fixture")).firstMatch
        XCTAssertTrue(searchTitle.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(top.staticTexts["Synthetic history tag result"].firstMatch.waitForExistence(timeout: 8),
                      app.debugDescription)
        XCTAssertFalse(top.buttons["gallery-detail-read"].exists, app.debugDescription)
        XCTAssertFalse(top.buttons["history-clear-all"].exists, app.debugDescription)
        // A pushed gallery list keeps its drawer button (GalleryListScene.onClickLeftIcon) after
        // the back arrow iOS adds for the missing Back key.
        XCTAssertEqual(top.buttons.matching(identifier: "scene-back").count, 1, app.debugDescription)
        XCTAssertEqual(top.buttons.matching(identifier: "scene-drawer").count, 1, app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "scene-covered").count, 2)

        // Back uncovers detail, then History.
        app.popScene()
        XCTAssertTrue(read.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(searchTitle.exists, app.debugDescription)
        app.popScene()
        XCTAssertTrue(top.buttons["history-clear-all"].waitForExistence(timeout: 5), app.debugDescription)
        #else
        throw XCTSkip("Requires the iOS scene stack")
        #endif
    }
}
