import XCTest

/// What scrolling a list re-evaluates, read from the app's own body counters
/// (`EhFixtureBodyCountProbe`). Moving the scroll position creates the rows that come into view
/// and nothing else: the page (`GalleryListView`) and the shell (`MainTabView`) do not depend on
/// where the list is scrolled to, and a row already on screen does not run again. The device log
/// once showed the whole list page re-evaluated about five times a second while scrolling.
///
/// The iOS 17 chrome driver (UIScrollView KVO) is forced, as the iPadOS 17 device runs it.
final class ListScrollBodyCountUITests: XCTestCase {
    private struct Counts: CustomStringConvertible {
        let values: [String: Int]
        var description: String { values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ") }
        subscript(_ name: String) -> Int { values[name, default: 0] }
        func delta(_ name: String, since before: Counts) -> Int { self[name] - before[name] }
    }

    /// Rows after the synthetic gallery in the fixture's one-page list.
    private static let extraRows = 90
    private static let cellPredicate = NSPredicate(format:
        "identifier BEGINSWITH 'gallery-list-card-' OR identifier BEGINSWITH 'gallery-grid-'")

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    @MainActor func testScrollingTheCardListRunsOnlyNewRows() {
        checkScroll(listMode: 0)
    }

    @MainActor func testScrollingTheWaterfallRunsOnlyNewCells() {
        checkScroll(listMode: 2)
    }

    /// Favorites, History and Downloads, each with its fixture's rows.
    @MainActor func testScrollingFavoritesRunsOnlyNewRows() {
        checkLibraryScroll(page: "FavoritesScene", environment: ["EH_FIXTURE_FAST_LIBRARY": "1",
                                                                 "EH_FIXTURE_LAUNCH_PAGE": "3"])
    }

    @MainActor func testScrollingHistoryRunsOnlyNewRows() {
        checkLibraryScroll(page: "HistoryView", environment: ["EH_FIXTURE_FAST_LIBRARY": "1",
                                                              "EH_FIXTURE_LAUNCH_PAGE": "5"])
    }

    @MainActor func testScrollingDownloadsRunsOnlyNewRows() {
        checkLibraryScroll(page: "DownloadsScene", environment: ["EH_FIXTURE_DOWNLOAD_PAGINATION": "1",
                                                                 "EH_FIXTURE_LAUNCH_PAGE": "4"])
    }

    @MainActor private func launchApp(_ environment: [String: String], arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        // The device is an iPad held in landscape.
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_BODY_COUNTS"] = "1"
        app.launchEnvironment["EH_FIXTURE_LEGACY_CHROME_SCROLL"] = "1"
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launchArguments += arguments
        app.launch()
        return app
    }

    @MainActor private func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat,
                                 velocity: XCUIGestureVelocity = .default) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: velocity, thenHoldForDuration: 0)
    }

    @MainActor private func checkLibraryScroll(page: String, environment: [String: String]) {
        let app = launchApp(environment)
        XCTAssertTrue(app.descendants(matching: .any)["fixture-body-counts"].waitForExistence(timeout: 10))
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "page loads")], timeout: 3)
        let before = settledCounts(app)
        XCTAssertGreaterThan(before[page], 0, "\(page) is not on screen: \(before)")
        for _ in 0..<6 { drag(app, from: 0.8, to: 0.3) }
        let down = settledCounts(app)
        // One slow stroke back reverses the direction without reaching the top: a pull past the
        // top refreshes, which does reload the page.
        drag(app, from: 0.45, to: 0.65, velocity: .slow)
        let after = settledCounts(app)
        let summary = "\(page): start \(before)\ndown \(down)\nup \(after)"
        record(summary)
        XCTAssertEqual(after.delta("MainTabView", since: before), 0, summary)
        XCTAssertEqual(after.delta(page, since: before), 0, summary)
    }

    @MainActor private func checkScroll(listMode: Int) {
        let app = launchApp(["EH_FIXTURE_PLACEHOLDER_COVERS": "1", "EH_FIXTURE_LONG_LIST": "\(Self.extraRows)"],
                            arguments: ["-list_mode", "\(listMode)"])

        let first = app.galleryRow(titled: "Synthetic Gallery")
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        let search = app.topScene.buttons["search-bar-title"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6), app.debugDescription)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "launch settles")], timeout: 1)
        let shownY = search.frame.minY
        let before = settledCounts(app)
        var log = ["mode \(listMode): start \(before)"]

        // Down the list, far enough to cross many rows and to hide the search bar.
        let strokes = 8
        for stroke in 1...strokes {
            drag(app, from: 0.8, to: 0.3)
            if stroke == 2 || stroke == strokes { log.append("down \(stroke): \(readCounts(app))") }
        }
        waitUntil(search, isShown: false, shownY: shownY)
        let deepest = reachedRow(app)
        let down = settledCounts(app)
        log.append("down settled (deepest row \(deepest)): \(down)")

        // Back up to the top, which brings the search bar back.
        for stroke in 1...(strokes + 4) {
            drag(app, from: 0.3, to: 0.8)
            if stroke == 2 { log.append("up \(stroke): \(readCounts(app))") }
        }
        waitUntil(search, isShown: true, shownY: shownY)
        XCTAssertTrue(first.waitForExistence(timeout: 5), app.debugDescription)
        let after = settledCounts(app)
        log.append("up settled: \(after)")
        let summary = log.joined(separator: "\n")
        record(summary)

        XCTAssertGreaterThan(deepest, 20, "The script must cross many rows.\n\(summary)")
        XCTAssertEqual(after.delta("MainTabView", since: before), 0, summary)
        // The search bar and FAB hide once and come back once; whether they are hidden is read
        // by the frame that draws them, not by the page.
        XCTAssertEqual(down.delta("GalleryListView", since: before), 0, summary)
        XCTAssertEqual(after.delta("GalleryListView", since: before), 0, summary)
        // Each row may be built once on the way down and once on the way back up, when the lazy
        // container has let it go; a row on screen is never built again by the scroll.
        if listMode == 2 && UIDevice.current.userInterfaceIdiom == .pad {
            let options = XCTExpectedFailure.Options()
            options.isStrict = false
            XCTExpectFailure("On a landscape iPad the waterfall (GalleryWaterfallViewport) builds its covers "
                             + "about 3.5 times each over this script: covers already on screen run again. "
                             + "The page and the shell stay untouched.", options: options)
        }
        let rows = after.delta("GalleryRow", since: before)
        XCTAssertLessThanOrEqual(rows, 2 * (deepest + 1), summary)
        XCTAssertLessThanOrEqual(down.delta("GalleryRow", since: before), deepest + 1, summary)
        if listMode == 0 {
            XCTAssertLessThanOrEqual(after.delta("EhGalleryListCard", since: before), 2 * (deepest + 1), summary)
            XCTAssertLessThanOrEqual(down.delta("EhGalleryListCard", since: before), deepest + 1, summary)
        }
    }

    /// The highest fixture row index that has been laid out (cells are named by gid).
    @MainActor private func reachedRow(_ app: XCUIApplication) -> Int {
        let cells = app.topScene.descendants(matching: .any).matching(Self.cellPredicate).allElementsBoundByIndex
        return cells.compactMap { cell -> Int? in
            guard let gid = Int64(cell.identifier.split(separator: "-").last ?? "") else { return nil }
            let index = gid - 900010030000
            return (1...Int64(Self.extraRows)).contains(index) ? Int(index) : nil
        }.max() ?? 0
    }

    @MainActor private func readCounts(_ app: XCUIApplication) -> Counts {
        let probe = app.descendants(matching: .any)["fixture-body-counts"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 5), app.debugDescription)
        var values: [String: Int] = [:]
        for pair in ((probe.value as? String) ?? "").split(separator: " ") {
            let parts = pair.split(separator: "=")
            guard parts.count == 2 else { continue }
            values[String(parts[0])] = Int(parts[1].prefix { $0.isNumber }) ?? 0
        }
        return Counts(values: values)
    }

    /// The counts once they have stood still for a second: deceleration and animations have ended.
    @MainActor private func settledCounts(_ app: XCUIApplication, file: StaticString = #filePath,
                                          line: UInt = #line) -> Counts {
        var last = readCounts(app)
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "counters stand still")], timeout: 1)
            let next = readCounts(app)
            if next.values == last.values { return next }
            last = next
        }
        XCTFail("The body counters never stood still: \(last)", file: file, line: line)
        return last
    }

    /// The search card at `shownY`, or moved up off the page (SearchBarMover). Judged by its frame:
    /// the moved card can still overlap the status bar strip, where XCTest calls it hittable.
    @MainActor private func waitUntil(_ search: XCUIElement, isShown: Bool, shownY: CGFloat,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard search.exists else { return !isShown }
            let y = search.frame.minY
            return isShown ? abs(y - shownY) < 2 : y < shownY - 20
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 6), .completed,
                       "Expected the search card shown=\(isShown): \(search)", file: file, line: line)
    }

    /// Keeps the numbers in the result bundle, where a passing run can be read too.
    @MainActor private func record(_ summary: String) {
        let attachment = XCTAttachment(string: summary)
        attachment.name = "Body counts"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
