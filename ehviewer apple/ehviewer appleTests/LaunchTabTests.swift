//
//  LaunchTabTests.swift
//  ehviewer appleTests
//
//  「启动页面」设置决定冷启动落在哪个底部标签。
//
//  底部内容是 ForEach(bottomTabs) { .opacity(selectedTab == tab ? 1 : 0) }：
//  selectedTab 一旦落在 bottomTabs 之外，没有任何图层匹配，全部 opacity 0——
//  整屏黑，只剩浮起导航条，而且每次冷启动都这样。
//
//  这不是假想：「热门」「排行」并进首页顶部切页之后，fromLaunchPage 仍然返回
//  .popular / .toplist，把启动页面设成这两项的用户一直在看黑屏。
//

import Combine
import CoreFoundation
import CoreGraphics
import Foundation
import SwiftUI
import EhModels
import EhCookie
import EhAPI
import Testing
#if os(iOS)
import UIKit
#endif
@testable import ehviewer_apple

@MainActor
struct LaunchTabTests {

    /// 任何「启动页面」取值都必须落在底部栏里，包括没定义过的值
    @Test func everyLaunchPageMapsToABottomTab() {
        for page in -1...10 {
            let tab = MainTabView.Tab.fromLaunchPage(page)
            #expect(MainTabView.Tab.bottomTabs.contains(tab),
                    "启动页面 \(page) 映射到 \(tab.rawValue)，它不在底部栏里 → 冷启动黑屏")
        }
    }

    /// 热门与排行不再是独立标签页，应当落到首页（切页由 Browse route 决定）
    @Test func popularAndToplistStartOnTheirActualBrowseSourceOrDesktopTab() {
        let mobilePopular = MainTabNavigation(launchPage: 1)
        let mobileToplist = MainTabNavigation(launchPage: 2)
        #expect(mobilePopular.selection == .home)
        #expect(mobilePopular.browse.origin == .popular)
        #expect(mobileToplist.selection == .home)
        #expect(mobileToplist.browse.origin == .toplist)
        #expect(MainTabNavigation(launchPage: 1, usesHomeBrowseContainer: false).selection == .popular)
        #expect(MainTabNavigation(launchPage: 2, usesHomeBrowseContainer: false).selection == .toplist)
    }

    /// 其余几项仍然各自对应自己的标签
    @Test func remainingPagesKeepTheirTabs() {
        #expect(MainTabView.Tab.fromLaunchPage(0) == .home)
        #expect(MainTabView.Tab.fromLaunchPage(3) == .favorites)
        #expect(MainTabView.Tab.fromLaunchPage(4) == .downloads)
        #expect(MainTabView.Tab.fromLaunchPage(5) == .history)
    }

    /// Android's tablet keeps the phone's scenes; only resource qualifiers of the window change.
    @Test func windowMetricsFollowAndroidResourceQualifiers() {
        let phone = EhWindowMetrics(width: 393, height: 852)
        let phoneLandscape = EhWindowMetrics(width: 852, height: 393)
        let tabletPortrait = EhWindowMetrics(width: 834, height: 1194)
        let tabletLandscape = EhWindowMetrics(width: 1194, height: 834)
        let split = EhWindowMetrics(width: 507, height: 834)
        let androidTablet = EhWindowMetrics(width: 1280, height: 800)
        #expect([phone, phoneLandscape, tabletPortrait, tabletLandscape, split].map(\.toolbarHeight) == [56, 48, 64, 64, 56])
        #expect([phone, tabletPortrait, tabletLandscape, split].map(\.gallerySearchBarMarginH) == [6, 20, 76, 6])
        #expect([phone, tabletPortrait, tabletLandscape, split].map(\.galleryListMarginH) == [4, 20, 76, 4])
        #expect([phone, tabletPortrait, split].map(\.keylineMargin) == [16, 24, 16])
        #expect([phone, tabletPortrait, split].map(\.toolbarContentInsetWithNavigation) == [72, 80, 72])
        #expect([phone, tabletPortrait, EhWindowMetrics(width: 320, height: 700)].map(\.navigationDrawerWidth) == [280, 320, 256])
        #expect(abs(EhWindowMetrics(width: 411.4, height: 914.3).dialogWidth - 358.8) < 0.1)
        #expect(androidTablet.dialogWidth == 548)
        #expect(EhWindowMetrics(width: 800, height: 1280).dialogWidth == 548)
        #expect([phone, phoneLandscape, androidTablet].map(\.maxToolbarActions) == [3, 5, 5])
        #expect([phone, tabletLandscape].map(\.preferenceHeaderHeight) == [76, 100])
    }

    @Test func galleryGridUsesAndroidThumbnailThresholdsAndWindowInsets() {
        let cases: [(CGSize, CGFloat, [Int])] = [
            (.init(width: 400, height: 830), 4, [5, 3, 3]),
            (.init(width: 834, height: 1112), 20, [10, 7, 5]),
            (.init(width: 1112, height: 834), 76, [12, 8, 6]),
            (.init(width: 1112, height: 700), 20, [13, 9, 7])
        ]
        for (viewport, inset, counts) in cases {
            for (size, columns) in counts.enumerated() {
                let grid = GalleryGridMetrics.android(paneWidth: viewport.width, window: EhWindowMetrics(size: viewport),
                                                      displayScale: 1, thumbnailSize: size)
                #expect(grid.columns == columns)
                #expect(grid.inset == inset)
            }
        }
        #expect(GalleryGridMetrics.thumbnailColumns(availablePixels: 534, targetPixels: 120) == 4)
        #expect(GalleryGridMetrics.thumbnailColumns(availablePixels: 873, targetPixels: 160) == 5)
        #expect(GalleryGridMetrics.thumbnailColumns(availablePixels: 0, targetPixels: 120) == 1)
        #expect(GalleryGridMetrics.thumbnailColumns(availablePixels: 11, targetPixels: 8) == 2)
        let pane = GalleryGridMetrics.android(paneWidth: 660, window: EhWindowMetrics(width: 1112, height: 834),
                                              displayScale: 2, thumbnailSize: 1)
        #expect(pane.inset == 76)
        #expect(pane.columns == 4)
    }

    @Test func previewGridsUseDistinctAndroidThresholdsAndStrictCropBounds() {
        #expect(GalleryPreviewGridSurface.detailColumns(availablePixels: 534, targetPixels: 120) == 5)
        #expect(GalleryPreviewGridSurface.detailColumns(availablePixels: 873, targetPixels: 160) == 6)
        #expect(GalleryPreviewGridSurface.full.columns(paneWidth: 538, window: EhWindowMetrics(width: 420, height: 420), scale: 1, thumbnailSize: 1) == 4)
        #expect(GalleryPreviewGridSurface.full.columns(paneWidth: 877, window: EhWindowMetrics(width: 700, height: 700), scale: 1, thumbnailSize: 2) == 5)
        #expect(GalleryPreviewGridSurface.detail.inset(window: EhWindowMetrics(width: 599, height: 599)) == 16)
        #expect(GalleryPreviewGridSurface.detail.inset(window: EhWindowMetrics(width: 600, height: 600)) == 24)
        #expect(GalleryPreviewGridSurface.full.inset(window: EhWindowMetrics(width: 700, height: 700)) == 4)
        #expect(GalleryPreviewGridSurface.usesCenterCrop(CGSize(width: 55, height: 100)))
        for width in [40, 50, 80, 120] {
            #expect(!GalleryPreviewGridSurface.usesCenterCrop(CGSize(width: width, height: 100)))
        }
    }

    @Test func wideOnlyTabRemainsMountedWhenNarrowingAndAfterSelectingAnotherTab() {
        typealias Tab = MainTabView.Tab
        #expect(Tab.adaptiveContentTabs(visitedExtras: [], selected: .home) == Tab.bottomTabs)
        let selected = Tab.adaptiveContentTabs(visitedExtras: [], selected: .settings)
        #expect(selected.contains(.settings))
        #expect(!selected.contains(.subscription))
        #expect(Tab.adaptiveContentTabs(visitedExtras: [.settings], selected: .home) == selected)
    }

    @Test func navigationControllerRetainsVisitedTabsAcrossSelectionChanges() {
        var routing = MainTabNavigation(launchPage: 3)
        #expect(routing.selection == .favorites)
        #expect(routing.retainedTabs == MainTab.bottomTabs)
        routing.select(.settings)
        routing.select(.subscription)
        routing.select(.home)
        routing.select(.subscription)
        #expect(routing.selection == .home)
        #expect(routing.browse.selection == .subscription)
        #expect(routing.retainedTabs == MainTab.bottomTabs + [.settings])
        #expect(MainTab.moreTabs == [.subscription, .popular, .toplist, .settings])
        #expect(!MainTab.sidebarTabs.contains(.more))
    }

    @Test func eachMobileSidebarBrowseShortcutMatchesTheSourceChipWithoutMountingAnotherStack() {
        let aliases: [(MainTab, BrowseSource)] = [
            (.home, .home), (.subscription, .subscription), (.popular, .popular), (.toplist, .toplist)
        ]

        for (tab, source) in aliases {
            var chip = MainTabNavigation(launchPage: 0)
            chip.browse.select(source)
            var sidebar = MainTabNavigation(launchPage: 0)
            sidebar.selectFromSidebar(tab)
            #expect(sidebar.browse == chip.browse)
            #expect(sidebar.selection == .home)
            #expect(sidebar.sidebarSelection == tab)
            #expect(sidebar.retainedTabs == MainTab.bottomTabs)

            let activeRoute = sidebar.browse
            sidebar.selectFromSidebar(tab)
            sidebar.browse.select(source)
            #expect(sidebar.browse == activeRoute)
        }
    }

    @Test func compactHomeReturnsToCurrentBrowseSourceAndSearchKeepsItsOrigin() {
        var routing = MainTabNavigation(launchPage: 0)
        routing.selectFromSidebar(.toplist)
        routing.select(.downloads)
        #expect(routing.sidebarSelection == .downloads)
        routing.select(.home)
        #expect(routing.browse.selection == .toplist)
        #expect(routing.sidebarSelection == .toplist)

        routing.browse.select(.search)
        #expect(routing.sidebarSelection == nil)
        #expect(routing.browse.origin == .toplist)
        routing.browse.setSearchResultsVisible(false)
        #expect(routing.sidebarSelection == .toplist)

        routing.browse.setSearchResultsVisible(true)
        routing.selectFromSidebar(.popular)
        #expect(routing.sidebarSelection == .popular)
        #expect(routing.browse.origin == .popular)
        #expect(!routing.browse.isShowingSearch)

        routing.selectFromSidebar(.home)
        #expect(routing.browse.selection == .home)
    }

    @Test func desktopDoesNotRouteSidebarSourcesThroughHome() {
        var routing = MainTabNavigation(launchPage: 1, usesHomeBrowseContainer: false)
        #expect(routing.sidebarSelection == .popular)
        routing.selectFromSidebar(.subscription)
        #expect(routing.selection == .subscription)
        #expect(routing.sidebarSelection == .subscription)
        routing.select(.toplist)
        #expect(routing.selection == .toplist)
    }

    @Test func clipboardRoutingRequiresAValidGalleryAndAnAcceptedWindow() {
        #expect(ClipboardGalleryLink.parse(in: "https://e-hentai.org/g/42/") == nil)
        #expect(ClipboardGalleryLink.parse(in: "https://e-hentai.org.example/g/42/1234567890/") == nil)
        #expect(ClipboardGalleryLink.parse(in: "https://e-hentai.org/g/42/1234567890a/") == nil)
        #expect(ClipboardGalleryLink.parse(in: "https://e-hentai.org/g/0/1234567890/") == nil)

        let submitted = ClipboardGalleryLink.parse(in: "Gallery: https://exhentai.org/g/42/1234567890/")
        #expect(submitted?.gid == 42)
        #expect(submitted?.token == "1234567890")
        let a = WindowClipboardInbox()
        let b = WindowClipboardInbox()
        guard let submitted else { return }
        b.submit(submitted)
        guard let request = b.pending else { return }
        #expect(a.take(request.id) == nil)
        #expect(b.take(UUID()) == nil)
        #expect(b.pending == request)
        #expect(b.take(request.id) == submitted)
        #expect(b.take(request.id) == nil)
        b.submit(submitted)
        b.clear()
        #expect(b.pending == nil)
    }

    @Test func quickSearchDrawerFitsNarrowWindows() {
        #expect(EhWindowMetrics.rightDrawerWidth(in: 250) == 226)
        #expect(EhWindowMetrics.rightDrawerWidth(in: 390) == 280)
        #expect(EhWindowMetrics.rightDrawerWidth(in: 0) == 0)
    }
}

#if os(iOS)
@MainActor
private final class TabBarPreferenceProbe: ObservableObject {
    @Published var homeIsActive = true
    @Published var width: CGFloat = 800
    var hidesTabBar = false
    var homeAppearCount = 0
}

@MainActor
private struct TabBarPreferenceFixture: View {
    @ObservedObject var probe: TabBarPreferenceProbe

    var body: some View {
        GeometryReader { geometry in
            HStack {
                ZStack {
                    Color.blue
                        .ehHidesTabBar()
                        .onAppear { probe.homeAppearCount += 1 }
                        .opacity(probe.homeIsActive ? 1 : 0)
                        .ehTabBarDriver(active: probe.homeIsActive)
                    Color.red
                        .opacity(probe.homeIsActive ? 0 : 1)
                        .ehTabBarDriver(active: !probe.homeIsActive)
                }
            }
        }
        .frame(width: probe.width, height: 240)
        .onPreferenceChange(EhHidesTabBarKey.self) { probe.hidesTabBar = $0 }
    }
}

@MainActor
struct RetainedTabBarTests {
    @Test func inactiveDetailCannotHideBottomNavigationAfterNarrowing() async throws {
        let probe = TabBarPreferenceProbe()
        let host = UIHostingController(rootView: TabBarPreferenceFixture(probe: probe))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        func flushLayout() async throws {
            for _ in 0..<8 {
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        try await flushLayout()
        #expect(probe.hidesTabBar)
        #expect(probe.homeAppearCount == 1)

        // Wide sidebar selects Downloads, then the device folds with Home detail retained.
        probe.homeIsActive = false
        probe.width = 390
        try await flushLayout()
        #expect(!probe.hidesTabBar)
        #expect(probe.homeAppearCount == 1)

        // Returning Home restores the still-mounted detail and its own preference.
        probe.width = 800
        probe.homeIsActive = true
        try await flushLayout()
        #expect(probe.hidesTabBar)
        #expect(probe.homeAppearCount == 1)
    }
}
#endif

struct GalleryWaterfallGeometryTests {
    @Test func downloadDetailDensityHonorsExactOldTabletAndCompactBoundaries() {
        let oldTablet = CGSize(width: 1112, height: 834)
        #expect(GalleryDetailGridMetrics(paneWidth: 1112, window: EhWindowMetrics(size: oldTablet), scale: 2, detailSize: 0).columns == 2)
        #expect(GalleryDetailGridMetrics(paneWidth: 1111, window: EhWindowMetrics(size: oldTablet), scale: 2, detailSize: 0).columns == 1)
        #expect(GalleryDetailGridMetrics(paneWidth: 792, window: EhWindowMetrics(size: oldTablet), scale: 2, detailSize: 1).columns == 2)
        #expect(GalleryDetailGridMetrics(paneWidth: 791, window: EhWindowMetrics(size: oldTablet), scale: 2, detailSize: 1).columns == 1)
    }

    @Test func historyDensityFloorsActualPaneAfterAndroidInsets() {
        let phone = CGSize(width: 852, height: 393)
        #expect(GalleryDetailGridMetrics(paneWidth: 648, window: EhWindowMetrics(size: phone), scale: 3, detailSize: 1).columns == 2)
        #expect(GalleryDetailGridMetrics(paneWidth: 647, window: EhWindowMetrics(size: phone), scale: 3, detailSize: 1).columns == 1)
        #expect(GalleryDetailGridMetrics(paneWidth: 967, window: EhWindowMetrics(size: phone), scale: 3, detailSize: 0).columns == 1)
        let tablet = CGSize(width: 1194, height: 834)
        let metrics = GalleryDetailGridMetrics(paneWidth: 1018, window: EhWindowMetrics(size: tablet), scale: 2, detailSize: 1)
        #expect(metrics.inset == 76)
        #expect(metrics.columns == 2)
        #expect(metrics.spacing == 4)
    }

    @Test func browseListColumnsUseContentWidthNotDeviceIdentity() {
        let split = CGSize(width: 540, height: 834)
        let splitMetrics = GalleryDetailGridMetrics(paneWidth: 540, window: EhWindowMetrics(size: split), scale: 2, detailSize: 1)
        #expect(splitMetrics.inset == 4)
        #expect(splitMetrics.columns == 1)

        let landscape = CGSize(width: 1000, height: 430)
        for (usableWidth, short, long) in [(639, 1, 1), (640, 2, 1), (959, 2, 1), (960, 3, 2)] {
            let paneWidth = CGFloat(usableWidth + 8)
            #expect(GalleryDetailGridMetrics(paneWidth: paneWidth, window: EhWindowMetrics(size: landscape),
                                            scale: 3, detailSize: 1).columns == short)
            #expect(GalleryDetailGridMetrics(paneWidth: paneWidth, window: EhWindowMetrics(size: landscape),
                                            scale: 3, detailSize: 0).columns == long)
        }
    }

    private let covers = [(100, 200), (200, 100), (100, 1000), (0, 0), (150, 100), (100, 200)]

    @Test func androidReferenceUsesShortestColumnAndIntegerImageHeights() {
        var geometry = GalleryWaterfallGeometry(usableWidth: 372, columnCount: 3, edge: 2)
        let firstPage = covers.prefix(4).map { geometry.append(width: $0.0, height: $0.1) }
        let top = CGRect(x: 0, y: 0, width: 372, height: 50)
        let visibleBeforeAppend = geometry.placements(in: top)
        let nextPage = covers.dropFirst(4).map { geometry.append(width: $0.0, height: $0.1) }
        let all = firstPage + nextPage
        #expect(all.map(\.column) == [0, 1, 2, 1, 0, 1])
        #expect(all.map(\.frame.height) == [240, 80, 363, 179, 80, 240])
        #expect(all.map(\.frame.minY) == [2, 2, 2, 86, 246, 269])
        #expect(geometry.contentHeight == 511)
        #expect(geometry.placement(at: 3) == firstPage[3])
        #expect(geometry.placement(at: 4) == nextPage[0])
        #expect(geometry.placement(at: 6) == nil)
        #expect(geometry.placements(in: top) == visibleBeforeAppend)
        #expect(visibleBeforeAppend.map(\.item) == [0, 1, 2])
        #expect(geometry.placements(in: CGRect(x: 124, y: 82, width: 124, height: 4)).isEmpty)
    }

    @Test func scanDirectionStartsOnRightInRTLAndKeepsRemainderOnLeft() {
        var geometry = GalleryWaterfallGeometry(usableWidth: 374, columnCount: 3, edge: 2, rightToLeft: true)
        let all = covers.map { geometry.append(width: $0.0, height: $0.1) }
        #expect(all.map(\.column) == [2, 1, 0, 1, 2, 1])
        #expect(all.prefix(3).map(\.frame.minX) == [252, 128, 4])
    }

    @Test func distantViewportMatchesFullFrameFilterWithoutMaterializingOffscreenCells() {
        var geometry = GalleryWaterfallGeometry(usableWidth: 920, columnCount: 8, edge: 2)
        let all = (0..<6000).map { index in
            let size = covers[index % covers.count]
            return geometry.append(width: size.0, height: size.1)
        }
        let window = CGRect(x: 0, y: geometry.contentHeight * 3 / 4, width: 920, height: 600)
        let visible = geometry.placements(in: window)
        #expect(geometry.count == 6000)
        #expect(visible.count < 80)
        #expect(visible == all.filter { $0.frame.intersects(window) })
    }
}


@MainActor
struct WorkspaceNavigationSessionTests {
    @Test func rootCannotPopAndStaleBackDoesNotTargetNewLayer() {
        let session = WorkspaceNavigationSession(launchPage: { 0 })
        let root = session.active.id
        #expect(session.backTarget == nil)
        session.openDrawerVisit(.history)
        let priorTarget = session.backTarget!
        session.openDrawerVisit(.downloads)
        let downloads = session.active.id
        #expect(!session.commitBack(priorTarget))
        #expect(session.active.id == downloads)
        #expect(session.commitBack(.layer(downloads)))
        #expect(session.commitBack(priorTarget))
        #expect(session.active.id == root)
    }

    @Test func drawerWinsOverLayerAndBackReturnsToTheSameVisit() {
        let session = WorkspaceNavigationSession(launchPage: { 0 })
        session.openDrawerVisit(.favorites)
        let visit = session.active.id
        session.setDrawerPresented(true)
        let firstPresentation = session.backTarget!
        guard case .drawer = firstPresentation else { Issue.record("The drawer must be the Back target"); return }
        #expect(!session.commitBack(.layer(visit)))
        session.setDrawerPresented(false)
        session.setDrawerPresented(true)
        #expect(!session.commitBack(firstPresentation))
        #expect(session.commitBack(session.backTarget!))
        #expect(session.backTarget == .layer(visit))
        session.openDrawerVisit(.downloads)
        session.openDrawerVisit(.favorites)
        #expect(session.active.id == visit)
        #expect(session.layers.count == 2)
    }

    @Test func singleTaskDestinationsReuseTheLaunchPage() {
        // Launch page 3 is Favorites (MainTab.fromLaunchPage).
        let session = WorkspaceNavigationSession(launchPage: { 3 })
        let root = session.active.id
        session.openDrawerVisit(.history)
        session.openDrawerVisit(.downloads)
        session.openDrawerVisit(.favorites)
        #expect(session.active.id == root)
        #expect(session.layers.count == 1)
        session.openDrawerVisit(.history)
        session.openDrawerVisit(.history)
        #expect(session.layers.count == 3)
    }

    @Test func repeatedNotificationsReplaceOnlyTheActiveNotificationVisit() {
        let session = WorkspaceNavigationSession(launchPage: { 0 })
        session.openDrawerVisit(.favorites)
        let favorites = session.active.id
        session.openDownloadNotification(.task(42))
        let firstVisit = session.active.id
        session.openDownloadNotification(.list)
        #expect(session.layers.count == 3)
        #expect(session.active.id != firstVisit)
        #expect(session.active.downloadNotification == .list)
        #expect(session.commitBack(.layer(session.active.id)))
        #expect(session.active.id == favorites)
    }

    #if os(iOS)
    @Test func localBackCommitsWithoutPoppingAndBlockedLayerCannotPop() {
        let session = WorkspaceNavigationSession(launchPage: { 0 })
        session.openDrawerVisit(.downloads)
        let current = session.active
        current.canGoBack = false
        #expect(session.backTarget == nil)
        current.hasLocalBack = true
        #expect(session.backTarget == .local(current.id))
        #expect(session.commitBack(.local(current.id)))
        #expect(current.backRequest != nil)
        #expect(session.active.id == current.id)
        #expect(session.layers.count == 2)
    }

    @Test func edgeSwipeOpensTheDrawerWhereverItIsUnlockedAndElseGoesBack() {
        let session = WorkspaceNavigationSession(launchPage: { 0 })
        // The root: the edge opens the drawer.
        #expect(session.leadingSwipeAction(fromEdge: true) == .openDrawer)
        // A pushed scene (a drawer visit, a detail page): the edge still opens the drawer.
        session.openDrawerVisit(.history)
        #expect(session.leadingSwipeAction(fromEdge: true) == .openDrawer)
        session.push(EhScenePage { AnyView(EmptyView()) })
        #expect(session.leadingSwipeAction(fromEdge: true) == .openDrawer)
        // Choice mode locks it; with nothing to go back to, the edge does nothing.
        session.active.canGoBack = false
        #expect(session.leadingSwipeAction(fromEdge: true) == nil)
        // The page's own Back (search, FAB column, a guide) locks it; the edge then goes Back.
        session.active.canGoBack = true
        session.active.hasLocalBack = true
        #expect(session.leadingSwipeAction(fromEdge: true) == .back(.local(session.active.id)))
        session.active.hasLocalBack = false
        // The right drawer out locks it; the edge is Back, which closes that drawer.
        session.active.showsRightDrawer = true
        session.active.hasLocalBack = true
        #expect(session.leadingSwipeAction(fromEdge: true) == .back(.local(session.active.id)))
        session.active.showsRightDrawer = false
        session.active.hasLocalBack = false
        // The open drawer is closed by Back from its edge.
        session.setDrawerPresented(true)
        guard case .back(.drawer) = session.leadingSwipeAction(fromEdge: true) else {
            Issue.record("The open drawer is closed by Back from its edge"); return
        }
        session.setDrawerPresented(false)
        // An activity (sign-in, the tag selector) has no left drawer: the edge goes Back.
        session.push(.activity { EmptyView() })
        #expect(session.active.locksLeftDrawer)
        #expect(session.leadingSwipeAction(fromEdge: true) == .back(.layer(session.active.id)))
    }

    @Test func contentSwipeGoesBackWhereThereIsABackTarget() {
        let session = WorkspaceNavigationSession(launchPage: { 0 })
        // The root: nothing to go back to, so nothing.
        #expect(session.leadingSwipeAction(fromEdge: false) == nil)
        session.active.hasLocalBack = true
        #expect(session.leadingSwipeAction(fromEdge: false) == nil)
        session.active.hasLocalBack = false
        // A pushed scene goes Back.
        session.openDrawerVisit(.history)
        #expect(session.leadingSwipeAction(fromEdge: false) == .back(.layer(session.active.id)))
        session.push(EhScenePage { AnyView(EmptyView()) })
        #expect(session.leadingSwipeAction(fromEdge: false) == .back(.layer(session.active.id)))
        // Choice mode: no Back target.
        session.active.canGoBack = false
        #expect(session.leadingSwipeAction(fromEdge: false) == nil)
        // The page's own Back comes first.
        session.active.hasLocalBack = true
        #expect(session.leadingSwipeAction(fromEdge: false) == .back(.local(session.active.id)))
        session.active.canGoBack = true
        session.active.hasLocalBack = false
        // The right drawer out: its own drag takes the swipe.
        session.active.showsRightDrawer = true
        session.active.hasLocalBack = true
        #expect(session.leadingSwipeAction(fromEdge: false) == nil)
        session.active.showsRightDrawer = false
        session.active.hasLocalBack = false
        // The left drawer presented: only its own drags and the scrim close it.
        session.setDrawerPresented(true)
        #expect(session.leadingSwipeAction(fromEdge: false) == nil)
        session.setDrawerPresented(false)
        #expect(session.leadingSwipeAction(fromEdge: false) == .back(.layer(session.active.id)))
    }
    #endif
}


@MainActor
struct DrawerDragSessionTests {
    /// DrawerLayout's OPEN_SENSITIVITY 0.1 and CLOSE_SENSITIVITY 0.9, the same for both drawers.
    @Test(arguments: [(DrawerDragSource.leadingEdge, DrawerDragSource.leftDrawer),
                      (DrawerDragSource.trailingEdge, DrawerDragSource.rightDrawer)])
    func bothDrawersSettleByDrawerLayoutSensitivities(opening: DrawerDragSource, closing: DrawerDragSource) {
        var session = DrawerDragSession()
        let edge = DrawerDragID.token(UUID())
        // Opening: 10% of the drawer out opens it, less goes back.
        _ = session.receive(.begin(0), from: opening, id: edge, allowed: true, isOpen: false, width: 280)
        _ = session.receive(.move(140), from: opening, id: edge, allowed: true, isOpen: false, width: 280)
        #expect(session.fraction(isOpen: false) == 0.5)
        #expect(!session.settlesOpen(after: 27, isOpen: false))
        #expect(session.receive(.release(27), from: opening, id: edge,
                                allowed: true, isOpen: false, width: 280) == nil)
        _ = session.receive(.begin(0), from: opening, id: edge, allowed: true, isOpen: false, width: 280)
        #expect(session.settlesOpen(after: 28, isOpen: false))
        #expect(session.receive(.release(28), from: opening, id: edge,
                                allowed: true, isOpen: false, width: 280) == true)
        // A locked drawer takes no drag.
        _ = session.receive(.begin(0), from: opening, id: edge, allowed: false, isOpen: false, width: 280)
        #expect(!session.isDragging)
        // Closing: the drawer follows the finger; below 90% shown closes it, 90% or more stays open.
        let close = DrawerDragID.token(UUID())
        _ = session.receive(.begin(10), from: closing, id: close, allowed: true, isOpen: true, width: 280)
        #expect(session.fraction(isOpen: true) < 1)
        #expect(session.receive(.release(28), from: closing, id: close,
                                allowed: true, isOpen: true, width: 280) == nil)
        _ = session.receive(.begin(10), from: closing, id: close, allowed: true, isOpen: true, width: 280)
        #expect(!session.settlesOpen(after: 29, isOpen: true))
        #expect(session.receive(.release(29), from: closing, id: close,
                                allowed: true, isOpen: true, width: 280) == false)
        // An opening source cannot drag an open drawer, a closing one a closed drawer.
        _ = session.receive(.begin(40), from: opening, id: edge, allowed: true, isOpen: true, width: 280)
        _ = session.receive(.begin(40), from: closing, id: close, allowed: true, isOpen: false, width: 280)
        #expect(!session.isDragging)
    }

    @Test func cancelAndResizeNeverBecomeLateReleases() {
        var session = DrawerDragSession()
        let swipe = DrawerDragID.token(UUID())
        _ = session.receive(.begin(95), from: .trailingEdge, id: swipe, allowed: true, isOpen: false, width: 280)
        session.retire()
        #expect(session.receive(.release(95), from: .trailingEdge, id: swipe,
                                allowed: true, isOpen: false, width: 280) == nil)
        _ = session.receive(.begin(95), from: .trailingEdge, id: swipe, allowed: true, isOpen: false, width: 280)
        #expect(session.receive(.release(95), from: .trailingEdge, id: swipe,
                                allowed: true, isOpen: false, width: 220) == nil)
        _ = session.receive(.begin(95), from: .trailingEdge, id: swipe, allowed: true, isOpen: false, width: 280)
        #expect(session.receive(.cancel, from: .trailingEdge, id: swipe, allowed: false, isOpen: false, width: 280) == nil)
        #expect(session.fraction(isOpen: false) == 0)
    }

    @Test func aSecondDragCannotCancelOrFinishTheActiveDrag() {
        var session = DrawerDragSession()
        let open = DrawerDragID.token(UUID())
        let other = DrawerDragID.token(UUID())
        _ = session.receive(.begin(30), from: .trailingEdge, id: open, allowed: true, isOpen: false, width: 280)
        _ = session.receive(.begin(180), from: .trailingEdge, id: other, allowed: true, isOpen: false, width: 280)
        _ = session.receive(.cancel, from: .trailingEdge, id: other, allowed: true, isOpen: false, width: 280)
        #expect(session.receive(.release(180), from: .trailingEdge, id: other,
                                allowed: true, isOpen: false, width: 280) == nil)
        #expect(session.receive(.release(30), from: .trailingEdge, id: open,
                                allowed: true, isOpen: false, width: 280) == true)
        _ = session.receive(.begin(85), from: .rightDrawer, id: other, allowed: true, isOpen: true, width: 280)
        #expect(session.fraction(isOpen: true) < 0.7)
        _ = session.receive(.begin(20), from: .rightDrawer, id: open, allowed: true, isOpen: true, width: 280)
        #expect(session.receive(.release(20), from: .rightDrawer, id: open,
                                allowed: true, isOpen: true, width: 280) == nil)
        #expect(session.receive(.release(85), from: .rightDrawer, id: other,
                                allowed: true, isOpen: true, width: 280) == false)
    }
}

@MainActor
struct SubscriptionTagStoreTests {
    @MainActor
    private final class Fixture {
        var account = "fixture-a"
        var site = EhSite.eHentai
        let revision = EhCookieManager.shared.sessionRevision
        var rows = ["a", "b", "c", "d"].map { UserTag(userTagId: $0, tagName: "artist:fixture \($0)", tagWeight: 2) }
        var commands: [String] = []
        var delayLoad = false
        var delayRemove = false
        var deniedID: String?
        var held: CheckedContinuation<[UserTag], any Error>?

        lazy var store: SubscriptionTagStore = SubscriptionTagStore(identity: { [unowned self] in
            .init(site: site, member: account, revision: revision)
        }, transport: { [unowned self] (identity: SubscriptionTagStore.Identity,
                                          command: EhAPI.SubscriptionTagRequest) async throws -> [UserTag] in
            switch command {
            case .load:
                if delayLoad { return try await withCheckedThrowingContinuation { held = $0 } }
            case let .add(tag):
                var added = tag
                added.userTagId = "added-\(rows.count)"
                commands.append(tag.tagName)
                rows.append(added)
            case let .remove(tag):
                commands.append("\(identity.member ?? "none"):\(tag.id)")
                if delayRemove { return try await withCheckedThrowingContinuation { held = $0 } }
                if deniedID == tag.id { throw URLError(.badServerResponse) }
                rows.removeAll { $0.id == tag.id }
                rows.reverse()
            }
            return rows
        })

        func waitForHeldRequest() async throws {
            // Let the store enter the fake transport without relying on network timing.
            for _ in 0..<200 {
                if held != nil { return }
                await Task.yield()
            }
            try #require(held != nil)
        }
    }

    @Test func bothAddSelectionsAndOriginalDeleteTargetsSurviveWholeListResponses() async {
        let f = Fixture()
        let scope = f.store.scope
        await f.store.refresh(in: scope)
        let picked = [f.rows[0], f.rows[2]]
        #expect(await f.store.remove(picked, in: scope) == .confirmed)
        #expect(f.commands == ["fixture-a:a", "fixture-a:c"])
        #expect(Set(f.store.snapshot.rows?.map(\.id) ?? []) == Set(["b","d"]))
        #expect(await f.store.add(["artist:\"one$\"", "artist:\"two$\""], in: scope) == .confirmed)
        #expect(f.commands.suffix(2) == ["artist:one","artist:two"])
        #expect(f.store.snapshot.rows?.filter(\.watched).map(\.tagName) == ["artist:one", "artist:two"])
    }

    @Test func olderReadCannotRestoreRemovedTagWithinSameAccount() async throws {
        let f = Fixture()
        let scope = f.store.scope
        await f.store.refresh(in: scope)
        let previousRows = f.rows
        f.delayLoad = true
        let read = Task { await f.store.refresh(in: scope, force: true) }
        try await f.waitForHeldRequest()
        #expect(await f.store.remove([previousRows[0]], in: scope) == .confirmed)
        f.held?.resume(returning: previousRows)
        f.held = nil
        await read.value
        #expect(f.store.snapshot.rows?.map(\.id) == ["d", "c", "b"])
    }

    @Test func scopeSwitchRetiresPendingBatchAndOldPicker() async throws {
        let f = Fixture()
        let old = f.store.scope
        await f.store.refresh(in: old)
        let picks = [f.rows[0], f.rows[2]]
        f.delayRemove = true
        let deletion = Task { await f.store.remove(picks, in: old) }
        try await f.waitForHeldRequest()
        f.account = "fixture-b"
        f.site = .exHentai
        f.store.retire()
        #expect(f.store.snapshot.rows == nil)
        #expect(await f.store.add(["artist:old picker"], in: old) == .retired)
        f.held?.resume(returning: picks)
        f.held = nil
        #expect(await deletion.value == .retired)
        #expect(f.commands == ["fixture-a:a"])
        f.rows = [.init(userTagId: "new", tagName: "artist:new neutral", hidden: true, tagWeight: -1)]
        await f.store.refresh(in: f.store.scope)
        #expect(f.store.snapshot.rows?.map(\.id) == ["new"])
        #expect(f.store.snapshot.rows?.first?.tagWeight == -1)
    }

    @Test func failedSecondDeleteKeepsLastConfirmedRowsAndError() async {
        let f = Fixture()
        let scope = f.store.scope
        await f.store.refresh(in: scope)
        let picked = [f.rows[0], f.rows[2]]
        f.deniedID = "c"
        #expect(await f.store.remove(picked, in: scope) == .failed)
        #expect(f.commands == ["fixture-a:a", "fixture-a:c"])
        #expect(f.store.snapshot.rows?.map(\.id) == ["d", "c", "b"])
        #expect(f.store.snapshot.operationError != nil)
        #expect(!f.store.snapshot.isMutating)
    }
}

#if os(iOS)
@MainActor
struct SwitcherPrivacyTests {
    @Test func coversOnlyTheBoundWindowAndRemovesTheMaskWithoutTakingFocus() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 620)
        let presentation = UIView(frame: window.bounds)
        window.addSubview(presentation)
        let originalKey = scene.windows.first(where: \.isKeyWindow)
        let shield = SwitcherPrivacyWindowShield()

        shield.bind(window, enabled: false)
        shield.transition(nil, inactive: true, enabled: true)
        #expect(window.subviews.last === presentation)
        shield.transition(scene, inactive: true, enabled: false)
        #expect(window.subviews.last === presentation)

        shield.transition(scene, inactive: true, enabled: true)
        let cover = try #require(window.subviews.last)
        #expect(cover !== presentation)
        #expect(cover.frame == window.bounds)
        #expect(!cover.isUserInteractionEnabled)
        #expect(cover.accessibilityElementsHidden)
        #expect(scene.windows.first(where: \.isKeyWindow) === originalKey)
        shield.transition(scene, inactive: true, enabled: true)
        #expect(window.subviews.filter { $0 === cover }.count == 1)

        shield.transition(scene, inactive: false, enabled: true)
        #expect(cover.superview == nil)
        #expect(window.subviews.last === presentation)
        shield.transition(scene, inactive: true, enabled: true)
        shield.refresh(enabled: false)
        #expect(cover.superview == nil)
        shield.refresh(enabled: true)
        #expect(cover.superview === window)
        shield.bind(nil, enabled: true)
        #expect(cover.superview == nil)
        #expect(!shield.owns(scene))
        shield.transition(scene, inactive: true, enabled: true)
        #expect(cover.superview == nil)
    }
}
#endif
