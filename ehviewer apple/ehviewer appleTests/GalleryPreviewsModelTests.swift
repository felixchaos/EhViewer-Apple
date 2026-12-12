import EhAPI
import EhModels
import Foundation
import Testing
@testable import ehviewer_apple

/// GalleryPreviewsScene's ContentHelper: first load, pages at either end, go to, tips.
@MainActor
struct GalleryPreviewsModelTests {
    private enum Failure: Error { case offline }

    /// Five pages of four previews; `failing` pages throw.
    @MainActor private final class Site {
        var requests: [Int] = []
        var failing: Set<Int> = []
        var empty = false
        var toasts: [String] = []

        func fetch(_ page: Int) async throws -> (PreviewSet, Int) {
            requests.append(page)
            if failing.contains(page) { throw URLError(.timedOut) }
            if empty { return (.large([]), 1) }
            return (.large((page * 4..<page * 4 + 4).map { LargePreview(position: $0) }), 5)
        }

        func model() -> GalleryPreviewsModel {
            GalleryPreviewsModel(fetch: { try await self.fetch($0) }, toast: { self.toasts.append($0) })
        }
    }

    private func positions(_ model: GalleryPreviewsModel) -> [Int] { model.previews.map(\.position) }

    @Test func firstRefreshLoadsTheFirstPageOnceBehindTheProgressView() async {
        let site = Site()
        let model = site.model()
        model.firstRefresh()
        #expect(model.shown == .progress)
        await model.settle()
        model.firstRefresh()
        await model.settle()
        #expect(site.requests == [0])
        #expect(model.shown == .content)
        #expect(positions(model) == [0, 1, 2, 3])
        #expect(model.pages == 5 && model.startPage == 0 && model.endPage == 1)
    }

    @Test func aFailedFirstLoadIsTheTipAndItsTapRetries() async {
        let site = Site()
        site.failing = [0]
        let model = site.model()
        model.firstRefresh()
        await model.settle()
        #expect(model.shown == .tip(EhError.localizedMessage(for: URLError(.timedOut))))
        #expect(site.toasts.isEmpty)
        site.failing = []
        model.refresh()
        #expect(model.shown == .progress)
        await model.settle()
        #expect(model.shown == .content)
    }

    @Test func noPreviewsShowTheHelpersDefaultEmptyString() async {
        let site = Site()
        site.empty = true
        let model = site.model()
        model.firstRefresh()
        await model.settle()
        #expect(model.shown == .tip("No hint"))
    }

    @Test func theBottomLoadsTheNextPageUntilTheLastAndAFailureIsAToast() async {
        let site = Site()
        let model = site.model()
        model.firstRefresh()
        await model.settle()
        model.footerRefreshIfAlmostBottom()
        #expect(model.footerRefreshing)
        await model.settle()
        #expect(positions(model) == Array(0..<8))
        #expect(model.endPage == 2 && !model.footerRefreshing)

        site.failing = [2]
        model.footerRefreshIfAlmostBottom()
        await model.settle()
        #expect(site.toasts.count == 1)
        #expect(model.shown == .content && positions(model) == Array(0..<8))

        site.failing = []
        for _ in 0..<3 {
            model.footerRefreshIfAlmostBottom()
            await model.settle()
        }
        #expect(model.endPage == 5 && positions(model) == Array(0..<20))
        let requests = site.requests.count
        model.footerRefreshIfAlmostBottom()
        #expect(site.requests.count == requests, "Nothing is left to load at the bottom.")
        // A pull up past the end reloads the last page (TYPE_REFRESH_PAGE).
        model.footerPull()
        await model.settle()
        #expect(site.requests.last == 4 && positions(model) == Array(0..<20))
    }

    @Test func goToAPageFarAwayReplacesTheGridAndThePullAtTheTopAddsThePageBefore() async {
        let site = Site()
        let model = site.model()
        model.firstRefresh()
        await model.settle()
        model.goTo(3)
        #expect(model.headerRefreshing)
        await model.settle()
        #expect(positions(model) == [12, 13, 14, 15])
        #expect(model.startPage == 3 && model.endPage == 4)
        #expect(model.scrollRequest?.position == 12)
        #expect(model.page(forTopPosition: 13) == 3)

        await model.headerRefresh()
        #expect(positions(model) == Array(8..<16))
        #expect(model.startPage == 2)
        // The pull keeps the rows that were at the top in place.
        #expect(model.scrollRequest?.position == 12)
        #expect(model.page(forTopPosition: 9) == 2)
        #expect(model.loadedLaterBatch(containing: 9)?.index == 2)

        // A loaded page only scrolls; the page just before is added above.
        let requests = site.requests.count
        model.goTo(3)
        #expect(site.requests.count == requests && model.scrollRequest?.position == 12)
        model.goTo(1)
        await model.settle()
        #expect(positions(model) == Array(4..<16) && model.scrollRequest?.position == 4)
    }

    @Test func thePullOnTheFirstPageReloadsIt() async {
        let site = Site()
        let model = site.model()
        model.firstRefresh()
        await model.settle()
        model.footerRefreshIfAlmostBottom()
        await model.settle()
        await model.headerRefresh()
        #expect(site.requests == [0, 1, 0])
        #expect(positions(model) == [0, 1, 2, 3] && model.endPage == 1)
    }
}
