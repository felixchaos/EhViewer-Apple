import EhDownload
import EhModels
import Foundation
import Testing
@testable import ehviewer_apple

@MainActor
@Suite(.serialized)
struct GalleryAuxiliaryRecoveryTests {
    @Test(arguments: [
        ("[Group] (Event) Atlas ch. 1-3 [ENG]", "Atlas"),
        ("{Group} Atlas|English", "Atlas"),
        ("[Group] Atlas | English", "Atlas "),
        ("~Label~ Atlas CH. 12-15", "Atlas"),
        ("Atlas ch. 3 stays", "Atlas ch. 3 stays"),
    ])
    func similarityExtractsRegularTitle(_ input: (String, String)) {
        let detail = GalleryDetail(info: .init(title: input.0, titleJpn: "別の題"))
        guard case let .title(actual)? = GallerySimilarity.resolve(detail) else {
            Issue.record("Expected a regular-title route")
            return
        }
        #expect(actual == input.1)
    }

    @Test func similarityUsesFirstRawArtistThenUploaderAndNeverUsesTranslatedTitle() {
        var detail = GalleryDetail(info: .init(title: "[Metadata]", titleJpn: "別の題", uploader: "Uploader"),
                                   tags: [.init(groupName: "group", tags: ["not an artist"]),
                                          .init(groupName: "artist"),
                                          .init(groupName: "artist", tags: ["first artist", "second artist"])])
        guard case let .artist(artist)? = GallerySimilarity.resolve(detail) else {
            Issue.record("Expected an artist route")
            return
        }
        #expect(artist == "first artist")

        detail.tags = []
        guard case let .uploader(uploader)? = GallerySimilarity.resolve(detail) else {
            Issue.record("Expected an uploader route")
            return
        }
        #expect(uploader == "Uploader")
        detail.info.uploader = nil
        #expect(GallerySimilarity.resolve(detail) == nil)
    }

    @Test func localTagProjectionKeepsDetailEvidenceOnlyForCurrentRecordAndAccount() {
        let current = CloudFavoriteContext(generation: UUID(), siteID: 0)
        let replaced = CloudFavoriteContext(generation: UUID(), siteID: 0)
        let clicked = GalleryInfo(gid: -788001, token: "local-tag-a", title: "Inside tapped")
        let matching = GalleryInfo(gid: -788002, token: "local-tag-b", title: "Inside matching",
                                   simpleTags: ["a:route fixture"])
        let outside = GalleryInfo(gid: -788003, token: "local-tag-c", title: "Excluded",
                                  simpleTags: ["a:route fixture"])
        var replacedToken = clicked
        replacedToken.token = "replaced"
        let detailGroups = [GalleryTagGroup(groupName: "artist", tags: ["route fixture", "second tag"])]
        for scope in [TagWorkspaceOrigin.Scope.history, .localFavorites] {
            let origin = TagWorkspaceOrigin(scope: scope, query: "Inside", candidates: [clicked, matching])
            let route = origin.withGallery(clicked, tagGroups: detailGroups, context: current)
                .selecting("artist:route fixture")
            let ids: ([GalleryInfo], CloudFavoriteContext) -> [Int64] = { records, context in
                route.projectLocalLibrary(to: scope, records: records, query: "", context: context).map(\.gid)
            }
            #expect(ids([clicked, matching, outside], current) == [clicked.gid, matching.gid])
            #expect(ids([matching, outside], current) == [matching.gid])
            #expect(ids([replacedToken, matching, outside], current) == [matching.gid])
            #expect(ids([clicked, matching, outside], replaced) == [matching.gid])

            let nested = route.descending(into: "artist:second tag", extra: "", filters: .init())
            #expect(nested.projectLocalLibrary(to: scope, records: [clicked, matching, outside],
                                              query: "", context: current).map(\.gid) == [clicked.gid])
        }
    }

    private enum Failure: Error { case offline }

    private func previews(_ positions: [Int]) -> PreviewSet {
        .large(positions.map { LargePreview(position: $0) })
    }

    @Test func readerDirectoryRequestsOnlyOneSharedBatchForADeepPage() async {
        var pages: [Int] = []
        let source = ReaderPreviewSource(seed: previews([0, 1, 2]), batchCount: 10) { page in
            pages.append(page)
            await Task.yield()
            return (.normal([NormalPreview(position: 24, offsetX: 36), NormalPreview(position: 25, offsetX: 72)]), 10)
        }
        async let first = source.preview(for: 24)
        async let second = source.preview(for: 25)
        let (a, b) = await (first, second)
        if case let .normal(sprite)? = a { #expect(sprite.offsetX == 36) }
        else { Issue.record("Expected the requested first sprite") }
        if case let .normal(sprite)? = b { #expect(sprite.offsetX == 72) }
        else { Issue.record("Expected the requested second sprite") }
        #expect(pages == [8])
        #expect(await source.preview(for: 30) == nil)
        #expect(pages == [8])
    }

    @Test func readerDirectoryLoadsFirstBatchOnceAndDoesNotRetryFailedVisibleBatch() async {
        var pages: [Int] = []
        let source = ReaderPreviewSource(seed: nil, batchCount: nil) { page in
            pages.append(page)
            guard page == 0 else { throw Failure.offline }
            return (self.previews([0, 1, 2]), 4)
        }
        #expect(await source.preview(for: 4) == nil)
        #expect(await source.preview(for: 5) == nil)
        let first = await source.preview(for: 0)
        if case .large? = first { }
        else { Issue.record("Known large preview must survive the failed batch") }
        #expect(pages == [0, 1])
    }

    @Test func closingReaderDirectoryDiscardsLateBatchAndReopeningCanRetry() async {
        let started = Gate(), unblock = Gate()
        var requests: [Int] = []
        let fetch: ReaderPreviewSource.Fetch = { page in
            requests.append(page)
            if requests.count == 1 {
                started.open()
                // Deliberately ignores cancellation like a response already in transit.
                await unblock.wait()
                return (.normal([NormalPreview(position: 24, offsetX: 1)]), 10)
            }
            return (.normal([NormalPreview(position: 24, offsetX: 36)]), 10)
        }
        let original = ReaderPreviewSource(seed: previews([0, 1, 2]), batchCount: 10, fetch: fetch)
        let pending = Task { await original.preview(for: 24) }
        await started.wait()
        original.cancel()
        let reopened = ReaderPreviewSource(seed: previews([0, 1, 2]), batchCount: 10, fetch: fetch)
        let latest = await reopened.preview(for: 24)
        unblock.open()
        #expect(await pending.value == nil)
        if case let .normal(sprite)? = latest { #expect(sprite.offsetX == 36) }
        else { Issue.record("Missing the preview requested after reopening the directory") }
        #expect(requests == [8, 8])
    }

    @Test func distantPreviewBatchFetchesDirectlyAndEarlierImagesRemainReachable() async throws {
        let model = GalleryPreviewsViewModel(seed: previews([0, 1]), totalPages: 5)
        var pages: [Int] = []
        let fetch: @MainActor (Int) async throws -> PreviewSet = { page in
            pages.append(page)
            return self.previews([page * 2, page * 2 + 1])
        }
        #expect(try await model.jumpToBatch(4, fetch: fetch) == 8)
        #expect(pages == [4])
        #expect(model.allPreviews.map(\.position) == [8, 9])
        #expect(model.batchForPosition(9) == 4)
        #expect(!model.hasNextPage)
        #expect(try await model.loadPreviousPage(fetch: fetch))
        #expect(model.allPreviews.map(\.position) == [6, 7, 8, 9])
        #expect(try await model.loadUpTo(position: 4, fetch: fetch))
        #expect(pages == [4, 3, 2])
        #expect(try await model.jumpToBatch(0, fetch: fetch) == 0)
        #expect(pages == [4, 3, 2])
        #expect(model.allPreviews.map(\.position) == [0, 1])
    }

    @Test func failedOrCancelledBatchLeavesCurrentPreviewGridUntouched() async throws {
        let model = GalleryPreviewsViewModel(seed: previews([0, 1]), totalPages: 5)
        do {
            _ = try await model.jumpToBatch(4) { _ in throw Failure.offline }
            Issue.record("Expected a failed batch request")
        } catch Failure.offline {}
        #expect(model.firstPage == 0)
        #expect(model.allPreviews.map(\.position) == [0, 1])
        #expect(try await model.jumpToBatch(3) { _ in self.previews([]) } == nil)
        #expect(model.allPreviews.map(\.position) == [0, 1])

        let started = Gate(), release = Gate()
        let pending = Task {
            try await model.jumpToBatch(4) { _ in
                started.open()
                await release.wait()
                return self.previews([8, 9])
            }
        }
        await started.wait()
        #expect(try await model.jumpToBatch(2) { _ in self.previews([4, 5]) } == 4)
        release.open()
        do {
            _ = try await pending.value
            Issue.record("A late cancelled batch must not be accepted")
        } catch is CancellationError {}
        #expect(model.firstPage == 2)
        #expect(model.allPreviews.map(\.position) == [4, 5])
    }

    @Test func previewJumpFindsOnlyTheExactPositionAndStopsAtTheLastPage() async throws {
        let model = GalleryPreviewsViewModel(seed: previews([0, 4]), totalPages: 3)
        var pages: [Int] = []
        let found = try await model.loadUpTo(position: 2) { page in
            pages.append(page)
            // An overlapping preview and a position greater than the target
            // must not stop the search early, even if the target never appears.
            return self.previews([4, page + 4])
        }
        #expect(!found)
        #expect(pages == [1, 2])
        #expect(model.allPreviews.map(\.position) == [0, 4, 5, 6])
    }

    @Test func failedPreviewPageRetainsDataAndIsRetriedBeforeScrolling() async throws {
        let model = GalleryPreviewsViewModel(seed: previews([0]), totalPages: 4)
        var pages: [Int] = []
        do {
            _ = try await model.loadUpTo(position: 1) { page in
                pages.append(page)
                throw Failure.offline
            }
            Issue.record("Expected preview request to fail")
        } catch Failure.offline {}
        #expect(model.pageFailed)
        #expect(model.nextPage == 1)
        #expect(model.allPreviews.map(\.position) == [0])
        let found = try await model.loadUpTo(position: 1) { page in
            pages.append(page)
            return self.previews([1, 1])
        }
        #expect(found && !model.pageFailed)
        #expect(pages == [1, 1])
        #expect(model.allPreviews.map(\.position) == [0, 1])
    }

    @Test func exactDeepPreviewJumpDoesNotLoadAllInterveningBatches() async throws {
        let model = GalleryPreviewsViewModel(seed: previews(Array(0..<8)), totalPages: 5, galleryPages: 40)
        var batches: [Int] = []
        let found = try await model.loadUpTo(position: 33) { batch in
            batches.append(batch)
            return self.previews(Array((batch * 8)..<((batch + 1) * 8)))
        }
        #expect(found)
        #expect(batches == [4])
        #expect(model.firstPage == 4)
        #expect(model.allPreviews.map(\.position) == Array(32..<40))
        #expect(model.batchForPosition(33) == 4)
        #expect(!model.hasNextPage)
    }

    @Test func missingExactPreviewLeavesOtherBatchesAndViewportUnchanged() async throws {
        let model = GalleryPreviewsViewModel(seed: previews(Array(0..<8)), totalPages: 5, galleryPages: 40)
        var batches: [Int] = []
        let found = try await model.loadUpTo(position: 33) { batch in
            batches.append(batch)
            return self.previews(Array((batch * 8)..<((batch + 1) * 8)).filter { $0 != 33 })
        }
        #expect(!found)
        #expect(batches == [4])
        #expect(model.firstPage == 0)
        #expect(model.nextPage == 1)
        #expect(model.allPreviews.map(\.position) == Array(0..<8))
    }

    @Test func missingCachedPreviewRetriesOnlyItsOwnBatchAndKeepsNeighbors() async throws {
        let model = GalleryPreviewsViewModel(seed: previews(Array(0..<8)), totalPages: 5, galleryPages: 40)
        #expect(try await model.loadNextPage { _ in self.previews([8, 10, 11, 12, 13, 14, 15]) })
        #expect(try await model.loadNextPage { _ in self.previews(Array(16..<24)) })
        var calls: [Int] = []
        #expect(try await !model.loadUpTo(position: 9) { batch in
            calls.append(batch)
            return self.previews([8, 10])
        })
        #expect(calls == [1])
        #expect(model.allPreviews.map(\.position) == Array(0..<24).filter { $0 != 9 })
        #expect(model.canRetryImageJump(to: 9))
        #expect(try await model.loadUpTo(position: 9) { batch in
            calls.append(batch)
            return self.previews(Array(8..<16))
        })
        #expect(calls == [1, 1])
        #expect(model.allPreviews.map(\.position) == Array(0..<24))
        #expect(model.firstPage == 0 && model.nextPage == 3)
    }

    @Test func exactAdjacentJumpSharesCurrentFetchAndRequiresItsTargetBeforeAppending() async throws {
        let model = GalleryPreviewsViewModel(seed: previews(Array(0..<8)), totalPages: 5, galleryPages: 40)
        let started = Gate(), release = Gate(), jumpStarted = Gate()
        let grid = Task {
            try await model.loadNextPage { batch in
                #expect(batch == 1)
                started.open()
                await release.wait()
                return self.previews([8, 10])
            }
        }
        await started.wait()
        let jump = Task {
            jumpStarted.open()
            return try await model.loadUpTo(position: 9) { _ in
                Issue.record("The jump must use the pending fetch")
                return self.previews([])
            }
        }
        await jumpStarted.wait()
        release.open()
        #expect(try await !grid.value)
        #expect(try await !jump.value)
        #expect(model.nextPage == 1 && model.firstPage == 0)
        #expect(model.allPreviews.map(\.position) == Array(0..<8))
    }

    @Test func cancelledExactJumpCannotReplaceTheGridWithLateResults() async throws {
        let model = GalleryPreviewsViewModel(seed: previews(Array(0..<8)), totalPages: 5, galleryPages: 40)
        let started = Gate(), release = Gate()
        let pending = Task {
            try await model.loadUpTo(position: 33) { batch in
                #expect(batch == 4)
                started.open()
                await release.wait()
                return self.previews(Array(32..<40))
            }
        }
        await started.wait()
        model.cancelPageRequest()
        release.open()
        do {
            _ = try await pending.value
            Issue.record("A late exact response must not move a cancelled grid")
        } catch is CancellationError {}
        #expect(model.firstPage == 0 && model.nextPage == 1)
        #expect(model.allPreviews.map(\.position) == Array(0..<8))
    }

    @Test func previewJumpJoinsAnInFlightGridRequest() async throws {
        let model = GalleryPreviewsViewModel(seed: previews([0]), totalPages: 3)
        let started = Gate(), unblock = Gate(), jumpStarted = Gate()
        let grid = Task {
            try await model.loadNextPage { page in
                #expect(page == 1)
                started.open()
                await unblock.wait()
                return self.previews([1])
            }
        }
        await started.wait()
        let jump = Task {
            jumpStarted.open()
            return try await model.loadUpTo(position: 1) { _ in
                Issue.record("A second fetch was started for an existing request")
                return self.previews([])
            }
        }
        await jumpStarted.wait()
        unblock.open()
        #expect(try await grid.value)
        #expect(try await jump.value)
        #expect(model.nextPage == 2)
    }

    @Test func aCancelledPreviewRequestCannotCommitALateResponse() async throws {
        let model = GalleryPreviewsViewModel(seed: previews([0]), totalPages: 2)
        let started = Gate(), unblock = Gate()
        let jump = Task {
            try await model.loadUpTo(position: 7) { _ in
                started.open()
                await unblock.wait()
                return self.previews([7])
            }
        }
        await started.wait()
        model.cancelPageRequest()
        unblock.open()
        do {
            _ = try await jump.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {}
        #expect(!model.pageFailed && !model.isLoadingMore)
        #expect(model.nextPage == 1)
        #expect(model.allPreviews.map(\.position) == [0])
    }

    @Test func allCommentsFailurePreservesSeedAndExplicitRetryReplacesIt() async {
        let model = GalleryCommentsViewModel(comments: [GalleryComment(id: 1)], hasMore: true)
        await model.loadAllComments { throw Failure.offline }
        #expect(model.comments.map(\.id) == [1])
        #expect(model.hasMore && model.loadFailed && !model.isLoading)
        await model.loadAllComments {
            GalleryCommentList(comments: [GalleryComment(id: 1), GalleryComment(id: 2)])
        }
        #expect(model.comments.map(\.id) == [1, 2])
        #expect(!model.hasMore && !model.loadFailed && !model.isLoading)
    }

    @Test func cancelledCommentLoadCannotReplaceANewerResult() async {
        let model = GalleryCommentsViewModel(comments: [GalleryComment(id: 1)], hasMore: true)
        let started = Gate(), unblock = Gate()
        let load = Task {
            await model.loadAllComments {
                started.open()
                await unblock.wait()
                return GalleryCommentList(comments: [GalleryComment(id: 2)])
            }
        }
        await started.wait()
        model.cancelLoading()
        #expect(model.comments.map(\.id) == [1])
        #expect(model.hasMore && !model.loadFailed && !model.isLoading)
        await model.loadAllComments { GalleryCommentList(comments: [GalleryComment(id: 3)]) }
        unblock.open()
        await load.value
        #expect(model.comments.map(\.id) == [3])
    }

    @MainActor
    @Test func replacedDetailSessionRejectsLateDetailAndCommentUpdates() async {
        let model = GalleryDetailViewModel()
        let gid: Int64 = 9700019
        let token = "fixture"
        let status = GalleryStatusCache.shared
        let original = GalleryDetailScope(gid: gid, token: token, session: status.cloudFavoriteContext)
        let started = Gate(), release = Gate()
        let old = Task {
            await model.activate(original) { _ in
                started.open()
                await release.wait()
                return .init(info: .init(gid: gid, token: token, title: "Old"))
            }
        }
        await started.wait()
        status.resetCloudState()
        let current = GalleryDetailScope(gid: gid, token: token, session: status.cloudFavoriteContext)
        await model.activate(current) { _ in
            .init(info: .init(gid: gid, token: token, title: "Current"))
        }
        release.open()
        await old.value
        model.updateComments(.init(comments: [.init(id: 100)]), scope: original)
        #expect(model.detail?.info.title == "Current")
        #expect(model.comments.isEmpty)
        #expect(!model.isLoading)
        model.updateComments(.init(comments: [.init(id: 200)]), scope: current)
        #expect(model.comments.map(\.id) == [200])
        #expect(GalleryCache.shared.getDetail(gid: gid)?.comments.comments.map(\.id) == [200])
        GalleryCache.shared.removeDetail(gid: gid)
    }

    @Test func coverSearchRetirementRejectsLatePageEvenIfSiteReturns() async {
        let old = GalleryCoverSearchSession()
        let new = GalleryCoverSearchSession()
        let started = Gate(), release = Gate()
        await old.loadInitial(site: .eHentai, isCurrent: { true }) {
            .init(galleries: [.init(gid: 1)], pages: -1, nextHref: "/?f_shash=atlas&next=42")
        }
        let finishing = Task {
            await old.loadMore(attempt: 1, site: .eHentai, isCurrent: { true }) { url in
                #expect(url.absoluteString == "https://e-hentai.org/?f_shash=atlas&next=42")
                started.open()
                await release.wait()
                return .init(galleries: [.init(gid: 2)], pages: -1)
            }
        }
        await started.wait()
        old.retire()
        await new.loadInitial(site: .eHentai, isCurrent: { true }) {
            .init(galleries: [.init(gid: 3)], pages: -1)
        }
        release.open()
        await finishing.value
        #expect(old.galleries.isEmpty && old.nextURL == nil && !old.appending)
        #expect(new.galleries.map(\.gid) == [3])
    }

    private func queueTick() -> AsyncStream<Void> {
        AsyncStream { signal in
            signal.yield(())
            signal.finish()
        }
    }

    @Test func detailDownloadObservationCanUpdateFromIdleAndResampleAfterReentry() async {
        let status = GalleryDetailDownloadStatus()
        let key = GalleryDetailDownloadStatus.ObservationKey(gid: 7, active: true)
        #expect(status.action(for: 7) == nil)
        await status.observe(key, changes: { queueTick() }, read: { _ in DownloadManager.stateInvalid })
        #expect(status.action(for: 7) == .enqueue)
        await status.observe(key, changes: { queueTick() }, read: { _ in DownloadManager.stateWait })
        #expect(status.action(for: 7) == .queued)
        await status.observe(.init(gid: 7, active: false), changes: {
            Issue.record("An inactive detail must not subscribe")
            return queueTick()
        })
        await status.observe(key, changes: { queueTick() }, read: { _ in DownloadManager.stateFinish })
        #expect(status.action(for: 7) == .openReader)
        #expect(status.action(for: 8) == nil)
    }

    @Test func replacementDetailDownloadObservationDiscardsPreviousRead() async {
        let status = GalleryDetailDownloadStatus()
        let started = Gate(), release = Gate()
        let key = GalleryDetailDownloadStatus.ObservationKey(gid: 7, active: true)
        let old = Task {
            await status.observe(key, changes: { queueTick() }, read: { _ in
                started.open()
                await release.wait()
                return DownloadManager.stateFinish
            })
        }
        await started.wait()
        await status.observe(key, changes: { queueTick() }, read: { _ in DownloadManager.stateInvalid })
        release.open()
        await old.value
        #expect(status.action(for: 7) == .enqueue)
    }

    @Test func cancelledDetailDownloadObservationDiscardsInFlightRead() async {
        let status = GalleryDetailDownloadStatus()
        let started = Gate(), release = Gate()
        let first = Task {
            await status.observe(.init(gid: 7, active: true), changes: { queueTick() }, read: { _ in
                started.open()
                await release.wait()
                return DownloadManager.stateFinish
            })
        }
        await started.wait()
        first.cancel()
        await status.observe(.init(gid: 8, active: true), changes: { queueTick() },
                             read: { _ in DownloadManager.stateFailed })
        release.open()
        await first.value
        #expect(status.action(for: 7) == nil)
        #expect(status.action(for: 8) == .retry)
    }

    @Test func retiredRatingDraftAndResultCannotAffectReplacementDetail() async throws {
        let model = GalleryDetailViewModel()
        let gid: Int64 = 9700021
        let token = "fixture"
        let scope = GalleryDetailScope(gid: gid, token: token, session: GalleryStatusCache.shared.cloudFavoriteContext)
        defer { GalleryCache.shared.removeDetail(gid: gid) }
        await model.activate(scope) { _ in
            .init(info: .init(gid: gid, token: token, rating: 4), apiUid: 1, apiKey: "fixture", ratingCount: 9)
        }
        let oldRoute = try #require(model.makeRatingRoute(for: scope))
        let started = Gate(), release = Gate()
        let old = Task {
            await model.rateGallery(oldRoute, rating: 2) {
                started.open()
                await release.wait()
                return .init(rating: 3.5, ratingCount: 10)
            }
        }
        await started.wait()
        #expect(model.ratingPending)
        model.reset()
        GalleryCache.shared.removeDetail(gid: gid)
        await model.activate(scope) { _ in
            .init(info: .init(gid: gid, token: token, rating: 4.25), apiUid: 1, apiKey: "fixture", ratingCount: 11)
        }
        #expect(!model.ratingPending)
        await model.rateGallery(oldRoute, rating: 2) {
            Issue.record("A draft from the previous detail lifetime must not submit")
            return .init(rating: 2, ratingCount: 1)
        }
        let replacement = try #require(model.makeRatingRoute(for: scope))
        let newStarted = Gate(), newRelease = Gate()
        let new = Task {
            await model.rateGallery(replacement, rating: 4) {
                newStarted.open()
                await newRelease.wait()
                return .init(rating: 4.12, ratingCount: 12)
            }
        }
        await newStarted.wait()
        release.open()
        await old.value
        #expect(model.ratingPending)
        #expect(model.detail?.info.rating == 4.25)
        #expect(GalleryCache.shared.getDetail(gid: gid)?.ratingCount == 11)
        newRelease.open()
        await new.value
        #expect(!model.ratingPending)
        #expect(model.detail?.info.rating == 4.12)
        #expect(GalleryCache.shared.getDetail(gid: gid)?.ratingCount == 12)
    }

    private final class Gate {
        private var opened = false
        private var waiter: CheckedContinuation<Void, Never>?
        func wait() async {
            if !opened { await withCheckedContinuation { waiter = $0 } }
        }
        func open() {
            opened = true
            waiter?.resume()
            waiter = nil
        }
    }
}
