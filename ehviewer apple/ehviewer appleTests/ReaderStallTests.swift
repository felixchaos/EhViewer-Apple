//
//  ReaderStallTests.swift
//  ehviewer appleTests
//
//  The reader's model below its page source: layout, navigation, opening, spreads, local
//  (imported-folder) pages and decode admission. The page source itself (the gallery's
//  queen) is covered in ReaderPageSourceTests.swift.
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
        vm.errorPages.insert(0)

        let gate = HeldReaderFileDecode()
        let task = Task {
            await vm.decodeLocalPage(0, from: url, decode: { gate.decode($0) })
        }
        var entered = gate.entered.makeAsyncIterator()
        #expect(await entered.next() == false)
        #expect(vm.cachedImages[0] == nil)
        gate.release()
        await task.value
        #expect(vm.cachedImages[0] != nil)
        #expect(!vm.errorPages.contains(0))
    }

    @Test func cancelledFileReadCannotPublish() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001002
        let url = URL(fileURLWithPath: "/fixture-only/00000001.png")

        let gate = HeldReaderFileDecode()
        let task = Task {
            await vm.decodeLocalPage(0, from: url, decode: { gate.decode($0) })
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

        let gate = HeldReaderFileDecode()
        let task = Task {
            await vm.decodeLocalPage(0, from: url, decode: { gate.decode($0) })
        }
        var entered = gate.entered.makeAsyncIterator()
        #expect(await entered.next() == false)
        _ = vm.prepareForGallery(targetGid: gid + 1, targetToken: "fixture")
        _ = vm.prepareForGallery(targetGid: gid, targetToken: "fixture")
        gate.release()
        await task.value
        #expect(vm.cachedImages[0] == nil)
        #expect(!vm.errorPages.contains(0))
    }

    /// Only a bound page shows an error; a page read ahead writes no observable state.
    @Test func unreadableFileOfAnUnboundPageWritesNoObservableState() async {
        let vm = ReaderViewModel()
        vm.gid = 900010001004
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("reader-missing-filename-\(UUID())")
        await vm.decodeLocalPage(0, from: url)
        #expect(vm.cachedImages[0] == nil)
        #expect(vm.errorPages.isEmpty)
        #expect(vm.errorMessages.isEmpty)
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
struct ReaderSharedMemorySpreadTests {
    private let first = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"
    )!
    private let second = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC"
    )!

    /// An imported folder is read directly (Android DirGalleryProvider), never by a queen.
    @Test(.enabled(if: EhUnitTestHost.isOffline))
    func importedFolderPixelsAndExportSurviveAnotherReaderSwitchAndFollowAReplacedFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try first.write(to: folder.appendingPathComponent("page.png"))
        let manager = AppDownloadRuntime.manager
        let gallery = try await manager.importImageFolder(folder)
        func reader() async -> ReaderViewModel {
            let model = ReaderViewModel()
            model.startPageInput()
            await model.openGallery(gid: gallery.gid, token: gallery.token, pageCount: 1,
                                    previewSet: nil, initialPage: 0)
            await model.waitForDecodesInTests()
            return model
        }

        let local = await reader()
        #expect(!local.hasPageSourceForTests, "An imported folder has no queen.")
        let localImage = try #require(local.image(at: 0))
        #expect(await local.pageExport(0)?.bytes == first)

        local.cachedImages.removeAll()
        let other = ReaderViewModel()
        _ = other.prepareForGallery(targetGid: 60001, targetToken: "unrelated-fixture")
        #expect(local.image(at: 0) === localImage, "Switching a different reader must not empty this reader’s cache.")
        let reopened = await reader()
        #expect(reopened.image(at: 0) === localImage)
        // Replacing a same-name file must not reuse the pre-replacement decode.
        let directory = try #require(reopened.pagePreviewDirectory)
        let localPath = try #require(SpiderInfoFile.getLocalImageURL(in: directory, pageIndex: 0))
        try second.write(to: localPath, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(20)],
                                              ofItemAtPath: localPath.path)
        let replaced = await reader()
        let replacedImage = try #require(replaced.image(at: 0))
        #expect(replacedImage !== localImage)
        #expect(await replaced.pageExport(0)?.bytes == second)
        for model in [local, reopened, replaced] { model.stopPageInput() }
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
        await vm.decodeLocalPage(0, from: firstURL)
        let primary = try #require(vm.cachedImages[0])

        // Shared-memory primary, genuinely missing secondary: show just the first page.
        vm.cachedImages.removeAll()
        #expect(vm.image(at: 0) === primary)
        #expect(vm.image(at: 1) == nil)
        let fallback = vm.spreadPresentation(at: 0)
        #expect(fallback?.canvas.layers.first?.image === primary)
        #expect(fallback?.canvas.layers.count == 1)

        await vm.decodeLocalPage(1, from: secondURL)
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
/// The shared Android seek bar (EhSeekControl), as the reader's progress bar drives it.
@MainActor
struct ReaderSeekSliderTests {
    @MainActor private final class Recording {
        var value = 0
        var begins = 0
        var previews: [Int] = []
        var ends: [Int?] = []

        func attach(page: Int, maximum: Int, rtl: Bool) -> (EhSeekControl, EhSeekControl.Coordinator) {
            value = page
            let coordinator = EhSeekControl.Coordinator(
                value: { self.value },
                setValue: { self.value = $0; self.previews.append($0) },
                onBegin: { self.begins += 1 },
                onEnd: { self.ends.append($0) })
            let control = EhSeekControl(style: .seekBar)
            coordinator.attach(control)
            control.reversed = rtl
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
        #expect(recording.ends == [3])
        #expect(control.value == 3)
        control.accessibilityDecrement()
        #expect(recording.ends == [3, 2])
        #expect(control.value == 2)
        #expect(recording.begins == 0)
        #expect(!coordinator.tracking)
    }

    @Test func longGalleryHasSinglePageStepsAndStopsAtTheEnds() {
        let recording = Recording()
        let (control, coordinator) = recording.attach(page: 399, maximum: 400, rtl: true)
        control.accessibilityIncrement()
        control.accessibilityIncrement()
        #expect(recording.ends == [400])
        control.accessibilityDecrement()
        #expect(recording.ends == [400, 399])
        control.value = 0
        control.accessibilityDecrement()
        #expect(recording.ends == [400, 399])
        #expect(!coordinator.tracking)
    }

    @Test func cancelledTouchRestoresPositionButOutsideReleaseCommits() {
        let recording = Recording()
        let (control, coordinator) = recording.attach(page: 2, maximum: 4, rtl: true)
        control.sendActions(for: .touchDown)
        control.value = 3.8
        control.sendActions(for: .valueChanged)
        #expect(recording.value == 4)
        #expect(recording.ends.isEmpty)
        control.sendActions(for: .touchCancel)
        #expect(!coordinator.tracking)
        #expect(control.value == 2)
        #expect(recording.value == 2)
        #expect(recording.ends == [nil])

        control.sendActions(for: .touchDown)
        control.value = 1.1
        control.sendActions(for: .valueChanged)
        control.sendActions(for: .touchUpOutside)
        #expect(!coordinator.tracking)
        #expect(recording.begins == 2)
        #expect(recording.ends == [nil, 1])
        #expect(control.value == 1)
        #expect(recording.value == 1)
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
            return Task {
                await vm.decodeLocalPage(page, from: file) { decoder.decode($0) }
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
