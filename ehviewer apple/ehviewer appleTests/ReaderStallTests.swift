//
//  ReaderStallTests.swift
//  ehviewer appleTests
//
//  阅读器「进度到 100% 之后掉回无限转圈」的那个死状态。
//
//  成因：downloadImageData 开头有
//  `guard !downloadingImages.contains(index) else { return }`，而下载被取消时
//  （每次翻页都会 preloadTask?.cancel()）只清 downloadProgress、并在 defer 里
//  把 index 从 downloadingImages 摘掉。于是可能出现：预加载正在下第 N 页 →
//  用户翻页把它取消 → onPageChange(N) 撞上还没摘干净的 downloadingImages 直接
//  返回 → 取消的任务收尾。最后没有任何任务在跑，这一页永远停在转圈上。
//
//  isStalled 是自愈看护 superviseLoading 的判据，这里守着它：漏判就等于
//  bug 原样回来，误判则会在正常下载途中重复发起请求。
//

import Testing
import EhDatabase
import EhDownload
import EhSettings
import EhSpider
import EhModels
import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import ehviewer_apple

@MainActor
struct ReaderStallTests {

    private func makeViewModel() -> ReaderViewModel {
        let vm = ReaderViewModel()
        vm.gid = 1
        vm.token = "t"
        vm.totalPages = 10
        return vm
    }

    /// 地址已解析、图没拿到、没报错、没人在下 → 就是那个死状态
    @Test func stalledWhenNothingIsInFlight() {
        let vm = makeViewModel()
        vm.imageURLs[3] = "https://example.invalid/3.jpg"

        #expect(vm.isStalled(3))
    }

    /// 图已经在手上 → 不是死状态，别再去发请求
    @Test func notStalledWhenImageReady() {
        let vm = makeViewModel()
        vm.imageURLs[3] = "https://example.invalid/3.jpg"
        vm.cachedImages[3] = PlatformImage()

        #expect(!vm.isStalled(3))
    }

    /// 已经判定失败 → 交给错误界面的「重新加载」，看护不该抢
    @Test func notStalledWhenErrored() {
        let vm = makeViewModel()
        vm.imageURLs[3] = "https://example.invalid/3.jpg"
        vm.errorPages.insert(3)

        #expect(!vm.isStalled(3))
    }

    /// 连地址都还没有也算死状态：解析 pToken 这一步同样会被翻页取消，
    /// 卡在那一层一样是永久转圈
    @Test func stalledBeforeURLResolved() {
        let vm = makeViewModel()

        #expect(vm.isStalled(5))
    }
}

// MARK: - 标签精确搜索式

/// 点列表行里的标签 chip 要能真的搜到东西。
///
/// 带命名空间的标签此前是原样透传的：`female:big ass` 里的空格把它拆成
/// `female:big` 和 `ass` 两个词，搜不到任何结果。而不含空格的标签
/// （`parody:haikyuu!!`）恰好是好的，所以这个 bug 只在一部分标签上出现。
@MainActor
struct TagQueryTests {

    @Test func namespacedTagWithSpaceIsQuoted() {
        #expect(GalleryListView.exactTagQuery(for: "female:big ass") == "female:\"big ass$\"")
    }

    @Test func bareTagIsQuoted() {
        #expect(GalleryListView.exactTagQuery(for: "big ass") == "\"big ass$\"")
    }

    @Test func namespacedTagWithoutSpaceStillQuoted() {
        #expect(GalleryListView.exactTagQuery(for: "parody:haikyuu!!") == "parody:\"haikyuu!!$\"")
    }

    /// 冒号在开头或结尾时不拆，整体当成裸标签处理，别拼出 `:"..."` 这种废式子
    @Test func degenerateColonsFallBackToBareForm() {
        #expect(GalleryListView.exactTagQuery(for: ":x") == "\":x$\"")
        #expect(GalleryListView.exactTagQuery(for: "x:") == "\"x:$\"")
    }
}

@MainActor
struct ReaderResizeTests {
    @Test func unfoldingAndRefoldingPreserveTheSecondaryLogicalPage() {
        let vm = ReaderViewModel()
        vm.totalPages = 10
        vm.applyOpeningPage(4, galleryID: vm.gid)
        vm.computeSpreads()

        vm.updateLayout(screenWidth: 820, screenHeight: 650)
        #expect(vm.isDoublePageEnabled)
        #expect(vm.currentSpreadIndex == 2)
        #expect(vm.pageTurnTarget(forSpreadID: 2) == nil)
        #expect(vm.pageTurnTarget(forSpreadID: 3) == 5)
        #expect(vm.pageTurnTarget(forSpreadID: nil) == nil)

        #expect(vm.horizontalAnchor(for: .spread) == 2)
        vm.startPageInput()
        vm.beginHorizontalPaging(.spread)
        vm.updateLayout(screenWidth: 410, screenHeight: 800)
        #expect(vm.settleHorizontalPaging(.spread, anchor: 1) == .unchanged)
        #expect(!vm.isDoublePageEnabled)
        #expect(vm.currentPage == 4)
        #expect(vm.horizontalAnchor(for: .single) == 4)
        #expect(vm.currentSpreadIndex == 4)
    }

    @Test func rotationKeepsCoverAndVerticalAnchorAndHonorsManualMode() {
        let vm = ReaderViewModel()
        vm.totalPages = 10
        vm.applyOpeningPage(0, galleryID: vm.gid)
        vm.verticalScrollPage = 0
        vm.updateLayout(screenWidth: 820, screenHeight: 650)
        #expect(vm.spreads.first?.pages == [0])
        #expect(vm.verticalScrollPage == 0)
        #expect(vm.pageTurnTarget(forSpreadID: 0) == nil)
        vm.toggleDoublePage()
        vm.updateLayout(screenWidth: 1024, screenHeight: 680)
        #expect(!vm.isDoublePageEnabled)
        #expect(vm.currentPage == 0)
    }
    @Test func verticalLayoutDoesNotAutoPairAndKeepsManualSinglePageOnReturn() {
        let vm = ReaderViewModel()
        vm.totalPages = 5
        vm.applyOpeningPage(2, galleryID: vm.gid)
        vm.selectReadingDirection(.topToBottom)
        vm.updateLayout(screenWidth: 820, screenHeight: 650)
        vm.computeSpreads()
        #expect(!vm.isDoublePageEnabled)
        #expect(vm.pageTurnTarget(forSpreadID: 3) == 3)

        vm.selectReadingDirection(.leftToRight)
        #expect(vm.isDoublePageEnabled)
        vm.toggleDoublePage()
        vm.selectReadingDirection(.topToBottom)
        vm.updateLayout(screenWidth: 1024, screenHeight: 680)
        vm.selectReadingDirection(.rightToLeft)
        #expect(!vm.isDoublePageEnabled)
        #expect(vm.currentPage == 2)
    }

}

@MainActor
struct ReaderNavigationCommandTests {
    @Test func directionChangeCommitsInputAndDefaultWithoutWritingProgressOrAnotherReader() throws {
        let suite = "reader-direction-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let progress = ReaderProgressStore(defaults: defaults)
        var stored = 3
        var writes = [Int]()
        let initial = ReadingDirection(persistedRawValue: stored)
        let other = ReaderViewModel(readingDirection: initial)
        let vm = ReaderViewModel(readingDirection: initial, saveReadingDirection: {
            if let update = $0.persistedUpdate(from: stored) {
                stored = update
                writes.append(update)
            }
        })
        vm.gid = 93
        vm.totalPages = 7
        vm.startPageInput()
        defer { vm.stopPageInput() }
        vm.updateLayout(screenWidth: 1024, screenHeight: 650)
        vm.setDoublePagePreference(false)
        #expect(vm.navigate(.seek(2), progress: progress)?.page == 2)
        vm.selectReadingDirection(.topToBottom)
        #expect(stored == 3)
        #expect(writes.isEmpty)

        vm.selectReadingDirection(.rightToLeft)
        #expect(vm.readingDirection == .rightToLeft)
        #expect(other.readingDirection == .topToBottom)
        #expect(vm.navigate(.verticalViewport(1), progress: progress) == nil)
        vm.beginHorizontalPaging(.single)
        vm.toggleHorizontalReadingDirection()
        #expect(vm.readingDirection == .leftToRight)
        #expect(vm.settleHorizontalPaging(.single, anchor: 3) == .restoreExplicitAnchor)
        #expect(progress.savedPage(for: 93) == 2)
        #expect(vm.currentPage == 2)
        vm.beginHorizontalPaging(.single)
        #expect(vm.settleHorizontalPaging(.single, anchor: 3) == .move(to: 3))
        #expect(vm.navigate(.horizontalViewport(3), progress: progress)?.page == 3)

        vm.setDoublePagePreference(true)
        vm.selectReadingDirection(.topToBottom)
        #expect(vm.currentPage == 3)
        #expect(vm.verticalPositionRequest?.page == 3)
        #expect(!vm.isDoublePageEnabled)
        #expect(vm.navigate(.horizontalViewport(4), progress: progress) == nil)
        vm.selectReadingDirection(.rightToLeft)
        #expect(vm.isDoublePageEnabled)
        #expect(vm.verticalPositionRequest == nil)
        #expect(progress.savedPage(for: 93) == 3)
        #expect(writes == [1, 0, 2, 1])
    }

    @Test func controlsAndViewportsShareOneSelectionAndOneProgressWritePath() throws {
        let suite = "reader-command-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let progress = ReaderProgressStore(defaults: defaults)
        let vm = ReaderViewModel()
        _ = vm.prepareForGallery(targetGid: 91, targetToken: "fixture")
        vm.totalPages = 10
        vm.startPageInput()
        defer { vm.stopPageInput() }
        vm.updateLayout(screenWidth: 1024, screenHeight: 680)

        #expect(vm.navigate(.seek(4), progress: progress)?.hidesChrome == false)
        #expect(progress.savedPage(for: 91) == 4)
        #expect(vm.currentSpreadIndex == vm.spreadIndex(for: 4))
        #expect(vm.navigate(.step(forward: true, automatic: true), progress: progress)?.page == 5)
        #expect(vm.navigate(.horizontalViewport(7), progress: progress)?.hidesChrome == true)
        #expect(progress.savedPage(for: 91) == 7)

        vm.selectReadingDirection(.topToBottom)
        vm.updateLayout(screenWidth: 410, screenHeight: 830)
        #expect(vm.currentPage == 7)
        #expect(progress.savedPage(for: 91) == 7)
        #expect(vm.navigate(.horizontalViewport(0), progress: progress) == nil)
        #expect(vm.navigate(.step(forward: false, automatic: false), progress: progress)?.page == 6)
        #expect(vm.verticalPositionRequest?.page == 6)
        let request = vm.verticalPositionRequest
        #if os(iOS)
        #expect(vm.navigate(.verticalViewport(5), progress: progress) == nil)
        #expect(progress.savedPage(for: 91) == 6)
        vm.beginVerticalViewportInput()
        #endif
        #expect(vm.navigate(.verticalViewport(5), progress: progress)?.page == 5)
        #expect(vm.verticalPositionRequest == request)
        #expect(vm.navigate(.verticalViewport(5), progress: progress) == nil)
        #expect(vm.navigate(.seek(-1), progress: progress) == nil)
        #expect(progress.savedPage(for: 91) == 5)
        #if os(iOS)
        vm.requireFreshVerticalViewportInput()
        #expect(vm.navigate(.verticalViewport(8), progress: progress) == nil)
        #expect(progress.savedPage(for: 91) == 5)
        vm.beginVerticalViewportInput()
        #expect(vm.navigate(.verticalViewport(4), progress: progress)?.page == 4)
        vm.updateLayout(screenWidth: 830, screenHeight: 410)
        #expect(vm.navigate(.verticalViewport(6), progress: progress) == nil)
        #expect(progress.savedPage(for: 91) == 4)
        vm.beginVerticalViewportInput()
        #expect(vm.navigate(.verticalViewport(5), progress: progress)?.page == 5)
        #endif

        vm.stopPageInput()
        #expect(vm.navigate(.jump(2), progress: progress) == nil)
        #expect(progress.savedPage(for: 91) == 5)
    }
}

@MainActor
struct ReaderWidePageTests {
    private func makeReader() -> ReaderViewModel {
        let vm = ReaderViewModel()
        vm.totalPages = 9
        vm.applyOpeningPage(4, galleryID: vm.gid)
        vm.updateLayout(screenWidth: 1024, screenHeight: 680)
        return vm
    }

    private func artwork(wide: Bool) -> PlatformImage {
        let width = wide ? 48 : 24
        let height = wide ? 24 : 48
        let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                           bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        #if os(iOS)
        return UIImage(cgImage: cg)
        #else
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
        #endif
    }

    @Test func separatesLandscapePagesAtEitherSideAndPreservesExactLogicalPage() {
        let vm = makeReader()
        let wide = artwork(wide: true)
        #expect(vm.spreads.map(\.pages) == [[0], [1, 2], [3, 4], [5, 6], [7, 8]])
        vm.publishDecodedPage(wide, at: 2)
        #expect(vm.spreads.map(\.pages) == [[0], [1], [2], [3, 4], [5, 6], [7, 8]])
        vm.publishDecodedPage(wide, at: 3)
        #expect(vm.spreads.map(\.pages) == [[0], [1], [2], [3], [4, 5], [6, 7], [8]])
        #expect(vm.currentSpreadIndex == 4)
        #expect(vm.currentPage == 4)
        #expect(vm.pageTurnTarget(forSpreadID: vm.currentSpreadIndex) == nil)
        vm.selectReadingDirection(.rightToLeft)
        #expect(vm.spreadPresentation(at: 2)?.canvas.layers.first?.image === wide)
        vm.selectReadingDirection(.leftToRight)
        #expect(vm.spreadPresentation(at: 3)?.displayedPage == 3)
    }

    @Test func learnsInSinglePageModeAndDoesNotForgetEvictedDimensions() {
        let vm = makeReader()
        vm.toggleDoublePage()
        vm.publishDecodedPage(artwork(wide: true), at: 4)
        vm.cachedImages.removeAll()
        #expect(vm.spreads.map(\.pages) == (0..<9).map { [$0] })
        vm.toggleDoublePage()
        #expect(vm.spreads.map(\.pages) == [[0], [1, 2], [3], [4], [5, 6], [7, 8]])
        #expect(vm.spreads[vm.spreadIndex(for: 4)].isSingle)
        #expect(vm.currentPage == 4)
        _ = vm.prepareForGallery(targetGid: 1584, targetToken: "fixture")
        vm.totalPages = 9
        vm.computeSpreads()
        #expect(vm.spreads.map(\.pages) == [[0], [1, 2], [3, 4], [5, 6], [7, 8]])
    }

    @Test func repeatedAndUnchangedShapesDoNotInvalidateTheScrollAnchor() {
        let vm = makeReader()
        let wide = artwork(wide: true)
        let portrait = artwork(wide: false)
        let before = vm.spreadLayoutRevision
        vm.publishDecodedPage(portrait, at: 1)
        #expect(vm.spreadLayoutRevision == before)
        vm.publishDecodedPage(wide, at: 2)
        let changed = vm.spreadLayoutRevision
        #expect(changed != before)
        vm.publishDecodedPage(wide, at: 2)
        #expect(vm.spreadLayoutRevision == changed)
        vm.publishDecodedPage(portrait, at: 2)
        #expect(vm.spreadLayoutRevision != changed)
        #expect(vm.spreads.map(\.pages) == [[0], [1, 2], [3, 4], [5, 6], [7, 8]])
    }

    #if os(iOS)
    @Test func rotatedSourceUsesDisplayDimensions() throws {
        let vm = makeReader()
        let portrait = artwork(wide: false)
        let rotated = UIImage(cgImage: try #require(portrait.cgImage), scale: 1, orientation: .right)
        vm.publishDecodedPage(rotated, at: 4)
        #expect(vm.spreads[vm.spreadIndex(for: 4)].pages == [4])
    }

    @Test func downloadedAndSharedImagesApplyTheSamePageShape() async throws {
        let owner = makeReader()
        let viewer = makeReader()
        let gid = Int64.random(in: 900010012000...900010099999)
        owner.gid = gid
        viewer.gid = gid
        owner.token = "fixture"
        viewer.token = "fixture"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try #require(artwork(wide: true).pngData()).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        owner.imageURLs[4] = url.absoluteString
        await owner.loadDownloadedPage(4, from: url, source: url.absoluteString)
        #expect(owner.spreads[owner.spreadIndex(for: 4)].pages == [4])
        #expect(viewer.cachedImages.isEmpty)
        viewer.imageURLs[4] = url.absoluteString
        viewer.learnCachedSpreadShapes(for: [3, 4])
        #expect(viewer.spreads[viewer.spreadIndex(for: 4)].pages == [4])
        #expect(viewer.cachedImages.isEmpty)
    }
    #endif
}

@MainActor
struct ReaderOpeningTests {
    private func withStore(_ operation: (ReaderProgressStore, UserDefaults) -> Void) throws {
        let suite = "ehviewer.reader-opening.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        operation(ReaderProgressStore(defaults: defaults), defaults)
    }

    @Test func explicitPageOverridesResumeWithoutFallingBackForInvalidLinks() throws {
        try withStore { progress, _ in
            progress.save(4, for: 42)
            #expect(progress.openingPage(for: 42, requested: 0, pageCount: 6) == 0)
            #expect(progress.openingPage(for: 42, requested: 5, pageCount: 6) == 5)
            #expect(progress.openingPage(for: 42, requested: -1, pageCount: 6) == nil)
            #expect(progress.openingPage(for: 42, requested: 6, pageCount: 6) == nil)
            #expect(progress.openingPage(for: 42, requested: 0, pageCount: 0) == nil)
        }
    }

    @Test func persistedResumeUsesExistingKeysAndGalleryIsolation() throws {
        try withStore { progress, defaults in
            defaults.set(9, forKey: "reading_progress_42")
            #expect(progress.openingPage(for: 42, requested: nil, pageCount: 5) == 4)
            #expect(progress.openingPage(for: 42, requested: nil, pageCount: 0) == nil)
            #expect(progress.openingPage(for: 43, requested: nil, pageCount: 9) == nil)

            progress.save(0, for: 43)
            let reopened = ReaderProgressStore(defaults: defaults)
            #expect(reopened.openingPage(for: 43, requested: nil, pageCount: 9) == 0)
            #expect(defaults.object(forKey: "reading_progress_43") as? Int == 0)
            #expect(defaults.object(forKey: "reading_progress_42") as? Int == 9)
        }
    }

    @Test func resettingDownloadPagesOnlyRefreshesMatchedResume() throws {
        try withStore { progress, _ in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            progress.save(3, for: 41)
            progress.save(0, for: 42)
            progress.save(5, for: 43)
            progress.setRecentGallery(42, at: now)
            #expect(!progress.resetSavedPages(for: [41]))
            #expect(progress.savedPage(for: 41) == nil)
            #expect(progress.savedPage(for: 42) == 0)
            #expect(progress.resetSavedPages(for: [42, 99]))
            #expect(progress.savedPage(for: 42) == nil)
            #expect(progress.savedPage(for: 43) == 5)
            #expect(progress.recentGalleryID(now: now, maxAge: 86_400) == 42)
            #expect(!progress.resetSavedPages(for: [42]))
        }
    }

    @Test func clearingRecentGalleryPreservesSavedFirstPageAndOtherPages() throws {
        try withStore { progress, defaults in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            progress.save(0, for: 42)
            progress.save(3, for: 43)
            progress.setRecentGallery(42, at: now)
            #expect(progress.recentGalleryID(now: now, maxAge: 86_400) == 42)
            #expect(progress.recentGalleryID(now: now.addingTimeInterval(86_400), maxAge: 86_400) == nil)

            progress.clearRecentGallery()
            #expect(defaults.object(forKey: "eh_last_reading_gid") == nil)
            #expect(defaults.object(forKey: "eh_last_reading_time") == nil)
            #expect(progress.savedPage(for: 42) == 0)
            #expect(progress.savedPage(for: 43) == 3)
        }
    }

    @Test func twoSessionsKeepIndependentPagesAndOnlyActiveTurnChangesSharedResume() throws {
        try withStore { progress, _ in
            let a = ReaderViewModel()
            let b = ReaderViewModel()
            for reader in [a, b] {
                _ = reader.prepareForGallery(targetGid: 42, targetToken: "fixture")
                reader.totalPages = 9
                reader.startPageInput()
            }
            a.resolveOpeningPage(1, progress: progress)
            b.resolveOpeningPage(nil, progress: progress)
            #expect(b.currentPage == 1)
            #expect(b.navigate(.jump(5), progress: progress)?.page == 5)
            #expect(a.currentPage == 1)

            a.stopPageInput()
            a.resolveOpeningPage(1, progress: progress)
            #expect(progress.savedPage(for: 42) == 5)
            let resumed = ReaderViewModel()
            _ = resumed.prepareForGallery(targetGid: 42, targetToken: "fixture")
            resumed.totalPages = 9
            resumed.resolveOpeningPage(nil, progress: progress)
            #expect(resumed.currentPage == 5)
            #expect(b.currentPage == 5)
            #expect(a.navigate(.jump(7), progress: progress) == nil)
            #expect(b.navigate(.step(forward: false, automatic: false), progress: progress)?.page == 4)
            #expect(progress.savedPage(for: 42) == 4)
            b.stopPageInput()
        }
    }

    @Test func mountedReaderDoesNotRestoreResetUntilNewPageSelection() throws {
        try withStore { progress, _ in
            let mounted = ReaderViewModel()
            _ = mounted.prepareForGallery(targetGid: 42, targetToken: "fixture")
            mounted.totalPages = 9
            mounted.startPageInput()
            mounted.resolveOpeningPage(5, progress: progress)
            progress.resetSavedPages(for: [42])
            mounted.resolveOpeningPage(5, progress: progress)
            #expect(mounted.currentPage == 5)
            #expect(progress.savedPage(for: 42) == nil)

            mounted.stopPageInput()
            #expect(progress.savedPage(for: 42) == nil)
            let reopened = ReaderViewModel()
            _ = reopened.prepareForGallery(targetGid: 42, targetToken: "fixture")
            reopened.totalPages = 9
            reopened.startPageInput()
            reopened.resolveOpeningPage(nil, progress: progress)
            #expect(reopened.currentPage == 0)
            #expect(progress.savedPage(for: 42) == nil)
            #expect(reopened.navigate(.jump(2), progress: progress)?.page == 2)
            #expect(progress.savedPage(for: 42) == 2)
            reopened.stopPageInput()
        }
    }

    @Test func sameGalleryReentryResynchronizesAllReaderAnchors() throws {
        try withStore { progress, _ in
            let vm = ReaderViewModel()
            vm.gid = 42
            vm.token = "fixture"
            vm.totalPages = 12
            vm.applyOpeningPage(1, galleryID: vm.gid)
            vm.isDoublePageEnabled = true
            vm.computeSpreads()
            progress.save(7, for: 42)

            #expect(!vm.prepareForGallery(targetGid: 42, targetToken: "fixture"))
            vm.applyOpeningPage(nil, galleryID: 42, progress: progress)
            #expect(vm.currentPage == 7)
            #expect(vm.horizontalAnchor(for: .single) == 7)
            #expect(vm.verticalScrollPage == 7)
            #expect(vm.currentSpreadIndex == vm.spreadIndex(for: 7))

            vm.applyOpeningPage(3, galleryID: 42, progress: progress)
            #expect(vm.currentPage == 3)
            #expect(vm.horizontalAnchor(for: .single) == 3)
            #expect(vm.verticalScrollPage == 3)
            #expect(vm.currentSpreadIndex == vm.spreadIndex(for: 3))

            vm.applyOpeningPage(12, galleryID: 42, progress: progress)
            #expect(vm.currentPage == 3)
            #expect(progress.savedPage(for: 42) == 7)
        }
    }
}

struct ReaderPagingCommitTests {
    private func origin(_ page: Int = 1, surface: ReaderPagingCommit.Surface = .single,
                        selection: UInt64 = 0, viewport: UInt64 = 0, layout: UInt64 = 0) -> ReaderPagingCommit.Origin {
        .init(surface: surface, page: page, selection: selection, viewport: viewport, spreadLayout: layout)
    }

    @Test func abortedGestureDoesNotCommitTransientCandidate() {
        var paging = ReaderPagingCommit()
        paging.begin(origin())
        paging.begin(origin())
        #expect(paging.settle(at: origin(), candidate: 1, totalPages: 5) == .unchanged)
        #expect(paging.settle(at: origin(), candidate: 2, totalPages: 5) == .unchanged)
    }

    @Test func settleCommitsOnlyTheLandingPageInEitherDirection() {
        var paging = ReaderPagingCommit()
        paging.begin(origin())
        paging.begin(origin())
        #expect(paging.settle(at: origin(), candidate: 3, totalPages: 5) == .move(to: 3))
        paging.begin(origin(3, selection: 1))
        #expect(paging.settle(at: origin(3, selection: 1), candidate: 2, totalPages: 5) == .move(to: 2))
    }

    @Test func explicitJumpWinsEvenWhenTheReaderReturnsToTheSamePageBeforeIdle() {
        var paging = ReaderPagingCommit()
        paging.begin(origin())
        #expect(paging.settle(at: origin(4, selection: 1), candidate: 2, totalPages: 5) == .restoreExplicitAnchor)

        paging.begin(origin())
        paging.begin(origin(1, selection: 2))
        #expect(paging.settle(at: origin(1, selection: 2), candidate: 2, totalPages: 5) == .restoreExplicitAnchor)
    }

    @Test func layoutAndInputChangesCannotCommitUnderTheNewGeometry() {
        var paging = ReaderPagingCommit()
        let spread = origin(surface: .spread)
        paging.begin(spread)
        #expect(paging.settle(at: origin(surface: .spread, layout: 1), candidate: 3, totalPages: 5) == .restoreExplicitAnchor)
        paging.begin(origin())
        #expect(paging.settle(at: origin(viewport: 1), candidate: 2, totalPages: 5) == .restoreExplicitAnchor)
    }

    @Test func outgoingViewportCannotConsumeOrCancelAnIncomingGesture() {
        var paging = ReaderPagingCommit()
        let spread = origin(surface: .spread, viewport: 1)
        paging.begin(origin())
        paging.begin(spread)
        paging.cancel(.single)
        #expect(paging.settle(at: origin(), candidate: 2, totalPages: 5) == .unchanged)
        #expect(paging.settle(at: spread, candidate: 3, totalPages: 5) == .move(to: 3))
    }

    @Test func nilOrInvalidFinalAnchorDoesNotChangeProgress() {
        for candidate in [nil, -1, 5] {
            var paging = ReaderPagingCommit()
            paging.begin(origin())
            #expect(paging.settle(at: origin(), candidate: candidate, totalPages: 5) == .unchanged)
        }
    }
}

@MainActor
struct ReaderDownloadedPageIOTests {
    @Test func loadingAFileDoesNotRunOnTheMainThreadAndClearsExistingError() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001001
        let url = URL(fileURLWithPath: "/fixture-only/00000001.png")
        vm.imageURLs[0] = url.absoluteString
        vm.errorPages.insert(0)
        vm.downloadProgress[0] = 0.5

        let gate = HeldReaderFileDecode()
        let task = Task {
            await vm.loadDownloadedPage(0, from: url, source: url.absoluteString, decode: { gate.decode($0) })
        }
        var entered = gate.entered.makeAsyncIterator()
        #expect(await entered.next() == false)
        #expect(vm.cachedImages[0] == nil)
        gate.release()
        await task.value
        #expect(vm.cachedImages[0] != nil)
        #expect(!vm.errorPages.contains(0))
        #expect(vm.downloadProgress[0] == nil)
    }

    @Test func cancelledFileReadCannotPublish() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001002
        let url = URL(fileURLWithPath: "/fixture-only/00000001.png")
        vm.imageURLs[0] = url.absoluteString

        let gate = HeldReaderFileDecode()
        let task = Task {
            await vm.loadDownloadedPage(0, from: url, source: url.absoluteString, decode: { gate.decode($0) })
        }
        var entered = gate.entered.makeAsyncIterator()
        #expect(await entered.next() == false)
        task.cancel()
        gate.release()
        await task.value
        #expect(vm.cachedImages[0] == nil)
        #expect(!vm.errorPages.contains(0))
    }

    @Test func oldFileReadCannotPublishAfterSameGalleryIsReopened() async {
        let vm = ReaderViewModel()
        let gid: Int64 = 900010001003
        vm.gid = gid
        let url = URL(fileURLWithPath: "/fixture-only/00000001.png")
        vm.imageURLs[0] = url.absoluteString

        let gate = HeldReaderFileDecode()
        let task = Task {
            await vm.loadDownloadedPage(0, from: url, source: url.absoluteString, decode: { gate.decode($0) })
        }
        var entered = gate.entered.makeAsyncIterator()
        #expect(await entered.next() == false)
        _ = vm.prepareForGallery(targetGid: gid + 1, targetToken: "fixture")
        _ = vm.prepareForGallery(targetGid: gid, targetToken: "fixture")
        vm.imageURLs[0] = url.absoluteString
        gate.release()
        await task.value
        #expect(vm.cachedImages[0] == nil)
        #expect(!vm.errorPages.contains(0))
    }

    @Test func missingDownloadedFileKeepsExistingReadError() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001004
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("reader-missing-filename-\(UUID())")
        vm.imageURLs[0] = url.absoluteString
        await vm.loadDownloadedPage(0, from: url, source: url.absoluteString)
        #expect(vm.cachedImages[0] == nil)
        #expect(vm.errorPages.contains(0))
        #expect(vm.errorMessages[0] == "本地文件读取失败")
    }
}

private final class HeldReaderFileDecode: Sendable {
    let entered: AsyncStream<Bool>
    private let continuation: AsyncStream<Bool>.Continuation
    private let wait = DispatchSemaphore(value: 0)

    init() {
        let (stream, continuation) = AsyncStream<Bool>.makeStream()
        self.entered = stream
        self.continuation = continuation
    }

    nonisolated func decode(_ url: URL) -> PlatformImage? {
        continuation.yield(Thread.isMainThread)
        continuation.finish()
        // Bound the fixture even if an assertion or task fails before release.
        guard wait.wait(timeout: .now() + 5) == .success else { return nil }
        return PlatformImage()
    }

    func release() { wait.signal() }
}

@MainActor
struct ReaderDiskCacheOwnershipTests {
    @Test func currentMissAllowsTheExistingURLFallback() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001011
        let result = await vm.readPageFromDiskCache(0, lookup: { _, _ in nil })
        #expect(result == .missing)
    }

    @Test func diskHitNeverAsksForMetadataAndClearsOnlyThatPagesFailure() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001017
        vm.totalPages = 2
        vm.errorPages = [0, 1]
        vm.errorMessages = [0: "old metadata failure", 1: "unrelated"]
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!
        await vm.downloadImageData(0, cacheLookup: { _, _ in png }, metadata: .once,
                                   resolver: neverResolveMetadata)
        #expect(vm.cachedImages[0] != nil)
        #expect(vm.imageURLs[0] == nil)
        #expect(vm.errorPages == [1])
        #expect(vm.errorMessages == [1: "unrelated"])
        #expect(await vm.pageExport(0, cacheLookup: { _, _ in png })?.bytes == png)
    }

    @Test func diskMissRunsTheCurrentMetadataResolverOnce() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001018
        vm.totalPages = 1
        let tape = ArtworkEventTape()
        let resolver = ReaderViewModel.PageResolver(
            html: { _ in
                tape.events.append("metadata")
                throw URLError(.notConnectedToInternet)
            },
            page: { _ in
                Issue.record("A failed metadata lookup must not continue to image URLs.")
                throw URLError(.notConnectedToInternet)
            },
            sleep: { _ in Issue.record("One-shot admission must not schedule metadata retries.") }
        )
        await vm.downloadImageData(0, cacheLookup: { _, _ in
            await tape.recordDiskMiss()
        }, metadata: .once, resolver: resolver)
        #expect(tape.events == ["disk", "metadata"])
        #expect(vm.cachedImages[0] == nil)
        #expect(vm.activeDownloadPages().isEmpty)
    }

    @Test func missingImportedPageCannotUseTemporaryBytesOrMetadata() async {
        let vm = ReaderViewModel()
        _ = vm.prepareForGallery(targetGid: -900010001019, targetToken: "offline-import-v1")
        vm.totalPages = 1
        await vm.downloadImageData(0, cacheLookup: { _, _ in
            Issue.record("An imported gallery may not substitute a missing managed file from the temporary cache.")
            return nil
        }, metadata: .retry, resolver: neverResolveMetadata)
        #expect(vm.errorPages == [0])
        #expect(vm.cachedImages[0] == nil)
        #expect(vm.imageURLs[0] == nil)
    }

    private var neverResolveMetadata: ReaderViewModel.PageResolver {
        .init(html: { _ in
            Issue.record("Metadata must not be needed for this page.")
            throw URLError(.notConnectedToInternet)
        }, page: { _ in
            Issue.record("Remote page lookup is not allowed.")
            throw URLError(.notConnectedToInternet)
        }, sleep: { _ in Issue.record("Unexpected retry.") })
    }

    @MainActor private final class ArtworkEventTape {
        var events: [String] = []
        func recordDiskMiss() -> Data? {
            events.append("disk")
            return nil
        }
    }

    @Test func cancelledOrRetriedMissCannotReachFallback() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001012
        let cancelled = HeldReaderCacheLookup()
        let oldTask = Task { await vm.readPageFromDiskCache(0, lookup: { _, _ in await cancelled.read() }) }
        await cancelled.waitUntilStarted()
        oldTask.cancel()
        await cancelled.finish()
        #expect(await oldTask.value == .stale)

        let retried = HeldReaderCacheLookup()
        let newerRetry = Task { await vm.readPageFromDiskCache(0, lookup: { _, _ in await retried.read() }) }
        await retried.waitUntilStarted()
        vm.retryGeneration[0] = 1
        await retried.finish()
        #expect(await newerRetry.value == .stale)
    }

    @Test func oldCacheHitCannotPublishAfterABAContextSwitch() async {
        let vm = ReaderViewModel()
        let original: Int64 = 900010001014
        vm.gid = original
        let hit = HeldReaderCacheLookup()
        let task = Task { await vm.readPageFromDiskCache(0, lookup: { _, _ in await hit.read() }) }
        await hit.waitUntilStarted()
        _ = vm.prepareForGallery(targetGid: original + 1, targetToken: "fixture")
        _ = vm.prepareForGallery(targetGid: original, targetToken: "fixture")
        await hit.finish(with: Data([99]))
        #expect(await task.value == .stale)
        #expect(vm.cachedImages[0] == nil)
    }

    @Test func closingReaderRetiresOnlyItsWorkAndReopenRejectsLateResults() async {
        let firstReader = ReaderViewModel()
        let otherReader = ReaderViewModel()
        firstReader.gid = 900010001015
        otherReader.gid = firstReader.gid
        firstReader.totalPages = 1
        otherReader.totalPages = 1
        firstReader.startPageInput()
        otherReader.startPageInput()
        let old = HeldReaderCacheLookup()
        let other = HeldReaderCacheLookup()
        let new = HeldReaderCacheLookup()

        let oldTask = Task { await firstReader.downloadImageData(0, cacheLookup: { _, _ in await old.read() }) }
        await old.waitUntilStarted()
        let otherTask = Task { await otherReader.downloadImageData(0, cacheLookup: { _, _ in await other.read() }) }
        await other.waitUntilStarted()
        firstReader.downloadProgress[0] = 0.6
        firstReader.stopPageInput()

        #expect(firstReader.activeDownloadPages().isEmpty)
        #expect(firstReader.downloadProgress.isEmpty)
        #expect(otherReader.activeDownloadPages() == [0])
        await firstReader.downloadImageData(0, cacheLookup: { _, _ in
            Issue.record("A retired reader may not schedule new image work.")
            return nil
        })

        firstReader.startPageInput()
        let newTask = Task { await firstReader.downloadImageData(0, cacheLookup: { _, _ in await new.read() }) }
        await new.waitUntilStarted()
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!
        await old.finish(with: png)
        await oldTask.value
        #expect(firstReader.activeDownloadPages() == [0])
        #expect(firstReader.cachedImages[0] == nil)
        #expect(firstReader.errorPages.isEmpty)
        await new.finish(with: png)
        await newTask.value
        #expect(firstReader.cachedImages[0] != nil)
        await other.finish()
        await otherTask.value
        firstReader.stopPageInput()
        otherReader.stopPageInput()
    }

    @Test func cancellingACellWaitKeepsTheSameReadersTaskAlive() async {
        let reader = ReaderViewModel()
        reader.gid = 900010001016
        reader.totalPages = 1
        reader.startPageInput()
        let source = HeldReaderCacheLookup()
        let visibleCell = Task { await reader.downloadImageData(0, cacheLookup: { _, _ in await source.read() }) }
        await source.waitUntilStarted()
        let slot = reader.imageDownloadOwner(for: 0)?.slot
        visibleCell.cancel()
        #expect(reader.imageDownloadOwner(for: 0)?.slot == slot)
        let nextCell = Task {
            await reader.downloadImageData(0, cacheLookup: { _, _ in
                Issue.record("A reappearing page must join the pending bytes, not start a second request.")
                return nil
            })
        }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!
        await source.finish(with: png)
        await visibleCell.value
        await nextCell.value
        #expect(reader.cachedImages[0] != nil)
        reader.stopPageInput()
    }

    @Test func cancelledLookupCannotDropItsReplacementTaskSlot() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001013
        vm.totalPages = 1
        let old = HeldReaderCacheLookup()
        let replacement = HeldReaderCacheLookup()

        let first = Task { await vm.downloadImageData(0, cacheLookup: { _, _ in await old.read() }) }
        await old.waitUntilStarted()
        vm.cancelDownload(0)
        let current = Task { await vm.downloadImageData(0, cacheLookup: { _, _ in await replacement.read() }) }
        await replacement.waitUntilStarted()
        await old.finish()
        await first.value
        #expect(vm.activeDownloadPages().contains(0))
        await replacement.finish()
        await current.value
        #expect(!vm.activeDownloadPages().contains(0))
    }
}

/// The lookup simulates an already enqueued disk read: caller cancellation
/// doesn't make the actual disk work suddenly return.
private actor HeldReaderCacheLookup {
    private var started = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var result: CheckedContinuation<Data?, Never>?

    func waitUntilStarted() async {
        if !started { await withCheckedContinuation { startWaiter = $0 } }
    }

    func read() async -> Data? {
        await withCheckedContinuation {
            result = $0
            started = true
            startWaiter?.resume()
            startWaiter = nil
        }
    }

    func finish(with bytes: Data? = nil) {
        result?.resume(returning: bytes)
        result = nil
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReaderDirectResponseOwnershipTests {
    private let fixtureURL = URL(string: "https://image.invalid/fixture.jpg")!

    @Test(arguments: [false, true])
    func staleDirectDecodeCannotWriteAfterGallerySwitch(returnToOriginal: Bool) async {
        let vm = ReaderViewModel()
        let original: Int64 = 900010001020
        vm.gid = original
        vm.totalPages = 1
        let lookup = HeldReaderCacheLookup()
        let active = Task { await vm.downloadImageData(0, cacheLookup: { _, _ in await lookup.read() }) }
        await lookup.waitUntilStarted()
        guard let owner = vm.imageDownloadOwner(for: 0) else {
            await lookup.finish()
            await active.value
            Issue.record("Expected an active page slot")
            return
        }

        let decode = HeldReaderCacheLookup()
        var writes: [Int64] = []
        let response = Task {
            await vm.completeNetworkImage(
                0, data: Data([1]), url: fixtureURL, owner: owner,
                decode: { _ = await decode.read(); return PlatformImage() },
                cacheWriter: { _, gallery, _ in writes.append(gallery) },
                persistentWriter: { _, gallery, _ in writes.append(gallery) }
            )
        }
        await decode.waitUntilStarted()
        _ = vm.prepareForGallery(targetGid: original + 1, targetToken: "fixture")
        if returnToOriginal {
            _ = vm.prepareForGallery(targetGid: original, targetToken: "fixture")
        }
        vm.totalPages = 1
        let replacementLookup = HeldReaderCacheLookup()
        let replacement = Task {
            await vm.downloadImageData(0, cacheLookup: { _, _ in await replacementLookup.read() })
        }
        await replacementLookup.waitUntilStarted()
        vm.downloadProgress[0] = 0.25
        await decode.finish()
        await response.value
        await lookup.finish()
        await active.value
        #expect(writes.isEmpty)
        #expect(vm.cachedImages[0] == nil)
        #expect(vm.downloadProgress[0] == 0.25)
        #expect(vm.activeDownloadPages().contains(0))
        await replacementLookup.finish()
        await replacement.value
    }

    @Test func directResponseUsesOriginalKeyAndDoesNotPublishAfterCancellationDuringPersistence() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001022
        vm.totalPages = 1
        let lookup = HeldReaderCacheLookup()
        let active = Task { await vm.downloadImageData(0, cacheLookup: { _, _ in await lookup.read() }) }
        await lookup.waitUntilStarted()
        guard let owner = vm.imageDownloadOwner(for: 0) else {
            await lookup.finish()
            await active.value
            Issue.record("Expected an active page slot")
            return
        }
        let persistence = HeldReaderCacheLookup()
        var writes: [String] = []
        let response = Task {
            await vm.completeNetworkImage(
                0, data: Data([1]), url: fixtureURL, owner: owner,
                decode: { PlatformImage() },
                cacheWriter: { _, gid, page in writes.append("cache:\(gid):\(page)") },
                persistentWriter: { _, gid, page in
                    writes.append("persistent:\(gid):\(page)")
                    _ = await persistence.read()
                }
            )
        }
        await persistence.waitUntilStarted()
        #expect(writes == ["cache:900010001022:0", "persistent:900010001022:0"])
        #expect(vm.cachedImages[0] == nil)
        vm.cancelDownload(0)
        await persistence.finish()
        await response.value
        #expect(vm.cachedImages[0] == nil)
        await lookup.finish()
        await active.value
    }
}

#if DEBUG
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReaderDirectResponsePipelineTests {
    @Test func aMultiChunkPageRetainsEveryEncodedByte() async {
        let url = URL(string: "https://image.invalid/chunked.png")!
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReaderDirectFixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let vm = ReaderViewModel()
        vm.gid = 900010001030
        vm.totalPages = 1
        vm.imageURLs[0] = url.absoluteString
        var written: Data?
        vm.directResponseFixture = .init(
            session: session, retryURL: url,
            beforeDecode: { _ in #expect(vm.downloadProgress[0] == 1) },
            cacheWriter: { bytes, _, _ in written = bytes },
            persistentWriter: { _, _, _ in }
        )
        await vm.downloadImageData(0)
        #expect(written == ReaderDirectFixtureProtocol.chunkedPNG)
        #expect(vm.cachedImages[0]?.size == CGSize(width: 1, height: 1))
        #expect(vm.downloadProgress[0] == nil)
    }

    @Test func interceptedFallbackWaitsForEncodedCacheAndCanExportExactBytes() async throws {
        let failing = URL(string: "https://image.invalid/fallback.png")!
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReaderDirectFixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let gate = HeldReaderCacheLookup()
        let vm = ReaderViewModel()
        let gallery: Int64 = 900010001026
        let encoded = ReaderDirectFixtureProtocol.replacementPNG
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        vm.gid = gallery
        vm.totalPages = 1
        vm.imageURLs[0] = failing.absoluteString
        vm.directResponseFixture = .init(
            session: session, retryURL: failing,
            beforeDecode: { _ in Issue.record("Fallback went through direct decode") },
            cacheWriter: { _, _, _ in Issue.record("Fallback wrote through the direct path") },
            persistentWriter: { data, gid, page in
                #expect(data == encoded && gid == gallery && page == 0)
            },
            fallbackData: { url in
                #expect(url == failing)
                return encoded
            },
            fallbackCacheWriter: { data, gid, page in
                #expect(gid == gallery && page == 0)
                _ = await gate.read()
                do { try data.write(to: file) } catch { Issue.record(error) }
            }
        )

        let load = Task { await vm.downloadImageData(0) }
        await gate.waitUntilStarted()
        #expect(vm.cachedImages[0] == nil)
        await gate.finish()
        await load.value
        #expect(vm.cachedImages[0] != nil)
        #expect(vm.downloadProgress[0] == nil)
        #expect(vm.errorPages.isEmpty)
        let export = await vm.pageExport(0) { _, _ in try? Data(contentsOf: file) }
        #expect(export?.bytes == encoded)
        #expect(export?.filename == "\(gallery)-1.png")
    }

    @Test(.enabled(if: EhUnitTestHost.isOffline))
    func readingSyncPersistsMissingRemotePagesAfterReopening() async throws {
        let direct = URL(string: "https://image.invalid/old.png")!
        let fallback = URL(string: "https://image.invalid/fallback.png")!
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReaderDirectFixtureProtocol.self]
        let session = URLSession(configuration: config)
        let original = AppSettings.shared.syncDownloadWhileReading
        let manager = AppDownloadRuntime.manager
        let gid = Int64.random(in: 900020000000..<900029999999)
        let gallery = GalleryInfo(gid: gid, token: "fixture", title: "Reader sync fixture", pages: 3)
        let protected = GalleryInfo(gid: gid + 10000000, token: "fixture", title: "Protected quality fixture", pages: 1)
        let folder = manager.galleryDirectory(gid: gallery.gid, title: gallery.bestTitle)
        let protectedFolder = manager.galleryDirectory(gid: protected.gid, title: protected.bestTitle)
        defer {
            AppSettings.shared.syncDownloadWhileReading = original
            session.invalidateAndCancel()
            GalleryCache.shared.removeDetail(gid: gallery.gid)
            GalleryCache.shared.removeDetail(gid: protected.gid)
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: protectedFolder)
        }

        func reader(for info: GalleryInfo) async -> ReaderViewModel {
            let vm = ReaderViewModel()
            vm.gid = info.gid
            vm.token = info.token
            vm.totalPages = info.pages
            vm.directResponseFixture = .init(
                session: session, retryURL: direct, beforeDecode: { _ in },
                cacheWriter: { _, _, _ in },
                fallbackData: { url in
                    #expect(url == fallback)
                    return ReaderDirectFixtureProtocol.replacementPNG
                }
            )
            await vm.setupLocalGallery()
            return vm
        }

        func bytes(in directory: URL, page: Int) throws -> Data? {
            try SpiderInfoFile.getLocalImageURL(in: directory, pageIndex: page).map { try Data(contentsOf: $0) }
        }

        AppSettings.shared.syncDownloadWhileReading = true
        GalleryCache.shared.putDetail(.init(info: gallery))
        let first = await reader(for: gallery)
        first.imageURLs[0] = direct.absoluteString
        await first.downloadImageData(0)
        #expect(try bytes(in: folder, page: 0) == ReaderDirectFixtureProtocol.originalPNG)
        #expect(await manager.getDownloadedPageCount(gid: gallery.gid) == 1)
        #expect(try EhDatabase.shared.getDownload(gid: gallery.gid)?.state == DownloadManager.stateNone)

        let reopened = await reader(for: gallery)
        await reopened.loadPage(0)
        #expect(reopened.imageURLs[0].flatMap { URL(string: $0)?.isFileURL } == true)
        reopened.imageURLs[1] = direct.absoluteString
        reopened.imageURLs[2] = fallback.absoluteString
        await reopened.downloadImageData(1)
        await reopened.downloadImageData(2)
        #expect(reopened.cachedImages[1] != nil && reopened.cachedImages[2] != nil)
        #expect(try bytes(in: folder, page: 1) == ReaderDirectFixtureProtocol.originalPNG)
        #expect(try bytes(in: folder, page: 2) == ReaderDirectFixtureProtocol.replacementPNG)
        #expect(await manager.getDownloadedPageCount(gid: gallery.gid) == 3)
        #expect(try EhDatabase.shared.getDownload(gid: gallery.gid)?.state == DownloadManager.stateFinish)

        // A retained folder with a known quality policy must not receive
        // reader bytes, even without a current download record.
        GalleryCache.shared.putDetail(.init(info: protected))
        try FileManager.default.createDirectory(at: protectedFolder, withIntermediateDirectories: true)
        let marker = protectedFolder.appendingPathComponent(".ehviewer-download-quality-v1")
        try Data("original".utf8).write(to: marker)
        let blocked = await reader(for: protected)
        blocked.imageURLs[0] = fallback.absoluteString
        await blocked.downloadImageData(0)
        #expect(blocked.cachedImages[0] != nil)
        #expect(try bytes(in: protectedFolder, page: 0) == nil)
        #expect(try Data(contentsOf: marker) == Data("original".utf8))
        await manager.deleteDownload(gid: gallery.gid)
    }

    @Test(.enabled(if: EhUnitTestHost.isOffline))
    func coldDirectReaderUsesMatchingListMetadataWithoutFetchingDetails() async throws {
        let url = URL(string: "https://image.invalid/new.png")!
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReaderDirectFixtureProtocol.self]
        let session = URLSession(configuration: config)
        let original = AppSettings.shared.syncDownloadWhileReading
        let manager = AppDownloadRuntime.manager
        let gid = Int64.random(in: 900030000000..<900039999999)
        let gallery = GalleryInfo(gid: gid, token: "fixture", title: "Cold direct open", titleJpn: " ")
        let folder = manager.galleryDirectory(gid: gid, title: "Cold direct open")
        let foreign = GalleryInfo(gid: gid + 10000000, token: "different", title: "Wrong token")
        defer {
            AppSettings.shared.syncDownloadWhileReading = original
            session.invalidateAndCancel()
            GalleryCache.shared.removeImageURL(gid: gid, page: 0)
            GalleryCache.shared.removeImageURL(gid: foreign.gid, page: 0)
            try? FileManager.default.removeItem(at: folder)
        }
        AppSettings.shared.syncDownloadWhileReading = true

        func open(gid: Int64, hint: GalleryInfo) async -> ReaderViewModel {
            let vm = ReaderViewModel()
            vm.directResponseFixture = .init(session: session, retryURL: url, beforeDecode: { _ in },
                                             cacheWriter: { _, _, _ in })
            GalleryCache.shared.putImageURL(url.absoluteString, gid: gid, page: 0)
            await vm.openGallery(gid: gid, token: "fixture", pageCount: 1,
                                 previewSet: nil, initialPage: 0, galleryHint: hint)
            await vm.waitForScheduledPrefetchInTests()
            return vm
        }

        #expect(GalleryCache.shared.getDetail(gid: gid) == nil)
        let reader = await open(gid: gid, hint: gallery)
        #expect(reader.cachedImages[0] != nil)
        let filename = manager.imageFilename(index: 0, ext: ".png")
        #expect(try Data(contentsOf: folder.appendingPathComponent(filename)) == ReaderDirectFixtureProtocol.replacementPNG)
        #expect(try EhDatabase.shared.getDownload(gid: gid)?.pages == 1)

        let rejected = await open(gid: foreign.gid, hint: foreign)
        #expect(rejected.cachedImages[0] != nil)
        #expect(try EhDatabase.shared.getDownload(gid: foreign.gid) == nil)
        await manager.deleteDownload(gid: gid)
    }

    @Test func oldFallbackDoesNotPublishAfterDirectRetryReplacesIt() async {
        let failing = URL(string: "https://image.invalid/fallback.png")!
        let replacement = URL(string: "https://image.invalid/new.png")!
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReaderDirectFixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let gate = HeldReaderCacheLookup()
        let vm = ReaderViewModel()
        let gallery: Int64 = 900010001027
        vm.gid = gallery
        vm.totalPages = 1
        vm.imageURLs[0] = failing.absoluteString
        var bytes: Data?
        vm.directResponseFixture = .init(
            session: session, retryURL: replacement,
            beforeDecode: { _ in },
            cacheWriter: { data, _, _ in bytes = data },
            persistentWriter: { _, _, _ in },
            fallbackData: { _ in ReaderDirectFixtureProtocol.originalPNG },
            fallbackCacheWriter: { data, _, _ in
                _ = await gate.read()
                if !Task.isCancelled { bytes = data }
            }
        )

        let old = Task { await vm.downloadImageData(0) }
        await gate.waitUntilStarted()
        await vm.retryLoadPage(0)
        let latest = vm.cachedImages[0]
        #expect(latest != nil)
        await gate.finish()
        await old.value
        #expect(vm.cachedImages[0] === latest)
        #expect(bytes == ReaderDirectFixtureProtocol.replacementPNG)
        #expect(vm.downloadProgress[0] == nil)
        #expect(vm.errorPages.isEmpty)
    }

    @Test func retryPublishesOnlyTheReplacementStreamAndWritesItsBytes() async throws {
        let original = URL(string: "https://image.invalid/old.png")!
        let replacement = URL(string: "https://image.invalid/new.png")!
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReaderDirectFixtureProtocol.self]
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cache) }
        let cachedPage = cache.appendingPathComponent("read-cache.png")
        let persistedPage = cache.appendingPathComponent("reading-sync.png")

        let oldHold = HeldReaderCacheLookup()
        let newHold = HeldReaderCacheLookup()
        let vm = ReaderViewModel()
        let gallery: Int64 = 900010001025
        vm.gid = gallery
        vm.totalPages = 1
        vm.imageURLs[0] = original.absoluteString
        var writeKeys: [String] = []
        vm.directResponseFixture = .init(
            session: session, retryURL: replacement,
            beforeDecode: { url in
                if url == original { _ = await oldHold.read() }
                else if url == replacement { _ = await newHold.read() }
            },
            cacheWriter: { data, gid, page in
                writeKeys.append("cache:\(gid):\(page)")
                do { try data.write(to: cachedPage) } catch { Issue.record(error) }
            },
            persistentWriter: { data, gid, page in
                writeKeys.append("persistent:\(gid):\(page)")
                do { try data.write(to: persistedPage) } catch { Issue.record(error) }
            }
        )

        let first = Task { await vm.downloadImageData(0) }
        await oldHold.waitUntilStarted()
        #expect(vm.downloadProgress[0] == 1)
        let retry = Task { await vm.retryLoadPage(0) }
        await newHold.waitUntilStarted()
        #expect(vm.retryGeneration[0] == 1)
        await oldHold.finish()
        await first.value
        #expect(writeKeys.isEmpty)
        #expect(vm.cachedImages[0] == nil)
        #expect(vm.downloadProgress[0] == 1)
        #expect(vm.activeDownloadPages().contains(0))
        await newHold.finish()
        await retry.value

        #expect(writeKeys == ["cache:\(gallery):0", "persistent:\(gallery):0"])
        #expect(try Data(contentsOf: cachedPage) == ReaderDirectFixtureProtocol.replacementPNG)
        #expect(try Data(contentsOf: persistedPage) == ReaderDirectFixtureProtocol.replacementPNG)
        #expect(vm.cachedImages[0]?.size == CGSize(width: 1, height: 1))
        #expect(vm.downloadProgress[0] == nil)
        #expect(vm.errorPages.isEmpty)
        #expect(!vm.activeDownloadPages().contains(0))
    }
}

private final class ReaderDirectFixtureProtocol: URLProtocol, @unchecked Sendable {
    static let originalPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"
    )!
    static let replacementPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC"
    )!

    static let chunkedPNG: Data = {
        // Valid PNG tEXt chunk larger than two buffer boundaries, with a
        // partial tail. ImageIO should still decode the same one-pixel image.
        let payload = Data("Fixture\u{0}".utf8) + Data(repeating: 65, count: 38_027)
        let body = Data("tEXt".utf8) + payload
        var crc: UInt32 = .max
        for byte in body {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ ((crc & 1) == 0 ? 0 : 0xedb88320)
            }
        }
        func bigEndian(_ value: UInt32) -> Data {
            withUnsafeBytes(of: value.bigEndian) { Data($0) }
        }
        return originalPNG.dropLast(12) + bigEndian(UInt32(payload.count)) +
            body + bigEndian(~crc) + originalPNG.suffix(12)
    }()

    // Catch every request from the isolated ephemeral session. Nothing can escape
    // this protocol to a live service, even if production retry constructs a wrong URL.
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.host == "image.invalid", request.url?.path == "/fallback.png" {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        guard let url = request.url, url.host == "image.invalid",
              ["/old.png", "/new.png", "/chunked.png"].contains(url.path) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let data = url.path == "/chunked.png" ? Self.chunkedPNG :
            (url.path == "/old.png" ? Self.originalPNG : Self.replacementPNG)
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "image/png", "Content-Length": "\(data.count)"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif

#if os(iOS)
@MainActor struct ReaderSpreadBudgetTests {
    private func page(_ size: CGSize, color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func spread(_ primary: UIImage, _ secondary: UIImage?) -> ReaderViewModel {
        let model = ReaderViewModel()
        model.spreads = [.init(id: 0, primaryPage: 0, secondaryPage: 1)]
        model.cachedImages = [0: primary]
        model.cachedImages[1] = secondary
        return model
    }

    @Test func keepsPrimaryAndAddsPartnerWithoutAllocatingAComposite() throws {
        let first = page(CGSize(width: 1600, height: 2400), color: .red)
        let second = page(CGSize(width: 1600, height: 2400), color: .blue)
        let model = spread(first, nil)
        let solo = try #require(model.spreadPresentation(at: 0))
        #expect(solo.canvas.layers.count == 1)
        #expect(solo.canvas.layers[0].image === first)
        model.cachedImages[1] = second
        let canvas = try #require(model.spreadPresentation(at: 0)).canvas
        #expect(canvas.size == CGSize(width: 3200, height: 2400))
        #expect(canvas.layers.count == 2)
        #expect(canvas.layers[0].image === first)
        #expect(canvas.layers[1].image === second)
    }

    @Test func nativeZoomHostPreservesBothSourceImagesAndUsesOneCanvas() throws {
        let first = page(CGSize(width: 2600, height: 3600), color: .red)
        let second = page(CGSize(width: 2500, height: 3500), color: .blue)
        let canvas = try #require(spread(first, second).spreadPresentation(at: 0)).canvas
        let scroll = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 900, height: 450))
        let view = ReaderZoomArtworkView(artwork: canvas)
        view.tag = 1001
        scroll.addSubview(view)
        let coordinator = ZoomableImageView.Coordinator(onSingleTap: nil, onZoomChanged: nil)
        coordinator.imageView = view
        coordinator.scrollView = scroll
        scroll.delegate = coordinator
        scroll.maximumZoomScale = 5
        scroll.scaleMode = .fit
        scroll.layoutSubviews()
        view.layoutIfNeeded()
        #expect(canvas.size == CGSize(width: 5100, height: 3600))
        #expect(coordinator.viewForZooming(in: scroll) === view)
        let left = try #require(view.subviews.first as? UIImageView)
        let right = try #require(view.subviews.last as? UIImageView)
        #expect(view.subviews.count == 2)
        #expect(left.image === first)
        #expect(right.image === second)
        #expect(abs(left.frame.maxX - right.frame.minX) < 0.01)
        #expect(right.frame.minY > 0)
        scroll.setZoomScale(3, animated: false)
        #expect(scroll.zoomScale == 3)
        #expect((view.subviews.first as? UIImageView)?.image === first)
        #expect((view.subviews.last as? UIImageView)?.image === second)
    }

    @Test func aFittedCanvasYieldsPagingAndOverflowUsesTheChosenEdge() {
        let artwork = page(CGSize(width: 400, height: 100), color: .blue)
        let canvas = ReaderZoomArtworkView(artwork: .single(artwork))
        canvas.tag = 1001
        let scroll = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 220, height: 220))
        scroll.addSubview(canvas)

        func place(_ mode: ScaleMode, _ start: StartPosition) {
            scroll.scaleMode = mode
            scroll.startPosition = start
            scroll.needsStartPositionApply = true
            scroll.lastLayoutBoundsSize = .zero
            scroll.layoutSubviews()
        }

        place(.fit, .topRight)
        #expect(abs(scroll.contentSize.width - 220) < 0.5)
        #expect(abs(canvas.frame.minY - 82.5) < 0.5)
        #expect(!scroll.panGestureRecognizer.isEnabled)
        place(.fitHeight, .topRight)
        #expect(abs(scroll.contentSize.width - 880) < 0.5)
        #expect(abs(scroll.contentOffset.x - 660) < 0.5)
        #expect(scroll.panGestureRecognizer.isEnabled)
        place(.fitHeight, .topLeft)
        #expect(abs(scroll.contentOffset.x) < 0.5)
        #expect(scroll.panGestureRecognizer.isEnabled)
        place(.fit, .topLeft)
        #expect(abs(scroll.contentOffset.x) < 0.5)
        #expect(!scroll.panGestureRecognizer.isEnabled)
    }

    @Test func allScaleModesUseTheSameArtworkCoordinates() {
        let image = page(CGSize(width: 300, height: 450), color: .blue)
        let canvas = ReaderImageCanvas.pair(left: (image, 0), right: (image, 1))
        func layout(_ mode: ScaleMode) -> CGSize {
            let scroll = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 900, height: 450))
            scroll.scaleMode = mode
            let view = ReaderZoomArtworkView(artwork: canvas)
            view.tag = 1001
            scroll.addSubview(view)
            scroll.layoutSubviews()
            return scroll.contentSize
        }
        #expect(layout(.origin) == CGSize(width: 600, height: 450))
        #expect(layout(.fixed) == CGSize(width: 600, height: 450))
        #expect(layout(.fit) == CGSize(width: 600, height: 450))
        #expect(layout(.fitWidth) == CGSize(width: 900, height: 675))
    }

    @Test func unchangedSourcesDoNotResetAndToggleKeepsLogicalPage() throws {
        let first = page(CGSize(width: 32, height: 32), color: .red)
        let second = page(CGSize(width: 32, height: 32), color: .blue)
        let model = ReaderViewModel()
        model.totalPages = 5
        model.applyOpeningPage(2, galleryID: model.gid)
        model.cachedImages[1] = first
        model.cachedImages[2] = second
        model.selectReadingDirection(.leftToRight)
        model.setDoublePagePreference(true)
        let original = try #require(model.spreadPresentation(at: 1)).canvas
        let view = ReaderZoomArtworkView(artwork: original)
        #expect(!view.apply(original))
        model.selectReadingDirection(.rightToLeft)
        let reversed = try #require(model.spreadPresentation(at: 1)).canvas
        #expect(view.apply(reversed))
        #expect((view.subviews.first as? UIImageView)?.image === second)
        model.selectReadingDirection(.topToBottom)
        #expect(!model.isDoublePageEnabled)
        #expect(model.verticalScrollPage == 2)
        model.selectReadingDirection(.leftToRight)
        #expect(model.isDoublePageEnabled)
        #expect(model.currentPage == 2)
        model.toggleDoublePage()
        #expect(!model.isDoublePageEnabled)
        #expect(model.currentPage == 2)
    }

    @Test func pressedPageUsesActualDrawnBoundsRatherThanCenterSplit() throws {
        let primary = page(CGSize(width: 24, height: 80), color: .red)
        let secondary = page(CGSize(width: 58, height: 100), color: .blue)
        let model = spread(primary, secondary)
        let ltr = try #require(model.spreadPresentation(at: 0))
        #expect(ltr.page(at: CGPoint(x: 0.20, y: 0.5)) == 0)
        #expect(ltr.page(at: CGPoint(x: 0.40, y: 0.5)) == 1)
        #expect(ltr.page(at: CGPoint(x: 0.20, y: 0.02)) == nil)
        model.selectReadingDirection(.rightToLeft)
        let rtl = try #require(model.spreadPresentation(at: 0))
        #expect(rtl.page(at: CGPoint(x: 0.65, y: 0.5)) == 1)
        #expect(rtl.page(at: CGPoint(x: 0.85, y: 0.5)) == 0)
        #expect(rtl.page(at: CGPoint(x: 0.85, y: 0.98)) == nil)
        model.errorPages.insert(0)
        let fallback = try #require(model.spreadPresentation(at: 0))
        #expect(fallback.page(at: CGPoint(x: 0.5, y: 0.5)) == 1)
        #expect(fallback.page(at: CGPoint(x: -0.1, y: 0.5)) == nil)
    }

    @Test func visualOrderUsesOriginalImagesForBothDirections() throws {
        let first = page(CGSize(width: 32, height: 32), color: .red)
        let second = page(CGSize(width: 32, height: 32), color: .blue)
        let model = spread(first, second)
        let ltr = try #require(model.spreadPresentation(at: 0)).canvas
        model.selectReadingDirection(.rightToLeft)
        let rtl = try #require(model.spreadPresentation(at: 0)).canvas
        #expect(ltr.layers.map(\.page) == [0, 1])
        #expect(rtl.layers.map(\.page) == [1, 0])
        #expect(ltr.layers[0].image === first)
        #expect(rtl.layers[0].image === second)
    }

}
#endif

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReaderPageResolverOwnershipTests {
    @Test func gridHandoffReusesLoadedNeighborsWithoutChangingFirstBatchWidth() async {
        let vm = ReaderViewModel()
        let gid: Int64 = 900010001593
        let token = "fixture-grid-preview"
        _ = vm.prepareForGallery(targetGid: gid, targetToken: token)
        vm.totalPages = 40
        let checked = [33, 34, 18]
        for page in checked { GalleryCache.shared.removeImageURL(gid: gid, page: page) }
        defer { for page in checked { GalleryCache.shared.removeImageURL(gid: gid, page: page) } }
        let context = GalleryActionService.shared.cloudFavoriteContext
        vm.extractPTokens(from: .large((0..<8).map {
            .init(position: $0, pageUrl: "/s/1111/\(gid)-\($0 + 1)")
        }))
        vm.acceptPreviewHandoff(.init(
            scope: .init(gid: gid, token: token, session: context),
            selectedPosition: 33,
            batch: .init(index: 4, previews: .large((32..<40).map {
                .init(position: $0, pageUrl: "/s/2222/\(gid)-\($0 + 1)")
            }))))
        var previewRequests: [Int] = []
        var imagePages: [String] = []
        let resolver = ReaderViewModel.PageResolver(
            html: { address in
                let batch = URLComponents(string: address)?.queryItems?.first(where: { $0.name == "p" })?.value.flatMap(Int.init) ?? 0
                previewRequests.append(batch)
                return "/s/3333/\(gid)-19"
            },
            page: { address in
                imagePages.append(URL(string: address)?.path ?? "")
                return .init(imageUrl: "https://image.invalid/grid-asset.png")
            },
            sleep: { _ in throw CancellationError() }
        )
        for page in checked { await vm.loadPage(page, resolver: resolver) }
        #expect(previewRequests == [2])
        #expect(imagePages == ["/s/2222/\(gid)-34", "/s/2222/\(gid)-35", "/s/3333/\(gid)-19"])
    }

    @Test(arguments: [true, false])
    func rejectedGridTokenRefreshesTheKnownBatchOnceWithoutLearningItsWidth(throwAtPage: Bool) async {
        let gid: Int64 = throwAtPage ? 900010001721 : 900010001722
        let token = "fixture-grid-preview"
        let target = 33
        let vm = ReaderViewModel()
        _ = vm.prepareForGallery(targetGid: gid, targetToken: token)
        vm.totalPages = 40
        GalleryCache.shared.removeImageURL(gid: gid, page: target)
        defer { GalleryCache.shared.removeImageURL(gid: gid, page: target) }
        vm.acceptPreviewHandoff(.init(
            scope: .init(gid: gid, token: token, session: GalleryActionService.shared.cloudFavoriteContext),
            selectedPosition: target,
            batch: .init(index: 4, previews: .large([.init(position: target, pageUrl: "/s/2222/\(gid)-34")]))))
        var previewRequests: [Int] = []
        var imagePages: [String] = []
        let resolver = ReaderViewModel.PageResolver(
            html: { address in
                let batch = URLComponents(string: address)?.queryItems?.first(where: { $0.name == "p" })?.value.flatMap(Int.init) ?? 0
                previewRequests.append(batch)
                return "/s/3333/\(gid)-34"
            },
            page: { address in
                imagePages.append(URL(string: address)?.path ?? "")
                if imagePages.count == 1 {
                    if throwAtPage { throw URLError(.resourceUnavailable) }
                    return .init(imageUrl: "")
                }
                return .init(imageUrl: "https://image.invalid/refreshed-grid-image.png")
            },
            sleep: { _ in throw CancellationError() }
        )
        await vm.loadPage(target, resolver: resolver)
        #expect(previewRequests == [4])
        #expect(imagePages == ["/s/2222/\(gid)-34", "/s/3333/\(gid)-34"])
        #expect(vm.imageURLs[target] == "https://image.invalid/refreshed-grid-image.png")
    }

    @Test(arguments: ["retired-context", "wrong-gallery", "wrong-gallery-token", "wrong-page-link"])
    func mismatchedGridHandoffDoesNotProvideAReaderToken(reason: String) async {
        let vm = ReaderViewModel()
        let gid: Int64 = 900010001710
        let token = "fixture-grid-preview"
        let target = 33
        _ = vm.prepareForGallery(targetGid: gid, targetToken: token)
        vm.totalPages = 40
        GalleryCache.shared.removeImageURL(gid: gid, page: target)
        defer { GalleryCache.shared.removeImageURL(gid: gid, page: target) }
        vm.extractPTokens(from: .large((0..<8).map {
            .init(position: $0, pageUrl: "/s/1111/\(gid)-\($0 + 1)")
        }))
        let current = GalleryActionService.shared.cloudFavoriteContext
        let scope = GalleryDetailScope(
            gid: reason == "wrong-gallery" ? gid + 1 : gid,
            token: reason == "wrong-gallery-token" ? "different-token" : token,
            session: reason == "retired-context" ?
                .init(generation: UUID(), siteID: current.siteID, accountRevision: current.accountRevision) : current)
        let linkPage = reason == "wrong-page-link" ? target + 2 : target + 1
        vm.acceptPreviewHandoff(.init(scope: scope, selectedPosition: target, batch: .init(index: 4, previews: .large([
            .init(position: target, pageUrl: "/s/2222/\(gid)-\(linkPage)")
        ]))))
        var previewRequests: [Int] = []
        var imagePages: [String] = []
        let resolver = ReaderViewModel.PageResolver(
            html: { address in
                let batch = URLComponents(string: address)?.queryItems?.first(where: { $0.name == "p" })?.value.flatMap(Int.init) ?? 0
                previewRequests.append(batch)
                return "/s/3333/\(gid)-34"
            },
            page: { address in
                imagePages.append(URL(string: address)?.path ?? "")
                return .init(imageUrl: "https://image.invalid/grid-fallback.png")
            },
            sleep: { _ in throw CancellationError() }
        )
        await vm.loadPage(target, resolver: resolver)
        #expect(previewRequests == [4])
        #expect(imagePages == ["/s/3333/\(gid)-34"])
    }

    @Test(arguments: [8, 40])
    func knownFirstBatchRoutesAnUncachedPageToItsActualBatch(width: Int) async {
        let vm = ReaderViewModel()
        let gid = 900010001080 + Int64(width)
        _ = vm.prepareForGallery(targetGid: gid, targetToken: "neutral-preview-layout")
        vm.totalPages = width * 3
        let target = width + 1
        defer { GalleryCache.shared.removeImageURL(gid: gid, page: target) }

        let seed = PreviewSet.large((0..<width).map { page in
            LargePreview(position: page, pageUrl: "/s/aaaa/\(gid)-\(page + 1)")
        })
        vm.extractPTokens(from: seed)
        var batches: [Int] = []
        var expectedPageRequests: [String] = []
        let resolver = ReaderViewModel.PageResolver(
            html: { address in
                let item = URLComponents(string: address)?.queryItems?.first(where: { $0.name == "p" })
                let batch = item?.value.flatMap(Int.init) ?? 0
                batches.append(batch)
                return (batch * width..<min((batch + 1) * width, width * 3))
                    .map { "/s/bbbb/\(gid)-\($0 + 1)" }.joined(separator: " ")
            },
            page: { address in
                expectedPageRequests.append(URL(string: address)?.path ?? "")
                return .init(imageUrl: "https://image.invalid/uncached-page.png")
            },
            sleep: { _ in throw CancellationError() }
        )
        await vm.loadPage(target, resolver: resolver)
        #expect(batches == [1])
        #expect(expectedPageRequests == ["/s/bbbb/\(gid)-\(target + 1)"])
        #expect(vm.imageURLs[target] == "https://image.invalid/uncached-page.png")
    }

    @Test func coldDeepJumpLearnsGeometryBeforeRequestingTheTargetBatch() async {
        let vm = ReaderViewModel()
        let gid: Int64 = 900010001129
        _ = vm.prepareForGallery(targetGid: gid, targetToken: "neutral-preview-layout")
        let width = 8
        vm.totalPages = 45
        let target = 33
        defer { GalleryCache.shared.removeImageURL(gid: gid, page: target) }
        var batches: [Int] = []
        var openedPages: [String] = []
        let resolver = ReaderViewModel.PageResolver(
            html: { address in
                let item = URLComponents(string: address)?.queryItems?.first(where: { $0.name == "p" })
                let batch = item?.value.flatMap(Int.init) ?? 0
                batches.append(batch)
                return (batch * width..<min((batch + 1) * width, 45))
                    .map { "/s/aaaa/\(gid)-\($0 + 1)" }.joined(separator: " ")
            },
            page: { address in
                openedPages.append(URL(string: address)?.path ?? "")
                return .init(imageUrl: "https://image.invalid/jumped-page.png")
            },
            sleep: { _ in throw CancellationError() }
        )
        await vm.loadPage(target, resolver: resolver)
        #expect(batches == [0, 4])
        #expect(openedPages == ["/s/aaaa/\(gid)-34"])
        #expect(vm.imageURLs[target] == "https://image.invalid/jumped-page.png")
    }

    @Test func neighboringColdPagesShareOnePreviewFetchButNotTheNextBatch() async {
        let vm = ReaderViewModel()
        let gid: Int64 = 900010001036
        _ = vm.prepareForGallery(targetGid: gid, targetToken: "neutral-preview")
        vm.totalPages = 45
        vm.extractPTokens(from: .large((0..<20).map {
            LargePreview(position: $0, pageUrl: "/s/aaaa/\(gid)-\($0 + 1)")
        }))
        let pages = [38, 39, 40]
        defer { for page in pages { GalleryCache.shared.removeImageURL(gid: gid, page: page) } }

        let heldFirstPreview = HeldReaderCacheLookup()
        var previewCounts: [String: Int] = [:]
        var pageRequests: Set<String> = []
        let resolver = ReaderViewModel.PageResolver(
            html: { address in
                let batch = URLComponents(string: address)?.queryItems?.first(where: { $0.name == "p" })?.value ?? "missing"
                previewCounts[batch, default: 0] += 1
                switch batch {
                case "1":
                    if previewCounts[batch] == 1 { _ = await heldFirstPreview.read() }
                    return "/s/aaaa/\(gid)-39 /s/bbbb/\(gid)-40"
                case "2":
                    return "/s/cccc/\(gid)-41"
                default:
                    Issue.record("An unexpected request reached the preview resolver")
                    throw CancellationError()
                }
            },
            page: { address in
                let path = URL(string: address)?.path ?? ""
                pageRequests.insert(path)
                return .init(imageUrl: "https://image.invalid" + path + ".png")
            },
            sleep: { _ in Issue.record("A successful load should not back off"); throw CancellationError() }
        )
        let first = Task { await vm.loadPage(38, resolver: resolver) }
        await heldFirstPreview.waitUntilStarted()
        let adjacent = Task { await vm.loadPage(39, resolver: resolver) }
        // Do not release the batch until the adjacent page has claimed its load,
        // or the old implementation has already finished its independent one.
        for _ in 0..<200 {
            if !vm.isStalled(39) || vm.imageURLs[39] != nil { break }
            try? await Task.sleep(for: .milliseconds(2))
        }
        #expect(!vm.isStalled(39) || vm.imageURLs[39] != nil)
        await vm.loadPage(40, resolver: resolver)
        #expect(vm.imageURLs[40]?.hasSuffix("/s/cccc/\(gid)-41.png") == true)
        #expect(vm.imageURLs[38] == nil)
        await heldFirstPreview.finish()
        await first.value
        await adjacent.value
        #expect(previewCounts == ["1": 1, "2": 1])
        #expect(pageRequests == ["/s/aaaa/\(gid)-39", "/s/bbbb/\(gid)-40", "/s/cccc/\(gid)-41"])
        #expect(pages.allSatisfy { vm.imageURLs[$0] != nil })
    }

    @Test(arguments: [false, true])
    func oldHTMLCannotPublishOrDropReplacementMarkers(returnToOriginal: Bool) async {
        let vm = ReaderViewModel()
        let original: Int64 = returnToOriginal ? 900010001031 : 900010001032
        let other = original + 100
        vm.gid = original
        vm.totalPages = 1
        defer {
            GalleryCache.shared.removeImageURL(gid: original, page: 0)
            GalleryCache.shared.removeImageURL(gid: other, page: 0)
        }
        let oldPage = HeldReaderCacheLookup()
        let old = ReaderViewModel.PageResolver(
            html: { _ in "/s/aaaa/\(original)-1" },
            page: { _ in _ = await oldPage.read(); return .init(imageUrl: "https://image.invalid/old.png") },
            sleep: { _ in Issue.record("Old retry must stop at its ownership boundary"); throw CancellationError() }
        )
        let first = Task { await vm.loadPageWithRetry(0, resolver: old) }
        await oldPage.waitUntilStarted()
        _ = vm.prepareForGallery(targetGid: other, targetToken: "fixture")
        if returnToOriginal { _ = vm.prepareForGallery(targetGid: original, targetToken: "fixture") }
        let current = vm.gid
        vm.totalPages = 1
        let newPage = HeldReaderCacheLookup()
        let replacement = ReaderViewModel.PageResolver(
            html: { _ in "/s/bbbb/\(current)-1" },
            page: { url in
                #expect(url.hasSuffix("/s/bbbb/\(current)-1"))
                _ = await newPage.read()
                return .init(imageUrl: "https://image.invalid/new.png")
            },
            sleep: { _ in Issue.record("Resolved response must not sleep"); throw CancellationError() }
        )
        let second = Task { await vm.loadPageWithRetry(0, resolver: replacement) }
        await newPage.waitUntilStarted()
        await oldPage.finish()
        await first.value
        #expect(vm.imageURLs[0] == nil)
        #expect(GalleryCache.shared.getImageURL(gid: original, page: 0) == nil)
        #expect(GalleryCache.shared.getImageURL(gid: current, page: 0) == nil)
        #expect(vm.retryingPages[0] == 0)
        #expect(!vm.isStalled(0))
        await newPage.finish()
        await second.value
        #expect(vm.imageURLs[0] == "https://image.invalid/new.png")
        #expect(GalleryCache.shared.getImageURL(gid: current, page: 0) == vm.imageURLs[0])
        #expect(vm.retryingPages[0] == nil)
    }

    @Test func cancelledDiagnosticDoesNotInstallErrorOrLeaveMarkers() async {
        let vm = ReaderViewModel()
        let gid: Int64 = 900010001033
        vm.gid = gid
        vm.totalPages = 1
        let diagnostic = HeldReaderCacheLookup()
        let resolver = ReaderViewModel.PageResolver(
            html: { request in
                if request.contains("/s/") {
                    _ = await diagnostic.read()
                    return "neutral diagnostic"
                }
                return "/s/aaaa/\(gid)-1"
            },
            page: { _ in .init() },
            sleep: { _ in Issue.record("Cancelled diagnostic must not sleep"); throw CancellationError() }
        )
        let task = Task { await vm.loadPageWithRetry(0, resolver: resolver) }
        await diagnostic.waitUntilStarted()
        task.cancel()
        await diagnostic.finish()
        await task.value
        #expect(vm.errorPages.isEmpty)
        #expect(vm.retryingPages.isEmpty)
        #expect(vm.isStalled(0))
    }

    @Test func currentRetryKeepsBackoffAndPublishesSuccessfulURL() async {
        let vm = ReaderViewModel()
        let gid: Int64 = 900010001035
        vm.gid = gid
        vm.totalPages = 1
        defer { GalleryCache.shared.removeImageURL(gid: gid, page: 0) }
        var attempts: [Int] = []
        var delays: [UInt64] = []
        let resolver = ReaderViewModel.PageResolver(
            html: { _ in "/s/aaaa/\(gid)-1" },
            page: { _ in
                attempts.append(vm.retryingPages[0] ?? -1)
                if attempts.count < 3 { throw URLError(.timedOut) }
                return .init(imageUrl: "https://image.invalid/current.png")
            },
            sleep: { delays.append($0) }
        )
        await vm.loadPageWithRetry(0, resolver: resolver)
        #expect(attempts == [0, 1, 2])
        #expect(delays == [1_000_000_000, 2_000_000_000])
        #expect(vm.imageURLs[0] == "https://image.invalid/current.png")
        #expect(vm.retryingPages[0] == nil)
    }

    @Test func galleryTokenResponseDoesNotOverwriteRetriedSiblingButSeedsUnchangedSibling() async {
        let vm = ReaderViewModel()
        let gid: Int64 = 900010001034
        vm.gid = gid
        vm.totalPages = 3
        defer { for i in 0..<3 { GalleryCache.shared.removeImageURL(gid: gid, page: i) } }
        let html = HeldReaderCacheLookup()
        let first = ReaderViewModel.PageResolver(
            html: { _ in
                _ = await html.read()
                return "/s/aaaa/\(gid)-1 /s/bbbb/\(gid)-2 /s/cccc/\(gid)-3"
            },
            page: { _ in .init(imageUrl: "https://image.invalid/first.png") },
            sleep: { _ in throw CancellationError() }
        )
        let old = Task { await vm.loadPage(0, resolver: first) }
        await html.waitUntilStarted()
        vm.retryGeneration[1, default: 0] += 1
        await html.finish()
        await old.value
        let sibling = ReaderViewModel.PageResolver(
            html: { _ in "/s/dddd/\(gid)-2" },
            page: { url in
                #expect(url.hasSuffix("/s/dddd/\(gid)-2") || url.hasSuffix("/s/cccc/\(gid)-3"))
                return .init(imageUrl: url)
            },
            sleep: { _ in throw CancellationError() }
        )
        await vm.loadPage(1, resolver: sibling)
        await vm.loadPage(2, resolver: sibling)
        #expect(vm.imageURLs[1]?.hasSuffix("/s/dddd/\(gid)-2") == true)
        #expect(vm.imageURLs[2]?.hasSuffix("/s/cccc/\(gid)-3") == true)
    }
}

#if DEBUG
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReaderNavigationMaintenanceTests {
    @Test func suspendedSpreadCannotEvictCurrentPairOrCancelItsPreload() async {
        let vm = ReaderViewModel()
        vm.totalPages = 120
        vm.updateLayout(screenWidth: 1024, screenHeight: 768)
        vm.applyOpeningPage(3, galleryID: vm.gid)
        let oldLoad = HeldReaderCacheLookup()
        let newestPrefetch = HeldReaderCacheLookup()
        var preloadAnchors: [Int] = []
        var newestCancelled: Bool?

        let first = Task {
            await vm.onPageChange(3, load: { page in
                if page == 3 { _ = await oldLoad.read() }
            }, prefetch: { preloadAnchors.append($0) })
        }
        await oldLoad.waitUntilStarted()
        vm.applyOpeningPage(83, galleryID: vm.gid)
        await vm.onPageChange(83, load: { page in
            vm.cachedImages[page] = PlatformImage()
        }, prefetch: { page in
            preloadAnchors.append(page)
            _ = await newestPrefetch.read()
            newestCancelled = Task.isCancelled
        })
        await newestPrefetch.waitUntilStarted()
        #expect(vm.cachedImages[83] != nil && vm.cachedImages[84] != nil)

        await oldLoad.finish()
        await first.value
        #expect(vm.currentPage == 83)
        #expect(vm.cachedImages[83] != nil && vm.cachedImages[84] != nil)
        #expect(preloadAnchors == [83])
        await newestPrefetch.finish()
        // The prefetch task records cancellation only after leaving the fixture.
        // Give it a deterministic completion handshake before asserting.
        await vm.waitForScheduledPrefetchInTests()
        #expect(newestCancelled == false)
    }

    @Test func duplicateCurrentSelectionDoesNotStrandItsResolvingSecondary() async {
        let vm = ReaderViewModel()
        vm.totalPages = 120
        vm.updateLayout(screenWidth: 1024, screenHeight: 768)
        vm.applyOpeningPage(83, galleryID: vm.gid)
        let secondaryHTML = HeldReaderCacheLookup()
        var resolvingSecondary = false
        var secondaryURLReady = false
        var loadedSecondary = 0
        var prefetchOwners: [String] = []
        let resolve: (Int) async -> Void = { page in
            guard page == 84, !resolvingSecondary else { return }
            resolvingSecondary = true
            _ = await secondaryHTML.read()
            secondaryURLReady = true
        }
        let load: (Int) async -> Void = { page in
            if page == 84 {
                guard secondaryURLReady else { return }
                loadedSecondary += 1
            }
            vm.cachedImages[page] = PlatformImage()
        }

        let first = Task {
            await vm.onPageChange(83, resolve: resolve, load: load,
                                  prefetch: { _ in prefetchOwners.append("first") })
        }
        await secondaryHTML.waitUntilStarted()
        await vm.onPageChange(83, resolve: resolve, load: load,
                              prefetch: { _ in prefetchOwners.append("duplicate") })
        await vm.waitForScheduledPrefetchInTests()
        #expect(vm.cachedImages[83] != nil && vm.cachedImages[84] == nil)
        #expect(prefetchOwners == ["duplicate"])

        await secondaryHTML.finish()
        await first.value
        await vm.waitForScheduledPrefetchInTests()
        #expect(vm.cachedImages[84] != nil)
        #expect(loadedSecondary == 1)
        #expect(prefetchOwners == ["duplicate"])
    }

    @Test func returningToSamePageDoesNotReviveOlderMaintenance() async {
        let vm = ReaderViewModel()
        vm.totalPages = 120
        vm.applyOpeningPage(3, galleryID: vm.gid)
        let oldLoad = HeldReaderCacheLookup()
        var preloadAnchors: [Int] = []
        let old = Task {
            await vm.onPageChange(3, load: { _ in _ = await oldLoad.read() },
                                  prefetch: { preloadAnchors.append($0) })
        }
        await oldLoad.waitUntilStarted()
        vm.applyOpeningPage(83, galleryID: vm.gid)
        vm.applyOpeningPage(3, galleryID: vm.gid)
        // Re-selecting the same page already supersedes old work, even before the
        // new callback is scheduled on the actor.
        await oldLoad.finish()
        await old.value
        await vm.waitForScheduledPrefetchInTests()
        #expect(preloadAnchors.isEmpty)
        await vm.onPageChange(3, load: { _ in }, prefetch: { preloadAnchors.append($0) })
        await vm.waitForScheduledPrefetchInTests()
        #expect(preloadAnchors == [3])
    }
}
#endif

@MainActor
struct ReaderSharedMemorySpreadTests {
    private let first = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"
    )!
    private let second = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC"
    )!

    @Test(.enabled(if: EhUnitTestHost.isOffline))
    func localPixelsAndExportIgnoreOnlineCacheAndSurviveAnotherReaderSwitch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try first.write(to: folder.appendingPathComponent("page.png"))
        let manager = AppDownloadRuntime.manager
        let gallery = try await manager.importImageFolder(folder)
        func reader() -> ReaderViewModel {
            let model = ReaderViewModel()
            _ = model.prepareForGallery(targetGid: gallery.gid, targetToken: gallery.token)
            model.totalPages = 1
            return model
        }

        let web = reader()
        let otherBytes = second
        #expect(await web.readPageFromDiskCache(0, lookup: { _, _ in otherBytes }) == .loaded)
        let webImage = try #require(web.cachedImages[0])
        let local = reader()
        await local.setupLocalGallery()
        #expect(local.image(at: 0) == nil, "An unresolved page in a download must not display the web rendition.")
        await local.loadPage(0)
        await local.downloadImageData(0, cacheLookup: { _, _ in otherBytes })
        let localImage = try #require(local.image(at: 0))
        #expect(localImage !== webImage)
        #expect(await local.pageExport(0, cacheLookup: { _, _ in otherBytes })?.bytes == first)

        local.cachedImages.removeAll()
        _ = web.prepareForGallery(targetGid: 60001, targetToken: "unrelated-fixture")
        #expect(local.image(at: 0) === localImage, "Switching a different reader must not empty this reader’s cache.")
        let reopened = reader()
        await reopened.setupLocalGallery()
        await reopened.loadPage(0)
        #expect(reopened.image(at: 0) === localImage)
        // Replacing a same-name file must not reuse the pre-replacement decode.
        let localPath = try #require(reopened.imageURLs[0].flatMap(URL.init(string:)))
        try second.write(to: localPath, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(20)],
                                              ofItemAtPath: localPath.path)
        let replaced = reader()
        await replaced.setupLocalGallery()
        await replaced.loadPage(0)
        #expect(replaced.image(at: 0) == nil)
        await replaced.downloadImageData(0)
        #expect(replaced.image(at: 0) != nil)
        #expect(await replaced.pageExport(0)?.bytes == second)
        _ = await manager.deleteDownload(gid: gallery.gid, deleteFiles: true)
    }

    @Test func drawsWarmSharedPagesBeforeObservableRestoration() async throws {
        let vm = ReaderViewModel()
        vm.gid = 900010001051
        vm.spreads = [.init(id: 0, primaryPage: 0, secondaryPage: 1)]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let firstURL = folder.appendingPathComponent("1.png")
        let secondURL = folder.appendingPathComponent("2.png")
        try first.write(to: firstURL)
        try second.write(to: secondURL)
        vm.imageURLs[0] = firstURL.absoluteString
        vm.imageURLs[1] = secondURL.absoluteString
        await vm.loadDownloadedPage(0, from: firstURL, source: firstURL.absoluteString)
        let primary = try #require(vm.cachedImages[0])

        // Shared-memory primary, genuinely missing secondary: show just the first page.
        vm.cachedImages.removeAll()
        #expect(vm.image(at: 0) === primary)
        #expect(vm.image(at: 1) == nil)
        let fallback = vm.spreadPresentation(at: 0)
        #expect(fallback?.canvas.layers.first?.image === primary)
        #expect(fallback?.canvas.layers.count == 1)

        await vm.loadDownloadedPage(1, from: secondURL, source: secondURL.absoluteString)
        let secondary = try #require(vm.cachedImages[1])
        vm.cachedImages.removeAll()
        #expect(vm.image(at: 0) === primary)
        #expect(vm.image(at: 1) === secondary)
        let spread = try #require(vm.spreadPresentation(at: 0)).canvas
        #expect(spread.size == CGSize(width: 2, height: 1))
        #expect(spread.layers.count == 2)
        #expect(spread.layers[0].image === primary)
        #expect(spread.layers[1].image === secondary)
        #expect(vm.cachedImages.isEmpty)
    }

}

@MainActor
struct ReaderSystemFlagOwnershipTests {
    @MainActor private final class IdleFlag {
        var value: Bool
        var writes: [Bool] = []

        init(_ value: Bool = false) { self.value = value }

        func makeOwnership() -> ReaderSystemFlagOwnership {
            ReaderSystemFlagOwnership(readFlag: { self.value }, writeFlag: {
                self.writes.append($0)
                self.value = $0
            })
        }
    }

    @Test func activeReaderTogglesLiveAndSuspendsInBackground() {
        let flag = IdleFlag()
        let ownership = flag.makeOwnership()
        let reader = UUID()
        ownership.update(reader, requested: false)
        #expect(flag.writes.isEmpty)
        ownership.update(reader, requested: true)
        ownership.update(reader, requested: true)
        ownership.update(reader, requested: false)
        #expect(flag.writes == [true, false])
        ownership.update(reader, requested: true)
        ownership.update(reader, requested: false)
        ownership.update(reader, requested: true)
        ownership.remove(reader)
        ownership.update(reader, requested: false)
        #expect(flag.writes == [true, false, true, false, true, false])
    }

    @Test func lastActiveReaderReleasesTheFlag() {
        let flag = IdleFlag()
        let ownership = flag.makeOwnership()
        let first = UUID()
        let second = UUID()
        ownership.update(first, requested: true)
        ownership.update(second, requested: true)
        ownership.remove(first)
        #expect(flag.value)
        #expect(flag.writes == [true])
        ownership.update(second, requested: false)
        ownership.remove(second)
        #expect(flag.writes == [true, false])
    }

    @Test func preservesAnAlreadyTrueFlagWithoutRedundantWrites() {
        let flag = IdleFlag(true)
        let ownership = flag.makeOwnership()
        let reader = UUID()
        ownership.update(reader, requested: true)
        ownership.remove(reader)
        #expect(flag.value)
        #expect(flag.writes.isEmpty)

        // First owner of a later cycle captures a fresh baseline.
        flag.value = false
        ownership.update(reader, requested: true)
        ownership.remove(reader)
        #expect(!flag.value)
        #expect(flag.writes == [true, false])
    }

    @Test(arguments: [true, false])
    func batterySurvivesEitherOrderOfClosingTwoReaders(_ closeFirst: Bool) {
        let flag = IdleFlag()
        var sample = ReaderBatterySample(fraction: 0.61, charging: false)
        var reads = 0
        let status = ReaderBatteryStatus(monitoring: flag.makeOwnership()) { reads += 1; return sample }
        let first = UUID(), second = UUID()
        status.update(first, requested: false)
        #expect(reads == 0 && status.sample == nil)
        status.update(first, requested: true)
        status.update(second, requested: true)
        #expect(reads == 1 && flag.writes == [true])
        #expect(status.sample?.percentage == 61)

        status.remove(closeFirst ? first : second)
        #expect(flag.value && status.sample?.percentage == 61)
        sample = ReaderBatterySample(fraction: 0.60, charging: true)
        status.refresh()
        #expect(status.sample?.percentage == 60 && status.sample?.charging == true)
        status.remove(closeFirst ? second : first)
        status.refresh()
        #expect(flag.writes == [true, false] && status.sample == nil && reads == 2)
    }

    @Test func invalidDeviceReadoutIsUnavailableAndInheritedMonitoringStaysEnabled() {
        let flag = IdleFlag(true)
        var fraction: Float = -1
        let status = ReaderBatteryStatus(monitoring: flag.makeOwnership()) {
            ReaderBatterySample(fraction: fraction, charging: false)
        }
        let owner = UUID()
        status.update(owner, requested: true)
        #expect(status.sample == nil)
        fraction = 0
        status.refresh()
        #expect(status.sample?.percentage == 0)
        status.update(owner, requested: false)
        #expect(flag.value && flag.writes.isEmpty && status.sample == nil)
    }
}

#if os(iOS)
@MainActor
struct ReaderSeekSliderTests {
    private final class Recording {
        var begins = 0
        var previews: [Int] = []
        var finishes: [Int] = []
        var cancels = 0

        func attach(page: Int, maximum: Int, rtl: Bool) -> (UISlider, TabletReaderSeekSlider.Coordinator) {
            let slider = TabletReaderSeekSlider(
                page: page, maximum: maximum, reversesTrack: rtl,
                onBegin: { self.begins += 1 },
                onPreview: { self.previews.append($0) },
                onFinish: { self.finishes.append($0) },
                onCancel: { self.cancels += 1 }
            )
            let coordinator = slider.makeCoordinator()
            let control = slider.makeControl(coordinator: coordinator)
            control.semanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
            control.maximumValue = Float(maximum)
            control.value = Float(page)
            return (control, coordinator)
        }
    }

    @Test(arguments: [false, true])
    func semanticAdjustmentCommitsExactlyOneLogicalPage(rtl: Bool) {
        let recording = Recording()
        let (control, coordinator) = recording.attach(page: 2, maximum: 4, rtl: rtl)
        control.accessibilityIncrement()
        #expect(recording.finishes == [3])
        #expect(control.value == 3)
        control.accessibilityDecrement()
        #expect(recording.finishes == [3, 2])
        #expect(control.value == 2)
        #expect(recording.previews.isEmpty)
        #expect(recording.begins == 0)
        #expect(!coordinator.tracking)
    }

    @Test func longGalleryHasSinglePageStepsAndStopsAtTheEnds() {
        let recording = Recording()
        let (control, coordinator) = recording.attach(page: 399, maximum: 400, rtl: true)
        control.accessibilityIncrement()
        control.accessibilityIncrement()
        #expect(recording.finishes == [400])
        control.accessibilityDecrement()
        #expect(recording.finishes == [400, 399])
        control.value = 0
        control.accessibilityDecrement()
        #expect(recording.finishes == [400, 399])
        #expect(!coordinator.tracking)
    }

    @Test func cancelledTouchRestoresPositionButOutsideReleaseCommits() {
        let recording = Recording()
        let (control, coordinator) = recording.attach(page: 2, maximum: 4, rtl: true)
        control.sendActions(for: .touchDown)
        control.value = 3.8
        control.sendActions(for: .valueChanged)
        #expect(recording.previews == [4])
        #expect(recording.finishes.isEmpty)
        control.sendActions(for: .touchCancel)
        #expect(!coordinator.tracking)
        #expect(control.value == 2)
        #expect(recording.cancels == 1)
        #expect(recording.finishes.isEmpty)

        control.sendActions(for: .touchDown)
        control.value = 1.1
        control.sendActions(for: .valueChanged)
        control.sendActions(for: .touchUpOutside)
        #expect(!coordinator.tracking)
        #expect(recording.begins == 2)
        #expect(recording.previews == [4, 1])
        #expect(recording.finishes == [1])
        #expect(control.value == 1)
    }
}
#endif

@MainActor
struct ReaderDecodeAdmissionTests {
    /// Two readers share one constrained decoder. Changing A's selected page
    /// reprioritizes a waiting page; cancelling A's old work does not free a
    /// slot until the synchronous decoder really exits.
    @Test func jumpRetiresQueuedSpeculationAndLeavesOtherReaderUsable() async {
        let admission = BitmapDecodeAdmission<PlatformImage>(capacity: 1)
        let first = ReaderViewModel(decodeAdmission: admission)
        let other = ReaderViewModel(decodeAdmission: admission)
        first.gid = 900010001201
        other.gid = 900010001202
        first.totalPages = 35
        other.totalPages = 2

        func launch(
            _ vm: ReaderViewModel, _ page: Int, _ name: String, _ decoder: HeldReaderFileDecode
        ) -> Task<Void, Never> {
            let file = URL(fileURLWithPath: "/fixture-only/\(name).png")
            vm.imageURLs[page] = file.absoluteString
            return Task {
                await vm.loadDownloadedPage(page, from: file, source: file.absoluteString) { decoder.decode($0) }
            }
        }

        let busy = HeldReaderFileDecode()
        var busyStarted = busy.entered.makeAsyncIterator()
        let firstPage = launch(first, 0, "admission-held", busy)
        #expect(await busyStarted.next() == false)
        defer { busy.release() }

        let stale = HeldReaderFileDecode()
        let new = HeldReaderFileDecode()
        let unrelated = HeldReaderFileDecode()
        let older = HeldReaderFileDecode()
        defer { stale.release(); new.release(); unrelated.release(); older.release() }
        func waitForPending(_ reader: UUID, count: Int) async {
            let timeout = ContinuousClock().now + .seconds(2)
            while admission.pendingItems(for: reader).count < count && ContinuousClock().now < timeout {
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
        let oldSpeculation = launch(first, 1, "admission-old-speculation", stale)
        let olderSpeculation = launch(first, 2, "admission-older-speculation", older)
        await waitForPending(first.decodeReaderID, count: 2)
        let newSelection = launch(first, 30, "admission-jump", new)
        await waitForPending(first.decodeReaderID, count: 3)
        let otherWindow = launch(other, 0, "admission-other-window", unrelated)
        await waitForPending(other.decodeReaderID, count: 1)
        #expect(Set(admission.pendingItems(for: first.decodeReaderID)) == [1, 2, 30])
        #expect(admission.pendingItems(for: other.decodeReaderID) == [0])

        firstPage.cancel()
        oldSpeculation.cancel()
        await oldSpeculation.value
        first.applyOpeningPage(30, galleryID: first.gid)
        #expect(first.currentPage == 30)
        #expect(admission.inFlightCount == 1)
        #expect(first.cachedImages.isEmpty && other.cachedImages.isEmpty)

        // A's promoted page and B are now visible, and both bypass the
        // older still-queued speculative request.
        let queuedAfterJump = admission.pendingItems(for: first.decodeReaderID)
        #expect(queuedAfterJump == [2, 30])
        busy.release()
        await firstPage.value
        var newStarted = new.entered.makeAsyncIterator()
        var otherStarted = unrelated.entered.makeAsyncIterator()
        // A's work was queued before B; resuming holds it until asserted.
        #expect(await newStarted.next() == false)
        #expect(other.cachedImages.isEmpty)
        new.release()
        await newSelection.value
        #expect(await otherStarted.next() == false)
        olderSpeculation.cancel()
        await olderSpeculation.value
        unrelated.release()
        await otherWindow.value

        #expect(first.cachedImages[0] == nil && first.cachedImages[1] == nil && first.cachedImages[2] == nil)
        #expect(!first.errorPages.contains(0) && !first.errorPages.contains(1))
        #expect(first.cachedImages[30] != nil && other.cachedImages[0] != nil)
        #expect(admission.inFlightCount == 0)
    }
}
