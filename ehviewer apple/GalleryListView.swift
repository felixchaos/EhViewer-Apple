//
//  GalleryListView.swift
//  ehviewer apple
//
//  画廊列表视图 — 首页/热门/搜索结果
//

import SwiftUI
import EhModels
import EhAPI
import EhSettings
import EhDatabase
#if os(macOS)
import AppKit
#else
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

#if os(iOS)
private struct EhOpenCompactDrawerKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

private struct EhOpenBrowseDrawerKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var ehOpenBrowseDrawer: (() -> Void)? {
        get { self[EhOpenBrowseDrawerKey.self] }
        set { self[EhOpenBrowseDrawerKey.self] = newValue }
    }

    var ehOpenCompactDrawer: (() -> Void)? {
        get { self[EhOpenCompactDrawerKey.self] }
        set { self[EhOpenCompactDrawerKey.self] = newValue }
    }
}
#endif

struct GalleryListView: View {
    @Environment(\.ehAppearance) private var appearance
    let mode: ListMode

    typealias ListMode = GalleryListRequest.Source

    @Environment(\.ehBrowseOriginIsCurrent) private var browseOriginIsCurrent
    @Environment(\.ehBrowsePageVisible) private var browsePageVisible
    @Environment(\.ehTagWorkspaceNavigation) private var workspaceNavigation
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    #if os(macOS)
    @Environment(\.ehMacWorkspaceCommandGate) private var macCommandGate
    @State private var macBrowseVisible = false

    private var canUseMacBrowseCommands: Bool {
        guard macBrowseVisible, workspaceIsActive,
              macCommandGate.allows(), browsePageVisible, !embeddedFavorites else { return false }
        return !showAdvancedSearch && !showQuickSearch && !showTagSelector
            && selectionBindings?.isSelecting.wrappedValue != true
    }

    private func macRefreshBrowse() {
        guard canUseMacBrowseCommands else { return }
        viewModel.refresh(mode: effectiveMode)
    }

    private func macFocusSearch() {
        guard canUseMacBrowseCommands, !hidesOwnSearchBar else { return }
        isSearchFocused = true
    }

    private var macBrowseCommands: MacBrowseCommands? {
        guard canUseMacBrowseCommands else { return nil }
        let search: (() -> Void)? = hidesOwnSearchBar ? nil : { macFocusSearch() }
        return MacBrowseCommands(refresh: { macRefreshBrowse() }, search: search)
    }
    #endif
    @Environment(\.ehDownloadSetupNavigation) private var downloadSetup
    #if os(iOS)
    @Environment(\.ehTabBarScrollVisibility) private var compactScrollVisibility
    @Environment(\.accessibilityReduceMotion) private var reduceBrowseMotion
    @Environment(\.galleryViewportSize) private var galleryViewport
    @Environment(\.ehOpenBrowseDrawer) private var openBrowseDrawer
    @Environment(\.displayScale) private var displayScale
    @AppStorage(AppSettings.detailCardWidthKey) private var detailCardWidth = 0
    @State private var listPaneWidth: CGFloat = 0
    @State private var listReflow = LibraryReflowPosition()
    @State private var pendingListRestoration: LibraryReflowPosition.Restoration?
    @State private var wideListDetail: WideListDetailAnchor?

    private struct WideListDetailAnchor {
        let gid: Int64
        let originalColumns: Int
        var dismissedAt: TimeInterval?
    }
    #endif
    @State private var needsSiteRefresh = false
    private var workspaceRoute: TagWorkspaceRoute?
    private var tagOriginOverride: TagWorkspaceOrigin?
    private var workspaceExternalQuery: String?
    private var selectedOrigin: ((WorkspaceGalleryDestination) -> Void)?
    @State private var viewModel = GalleryListViewModel()
    @State private var showQuickSearch = false
    @State private var quickSearchDragProgress: CGFloat = 0
    @State private var showAdvancedSearch = false
    #if os(iOS)
    @State private var showBrowseAdvancedSearch = false
    @State private var browseAdvancedQuery = ""
    #endif
    @State private var showTagSelector = false
    @State private var advancedSearch = AdvancedSearchState()
    @State private var selectedQuickSearch: QuickSearchRecord?
    @State private var standalonePreset: GalleryBrowseSearch?
    @State private var selectedGallery: GalleryInfo?
    @State private var internalSelectedOrigin: WorkspaceGalleryDestination?
    @State private var selectedGridDestination: WorkspaceGalleryDestination?
    @State private var selectedSearchLink: GallerySearchLink?

    /// 搜索框聚焦态。用 @State 而非 @FocusState：焦点实际由
    /// UISearchTextField 持有，这里只是把它的状态镜像出来供布局使用。
    @State private var isSearchFocused: Bool = false
    @State private var usesShortBrowseSearchPrompt = false
    /// 跳页模式切换 (对齐 Android JumpDateSelector: DATE_PICKER_TYPE / DATE_NODE_TYPE)
    /// 跳页模式: 0 = 快捷跳转, 1 = 日期选择, 2 = 页码跳转
    @State private var jumpMode: Int = 0

    /// 标签导航路径 — iPad 双栏布局中支持标签推入左侧
    @State private var sidebarPath = NavigationPath()

    /// 外部选择绑定（嵌入三栏布局时使用）
    private var externalSelection: Binding<GalleryInfo?>?
    private var isEmbedded: Bool { externalSelection != nil }

    /// 是否作为 push 目标（避免嵌套 NavigationStack）
    private var isPushed: Bool = false

    /// 收藏夹搜索关键字 (对齐 Android FavoritesScene 搜索)
    private var favSearchKeyword: String?

    /// 嵌在别的页面里时隐藏自带的搜索栏。
    ///
    /// 收藏页自己已经有页头和搜索按钮，内嵌列表再画一条搜索栏就成了两个搜索入口，
    /// 上下叠在一起。
    private var hidesOwnSearchBar = false
    /// 由父视图接管空状态。
    ///
    /// 收藏页的「全部」把本地收藏区块和这个在线列表叠在一起：没登录时在线
    /// 列表永远是空的，于是本地收藏下面永远吊着一句「这个收藏夹是空的」。
    private var hidesEmptyState = false
    private var embeddedFavorites = false
    /// 多选模式。由父视图（收藏页）驱动：云端收藏夹此前完全没有批量操作，
    /// 想从收藏夹里删掉一本只能一本本进详情页。
    private var selectionBindings: (isSelecting: Binding<Bool>, selected: Binding<Set<Int64>>)?
    /// 把当前列表内容回传给父视图。
    /// 批量操作需要 token，而 gid 是查不到 token 的：GalleryCache 里只有
    /// 用户点开过的那几本，靠它去解析会静默跳过绝大多数选中项。
    private var visibleGalleries: Binding<[GalleryInfo]>?

    /// 顶部横向切页的选中项。非 nil 时在搜索栏下方渲染「首页/订阅/热门/排行」切页条。
    /// 只有作为浏览容器的根列表才传入；标签列表、搜索结果等推入的列表不显示切页条。
    private var browseSource: Binding<BrowseSource>?
    /// 排行榜的时间范围（toplist.php 的 tl 参数）。非排行榜模式为 nil。
    private var toplistPeriod: Binding<Int>?
    /// 提交搜索时交给父容器处理（切到独立的搜索页），而不是就地把
    /// 当前数据源变成搜索结果。只有浏览容器会传它。
    private var onSearchSubmit: ((GalleryBrowseSearch) -> Void)?
    private var onRequestDirectRead: ((GalleryInfo) -> Void)?
    private var onSearchReplay: ((GalleryBrowseSearch) -> Void)?
    /// Retain the independently applied saved options when editing its query.
    private var initialSavedSearch: GalleryBrowseSearch?
    private var detailSearchTitle: String?

    static let toplistPeriods: [(tl: Int, title: String)] = [
        (15, "全部时间"), (13, "过去一年"), (12, "过去一月"), (11, "昨天"),
    ]

    private var selectionBinding: Binding<GalleryInfo?> {
        let underlying = externalSelection ?? $selectedGallery
        return Binding(get: { underlying.wrappedValue }, set: { gallery in
            if let gallery {
                let destination = galleryDestination(gallery)
                if let selectedOrigin { selectedOrigin(destination) }
                else { internalSelectedOrigin = destination }
            }
            underlying.wrappedValue = gallery
        })
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// iPad 侧边栏由 MainTabView 统一管理，GalleryListView 不再创建自己的 SplitView
    private var isRegularWidth: Bool { false }
    #else
    /// macOS 也支持全宽单列表模式
    private var isRegularWidth: Bool { AppSettings.shared.wideScreenListMode == 0 }
    #endif

    init(mode: ListMode) {
        self.mode = mode
        self.externalSelection = nil
    }

    /// 浏览容器的根列表 — 在搜索栏下方带出顶部切页条
    init(mode: ListMode, browseSource: Binding<BrowseSource>, toplistPeriod: Binding<Int>? = nil,
         initialBrowseSearch: GalleryBrowseSearch? = nil,
         onSearchSubmit: ((GalleryBrowseSearch) -> Void)? = nil,
         onSearchReplay: ((GalleryBrowseSearch) -> Void)? = nil,
         onRequestDirectRead: ((GalleryInfo) -> Void)? = nil) {
        self.toplistPeriod = toplistPeriod
        self.onSearchSubmit = onSearchSubmit
        self.onRequestDirectRead = onRequestDirectRead
        self.onSearchReplay = onSearchReplay
        self.initialSavedSearch = initialBrowseSearch
        if let initialBrowseSearch, initialBrowseSearch.hasSavedFilters {
            var state = AdvancedSearchState()
            state.restoreListFilters(initialBrowseSearch.initialFilters)
            _advancedSearch = State(initialValue: state)
            _viewModel = State(initialValue: GalleryListViewModel(initialFilters: initialBrowseSearch.initialFilters))
        }
        self.mode = mode
        self.externalSelection = nil
        self.browseSource = browseSource
    }

    /// 作为导航目标推入时使用，不创建自己的 NavigationStack/SplitView
    init(mode: ListMode, isPushed: Bool) {
        self.mode = mode
        self.isPushed = isPushed
        self.externalSelection = nil
    }

    /// A detail action opens a new list with its own request and editor.
    init(detailSearch search: GalleryBrowseSearch, title: String) {
        self.init(mode: .search(keyword: search.query), isPushed: true)
        detailSearchTitle = title
        var state = AdvancedSearchState()
        state.restoreListFilters(search.initialFilters)
        _advancedSearch = State(initialValue: state)
        _viewModel = State(initialValue: GalleryListViewModel(initialFilters: search.initialFilters))
    }

    init(mode: ListMode, selection: Binding<GalleryInfo?>,
         selectedOrigin: ((WorkspaceGalleryDestination) -> Void)? = nil) {
        self.mode = mode
        self.externalSelection = selection
        self.selectedOrigin = selectedOrigin
    }

    init(workspace route: TagWorkspaceRoute, selection: Binding<GalleryInfo?>? = nil,
         selectedOrigin: ((WorkspaceGalleryDestination) -> Void)? = nil,
         onRequestDirectRead: ((GalleryInfo) -> Void)? = nil,
         externalQuery: String? = nil, embeddedFavorites: Bool = false,
         hidesEmptyState: Bool = false,
         isSelecting: Binding<Bool>? = nil, selectedGids: Binding<Set<Int64>>? = nil,
         visibleGalleries: Binding<[GalleryInfo]>? = nil,
         browseSource: Binding<BrowseSource>? = nil, toplistPeriod: Binding<Int>? = nil,
         tagOriginOverride: TagWorkspaceOrigin? = nil) {
        workspaceRoute = route
        workspaceExternalQuery = externalQuery
        self.embeddedFavorites = embeddedFavorites
        self.hidesOwnSearchBar = externalQuery != nil
        self.hidesEmptyState = hidesEmptyState
        self.visibleGalleries = visibleGalleries
        self.browseSource = browseSource
        self.toplistPeriod = toplistPeriod
        self.tagOriginOverride = tagOriginOverride
        if let isSelecting, let selectedGids { self.selectionBindings = (isSelecting, selectedGids) }
        externalSelection = selection
        self.selectedOrigin = selectedOrigin
        self.onRequestDirectRead = onRequestDirectRead
        let filters = route.origin.filters
        mode = route.request(extra: externalQuery ?? "", filters: filters).source
        var advanced = AdvancedSearchState()
        advanced.restoreListFilters(filters)
        _advancedSearch = State(initialValue: advanced)
        _viewModel = State(initialValue: GalleryListViewModel(initialFilters: filters, workspaceRoute: route,
                                                           initialSearchText: externalQuery ?? ""))
    }

    /// 收藏搜索模式
    init(mode: ListMode, searchKeyword: String?, hidesOwnSearchBar: Bool = false,
         hidesEmptyState: Bool = false, embeddedFavorites: Bool = false,
         isSelecting: Binding<Bool>? = nil,
         selectedGids: Binding<Set<Int64>>? = nil,
         visibleGalleries: Binding<[GalleryInfo]>? = nil,
         tagOriginOverride: TagWorkspaceOrigin? = nil) {
        self.mode = mode
        self.favSearchKeyword = searchKeyword
        self.externalSelection = nil
        self.hidesOwnSearchBar = hidesOwnSearchBar
        self.hidesEmptyState = hidesEmptyState
        self.embeddedFavorites = embeddedFavorites
        self.visibleGalleries = visibleGalleries
        self.tagOriginOverride = tagOriginOverride
        if let isSelecting, let selectedGids {
            self.selectionBindings = (isSelecting, selectedGids)
        }
    }

    /// 收藏搜索模式 (嵌入)
    init(mode: ListMode, selection: Binding<GalleryInfo?>, searchKeyword: String?,
         hidesOwnSearchBar: Bool = false, hidesEmptyState: Bool = false,
         selectedOrigin: ((WorkspaceGalleryDestination) -> Void)? = nil,
         tagOriginOverride: TagWorkspaceOrigin? = nil) {
        self.mode = mode
        self.externalSelection = selection
        self.selectedOrigin = selectedOrigin
        self.tagOriginOverride = tagOriginOverride
        self.favSearchKeyword = searchKeyword
        self.hidesOwnSearchBar = hidesOwnSearchBar
        self.hidesEmptyState = hidesEmptyState
    }

    // A subscription chosen in the drawer replaces this scene's request.
    @State private var drawerTag: String?

    /// 当前实际运行模式 — 如果搜索框有内容，则为搜索模式
    /// 但收藏夹模式下搜索应保持在收藏夹内 (对齐 Android: 收藏夹搜索只搜收藏内容)
    private var effectiveMode: ListMode {
        if let drawerTag { return .tag(keyword: drawerTag) }
        if let workspaceRoute {
            return workspaceRoute.request(extra: viewModel.searchText, filters: viewModel.appliedFilters).source
        }
        if let standalonePreset { return .search(keyword: standalonePreset.query) }
        if case .tag = mode {
            return .tagRoute(source: mode, submittedQuery: viewModel.submittedTagRouteQuery)
        }
        if !viewModel.searchText.isEmpty {
            if case .favorites = mode {
                // 收藏夹下搜索保持在收藏夹模式，搜索关键词通过 searchText 传递给 API
                return mode
            }
            // 浏览容器里由父视图把搜索切成独立的一页（见 onSearchSubmit），
            // 这里不能再就地把「订阅」「热门」「排行」偷偷变成搜索结果 ——
            // 那正是「顶部还高亮着订阅、内容却是全站搜索」的来源。
            if onSearchSubmit != nil { return mode }
            return .search(keyword: viewModel.searchText)
        }
        return mode
    }



    #if os(iOS)
    @State private var continueReading: ContinueReadingSnapshot?
    @State private var homeReaderLaunch: ReaderLaunch?
    @State private var continueReadingRevision = 0
    @State private var isRefreshingContinueReading = false
    #endif

    #if os(iOS)
    private func openHomeResume(_ record: HistoryRecord) {
        guard workspaceIsActive, homeReaderLaunch == nil, !isRefreshingContinueReading,
              continueReading?.record.gid == record.gid,
              continueReading?.record.token == record.token else { return }
        homeReaderLaunch = ReaderLaunch(gid: record.gid, token: record.token, pages: record.pages)
    }
    #endif

    var body: some View {
        // 诊断: 确认 body 是否被无限重渲染 (NSLog 不受缓冲影响，崩溃前也能看到)
        #if DEBUG
        let _ = Self._printChanges()  // ★ 精确显示触发源: @self/@identity/_property
        #endif
        let _ = NSLog("[RENDER] GalleryListView body, mode=%@, galleries=%d", String(describing: mode), viewModel.galleries.count)
        Group {
            if embeddedFavorites {
                favoritesListContent
            } else if isEmbedded {
                // 嵌入模式: 仅展示列表，由父视图管理导航
                embeddedContent
            } else if isPushed {
                // 被推入导航栈时: 不创建自己的 NavigationStack，避免嵌套
                pushedContent
        } else if isRegularWidth {
            // iPadOS / macOS 独立模式: 双栏布局
            NavigationSplitView {
                NavigationStack(path: $sidebarPath) {
                    sidebarContent
                        .navigationTitle(navigationTitle)
                        .navigationDestination(for: TagSearchDestination.self) { dest in
                            // 标签点击推入的画廊列表 (对齐 Android: onTagClick → 叠加新列表)
                            GalleryListView(mode: .tag(keyword: dest.tag), selection: $selectedGallery)
                        }
                }
                .navigationSplitViewColumnWidth(min: 350, ideal: 400, max: 500)
            } detail: {
                // Detail 部分需要 NavigationStack 才能支持 navigationDestination
                NavigationStack {
                    if let gallery = selectedGallery {
                        if let internalSelectedOrigin, internalSelectedOrigin.gallery.gid == gallery.gid {
                            internalSelectedOrigin.view()
                        } else {
                            GalleryDetailView(gallery: gallery).id(gallery.gid)
                        }
                    } else {
                        ContentUnavailableView("选择画廊", systemImage: "photo.stack", description: Text("从左侧列表选择一个画廊"))
                    }
                }
                .environment(\.tagNavigationAction, TagNavigationAction { tag in
                    sidebarPath.append(TagSearchDestination(tag: tag))
                })
            }
        } else {
            // iPhone: 单栏布局
            compactContent
        }
        }
        .task {
            print("[EhView] body .task fired, mode=\(mode), galleries=\(viewModel.galleries.count), isLoading=\(viewModel.isLoading)")
            // 异步执行 ViewModel 初始化 — 避免 .onAppear 同步变更 @Observable 导致 NavigationStack 多次更新
            viewModel.favSearchKeyword = favSearchKeyword
            viewModel.seedQuery(from: mode)
            viewModel.loadSearchHistory()
            // 安全兜底: 确保数据加载在任何分支下都能触发
            if !viewModel.hasLoadedGalleries && !viewModel.isLoading {
                // effectiveMode：上面几行刚把 favSearchKeyword 写进 searchText，
                // 用 mode 会忽略它，首次进入收藏搜索页会加载成整个收藏夹
                viewModel.loadGalleries(mode: effectiveMode)
            }
        }
        #if os(iOS)
        .ehReaderModal($homeReaderLaunch)
        .task(id: continueReadingRevision) {
            guard case .home = mode else { return }
            let snapshot = await ReadingHistoryStore.shared.resumeSnapshot()
            guard !Task.isCancelled else { return }
            continueReading = snapshot
            isRefreshingContinueReading = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .continueReadingChanged)) { _ in
            guard case .home = mode else { return }
            isRefreshingContinueReading = true
            continueReadingRevision &+= 1
        }
        #endif
        .onChange(of: workspaceExternalQuery) { _, extra in
            guard let extra else { return }
            viewModel.applyQuickSearchSnapshot(GalleryBrowseSearch(query: extra, applying: viewModel.appliedFilters))
        }
        .onChange(of: favSearchKeyword) { _, query in
            guard workspaceRoute == nil, case .favorites = mode else { return }
            viewModel.favSearchKeyword = query
            viewModel.reloadFavoriteSearch(mode: mode)
        }
        .onChange(of: viewModel.galleries) { _, list in
            visibleGalleries?.wrappedValue = list
        }
        .onReceive(NotificationCenter.default.publisher(for: .galleryCloudFavoriteChanged)) { notification in
            // 收藏状态同步: 详情页收藏/取消收藏后，列表内对应画廊的收藏标记实时更新，无需刷新
            guard let userInfo = notification.userInfo,
                  let gid = userInfo["gid"] as? Int64 else { return }
            if let slot = userInfo["cloudSlot"] as? Int {
                viewModel.applyCloudFavoriteChange(gid: gid, slot: slot, mode: mode)
            }
        }
        .sheet(item: $pendingFavorite) { gallery in
            FavoriteSlotPicker(
                onSelect: { slot in
                    pendingFavorite = nil
                    Task {
                        if slot == -1 {
                            GalleryActionService.shared.addLocalFavorite(gallery: gallery)
                        } else {
                            try? await GalleryActionService.shared.addFavorite(
                                gid: gallery.gid, token: gallery.token, slot: slot
                            )
                        }
                    }
                },
                onCancel: { pendingFavorite = nil }
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: AccountProfileStore.sessionDidChange)) { _ in
            let reload = viewModel.retireAccountRows(mode: effectiveMode)
            if reload && browseOriginIsCurrent {
                if workspaceIsActive { viewModel.refresh(mode: effectiveMode) }
                else { needsSiteRefresh = true }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: GallerySiteSession.didChange)) { _ in
            guard browseOriginIsCurrent else { return }
            guard workspaceIsActive else { needsSiteRefresh = true; return }
            // 站点切换后清除缓存并重新加载 (对齐 Android: 切换站点 → 刷新列表)
            // 同样用 effectiveMode，否则切站点会把用户正在看的搜索结果换成首页
            viewModel.refresh(mode: effectiveMode)
        }
        #if os(macOS)
        .focusedSceneValue(\.ehMacBrowseCommands, macBrowseCommands)
        .onAppear { macBrowseVisible = true }
        .onDisappear { macBrowseVisible = false }
        #endif
        .onChange(of: workspaceIsActive) { _, active in
            if active && needsSiteRefresh {
                needsSiteRefresh = false
                viewModel.refresh(mode: effectiveMode)
            }
        }
    }

    // Favorites provides its own navigation and search controls.
    @ViewBuilder
    private var favoritesListContent: some View {
        if !viewModel.hasLoadedGalleries && !viewModel.isLoading {
            if viewModel.errorMessage != nil { errorView }
            else if !hidesEmptyState { emptyStateView }
            // When the local section has rows, it supplies the empty cloud state.
        } else {
            galleryList
        }
    }

    private var hidesCompactBrowseHeader: Bool {
        #if os(iOS)
        browseSource != nil && !isSearchFocused && compactScrollVisibility?.fillsWindow == true
        #else
        false
        #endif
    }

    @ViewBuilder
    private var compactListBody: some View {
        VStack(spacing: 0) {
            // 顶部横向切页 — 首页/订阅/热门/排行。
            // 这四者是同一类内容的不同数据源，放在同一层级横向切换；
            // 此前热门与排行要经「更多」标签页二级跳转才能到达。
            if !hidesCompactBrowseHeader, let browseSource {
                EhTopTabs(
                    items: BrowseSource.allCases.map { ($0, $0.title) },
                    selection: browseSource
                )
            }

            // 排行榜的时间范围。挂在切页条下面而不是另起一屏，
            // 是因为它和「首页/订阅/热门」是同一层级的数据源筛选。
            if !hidesCompactBrowseHeader, let toplistPeriod {
                EhFilterPills(
                    items: Self.toplistPeriods.map { ($0.tl, $0.title) },
                    selection: toplistPeriod
                )
                .padding(.bottom, 6)
            }

            Group {
                if viewModel.galleries.isEmpty && viewModel.errorMessage != nil && !viewModel.isLoading {
                    errorView
                } else if !viewModel.hasLoadedGalleries && !viewModel.isLoading {
                    // 加载完但一条都没有：此前直接渲染空 List，屏幕一片白，
                    // 用户分不清是没结果、没登录，还是界面坏了
                    if !hidesEmptyState { emptyStateView }
                } else {
                    // 离线可用: 始终显示列表结构，加载指示器为内联行，不阻塞界面
                    galleryList
                }
            }
        }
    }

    private var canSlideGalleryDrawer: Bool {
        #if os(iOS)
        browsePageVisible && workspaceIsActive && !showBrowseAdvancedSearch && !showAdvancedSearch
            && !showTagSelector && selectionBindings?.isSelecting.wrappedValue != true
        #else
        true
        #endif
    }

    private var usesGalleryContentDrawerSwipe: Bool {
        #if os(iOS)
        AppSettings.shared.listMode == .grid && selectionBindings?.isSelecting.wrappedValue != true
        #else
        false
        #endif
    }

    // iPhone 布局
    private var compactContent: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 搜索栏 (全宽，置于内容顶部)
                if !hidesOwnSearchBar && !hidesCompactBrowseHeader {
                    searchBarView
                }

                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if browseSource != nil, browseOriginIsCurrent,
                   EhOfflineUIFixture.enabled, StandaloneListFixture.enabled {
                    NavigationLink("Fixture standalone list", value: StandaloneListFixture.route)
                }
                #endif
                withSearchFocusPanel { compactListBody }
            }
            #if os(iOS)
            .animation(reduceBrowseMotion ? nil : .easeInOut(duration: 0.22), value: hidesCompactBrowseHeader)
            #endif
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            .navigationDestination(for: StandaloneListFixture.self) { _ in
                GalleryListView(mode: .home, isPushed: true)
                    .task {
                        AppSettings.shared.defaultFavSlot = -2
                        AppSettings.shared.hasDefaultDownloadLabel = false
                        try? EhDatabase.shared.insertDownloadLabel("Fixture download label")
                    }
            }
            #endif
            .ehTopAlignedPage()
            // ★ navigationDestination 只在 NavigationStack 顶层注册一次，避免 pushedContent 重复注册导致未定义行为
            .navigationDestination(for: GalleryInfo.self) { gallery in
                GalleryDetailView(gallery: gallery)
                    .id(gallery.gid)
            }
            .ehWorkspaceGalleryDestination()
            // Fallback for standalone previews not hosted by a workspace.
            .navigationDestination(for: TagSearchDestination.self) { dest in
                GalleryListView(mode: .tag(keyword: dest.tag), isPushed: true)
            }
            .navigationTitle(navigationTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            // 作为浏览容器的根列表时隐藏系统导航栏——设计稿里这一屏
            // 从搜索胶囊开始，标题栏只是重复了顶部切页已经表达的信息。
            // 推入的列表（标签、搜索结果）仍需要标题与返回按钮，故只在根列表隐藏。
            .toolbar(browseSource != nil ? .hidden : .visible, for: .navigationBar)
            #endif
            .toolbar { galleryToolbar }
            #if os(iOS)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isSearchFocused = false }
                }
            }
            #endif
            // 整屏覆盖而不是贴在搜索栏下方的小浮层：
            // 聚焦时列表内容与用户无关，让面板完全接管

            .rightDrawer(isOpen: $showQuickSearch, edgeDragProgress: $quickSearchDragProgress,
                         allowsEdgeOpening: canSlideGalleryDrawer,
                         allowsContentOpening: usesGalleryContentDrawerSwipe) {
                galleryRightDrawer
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showBrowseAdvancedSearch) {
                browseAdvancedSearchPage
            }
            #endif
            .sheet(isPresented: $showAdvancedSearch) {
                advancedSearchSheet
            }
            .sheet(isPresented: $showTagSelector) {
                TagSelectorView { pickSearchTag($0) }
            }
            .onChange(of: selectedQuickSearch) { _, newValue in
                if let search = newValue {
                    applyQuickSearch(search)
                    selectedQuickSearch = nil
                }
            }
        }
        // ★ 已移除 compactContent 级 .task — 避免与 body .task 重复加载，由 body .task 统一管理
        .sheet(isPresented: $viewModel.showJumpDialog) {
            jumpSheet
        }
        .alert("跳页", isPresented: $viewModel.showGoToDialog) {
            TextField("页码", text: $viewModel.goToPageInput)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Button("取消", role: .cancel) { viewModel.goToPageInput = "" }
            Button("确定") {
                if let page = Int(viewModel.goToPageInput), page >= 1,
                   page <= viewModel.totalPages {
                    viewModel.goToPage(page - 1, mode: effectiveMode)
                }
                viewModel.goToPageInput = ""
            }
        } message: {
            Text("输入页码 (1-\(viewModel.totalPages))")
        }
    }

    /// 被推入导航栈时的内容 — 不包装 NavigationStack，避免嵌套
    private var pushedContent: some View {
        VStack(spacing: 0) {
            // 搜索栏 (全宽，置于内容顶部)
            searchBarView

            withSearchFocusPanel {
                if viewModel.galleries.isEmpty && viewModel.errorMessage != nil && !viewModel.isLoading {
                    errorView
                } else {
                    galleryList
                }
            }
        }
        .navigationTitle(navigationTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { galleryToolbar }
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { isSearchFocused = false }
            }
        }
        #endif

        .rightDrawer(isOpen: $showQuickSearch, edgeDragProgress: $quickSearchDragProgress,
                         allowsEdgeOpening: canSlideGalleryDrawer,
                         allowsContentOpening: usesGalleryContentDrawerSwipe) {
            galleryRightDrawer
        }
        .sheet(isPresented: $showAdvancedSearch) {
            advancedSearchSheet
        }
        .sheet(isPresented: $showTagSelector) {
            TagSelectorView { pickSearchTag($0) }
        }
        .onChange(of: selectedQuickSearch) { _, newValue in
            if let search = newValue {
                applyQuickSearch(search)
                selectedQuickSearch = nil
            }
        }
        .task {
            if !viewModel.hasLoadedGalleries {
                viewModel.loadGalleries(mode: effectiveMode)
            }
        }
        .sheet(isPresented: $viewModel.showJumpDialog) {
            jumpSheet
        }
        .alert("跳页", isPresented: $viewModel.showGoToDialog) {
            TextField("页码", text: $viewModel.goToPageInput)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Button("取消", role: .cancel) { viewModel.goToPageInput = "" }
            Button("确定") {
                if let page = Int(viewModel.goToPageInput), page >= 1,
                   page <= viewModel.totalPages {
                    viewModel.goToPage(page - 1, mode: effectiveMode)
                }
                viewModel.goToPageInput = ""
            }
        } message: {
            Text("输入页码 (1-\(viewModel.totalPages))")
        }
    }

    private var navigationTitle: String {
        if let detailSearchTitle { return detailSearchTitle }
        switch mode {
        case .home: return GallerySiteSession.effectiveSite == .exHentai ? "ExHentai" : "E-Hentai"
        case .subscription: return "订阅"
        case .popular: return "热门"
        case .toplist: return "排行"
        case .search(let kw): return "搜索: \(kw)"
        case .tag: return "标签搜索"  // 对齐 Android: 标签关键字显示在搜索框而非标题
        case .favorites: return "收藏"
        }
    }

    @ViewBuilder
    private var galleryList: some View {
        // Perf P0-3: 一次性读取配置，避免每个 Row 重复读 UserDefaults
        let showJpn = AppSettings.shared.showJpnTitle
        let isBatchSelecting = selectionBindings?.isSelecting.wrappedValue == true
        let presentation = AppSettings.shared.listMode
        let thumbnailSize = AppSettings.shared.thumbSize
        Group {
            #if os(iOS)
            if presentation == .grid && !isBatchSelecting {
                waterfallList(thumbnailSize: thumbnailSize)
            } else if !isBatchSelecting {
                responsiveGalleryList(showJpn: showJpn, presentation: presentation)
            } else {
                standardGalleryList(showJpn: showJpn, presentation: presentation, isBatchSelecting: true)
            }
            #else
            standardGalleryList(showJpn: showJpn, presentation: presentation, isBatchSelecting: isBatchSelecting)
            #endif
        }
        .navigationDestination(item: $selectedGridDestination) { $0.view() }
    }

    #if os(iOS)
    private func detailMetrics(width: CGFloat, size: Int) -> GalleryDetailGridMetrics {
        GalleryDetailGridMetrics(paneWidth: width,
            viewport: galleryViewport ?? CGSize(width: width, height: width),
            scale: displayScale, detailSize: size)
    }

    private func responsiveGalleryList(showJpn: Bool, presentation: EhSettings.ListMode) -> some View {
        let metrics = detailMetrics(width: listPaneWidth, size: detailCardWidth)
        return ScrollViewReader { proxy in
            Group {
                if metrics.columns > 1 {
                    wideGalleryList(showJpn: showJpn, presentation: presentation, metrics: metrics)
                } else {
                    standardGalleryList(showJpn: showJpn, presentation: presentation, isBatchSelecting: false)
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                            captureListViewport($0, wide: false)
                        }
                }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
                guard width > 0, abs(width - listPaneWidth) >= 1 else { return }
                let previous = detailMetrics(width: listPaneWidth, size: detailCardWidth).columns
                let next = detailMetrics(width: width, size: detailCardWidth).columns
                if listPaneWidth > 0, previous != next {
                    retainListPosition(wasWide: previous > 1)
                }
                listPaneWidth = width
            }
            .onChange(of: detailCardWidth) { old, new in
                let previous = detailMetrics(width: listPaneWidth, size: old).columns
                let next = detailMetrics(width: listPaneWidth, size: new).columns
                if previous != next { retainListPosition(wasWide: previous > 1) }
            }
            .onChange(of: viewModel.galleries.first?.gid) { _, _ in
                pendingListRestoration = nil
                listReflow.clearFallback()
            }
            .onChange(of: selectedGridDestination?.gallery.gid) { old, current in
                guard current == nil, let old, var anchor = wideListDetail, anchor.gid == old else { return }
                anchor.dismissedAt = ProcessInfo.processInfo.systemUptime
                wideListDetail = anchor
                if metrics.columns != anchor.originalColumns {
                    retainListPosition(wasWide: true)
                }
            }
            .task(id: selectedGridDestination == nil ? pendingListRestoration?.id : nil) {
                guard selectedGridDestination == nil, let request = pendingListRestoration else { return }
                await Task.yield()
                guard !Task.isCancelled, pendingListRestoration?.id == request.id else { return }
                proxy.scrollTo(request.gid, anchor: request.anchor)
                pendingListRestoration = nil
            }
        }
    }

    private func retainListPosition(wasWide: Bool) {
        if let anchor = wideListDetail,
           ProcessInfo.processInfo.systemUptime - (anchor.dismissedAt ?? .infinity) < 1.2,
           viewModel.galleries.contains(where: { $0.gid == anchor.gid }) {
            pendingListRestoration = .init(gid: anchor.gid, anchor: .center)
        } else {
            pendingListRestoration = listReflow.restore(fromWide: wasWide, orderedGids: viewModel.galleries.map(\.gid))
        }
    }

    private func openWideListDetail(_ gallery: GalleryInfo, columns: Int) {
        wideListDetail = .init(gid: gallery.gid, originalColumns: columns)
        selectedGridDestination = galleryDestination(gallery)
    }

    private func captureListViewport(_ viewport: CGRect, wide: Bool) {
        guard (detailMetrics(width: viewport.width, size: detailCardWidth).columns > 1) == wide else { return }
        listReflow.setViewport(viewport, wide: wide, minimumWideWidth: nil)
    }

    private func wideGalleryList(showJpn: Bool, presentation: EhSettings.ListMode,
                                 metrics: GalleryDetailGridMetrics) -> some View {
        let canReselect = browseSource != nil && !isPushed
        return ScrollView {
            VStack(spacing: 0) {
                if canReselect {
                    Color.clear.frame(height: 0)
                        .accessibilityHidden(true)
                        .id(EhCompactHomeScrollOnReselect.topAnchor)
                }
                if case .home = mode, let continueReading {
                    ContinueReadingCard(snapshot: continueReading, onRead: openHomeResume).disabled(isRefreshingContinueReading)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: metrics.spacing),
                                         count: metrics.columns), alignment: .leading, spacing: metrics.spacing) {
                    ForEach(viewModel.galleries, id: \.gid) { gallery in
                        GalleryRow(gallery: gallery, showJpnTitle: showJpn, presentation: presentation,
                                   onRequestRead: onRequestDirectRead, onRequestDownload: requestDownload,
                                   onRequestFavorite: toggleFavorite, onTagTap: searchTag,
                                   highlightedTags: activeSearchTags)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(EhColor.card, in: RoundedRectangle(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(EhColor.cardStroke).allowsHitTesting(false) }
                        .contentShape(Rectangle())
                        .onTapGesture { openWideListDetail(gallery, columns: metrics.columns) }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("gallery-list-card-\(gallery.gid)")
                        .accessibilityAction(named: Text("查看详情")) {
                            openWideListDetail(gallery, columns: metrics.columns)
                        }
                        .padding(2)
                        .modifier(LibraryReflowSample(gid: gallery.gid, wide: true, position: listReflow))
                        .id(gallery.gid)
                    }
                }
                .padding(.horizontal, metrics.inset)
                .padding(.vertical, 4)
                galleryScrollPagination
            }
            .background(appearance.windowBackground)
        }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
            captureListViewport($0, wide: true)
        }
        .accessibilityIdentifier("gallery-responsive-list")
        .ignoresSafeArea(.container, edges: hidesCompactBrowseHeader ? [.top, .bottom] : [])
        .ehTabBarAutoHide(fillsWindow: browseSource != nil)
        .scrollDismissesKeyboard(.immediately)
        .ehWorkspaceFastScroll(.favorites, enabled: canFastScrollFavorites)
        .refreshable { await viewModel.refreshAsync(mode: effectiveMode) }
        .modifier(EhCompactHomeScrollOnReselect(enabled: canReselect))
    }

    private var canFastScrollFavorites: Bool {
        guard case .favorites = effectiveMode else { return false }
        return viewModel.galleries.count > 1 && !showQuickSearch
    }
    #endif

    @ViewBuilder private func standardGalleryList(showJpn: Bool, presentation: EhSettings.ListMode,
                                                  isBatchSelecting: Bool) -> some View {
        let list = List {
            #if os(iOS)
            if browseSource != nil && !isPushed {
                // An anchor before the optional resume card and the first result.
                Color.clear
                    .frame(height: 0)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .accessibilityHidden(true)
                    .id(EhCompactHomeScrollOnReselect.topAnchor)
            }
            // Fix F2-1: \u9996\u9875\u9876\u90e8\u663e\u793a\u201c\u7ee7\u7eed\u9605\u8bfb\u201d\u5361\u7247
            if case .home = mode, let continueReading {
                ContinueReadingCard(snapshot: continueReading, onRead: openHomeResume)
                    .disabled(isRefreshingContinueReading)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }
            #endif

            // 内联加载指示器 (不阻塞界面，用户可正常操作其他 Tab 和功能)
            if viewModel.isLoading && viewModel.galleries.isEmpty {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("正在加载…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .listRowSeparator(.hidden)
            }

            if presentation == .grid && !isBatchSelecting {
                galleryGridRows { gallery in
                    // Two value-based links in one native row can both push.
                    // Route explicitly from this card's own hit region instead.
                    Button { selectedGridDestination = galleryDestination(gallery) } label: {
                        makeGridCard(gallery)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("gallery-grid-\(gallery.gid)")
                }
            } else {
                ForEach(viewModel.galleries, id: \.gid) { gallery in
                    // NavigationLink 在 List 里会自动补一个 disclosure 箭头，设计稿没有它，
                    // 而且每行右侧多出的 20pt 会挤压元信息行。把链接藏成零透明的底层，
                    // 行本身画在它上面——点按仍由链接接收。
                    Group {
                        if isBatchSelecting, let sel = selectionBindings {
                            // 多选中：整行点按切换选中，不再进详情
                            HStack(spacing: 0) {
                                Image(systemName: sel.selected.wrappedValue.contains(gallery.gid)
                                      ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 20))
                                    .foregroundStyle(sel.selected.wrappedValue.contains(gallery.gid)
                                                     ? EhColor.accent : EhColor.tertiaryLabel)
                                    .padding(.leading, EhSpacing.page)
                                GalleryRow(
                                    gallery: gallery, showJpnTitle: showJpn,
                                    showsContextMenu: false, presentation: presentation == .compact ? .compact : .list
                                )
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                Haptics.tap()
                                if sel.selected.wrappedValue.contains(gallery.gid) {
                                    sel.selected.wrappedValue.remove(gallery.gid)
                                } else {
                                    sel.selected.wrappedValue.insert(gallery.gid)
                                }
                            }
                        } else {
                            ZStack {
                                NavigationLink(value: galleryDestination(gallery)) { EmptyView() }
                                    .opacity(0)
                                GalleryRow(
                                    gallery: gallery, showJpnTitle: showJpn,
                                    presentation: presentation,
                                    onRequestRead: onRequestDirectRead,
                                    onRequestDownload: requestDownload,
                                    onRequestFavorite: toggleFavorite,
                                    onTagTap: searchTag,
                                    highlightedTags: activeSearchTags
                                )
                            }
                        }
                    }
                    .overlay(alignment: .bottom) { EhHairline(inset: EhSpacing.page) }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !isBatchSelecting {
                            // 下载 (对齐 Android onItemLongClick: Download)
                            Button {
                                requestDownload(gallery)
                            } label: {
                                Label("下载", systemImage: "arrow.down.circle")
                            }
                            .tint(.blue)
                            .accessibilityIdentifier("gallery-row-swipe-download")

                            // 收藏 / 取消收藏 (对齐 Android onItemLongClick)
                            Button {
                                toggleFavorite(gallery)
                            } label: {
                                Label(isFavorited(gallery) ? "取消收藏" : "收藏",
                                      systemImage: isFavorited(gallery) ? "heart.slash" : "heart")
                            }
                            .tint(isFavorited(gallery) ? .gray : .red)
                        }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    #if os(iOS)
                    .modifier(LibraryReflowSample(gid: gallery.gid, wide: false, position: listReflow))
                    .id(gallery.gid)
                    #endif
                }
            }

            // 加载更多
            if allLoadedGalleriesHidden && !viewModel.isLoading {
                filteredGalleryFooter.listRowSeparator(.hidden)
            } else if viewModel.hasMore && !allLoadedGalleriesHidden {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding()
                    .task {
                        await viewModel.loadMore(mode: effectiveMode)
                    }
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .ehThemeListBackground(appearance)
        #if os(iOS)
        .ignoresSafeArea(.container, edges: hidesCompactBrowseHeader ? [.top, .bottom] : [])
        .ehTabBarAutoHide(enabled: !isBatchSelecting, fillsWindow: browseSource != nil)
        .scrollDismissesKeyboard(.immediately)
        .ehWorkspaceFastScroll(.favorites, enabled: canFastScrollFavorites)
        #endif
        .refreshable {
            guard selectionBindings?.isSelecting.wrappedValue != true else { return }
            await viewModel.refreshAsync(mode: effectiveMode)
        }
        #if os(iOS)
        if browseSource != nil && !isPushed {
            list.environment(\.defaultMinListRowHeight, 0)
                .modifier(EhCompactHomeScrollOnReselect())
        } else {
            list
        }
        #else
        list
        #endif
    }

    #if os(iOS)
    private func waterfallList(thumbnailSize: Int) -> some View {
        let canReselect = browseSource != nil && !isPushed
        let scroll = ScrollView {
            VStack(spacing: 0) {
                if canReselect {
                    Color.clear.frame(height: 0)
                        .accessibilityHidden(true)
                        .id(EhCompactHomeScrollOnReselect.topAnchor)
                }
                if case .home = mode, let continueReading {
                    ContinueReadingCard(snapshot: continueReading, onRead: openHomeResume).disabled(isRefreshingContinueReading)
                }
                if viewModel.isLoading && viewModel.galleries.isEmpty {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("正在加载…").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                }
                GalleryWaterfallView(galleries: viewModel.galleries, thumbnailSize: thumbnailSize) { gallery, size in
                    Button { selectedGridDestination = galleryDestination(gallery) } label: {
                        GalleryRow(gallery: gallery, showJpnTitle: AppSettings.shared.showJpnTitle,
                                   presentation: .grid, onRequestRead: onRequestDirectRead,
                                   onRequestDownload: requestDownload, onRequestFavorite: toggleFavorite,
                                   onTagTap: searchTag, waterfallCoverSize: size)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(gallery.suitableTitle(preferJpn: AppSettings.shared.showJpnTitle))
                    .accessibilityIdentifier("gallery-grid-\(gallery.gid)")
                }
                galleryScrollPagination
            }
            // Gaps between covers are part of the scrolling surface too.
            .contentShape(Rectangle())
            .background(appearance.windowBackground)
            .background {
                GalleryContentDrawerBridge(
                    enabled: !showQuickSearch && canSlideGalleryDrawer,
                    onChange: updateGalleryContentDrawer
                )
                .allowsHitTesting(false)
            }
        }
        .accessibilityIdentifier("gallery-waterfall-scroll")
        .ignoresSafeArea(.container, edges: hidesCompactBrowseHeader ? [.top, .bottom] : [])
        .ehTabBarAutoHide(fillsWindow: browseSource != nil)
        .scrollDismissesKeyboard(.immediately)
        .ehWorkspaceFastScroll(.favorites, enabled: canFastScrollFavorites)
        .refreshable { await viewModel.refreshAsync(mode: effectiveMode) }
        return scroll.modifier(EhCompactHomeScrollOnReselect(enabled: canReselect))
    }

    private func updateGalleryContentDrawer(_ recognizer: GalleryContentDrawerGesture) {
        guard let view = recognizer.view else { return }
        let width = ResponsiveLayout.quickSearchDrawerWidth(in: view.bounds.width)
        let fraction = min(1, recognizer.distance / max(1, width))
        switch recognizer.state {
        case .began, .changed:
            quickSearchDragProgress = fraction
        case .ended, .cancelled:
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                if recognizer.state == .ended, fraction >= 0.1 { showQuickSearch = true }
                quickSearchDragProgress = 0
            }
        default: break
        }
    }

    @ViewBuilder private var galleryScrollPagination: some View {
        if allLoadedGalleriesHidden && !viewModel.isLoading {
            filteredGalleryFooter
        } else if viewModel.hasMore && !allLoadedGalleriesHidden {
            GalleryWaterfallPagination(pageEnd: viewModel.galleries.last?.gid) {
                await viewModel.loadMore(mode: effectiveMode)
            }
        }
    }
    #endif

    /// Group cards into native list rows. Keeping the containing List preserves
    /// refresh, the Home reselect anchor and scroll-driven chrome in grid mode.
    @ViewBuilder
    private func galleryGridRows<Card: View>(@ViewBuilder card: @escaping (GalleryInfo) -> Card) -> some View {
        let galleries = viewModel.galleries
        let columns = GalleryGridMetrics.legacy.columns
        let rows = stride(from: 0, to: galleries.count, by: columns).map { start in
            GalleryGridRow(cards: galleries[start..<min(start + columns, galleries.count)])
        }
        ForEach(rows) { row in
            HStack(alignment: .top, spacing: GalleryGridMetrics.legacy.spacing) {
                ForEach(row.cards, id: \.gid) { gallery in
                    card(gallery).frame(maxWidth: .infinity)
                }
                ForEach(row.cards.count..<columns, id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, GalleryGridMetrics.legacy.inset)
            .padding(.vertical, GalleryGridMetrics.legacy.verticalPadding)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
    }

    private struct GalleryGridRow: Identifiable {
        let cards: ArraySlice<GalleryInfo>
        var id: Int64 { cards[cards.startIndex].gid }
    }

    private func makeGridCard(_ gallery: GalleryInfo) -> GalleryRow {
        GalleryRow(gallery: gallery, showJpnTitle: AppSettings.shared.showJpnTitle,
                   presentation: .grid,
                   onRequestRead: onRequestDirectRead, onRequestDownload: requestDownload,
                   onRequestFavorite: toggleFavorite, onTagTap: searchTag)
    }

    // 嵌入模式内容（无导航包装器，用于三栏布局的 content 列）
    private var embeddedContent: some View {
        sidebarContent
            .navigationTitle(navigationTitle)
            .task {
                if !viewModel.hasLoadedGalleries {
                    viewModel.loadGalleries(mode: effectiveMode)
                }
            }
    }

    // iPad/Mac 侧边栏内容
    private var sidebarContent: some View {
        // Perf P0-3: 一次性读取配置
        let showJpn = AppSettings.shared.showJpnTitle
        return VStack(spacing: 0) {
            // 搜索栏 (全宽，置于内容顶部)
            if !hidesOwnSearchBar { searchBarView }
            withSearchFocusPanel {
                if viewModel.galleries.isEmpty && viewModel.errorMessage != nil && !viewModel.isLoading {
                    errorView
                } else {
                    List(selection: selectionBinding) {
                        // 内联加载指示器 (不阻塞界面)
                        if viewModel.isLoading && viewModel.galleries.isEmpty {
                            VStack(spacing: 8) {
                                ProgressView()
                                Text("正在加载…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                            .listRowSeparator(.hidden)
                        }

                        let presentation = AppSettings.shared.listMode
                        if presentation == .grid {
                            galleryGridRows { gallery in
                                Button { selectionBinding.wrappedValue = gallery } label: {
                                    makeGridCard(gallery)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selectionBinding.wrappedValue?.gid == gallery.gid ? .isSelected : [])
                            }
                        } else {
                            ForEach(viewModel.galleries, id: \.gid) { gallery in
                                GalleryRow(gallery: gallery, showJpnTitle: showJpn,
                                           presentation: presentation,
                                           onRequestDownload: requestDownload,
                                           onRequestFavorite: toggleFavorite,
                                           onTagTap: searchTag,
                                           highlightedTags: activeSearchTags)
                                    .tag(gallery)
                            }
                        }

                        if allLoadedGalleriesHidden && !viewModel.isLoading {
                            filteredGalleryFooter
                        } else if viewModel.hasMore && !allLoadedGalleriesHidden {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding()
                                .task {
                                    await viewModel.loadMore(mode: effectiveMode)
                                }
                        }
                    }
                    .listStyle(.sidebar)
                    .refreshable {
                        await viewModel.refreshAsync(mode: effectiveMode)
                    }
                }
            }
        }
        .toolbar { galleryToolbar }
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { isSearchFocused = false }
            }
        }
        #endif

        .rightDrawer(isOpen: $showQuickSearch, edgeDragProgress: $quickSearchDragProgress,
                         allowsEdgeOpening: canSlideGalleryDrawer,
                         allowsContentOpening: usesGalleryContentDrawerSwipe) {
            galleryRightDrawer
        }
        .sheet(isPresented: $showAdvancedSearch) {
            advancedSearchSheet
        }
        .sheet(isPresented: $showTagSelector) {
            TagSelectorView { pickSearchTag($0) }
        }
        .onChange(of: selectedQuickSearch) { _, newValue in
            if let search = newValue {
                applyQuickSearch(search)
                selectedQuickSearch = nil
            }
        }
        .sheet(isPresented: $viewModel.showJumpDialog) {
            jumpSheet
        }
        .alert("跳页", isPresented: $viewModel.showGoToDialog) {
            TextField("页码", text: $viewModel.goToPageInput)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Button("取消", role: .cancel) { viewModel.goToPageInput = "" }
            Button("确定") {
                if let page = Int(viewModel.goToPageInput), page >= 1,
                   page <= viewModel.totalPages {
                    viewModel.goToPage(page - 1, mode: effectiveMode)
                }
                viewModel.goToPageInput = ""
            }
        } message: {
            Text("输入页码 (1-\(viewModel.totalPages))")
        }
    }

    // MARK: - 搜索栏 (对齐 Android SearchBar，从 toolbar 移到 body header 以获得完整宽度)

    /// 等待选择收藏夹的画廊（没有设默认收藏夹时）
    @State private var pendingFavorite: GalleryInfo?
    /// 待选下载标签的画廊（对齐 Android 的下载标签对话框）



    private var searchesSubscriptions: Bool {
        if let workspaceRoute { return workspaceRoute.origin.scope == .watched }
        if drawerTag != nil { return false }
        if let standalonePreset { return standalonePreset.initialFilters.mode == .subscription }
        if case .subscription = mode { return true }
        return initialSavedSearch?.initialFilters.mode == .subscription
    }

    private var usesBrowseRowNavigation: Bool {
        #if os(iOS)
        browseSource != nil && browsePageVisible && workspaceIsActive && openBrowseDrawer != nil
        #else
        false
        #endif
    }

    private var browseSearchPrompt: String {
        if workspaceRoute != nil { return "在此工作区追加筛选" }
        if searchesSubscriptions { return "搜索订阅" }
        return usesShortBrowseSearchPrompt ? "搜索" : "搜索标签或标题"
    }

    private var searchBarView: some View {
        HStack(spacing: 0) {
            #if os(iOS)
            if usesBrowseRowNavigation {
                Button {
                    if isSearchFocused {
                        isSearchFocused = false
                        restoreAppliedSearchField()
                    } else {
                        openBrowseDrawer?()
                    }
                } label: {
                    Image(systemName: isSearchFocused ? "chevron.backward" : "line.3.horizontal")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(EhColor.accent)
                .accessibilityLabel(isSearchFocused ? "退出搜索编辑" : "打开导航菜单")
                .accessibilityIdentifier("adaptive-tab-sidebar-toggle")
            }
            #endif
            EhSearchBar(
                text: Binding(
                    get: { viewModel.queryDraft.text },
                    set: { viewModel.editQuery(.init(tokens: viewModel.queryDraft.tokens, text: $0)) }
                ),
                tokens: Binding(
                    get: { viewModel.queryDraft.tokens },
                    set: { tokens in
                        guard tokens != viewModel.queryDraft.tokens else { return }
                        viewModel.editQuery(.init(tokens: tokens, text: viewModel.queryDraft.text))
                        submitSearch()
                    }
                ),
                placeholder: browseSearchPrompt,
                showsCancelButton: !usesBrowseRowNavigation,
                showsClearForEmpty: initialSavedSearch?.query.isEmpty == true && initialSavedSearch?.explicitFilters != nil,
                acceptsInput: browsePageVisible && workspaceIsActive,
                // This always-visible field takes focus only from native user
                // interaction. Its mirrored focus flag is not a new request
                // when a retained source is shown or its field is remounted.
                allowsProgrammaticFocus: false,
                fieldAccessibilityID: "browse-query-field",
                isFocused: Binding(
                    get: { isSearchFocused && browsePageVisible && workspaceIsActive },
                    set: { isSearchFocused = $0 && browsePageVisible && workspaceIsActive }
                ),
                onSubmit: { submitSearch() },
                onClear: { clearSearchField() },
                onCancel: { restoreAppliedSearchField() }
            )
            if browseSource != nil, !isSearchFocused {
                Button {
                    openAdvancedSearch()
                } label: {
                    Label("高级搜索", systemImage: "line.3.horizontal.decrease.circle")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("gallery-advanced-options")
                Button {
                    showQuickSearch = true
                } label: {
                    Label("打开右侧抽屉", systemImage: "bookmark")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("gallery-right-drawer-open")
                .padding(.trailing, EhSpacing.page)
            }
        }
        .onGeometryChange(for: Bool.self, of: { $0.size.width < 360 }) {
            usesShortBrowseSearchPrompt = $0
        }
        .onChange(of: browsePageVisible && workspaceIsActive) { _, active in
            if !active { isSearchFocused = false }
        }
        .onChange(of: isSearchFocused) { _, focused in
            if focused { viewModel.loadSearchHistory() }
        }
    }

    private var activeSearchTags: Set<String> {
        Set(viewModel.queryDraft.tokens + (workspaceRoute?.tags.map(GallerySearchQuery.exactTag) ?? []))
    }

    private func restoreAppliedSearchField() {
        viewModel.cancelQueryDraft()
    }

    private func clearSearchField() {
        if drawerTag != nil {
            drawerTag = nil
            isSearchFocused = false
            viewModel.restoreDrawerOrigin(mode)
            return
        }
        submitSearch("")
    }

    /// 这一本收藏过没有。云端收藏夹或本地收藏都算。
    private func isFavorited(_ gallery: GalleryInfo) -> Bool {
        GalleryStatusCache.shared.isFavorited(gallery)
    }

    /// 收藏 / 取消收藏。
    ///
    /// 此前无论已收藏与否都只调 quickFavorite（只会「加」）：侧滑出来的按钮
    /// 明明写着「取消收藏」，按下去却是再收藏一次。云端收藏夹里想删掉一本，
    /// 只能进详情页——列表页那个按钮是个谎。
    private func toggleFavorite(_ gallery: GalleryInfo) {
        if isFavorited(gallery) {
            Task {
                try? await GalleryActionService.shared.removeFavorite(
                    gid: gallery.gid, token: gallery.token)
            }
        } else {
            requestFavorite(gallery)
        }
    }

    /// 收藏。没设默认收藏夹时弹选择器——此前这里直接丢掉了
    /// `quickFavorite` 的返回值，于是没设默认的用户点侧滑/长按收藏毫无反应。
    /// 成功与失败的提示由 GalleryActionService 统一发出。
    private func requestFavorite(_ gallery: GalleryInfo) {
        Task {
            if await GalleryActionService.shared.quickFavorite(gallery: gallery) == .needsPicker {
                pendingFavorite = gallery
            }
        }
    }

    /// 点列表行里的标签 chip：把它收成一枚 token 并立刻搜。
    /// 标签在列表里一直只是装饰，看到感兴趣的还得自己回搜索框打一遍。
    /// 快速搜索。在浏览容器里同样要切到搜索页，
    /// 而不是把当前这一页原地变成搜索结果。
    private var currentQuickSearchRecord: QuickSearchRecord? {
        if drawerTag != nil { return nil } // Tag routes are not representable in saved-search snapshots yet.
        if onSearchSubmit != nil {
            return initialSavedSearch.flatMap(BrowseQuickSearchSnapshot.save)
        }
        if let standalonePreset { return BrowseQuickSearchSnapshot.save(standalonePreset) }
        guard !viewModel.searchText.isEmpty else { return nil }
        return QuickSearchRecord(keyword: viewModel.searchText)
    }

    private func applyQuickSearch(_ search: QuickSearchRecord) {
        guard let replay = BrowseQuickSearchSnapshot.replay(search) else { return }
        let preset: GalleryBrowseSearch
        switch replay {
        case .legacy(let saved), .snapshot(let saved): preset = saved
        }
        isSearchFocused = false
        if workspaceRoute != nil {
            let filters = preset.hasSavedFilters ? preset.initialFilters : viewModel.appliedFilters
            viewModel.applyQuickSearchSnapshot(GalleryBrowseSearch(query: preset.query, applying: filters))
        } else if let onSearchSubmit {
            restoreAppliedSearchField()
            (onSearchReplay ?? onSearchSubmit)(preset)
        } else {
            drawerTag = nil
            switch replay {
            case .snapshot:
                standalonePreset = preset
                advancedSearch.restoreListFilters(preset.initialFilters)
                viewModel.applyQuickSearchSnapshot(preset)
            case .legacy:
                standalonePreset = nil
                advancedSearch.restoreQuickSearch(preset)
                viewModel.applyQuickSearch(preset, storedCategory: search.category, legacyAdvanced: search.advanceSearch > 0)
            }
        }
    }

    private var tagOrigin: TagWorkspaceOrigin {
        if let tagOriginOverride { return tagOriginOverride }
        if let workspaceRoute { return workspaceRoute.origin }
        switch effectiveMode {
        case .favorites(let slot):
            return .init(scope: .cloudFavorites(slot), query: favSearchKeyword ?? "")
        case .subscription:
            return .init(scope: .watched, filters: .subscriptionSearch)
        case .popular:
            return .init(scope: .loadedPopular, candidates: viewModel.galleries)
        case .toplist(let period):
            return .init(scope: .loadedToplist, candidates: viewModel.galleries, toplistPeriod: period)
        case .tag(let tag):
            return .init(scope: .browse, query: GallerySearchQuery.exactTag(tag))
        case .search(let query):
            let filters = viewModel.appliedFilters
            return .init(scope: filters.mode == .subscription ? .watched : .browse,
                         query: query, filters: filters)
        case .home:
            return .init(scope: .browse, filters: viewModel.appliedFilters)
        }
    }

    private var inheritedTagRoute: TagWorkspaceRoute? {
        guard let workspaceRoute else { return nil }
        return .init(origin: tagOrigin, tags: workspaceRoute.tags)
    }

    private func galleryDestination(_ gallery: GalleryInfo) -> WorkspaceGalleryDestination {
        .init(gallery: gallery, origin: tagOrigin, route: inheritedTagRoute,
              extra: viewModel.searchText, filters: viewModel.appliedFilters)
    }

    private func searchTag(_ tag: String) {
        guard let workspaceNavigation else { return }
        let destination = inheritedTagRoute?.descending(into: tag, extra: viewModel.searchText,
                                                        filters: viewModel.appliedFilters)
            ?? tagOrigin.selecting(tag)
        isSearchFocused = false
        restoreAppliedSearchField()
        workspaceNavigation.open(destination)
    }

    static func exactTagQuery(for tag: String) -> String {
        GallerySearchQuery.exactTag(tag)
    }

    private func requestDownload(_ gallery: GalleryInfo) {
        guard workspaceIsActive else { return }
        downloadSetup?(DownloadSetupRequest(galleries: [gallery]))
    }

    private func openAdvancedSearch() {
        viewModel.loadSearchHistory()
        #if os(iOS)
        if onSearchSubmit != nil {
            browseAdvancedQuery = viewModel.queryDraft.submittedQuery
            isSearchFocused = false
            restoreAppliedSearchField()
            showBrowseAdvancedSearch = true
            return
        }
        #endif
        showAdvancedSearch = true
    }

    #if os(iOS)
    private var browseAdvancedSearchPage: some View {
        GalleryAdvancedSearchSheet(initialState: .init(filters: initialSavedSearch?.initialFilters
                                          ?? (searchesSubscriptions ? .subscriptionSearch : .init())),
                                   validatingQuery: browseAdvancedQuery, editsQuery: true, historyModel: viewModel,
                                   linkDestination: galleryDestination) { applied, query in
            viewModel.addSearchToHistory(query)
            onSearchSubmit?(GalleryBrowseSearch(query: query, applying: applied.appliedListFilters))
        }
    }
    #endif

    @ViewBuilder private var advancedSearchSheet: some View {
        let query = viewModel.queryDraft.submittedQuery
        if workspaceRoute != nil {
            GalleryAdvancedSearchSheet(initialState: .init(filters: viewModel.appliedFilters),
                                       validatingQuery: query) { applied, _ in
                let filters = applied.appliedListFilters
                isSearchFocused = false
                viewModel.applyQuickSearchSnapshot(GalleryBrowseSearch(query: query, applying: filters))
            }
        } else if let onSearchSubmit {
            GalleryAdvancedSearchSheet(initialState: .init(filters: initialSavedSearch?.initialFilters
                                             ?? (searchesSubscriptions ? .subscriptionSearch : .init())),
                                       validatingQuery: query) { applied, _ in
                let filters = applied.appliedListFilters
                isSearchFocused = false
                restoreAppliedSearchField()
                onSearchSubmit(GalleryBrowseSearch(query: query, applying: filters))
            }
        } else {
            GalleryAdvancedSearchSheet(initialState: advancedSearch) { applied, _ in
                advancedSearch = applied
                // Standalone settings stay draft until a search is submitted.
                // Paging must continue with the previously applied options.
            }
        }
    }

    /// Only already-applied saved options cross the browse route. Ordinary
    /// searches keep their previous behavior and advanced-form rules.
    private func browseSearch(for query: String) -> GalleryBrowseSearch {
        guard !query.isEmpty else { return .init(query: "") }
        if let filters = initialSavedSearch?.explicitFilters {
            return .init(query: query, applying: filters)
        }
        if searchesSubscriptions {
            return .init(query: query, applying: .subscriptionSearch)
        }
        return .init(query: query,
              savedCategory: initialSavedSearch?.savedCategory == nil ? nil : advancedSearch.categoryValue,
              savedMinimumRating: initialSavedSearch?.savedMinimumRating == nil ? nil : advancedSearch.minRatingValue)
    }

    private func pickSearchTag(_ tag: String) {
        if let query = viewModel.queryPickingTag(tag) {
            submitSearch(query)
        }
    }

    private func submitSearch() {
        submitSearch(viewModel.queryDraft.submittedQuery)
    }

    private func submitSearch(_ query: String, fullSite: Bool = false) {
        isSearchFocused = false
        viewModel.addSearchToHistory(query)
        if workspaceRoute != nil {
            viewModel.applyQuickSearchSnapshot(GalleryBrowseSearch(query: query, applying: viewModel.appliedFilters))
        } else if let onSearchSubmit {
            // The retained source belongs to its prior editing state. The
            // results list will fill its field from the submitted snapshot.
            restoreAppliedSearchField()
            if fullSite {
                var filters = initialSavedSearch?.initialFilters ?? .init()
                filters.mode = .normal
                filters.cacheMode = 0
                onSearchSubmit(GalleryBrowseSearch(query: query, applying: filters))
            } else {
                onSearchSubmit(browseSearch(for: query))
            }
        } else {
            drawerTag = nil
            standalonePreset = nil
            viewModel.performSearch(query: query, filters: advancedSearch.appliedListFilters)
        }
    }

    private var supportsDrawerSubscriptions: Bool {
        guard workspaceRoute == nil else { return false }
        switch mode {
        case .home, .subscription, .popular, .search, .tag: return true
        default: return false
        }
    }

    private var galleryRightDrawer: some View {
        GalleryRightDrawerPages(
            allowsSubscriptions: supportsDrawerSubscriptions,
            selectedSearch: $selectedQuickSearch,
            currentSearch: currentQuickSearchRecord,
            onTag: { tag in
                drawerTag = tag
                standalonePreset = nil
                advancedSearch = .init()
                isSearchFocused = false
                viewModel.applyDrawerTag(tag)
                showQuickSearch = false
            },
            onDismiss: { showQuickSearch = false }
        )
    }

    // MARK: - 统一工具栏 (对齐 Android FAB secondaryButtons)

    @ToolbarContentBuilder
    private var galleryToolbar: some ToolbarContent {
        // 其余按钮 (对齐 Android FAB secondaryButtons)
        ToolbarItem(placement: .automatic) {
            HStack(spacing: 4) {
                // Standalone destinations must be able to open the form
                // independently of transient keyboard focus.
                if browseSource == nil, !hidesOwnSearchBar,
                   isPushed || isEmbedded || isRegularWidth,
                   workspaceRoute?.origin.cloudSlot == nil {
                    Button {
                        openAdvancedSearch()
                    } label: {
                        Label("高级搜索", systemImage: "line.3.horizontal.decrease.circle")
                            .labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("gallery-advanced-options")
                }

                // 快速搜索 (对齐 Android QuickSearch)
                Button { showQuickSearch = true } label: {
                    Image(systemName: "bookmark")
                }

                // 跳页 (对齐 Android showGoToDialog: 统一使用跳页 Sheet，支持页码/日期/快捷跳转)
                Button {
                    viewModel.showJumpDialog = true
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .disabled(viewModel.galleries.isEmpty || workspaceRoute?.origin.isLocal == true)
            }
        }
    }

    // MARK: - 搜索建议浮层 (对齐 Android SearchBar.updateSuggestions 下拉列表)

    /// 搜索聚焦面板 —— 设计稿第 2 屏。
    ///
    /// 此前是个 300pt 高的下拉浮层，只放了历史与建议；标签选择器、高级搜索、
    /// 快速搜索被塞进搜索胶囊右侧的三个 15pt 图标里，手机上点不中，
    /// 「快速搜索」还在改版时整个丢了。整屏接管后这些都有整行的落点。
    private func withSearchFocusPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let showing = isSearchFocused && browsePageVisible && !hidesOwnSearchBar
        return ZStack(alignment: .top) {
            // Keep results and scroll position intact when the editor opens.
            content()
                .opacity(showing ? 0 : 1)
                .allowsHitTesting(!showing)
                .accessibilityHidden(showing)
                .ehSuspendTabBarDriver(showing)
            if showing { searchSuggestionsOverlay }
        }
        .navigationDestination(item: $selectedSearchLink) { link in
            GallerySearchLinkPage(link: link, destination: galleryDestination)
        }
    }

    @ViewBuilder
    private var searchSuggestionsOverlay: some View {
        if isSearchFocused {
            SearchFocusPanel(
                text: viewModel.queryDraft.text,
                query: viewModel.queryDraft.suggestionQuery,
                history: viewModel.searchHistory,
                onPickSuggestion: {
                    let draft = viewModel.queryDraft
                    viewModel.editQuery(.init(tokens: draft.tokens, text: GallerySearchQuery.insertingSuggestion($0, into: draft.text)))
                },
                onRemoveHistory: { viewModel.removeSearchHistory($0) },
                onPickHistory: { viewModel.editQuery(.init(tokens: [], text: $0)) },
                onOpenTagSelector: { showTagSelector = true },
                onOpenAdvancedSearch: {
                    if workspaceRoute?.origin.cloudSlot != nil {
                        EhToast.failure("收藏夹搜索仅支持标题和标签等关键词")
                    } else {
                        openAdvancedSearch()
                    }
                },
                onOpenQuickSearch: { showQuickSearch = true },
                isAdvancedActive: advancedSearch.isEnabled,
                onSearchFullSite: searchesSubscriptions && onSearchSubmit != nil && !viewModel.queryDraft.submittedQuery.isEmpty
                    ? { submitSearch(viewModel.queryDraft.submittedQuery, fullSite: true) }
                    : nil,
                onOpenLink: { link in
                    isSearchFocused = false
                    restoreAppliedSearchField()
                    selectedSearchLink = link
                }
            )
            .transition(.opacity)
        }
    }

    // MARK: - 跳页 Sheet (对齐 Android JumpDateSelector: 日期 / 快捷节点 双模式)

    /// 快捷跳转节点 (对齐 Android JumpDateSelector DATE_NODE_TYPE)
    private static let jumpNodes: [(label: String, value: String)] = [
        ("1 天", "1d"), ("3 天", "3d"),
        ("1 周", "1w"), ("2 周", "2w"),
        ("1 月", "1m"), ("6 月", "6m"),
        ("1 年", "1y"), ("2 年", "2y"),
    ]
    @State private var selectedJumpNode: String = "1d"

    /// 把 "2w" 这样的相对跨度换算成实际日期，显示在快捷项下面
    private static func targetDateHint(for node: String) -> String {
        guard let unit = node.last,
              let amount = Int(node.dropLast()) else { return "" }
        var component = DateComponents()
        switch unit {
        case "d": component.day = -amount
        case "w": component.day = -amount * 7
        case "m": component.month = -amount
        case "y": component.year = -amount
        default: return ""
        }
        guard let date = Calendar.current.date(byAdding: component, to: Date()) else { return "" }
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f.string(from: date)
    }

    private var jumpSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // 模式切换 (对齐 Android JumpDateSelector 的 toggle 按钮)
                    EhSegmented(
                        items: viewModel.totalPages > 0
                            ? [(0, "快捷"), (1, "按日期"), (2, "按页码")]
                            : [(0, "快捷"), (1, "按日期")],
                        selection: $jumpMode
                    )
                    .padding(.horizontal, EhSpacing.page)
                    .padding(.top, 8)

                    if jumpMode == 0 {
                        // 快捷节点 (对齐 Android JumpDateSelector RadioGroup)
                        VStack(spacing: 12) {
                            Text("选择时间范围快速跳转")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            LazyVGrid(columns: [
                                GridItem(.flexible()),
                                GridItem(.flexible()),
                            ], spacing: 10) {
                                ForEach(Self.jumpNodes, id: \.value) { node in
                                    Button {
                                        selectedJumpNode = node.value
                                    } label: {
                                        VStack(spacing: 2) {
                                            Text(node.label)
                                                .font(EhFont.body)
                                            // 「1 周」不如「跳到 08-21」直观：
                                            // 用户脑子里想的是日期，不是相对天数
                                            Text(Self.targetDateHint(for: node.value))
                                                .font(EhFont.mono(11))
                                                .foregroundStyle(EhColor.tertiaryLabel)
                                        }
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .background(
                                                selectedJumpNode == node.value
                                                    ? EhColor.accentWash
                                                    : EhColor.fill
                                            )
                                            .foregroundStyle(
                                                selectedJumpNode == node.value
                                                    ? EhColor.accent
                                                    : EhColor.label
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8)
                                                    .stroke(
                                                        selectedJumpNode == node.value
                                                            ? Color.accentColor
                                                            : Color.clear,
                                                        lineWidth: 1.5
                                                    )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    } else if jumpMode == 1 {
                        // 日期选择器 (对齐 Android JumpDateSelector DATE_PICKER_TYPE)
                        Text("选择日期跳转到对应时间的画廊")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        DatePicker(
                            "跳转日期",
                            selection: $viewModel.jumpDate,
                            in: ...Date(),
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .padding(.horizontal)
                    } else if jumpMode == 2 {
                        // 页码跳转
                        VStack(spacing: 12) {
                            Text("输入页码跳转 (1-\(viewModel.totalPages))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            TextField("页码", text: $viewModel.goToPageInput)
                                #if os(iOS)
                                .keyboardType(.numberPad)
                                #endif
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 200)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        }
                    }

                    // 前/后页快捷按钮 (仅收藏模式)
                    if viewModel.isFavoritesMode {
                        HStack(spacing: 16) {
                            if let prevHref = viewModel.prevHref {
                                Button {
                                    viewModel.showJumpDialog = false
                                    viewModel.goToFavoritesHref(prevHref, mode: effectiveMode)
                                } label: {
                                    Label("上一页", systemImage: "chevron.left")
                                }
                                .buttonStyle(.bordered)
                            }
                            if let nextHref = viewModel.nextHref {
                                Button {
                                    viewModel.showJumpDialog = false
                                    viewModel.goToFavoritesHref(nextHref, mode: effectiveMode)
                                } label: {
                                    Label("下一页", systemImage: "chevron.right")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
                .padding(.bottom, 16)
            }
            .navigationTitle("跳页")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { viewModel.showJumpDialog = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("跳转") {
                        viewModel.showJumpDialog = false
                        if jumpMode == 0 {
                            viewModel.goToJump("jump=\(selectedJumpNode)", mode: effectiveMode)
                        } else if jumpMode == 1 {
                            viewModel.goToDate(viewModel.jumpDate, mode: effectiveMode)
                        } else if jumpMode == 2 {
                            if let page = Int(viewModel.goToPageInput), page >= 1,
                               page <= viewModel.totalPages {
                                viewModel.goToPage(page - 1, mode: effectiveMode)
                            }
                            viewModel.goToPageInput = ""
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// 当前错误是不是 IP 封禁 (issue #1: 以前这种情况只显示一片空白)
    private var isIPBanned: Bool {
        viewModel.errorMessage?.contains("临时封禁") == true
    }

    private var allLoadedGalleriesHidden: Bool {
        viewModel.galleries.isEmpty && viewModel.filteredOutCount > 0
    }

    private var filteredGalleryFooter: some View {
        VStack(spacing: 8) {
            Text("当前画廊已被本地规则过滤")
                .foregroundStyle(.secondary)
            if viewModel.hasMore {
                Button("加载下一页") {
                    Task { await viewModel.loadMore(mode: effectiveMode) }
                }
                .accessibilityIdentifier("gallery-filter-next-page")
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
    }

    /// 空结果态。按当前模式给出对应的下一步，而不是一句笼统的「暂无内容」。
    @ViewBuilder
    private var emptyStateView: some View {
        switch mode {
        case .favorites:
            EhStateView(kind: .empty(
                symbol: "heart",
                title: "这个收藏夹是空的",
                message: "可从画廊详情添加收藏。云端收藏需要登录。"
            ))
        case .subscription:
            EhStateView(kind: .empty(
                symbol: "bell",
                title: "订阅里还没有内容",
                message: "在「我的 → 订阅标签」添加标签。此处显示匹配的画廊。"
            ))
        case .search, .tag:
            EhStateView(
                kind: .empty(
                    symbol: "magnifyingglass",
                    title: "没有符合条件的画廊",
                    message: "更改关键词，或减少筛选条件。"
                ),
                primaryAction: advancedSearch.isEnabled
                    ? ("清除筛选条件", {
                        if let applied = initialSavedSearch, applied.explicitFilters != nil, let onSearchSubmit {
                            onSearchSubmit(applied.clearingAppliedFilters)
                        } else {
                            standalonePreset = nil
                            advancedSearch = AdvancedSearchState()
                            viewModel.performSearch(query: viewModel.searchText, filters: advancedSearch.appliedListFilters)
                        }
                    })
                    : nil
            )
        default:
            EhStateView(
                kind: .empty(
                    symbol: "tray",
                    title: "这里暂时没有内容",
                    message: "下拉可以重新加载"
                ),
                // effectiveMode 而不是 mode：有搜索词时用 mode 会悄悄把搜索丢掉，
                // 按钮写着「重新加载」，实际做的是「退回首页列表」。
                // 隔壁 errorView 的「重试」一直是对的，这里漏了。
                primaryAction: ("重新加载", { viewModel.refresh(mode: effectiveMode) })
            )
        }
    }

    private var errorView: some View {
        VStack(spacing: 16) {
            Image(systemName: isIPBanned ? "hand.raised.slash" : "wifi.exclamationmark")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(isIPBanned ? EhColor.warning : EhColor.danger)
            Text(viewModel.errorMessage ?? "加载失败")
                .font(EhFont.caption)
                .foregroundStyle(EhColor.secondaryLabel)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            // IP 封禁 —— 换节点是唯一有效动作，单独给一组提示
            if isIPBanned {
                VStack(alignment: .leading, spacing: 6) {
                    Label("这是 E-Hentai 的限制，与 App 无关", systemImage: "info.circle")
                    Label("换一个 VPN 节点通常立即恢复", systemImage: "arrow.triangle.2.circlepath")
                    Label("共用网络出口可能触发限制。", systemImage: "person.2")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            }

            // 网络提示
            if let msg = viewModel.errorMessage, !isIPBanned,
               msg.contains("超时") || msg.contains("timed out") || msg.contains("连接") || msg.contains("域名") || msg.contains("DNS") {
                VStack(alignment: .leading, spacing: 6) {
                    Label("请确认 VPN / 代理已开启", systemImage: "lock.shield")
                    Label("可在设置中尝试开启域名前置", systemImage: "server.rack")
                    Label("检查 DNS 是否被污染", systemImage: "globe")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            }

            Button("重试") {
                viewModel.loadGalleries(mode: effectiveMode)
            }
            .buttonStyle(.bordered)
        }
    }
}

// MARK: - 星级评分视图 (对齐 Android SimpleRatingView)

struct SimpleRatingView: View {
    let rating: Float

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<5, id: \.self) { index in
                starImage(for: index)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
        }
    }

    private func starImage(for index: Int) -> Image {
        let threshold = Float(index) + 1
        if rating >= threshold {
            return Image(systemName: "star.fill")
        } else if rating >= threshold - 0.5 {
            return Image(systemName: "star.leadinghalf.filled")
        } else {
            return Image(systemName: "star")
        }
    }
}

// MARK: - Gallery Row (对齐 Android item_gallery_list.xml 布局)
// Perf P0-3: showJpnTitle 从外部传入，禁止在 body 中读 AppSettings.shared

struct GalleryRow: View {
    let gallery: GalleryInfo
    let showJpnTitle: Bool
    var showsContextMenu = true
    var presentation: EhSettings.ListMode = .list
    /// 由父视图处理：收藏可能需要弹收藏夹选择器，下载需要移动网络确认，
    /// 这些都不是一行自己能决定的。
    var onRequestRead: ((GalleryInfo) -> Void)? = nil
    var onRequestDownload: (GalleryInfo) -> Void = { _ in }
    var onRequestFavorite: (GalleryInfo) -> Void = { _ in }
    /// 点标签直接按这个标签搜
    var onTagTap: ((String) -> Void)? = nil
    /// 当前搜索用到的标签，命中的 chip 会排前并高亮
    var highlightedTags: Set<String> = []
    var waterfallCoverSize: CGSize? = nil

    @ViewBuilder
    var body: some View {
        if showsContextMenu {
            rowContent.contextMenu { contextActions }
        } else {
            rowContent
        }
    }

    @ViewBuilder
    private var rowContent: some View {
        if let waterfallCoverSize {
            GalleryWaterfallCover(gallery: gallery, size: waterfallCoverSize)
                .contentShape(Rectangle())
        } else if presentation == .grid {
            gridCard
        } else {
            EhGalleryRow(gallery: gallery, onTagTap: onTagTap,
                         highlightedTags: highlightedTags, isCompact: presentation == .compact)
                .contentShape(Rectangle())
        }
    }

    private var gridCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                EhCoverThumbnail(url: gallery.thumb, size: geometry.size,
                                 category: gallery.category, language: gallery.simpleLanguage,
                                 contentMode: .fit)
            }
            .frame(height: 150)
            Text(gallery.suitableTitle(preferJpn: showJpnTitle))
                .font(EhFont.caption)
                .foregroundStyle(EhColor.label)
                .lineLimit(2, reservesSpace: true)
            HStack(spacing: 6) {
                if AppSettings.shared.showGalleryRating {
                    EhStarRating(rating: Double(gallery.rating), starSize: 9)
                        .accessibilityLabel("评分 \(gallery.rating)")
                }
                Spacer(minLength: 0)
                if AppSettings.shared.showGalleryPages && gallery.pages > 0 {
                    Text("\(gallery.pages)P")
                }
                if GalleryStatusCache.shared.isDownloaded(gid: gallery.gid) {
                    Image(systemName: "arrow.down.circle.fill").accessibilityLabel("已下载")
                }
                if GalleryStatusCache.shared.isFavorited(gallery) {
                    Image(systemName: "heart.fill").accessibilityLabel("已收藏")
                }
            }
            .font(EhFont.tiny)
            .foregroundStyle(EhColor.secondaryLabel)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EhColor.fill, in: RoundedRectangle(cornerRadius: EhRadius.thumbnail))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var contextActions: some View {
        if let onRequestRead {
            Button {
                onRequestRead(gallery)
            } label: {
                Label("直接阅读", systemImage: "book")
            }
            .accessibilityIdentifier("gallery-row-read-directly")
        }

        if presentation == .grid, let onTagTap,
           let tags = gallery.simpleTags, !tags.isEmpty {
            Menu {
                ForEach(Array(tags.enumerated()), id: \.offset) { entry in
                    Button(EhGalleryRow.tagLabel(entry.element)) { onTagTap(entry.element) }
                }
            } label: {
                Label("标签", systemImage: "tag")
            }
        }

        // 下载
        Button {
            onRequestDownload(gallery)
        } label: {
            Label("下载", systemImage: "arrow.down.circle")
        }
        .accessibilityIdentifier("gallery-row-download")

        // 收藏 / 取消收藏
        Button {
            onRequestFavorite(gallery)
        } label: {
            let favorited = GalleryStatusCache.shared.isFavorited(gallery)
            Label(favorited ? "取消收藏" : "收藏",
                  systemImage: favorited ? "heart.slash" : "heart")
        }
        .accessibilityIdentifier("gallery-row-favorite")

        Divider()

        // 复制链接
        Button {
            GalleryActionService.shared.copyLink(gid: gallery.gid, token: gallery.token)
        } label: {
            Label("复制链接", systemImage: "doc.on.doc")
        }

        // 分享 (仅 iOS)
        #if os(iOS)
        ShareLink(item: URL(string: GalleryActionService.shared.galleryURL(gid: gallery.gid, token: gallery.token))!) {
            Label("分享", systemImage: "square.and.arrow.up")
        }
        #endif
    }
}

private extension AdvancedSearchState {
    init(filters: GalleryListRequest.Filters) {
        self.init()
        restoreListFilters(filters)
    }

    mutating func restoreQuickSearch(_ preset: GalleryBrowseSearch) {
        let filters = preset.initialFilters
        selectedCategories = preset.savedCategory ?? EhCategory.all.rawValue
        restore(advanceSearch: filters.advanceSearch, minRating: filters.minRating,
                pageFrom: filters.pageFrom, pageTo: filters.pageTo)
    }

    mutating func restoreListFilters(_ filters: GalleryListRequest.Filters) {
        searchMode = SearchMode(rawValue: filters.cacheMode) ?? .normal
        selectedCategories = filters.category == 0 ? EhCategory.all.rawValue : filters.category
        restore(advanceSearch: filters.advanceSearch, minRating: filters.minRating,
                pageFrom: filters.pageFrom, pageTo: filters.pageTo)
    }

    /// Convert the form draft at the view boundary; the session receives only
    /// the applied value and never needs to read SwiftUI form state.
    var appliedListFilters: GalleryListRequest.Filters {
        .init(
            mode: ListUrlBuilder.Mode(rawValue: searchMode.listMode) ?? .normal,
            cacheMode: searchMode.rawValue,
            category: categoryValue,
            advanceSearch: advanceSearchValue,
            minRating: minRatingValue,
            pageFrom: pageFromValue,
            pageTo: pageToValue
        )
    }
}

/// Each presentation owns a value snapshot. Cancel and interactive dismissal
/// drop it without mutating the search form or the active request.
private struct GalleryAdvancedSearchSheet: View {
    @State private var draft: AdvancedSearchState
    @State private var draftQuery: String
    private let validatesQuery: Bool
    private let editsQuery: Bool
    private let historyModel: GalleryListViewModel?
    private let linkDestination: ((GalleryInfo) -> WorkspaceGalleryDestination)?
    let onApply: (AdvancedSearchState, String) -> Void

    init(initialState: AdvancedSearchState, validatingQuery: String? = nil, editsQuery: Bool = false,
         historyModel: GalleryListViewModel? = nil,
         linkDestination: ((GalleryInfo) -> WorkspaceGalleryDestination)? = nil, onApply: @escaping (AdvancedSearchState, String) -> Void) {
        _draft = State(initialValue: initialState)
        _draftQuery = State(initialValue: validatingQuery ?? "")
        validatesQuery = validatingQuery != nil
        self.editsQuery = editsQuery
        self.historyModel = historyModel
        self.linkDestination = linkDestination
        self.onApply = onApply
    }

    var body: some View {
        let needsKeyword = draft.searchMode == .uploader || draft.searchMode == .tag
        let sanitizedQuery = ListUrlBuilder.sanitizeKeyword(draftQuery)
        AdvancedSearchView(state: $draft, allowsApply: !needsKeyword || !validatesQuery || !sanitizedQuery.isEmpty,
                           query: editsQuery ? $draftQuery : nil, queryHistory: historyModel?.searchHistory ?? [],
                           onRemoveHistory: historyModel?.removeSearchHistory, linkDestination: linkDestination) { applied in
            onApply(applied, sanitizedQuery)
        }
    }
}

#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
private enum StandaloneListFixture: Hashable {
    case route

    static let enabled = ProcessInfo.processInfo.environment["EH_FIXTURE_STANDALONE_LIST"] == "1"
}
#endif

// MARK: - ViewModel

@MainActor
@Observable
class GalleryListViewModel {
    // Paging and membership changes only touch raw results for this query.
    // A change to local rules changes visibility, not the query/cursor.
    private var loadedGalleries: [GalleryInfo] = [] {
        didSet { cachedVisibility = nil }
    }

    var hasLoadedGalleries: Bool { !loadedGalleries.isEmpty }
    var galleries: [GalleryInfo] { visibility.galleries }
    var filteredOutCount: Int { visibility.hidden }

    private struct Visibility {
        let revision: UInt64
        let galleries: [GalleryInfo]
        let hidden: Int
    }

    @ObservationIgnored private var cachedVisibility: Visibility?
    @ObservationIgnored private let filterStore: GalleryFilterStore?
    @ObservationIgnored private let filterGalleries: (@MainActor (inout [GalleryInfo]) -> Int)?

    private var visibility: Visibility {
        let snapshot = filterStore?.snapshot
        var galleries = loadedGalleries
        let revision = snapshot?.revision ?? 0
        if let cachedVisibility, cachedVisibility.revision == revision { return cachedVisibility }
        let hidden = filterGalleries?(&galleries) ?? GalleryFilterEngine.apply(snapshot?.rules ?? [], to: &galleries)
        let result = Visibility(revision: revision, galleries: galleries, hidden: hidden)
        cachedVisibility = result
        return result
    }

    private func uniqueGalleries(_ galleries: [GalleryInfo], excluding: [GalleryInfo] = []) -> [GalleryInfo] {
        var seen = Set(excluding.map(\.gid))
        return galleries.filter { seen.insert($0.gid).inserted }
    }

    func replaceLoadedGalleries(_ galleries: [GalleryInfo]) {
        loadedGalleries = uniqueGalleries(galleries)
    }

    @discardableResult
    func appendLoadedGalleries(_ galleries: [GalleryInfo]) -> Int {
        let unique = uniqueGalleries(galleries, excluding: loadedGalleries)
        if !unique.isEmpty { loadedGalleries.append(contentsOf: unique) }
        return unique.count
    }

    func applyCloudFavoriteChange(gid: Int64, slot: Int, mode: GalleryListRequest.Source) {
        guard let index = loadedGalleries.firstIndex(where: { $0.gid == gid }) else { return }
        if case let .favorites(category) = mode, slot < 0 || (category >= 0 && category != slot) {
            loadedGalleries.remove(at: index)
        } else {
            loadedGalleries[index].favoriteSlot = slot
        }
    }

    @ObservationIgnored private var listEpoch: UInt64 = 0
    @ObservationIgnored private let listRequest: ((String) async throws -> GalleryListResult)?
    @ObservationIgnored private let workspaceRoute: TagWorkspaceRoute?
    private var querySession: GalleryQuerySession
    private var currentFilters: GalleryListRequest.Filters { querySession.filters }
    var appliedFilters: GalleryListRequest.Filters { querySession.filters }
    var searchText: String { querySession.query }
    var submittedTagRouteQuery: String? { querySession.submittedQuery }
    var queryDraft: GallerySearchQuery.Field { querySession.draft }

    func seedQuery(from mode: GalleryListRequest.Source) {
        guard workspaceRoute == nil else { return }
        switch mode {
        case .search(let query), .tag(let query):
            querySession.seed(query)
        default: break
        }
    }

    func editQuery(_ field: GallerySearchQuery.Field) { querySession.edit(field) }
    func cancelQueryDraft() { querySession.cancelDraft() }
    func queryPickingTag(_ tag: String) -> String? { querySession.queryPickingTag(tag) }

    private static let searchQualifiers: Set<String> = {
        #if os(iOS)
        Set(EhTagDatabase.namespaceToPrefix.keys)
            .union(EhTagDatabase.prefixToNamespace.keys.compactMap { $0.hasSuffix(":") ? String($0.dropLast()) : nil })
        #else
        []
        #endif
    }()

    init(filterGalleries: (@MainActor (inout [GalleryInfo]) -> Int)? = nil,
         filterStore: GalleryFilterStore? = nil,
         listRequest: ((String) async throws -> GalleryListResult)? = nil,
         initialFilters: GalleryListRequest.Filters = .init(),
         workspaceRoute: TagWorkspaceRoute? = nil, initialSearchText: String = "") {
        self.workspaceRoute = workspaceRoute
        self.querySession = .init(query: initialSearchText, filters: initialFilters, knownQualifiers: Self.searchQualifiers)
        self.filterGalleries = filterGalleries
        self.filterStore = filterGalleries == nil ? (filterStore ?? .shared) : nil
        self.listRequest = listRequest
    }

    private func requestGalleryList(_ url: String) async throws -> GalleryListResult {
        var url = url
        if let workspaceRoute {
            if workspaceRoute.origin.isLocal {
                return workspaceRoute.localList(extra: searchText, filters: currentFilters)
            }
            url = workspaceRoute.preservingScope(of: url, extra: searchText, filters: currentFilters,
                                                 site: AppSettings.shared.gallerySite)
        }
        let context = GalleryActionService.shared.cloudFavoriteContext
        let result = try await fetchListResponse(url)
        guard context == GalleryActionService.shared.cloudFavoriteContext else { throw CancellationError() }
        return result
    }

    private func fetchListResponse(_ url: String) async throws -> GalleryListResult {
        if let listRequest { return try await listRequest(url) }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            if let result = try await EhOfflineUIFixture.shortWatchedResponse(url) { return result }
            return try EhOfflineUIFixture.listResponse(url)
        }
        #endif
        return try await EhAPI.shared.getGalleryList(url: url)
    }

    var isLoading = false
    var errorMessage: String?
    var hasMore = false
    var totalPages = 0 // 总页数 (对齐 Android mHelper.mPages)
    var showGoToDialog = false // 跳页对话框 (页码模式，仅 TopList 使用)
    var goToPageInput: String = "" // 跳页输入
    var showJumpDialog = false // 跳页对话框 (日期模式，对齐 Android GoToDialog)
    var jumpDate = Date() // 跳页日期

    /// 收藏夹分页导航链接 (searchnav 模式: prev/next)
    var prevHref: String?
    var nextHref: String?
    /// 是否为收藏模式 (使用 seek 跳页而非整数页码)
    var isFavoritesMode: Bool {
        if case .favorites = currentMode { return true }
        return false
    }

    /// 收藏夹搜索关键字 (由 FavoritesView 传入)
    var favSearchKeyword: String?

    // MARK: - 搜索历史 (对齐 Android SearchBar 搜索历史)
    var searchHistory: [String] = []

    func loadSearchHistory() {
        searchHistory = GallerySearchHistory.load()
    }

    func addSearchToHistory(_ query: String) {
        searchHistory = GallerySearchHistory.record(query)
    }

    func removeSearchHistory(_ query: String) {
        searchHistory = GallerySearchHistory.remove(query)
    }

    // MARK: - 搜索建议 (对齐 Android SearchBar.updateSuggestions)
    struct TagSuggestionItem: Identifiable {
        let chinese: String
        let english: String
        var id: String { english }
    }
    private var currentPage = 0
    private var currentCacheKey: String?
    private var currentMode: GalleryListRequest.Source?

    /// 云收藏夹拉取成功时记下时刻，供收藏页显示「云端同步 · N 分钟前」。
    ///
    /// 只记 slot >= 0 的云收藏夹：本地收藏与「全部」不经网络同步，
    /// 给它们盖一个同步时间是误导。
    func recordFavoriteSyncIfNeeded(mode: GalleryListRequest.Source) {
        guard case .favorites(let slot) = mode, slot >= 0 else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "fav_last_sync")
    }

    func loadGalleries(mode: GalleryListRequest.Source) {
        guard !isLoading else {
            print("[EhVM] loadGalleries: SKIPPED (already loading)")
            return
        }
        print("[EhVM] loadGalleries: START mode=\(mode)")

        listEpoch &+= 1
        let requestEpoch = listEpoch
        currentMode = mode

        // ★ 换模式/换筛选条件时必须丢弃上一次的分页游标，
        //   否则"加载更多"会用别的列表的 nextHref 继续翻页 (issue #8 问题一)
        prevHref = nil
        nextHref = nil
        currentPage = 0

        // 先查缓存 (空结果不视为有效缓存 — 可能是之前网络失败)
        let descriptor = listRequestDescriptor(for: mode)
        let cacheKey = descriptor.cacheKey(page: 0)
        if workspaceRoute?.origin.isLocal != true, workspaceRoute?.origin.scope != .allFavorites,
           let cached = GalleryCache.shared.getListResult(forKey: cacheKey),
           !cached.galleries.isEmpty {
            print("[EhVM] loadGalleries: CACHE HIT \(cached.galleries.count) galleries")
            replaceLoadedGalleries(cached.galleries)
            hasMore = cached.hasMore
            totalPages = cached.totalPages ?? 0
            // 游标随缓存一起恢复，保证继续翻页接的是这一页的下一页
            prevHref = cached.prevHref
            nextHref = cached.nextHref
            currentCacheKey = cacheKey
            return
        }

        isLoading = true
        errorMessage = nil
        currentCacheKey = workspaceRoute?.origin.isLocal == true ? nil : cacheKey

        Task {
            // 超时保护: 如果网络请求超过 20 秒仍未完成，显示错误让用户可以重试
            let fetchTask = Task {
                await fetchPage(descriptor, page: 0, replacementEpoch: requestEpoch)
            }
            let timeoutTask = Task {
                do { try await Task.sleep(for: .seconds(20)) }
                catch { return }
                // 仅在仍处于加载状态且画廊为空时触发超时
                if requestEpoch == self.listEpoch && self.isLoading && !self.hasLoadedGalleries {
                    fetchTask.cancel()
                    self.isLoading = false
                    self.errorMessage = "网络请求超时。检查网络或 VPN 设置后重试。"
                    print("[EhVM] loadGalleries: TIMEOUT after 20s")
                }
            }
            await fetchTask.value
            timeoutTask.cancel()
        }
    }

    /// Keep workspaces, queries and local rows; only clear account-owned data.
    @discardableResult
    func retireAccountRows(mode: GalleryListRequest.Source) -> Bool {
        guard workspaceRoute?.origin.isLocal != true else { return false }
        if case .favorites = mode {
            listEpoch &+= 1
            isLoading = false
            errorMessage = nil
            hasMore = false
            nextHref = nil
            prevHref = nil
            if let route = workspaceRoute, route.origin.scope == .allFavorites {
                replaceLoadedGalleries(route.localList(extra: searchText, filters: currentFilters).galleries)
            } else {
                replaceLoadedGalleries([])
            }
            return true
        }
        for index in loadedGalleries.indices where loadedGalleries[index].favoriteSlot >= 0 {
            loadedGalleries[index].favoriteSlot = -1
        }
        return false
    }

    func reloadFavoriteSearch(mode: GalleryListRequest.Source) {
        isLoading = false
        loadGalleries(mode: mode)
    }

    func refresh(mode: GalleryListRequest.Source) {
        // 刷新时清除当前 mode 的缓存
        if let key = currentCacheKey {
            GalleryCache.shared.removeListResult(forKey: key)
        }
        // 不清除 galleries — loadGalleries/fetchPage 成功后会替换
        // 避免列表被清空后触发 ProgressView，导致 .refreshable 任务被 SwiftUI 取消
        isLoading = false  // 重置状态，确保 loadGalleries 不会被 guard 拦截
        loadGalleries(mode: mode)
    }

    /// 异步刷新 — 用于 .refreshable ，等待网络请求完成后才结束下拉动画
    func refreshAsync(mode: GalleryListRequest.Source) async {
        if let key = currentCacheKey {
            GalleryCache.shared.removeListResult(forKey: key)
        }
        // Retain visible rows during refresh, but do not start another page.
        isLoading = true
        currentMode = mode
        errorMessage = nil
        currentPage = 0
        prevHref = nil
        nextHref = nil
        let descriptor = listRequestDescriptor(for: mode)
        let cacheKey = descriptor.cacheKey(page: 0)
        currentCacheKey = cacheKey
        await fetchPage(descriptor, page: 0)
    }

    func performSearch(query: String, filters: GalleryListRequest.Filters) {
        let query = ListUrlBuilder.sanitizeKeyword(query)
        if !query.isEmpty { addSearchToHistory(query) }
        let source: GalleryListRequest.Source = query.isEmpty ? .home : .search(keyword: query)
        replaceList(source: source, query: query, filters: filters)
    }

    @discardableResult
    func applyQuickSearchSnapshot(_ preset: GalleryBrowseSearch) -> Task<Void, Never> {
        let source = workspaceRoute?.request(extra: preset.query, filters: preset.initialFilters).source
            ?? GalleryListRequest.Source.search(keyword: preset.query)
        return replaceList(source: source, query: preset.query, filters: preset.initialFilters)
    }

    func applyDrawerTag(_ tag: String) {
        replaceList(source: .tag(keyword: tag), query: tag, filters: .init())
    }

    func restoreDrawerOrigin(_ origin: GalleryListRequest.Source) {
        let query: String
        switch origin {
        case .search(let keyword), .tag(let keyword): query = keyword
        default: query = ""
        }
        replaceList(source: origin, query: query, filters: .init())
    }

    @discardableResult
    private func replaceList(source: GalleryListRequest.Source, query: String,
                             filters: GalleryListRequest.Filters) -> Task<Void, Never> {
        listEpoch &+= 1
        let epoch = listEpoch
        querySession.commit(query, filters: filters)
        currentMode = source
        replaceLoadedGalleries([])
        isLoading = true
        hasMore = false
        totalPages = 0
        errorMessage = nil
        currentPage = 0
        prevHref = nil
        nextHref = nil
        let descriptor = listRequestDescriptor(for: source)
        currentCacheKey = workspaceRoute?.origin.isLocal == true ? nil : descriptor.cacheKey(page: 0)
        return Task { await fetchPage(descriptor, page: 0, replacementEpoch: epoch) }
    }

    @discardableResult
    func applyQuickSearch(
        _ preset: GalleryBrowseSearch, storedCategory: Int, legacyAdvanced: Bool
    ) -> Task<Void, Never> {
        listEpoch &+= 1
        let requestEpoch = listEpoch
        querySession.commit(preset.query, filters: preset.initialFilters)
        replaceLoadedGalleries([])
        isLoading = true
        errorMessage = nil
        currentPage = 0
        prevHref = nil
        nextHref = nil

        return Task {
            await fetchQuickSearch(preset, storedCategory: storedCategory, legacyAdvanced: legacyAdvanced,
                                   requestEpoch: requestEpoch)
        }
    }

    private func fetchQuickSearch(
        _ preset: GalleryBrowseSearch, storedCategory: Int, legacyAdvanced: Bool, requestEpoch: UInt64
    ) async {
        guard requestEpoch == listEpoch else { return }
        do {
            let url = preset.standaloneURL(site: AppSettings.shared.gallerySite,
                                           storedCategory: storedCategory, legacyAdvanced: legacyAdvanced)
            let result = try await requestGalleryList(url)
            guard requestEpoch == listEpoch else { return }

            self.replaceLoadedGalleries(result.galleries)
            // ★ 记录分页游标: 快速搜索的 URL 是这里现拼的，
            //   不记下来 loadMore 会退回 page=N 分页并按 mode 重新拼 URL → 加载到别的列表
            self.prevHref = result.prevHref
            self.nextHref = result.nextHref
            self.totalPages = result.pages
            // ★ 防止分页回绕: nextPage 必须 > 0 才有下一页 (E-Hentai 末页 ptt ">" 链接回 page=0)
            if result.pages < 0 {
                self.hasMore = result.nextHref != nil
            } else {
                self.hasMore = (result.nextPage ?? 0) > 0
                if !self.hasMore { self.nextHref = nil }
            }
            self.isLoading = false
        } catch {
            guard requestEpoch == listEpoch else { return }
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                self.isLoading = false
                return
            }
            self.errorMessage = EhError.localizedMessage(for: error)
            self.isLoading = false
        }
    }

    func loadMore(mode: GalleryListRequest.Source) async {
        guard !isLoading, hasMore else { return }
        let requestEpoch = listEpoch

        // ★ 始终优先使用 nextHref 翻页
        // ptt 和 searchnav 模式都会提供完整 href (包含 next=TIMESTAMP 等跳页上下文)
        // 这确保日期跳转后能按日期顺序加载，不会因丢失上下文而循环
        let navigationHref: String?
        if case .toplist = mode {
            navigationHref = nextHref.flatMap(EhURL.topListNavigationUrl)
        } else {
            navigationHref = nextHref
        }
        if let nextHref = navigationHref {
            isLoading = true
            do {
                let result = try await requestGalleryList(nextHref)
                guard requestEpoch == listEpoch else { return }

                // ★ 去重保护: 如果新加载的画廊全部已在列表中，说明分页回绕了
                let newCount = self.appendLoadedGalleries(result.galleries)
                if !result.galleries.isEmpty && newCount == 0 {
                    // 全重复 → 到达尽头，停止加载
                    self.hasMore = false
                    self.isLoading = false
                    return
                }

                self.prevHref = result.prevHref
                self.nextHref = result.nextHref
                self.totalPages = result.pages
                if result.pages < 0 {
                    // searchnav 模式: 有 #unext 才继续
                    self.hasMore = result.nextHref != nil
                } else {
                    // ptt 模式: 末页的 ">" 会回绕到 page=0，nextHref 同样要丢弃
                    self.hasMore = (result.nextPage ?? 0) > 0
                    if !self.hasMore { self.nextHref = nil }
                }
                self.isLoading = false
            } catch {
                guard requestEpoch == listEpoch else { return }
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    self.isLoading = false
                    return
                }
                self.errorMessage = EhError.localizedMessage(for: error)
                self.isLoading = false
            }
            return
        }

        // Page-based 翻页 fallback (仅在无 href 时使用)
        isLoading = true
        currentPage += 1
        await fetchPage(listRequestDescriptor(for: mode), page: currentPage)
    }
    
    /// 跳转到指定页 (对齐 Android ContentHelper.goTo(page), 仅 TopList 使用)
    func goToPage(_ page: Int, mode: GalleryListRequest.Source) {
        guard page >= 0 && page < totalPages else { return }
        
        replaceLoadedGalleries([])
        isLoading = true
        errorMessage = nil
        currentPage = page
        currentMode = mode
        
        Task {
            await fetchPage(listRequestDescriptor(for: mode), page: page)
        }
    }

    /// 通用日期跳转 (对齐 Android GoToDialog: 所有模式统一使用日期选择器)
    func goToDate(_ date: Date, mode: GalleryListRequest.Source) {
        if case .favorites = mode {
            // 收藏模式: ?seek=YYYY-MM-DD
            goToFavoritesDate(date, mode: mode)
        } else {
            // 普通模式: ?next=UNIX_TIMESTAMP (对齐 Android: 日期转时间戳跳转)
            goToNormalDate(date, mode: mode)
        }
    }

    /// 普通画廊按日期跳转 (对齐 Android GoToDialog 普通模式: ?next=TIMESTAMP)
    private func goToNormalDate(_ date: Date, mode: GalleryListRequest.Source) {
        replaceLoadedGalleries([])
        isLoading = true
        errorMessage = nil
        currentPage = 0
        prevHref = nil
        nextHref = nil
        currentMode = mode
        
        Task {
            await fetchNormalSeek(date: date, mode: mode)
        }
    }

    /// 收藏跳转到指定日期 (对齐 Android FavoritesScene: ?seek=YYYY-MM-DD)
    func goToFavoritesDate(_ date: Date, mode: GalleryListRequest.Source) {
        guard case .favorites(let slot) = mode else { return }
        
        replaceLoadedGalleries([])
        isLoading = true
        errorMessage = nil
        currentPage = 0
        prevHref = nil
        nextHref = nil
        currentMode = mode
        
        Task {
            await fetchFavoritesSeek(slot: slot, date: date)
        }
    }

    /// 收藏通过 URL 导航 (prev/next 链接)
    func goToFavoritesHref(_ href: String, mode: GalleryListRequest.Source) {
        replaceLoadedGalleries([])
        isLoading = true
        errorMessage = nil
        currentMode = mode
        
        Task {
            do {
                let result = try await requestGalleryList(href)
                self.replaceLoadedGalleries(result.galleries)
                recordFavoriteSyncIfNeeded(mode: mode)
                self.hasMore = result.nextHref != nil
                self.prevHref = result.prevHref
                self.nextHref = result.nextHref
                self.totalPages = result.pages
                self.isLoading = false
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    self.isLoading = false
                    return
                }
                self.errorMessage = EhError.localizedMessage(for: error)
                self.isLoading = false
            }
        }
    }

    /// 快捷跳转 (对齐 Android jumpHrefBuild + onTimeSelected)
    /// appendParam 为 "jump=1d" / "seek=2024-01-15" 之类的 URL 追加参数
    func goToJump(_ appendParam: String, mode: GalleryListRequest.Source) {
        replaceLoadedGalleries([])
        isLoading = true
        errorMessage = nil
        currentMode = mode

        Task {
            let jumpUrl = buildJumpUrl(appendParam, mode: mode)
            do {
                let result = try await requestGalleryList(jumpUrl)
                self.replaceLoadedGalleries(result.galleries)
                recordFavoriteSyncIfNeeded(mode: mode)
                // ★ 防止回绕: nextHref 优先, 否则 nextPage 须 > 0
                if result.nextHref != nil {
                    self.hasMore = true
                } else {
                    self.hasMore = (result.nextPage ?? 0) > 0
                }
                self.prevHref = result.prevHref
                self.nextHref = result.nextHref
                self.totalPages = result.pages
                self.isLoading = false
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    self.isLoading = false
                    return
                }
                self.errorMessage = EhError.localizedMessage(for: error)
                self.isLoading = false
            }
        }
    }

    /// 构建跳转 URL (对齐 Android ListUrlBuilder.jumpHrefBuild)
    /// 如果有 nextHref，修改它；否则从当前模式构建基础 URL
    private func buildJumpUrl(_ appendParam: String, mode: GalleryListRequest.Source) -> String {
        var baseUrl: String

        if case .toplist(let period) = mode {
            baseUrl = nextHref.flatMap(EhURL.topListNavigationUrl) ?? EhURL.topListUrl(period: period)
        } else if let href = nextHref, !href.isEmpty {
            baseUrl = href
        } else {
            baseUrl = listRequestDescriptor(for: mode).jumpBaseURL(site: AppSettings.shared.gallerySite)
        }

        // 移除已有的 seek/jump 参数 (对齐 Android jumpHrefBuild 正则替换逻辑)
        baseUrl = baseUrl.replacingOccurrences(
            of: "seek=\\d+-\\d+-\\d+",
            with: "",
            options: .regularExpression
        )
        baseUrl = baseUrl.replacingOccurrences(
            of: "jump=\\d[ymwd]",
            with: "",
            options: .regularExpression
        )
        // 清除残留分隔符
        baseUrl = baseUrl.replacingOccurrences(of: "&&", with: "&")
        baseUrl = baseUrl.replacingOccurrences(of: "?&", with: "?")
        while baseUrl.hasSuffix("?") || baseUrl.hasSuffix("&") {
            baseUrl.removeLast()
        }

        // 追加新参数
        let separator = baseUrl.contains("?") ? "&" : "?"
        return "\(baseUrl)\(separator)\(appendParam)"
    }

    /// 普通画廊按日期跳转 (对齐 Android: ?next=UNIX_TIMESTAMP)
    private func fetchNormalSeek(date: Date, mode: GalleryListRequest.Source) async {
        let site = AppSettings.shared.gallerySite
        let timestamp = Int(date.timeIntervalSince1970)

        guard let baseUrl = listRequestDescriptor(for: mode).dateSeekBaseURL(site: site) else { return }

        // 附加 next=TIMESTAMP 参数
        let separator = baseUrl.contains("?") ? "&" : "?"
        let seekUrl = "\(baseUrl)\(separator)next=\(timestamp)"

        do {
            let result = try await requestGalleryList(seekUrl)
            self.replaceLoadedGalleries(result.galleries)
            recordFavoriteSyncIfNeeded(mode: mode)
            // ★ 防止回绕: nextHref 优先, 否则 nextPage 须 > 0
            if result.nextHref != nil {
                self.hasMore = true
            } else {
                self.hasMore = (result.nextPage ?? 0) > 0
            }
            self.prevHref = result.prevHref
            self.nextHref = result.nextHref
            self.totalPages = result.pages
            self.isLoading = false
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                self.isLoading = false
                return
            }
            self.errorMessage = EhError.localizedMessage(for: error)
            self.isLoading = false
        }
    }

    /// 按日期跳转收藏 (对齐 Android: ?seek=YYYY-MM-DD)
    private func fetchFavoritesSeek(slot: Int, date: Date) async {
        let site = AppSettings.shared.gallerySite
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let dateStr = formatter.string(from: date)
        
        guard let favUrl = listRequestDescriptor(for: .favorites(slot: slot))
            .favoritesDateURL(day: dateStr, site: site) else { return }

        do {
            let result = try await requestGalleryList(favUrl)
            self.replaceLoadedGalleries(result.galleries)
            self.hasMore = result.nextHref != nil
            self.prevHref = result.prevHref
            self.nextHref = result.nextHref
            self.totalPages = result.pages
            self.isLoading = false
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                self.isLoading = false
                return
            }
            self.errorMessage = EhError.localizedMessage(for: error)
            self.isLoading = false
        }
    }

    private func fetchPage(
        _ descriptor: GalleryListRequest, page: Int, replacementEpoch: UInt64? = nil
    ) async {
        let mode = descriptor.source
        if let replacementEpoch {
            guard replacementEpoch == listEpoch else { return }
        } else if page == 0 {
            listEpoch &+= 1
        }
        let requestEpoch = listEpoch
        print("[EhVM] fetchPage: mode=\(mode) page=\(page)")
        do {
            let urlString = descriptor.pageURL(page, site: AppSettings.shared.gallerySite)
            let result = try await requestGalleryList(urlString)
            guard requestEpoch == listEpoch else { return }

            if page == 0 {
                if let workspaceRoute, workspaceRoute.origin.scope == .allFavorites {
                    let local = workspaceRoute.localList(extra: searchText, filters: currentFilters).galleries
                    let localIDs = Set(local.map(\.gid))
                    self.replaceLoadedGalleries(local + result.galleries.filter { !localIDs.contains($0.gid) })
                } else {
                    self.replaceLoadedGalleries(result.galleries)
                }
                recordFavoriteSyncIfNeeded(mode: mode)
            } else {
                self.appendLoadedGalleries(result.galleries)
            }
            self.prevHref = result.prevHref
            self.nextHref = result.nextHref
            // 解析总页数 (对齐 Android: GalleryListParser 返回的 pages)
            self.totalPages = result.pages

            // ★ 防止分页循环: 根据模式正确判断 hasMore
            if case .popular = mode {
                // Popular 不分页
                self.hasMore = false
            } else if case .favorites = mode {
                // 收藏夹使用 href-based 翻页
                self.hasMore = result.nextHref != nil
            } else if result.pages < 0 {
                // searchnav 模式 (解析器置 pages = -1): 只能靠 #unext 判断
                self.hasMore = result.nextHref != nil
            } else {
                // ptt 分页: nextPage 必须 > 当前 page 才有下一页
                // E-Hentai 末页 ptt ">" 链接会回绕到 page=0，
                // 此时 nextHref 也是回绕链接，必须一并丢弃 ——
                // 否则 loadMore 会优先用它翻回第一页，表现为"列表从头循环" (issue #8 问题一)
                self.hasMore = (result.nextPage ?? 0) > page
                if !self.hasMore { self.nextHref = nil }
            }
            
            self.isLoading = false
            print("[EhVM] fetchPage: SUCCESS — \(self.galleries.count) galleries loaded")

            // 缓存第一页结果
            if page == 0 && listRequest == nil && workspaceRoute?.origin.isLocal != true && workspaceRoute?.origin.scope != .allFavorites {
                let cacheKey = descriptor.cacheKey(page: 0)
                GalleryCache.shared.putListResult(
                    CachedGalleryListResult(
                        galleries: self.loadedGalleries,
                        hasMore: self.hasMore,
                        nextPage: result.nextPage,
                        totalPages: self.totalPages,
                        prevHref: result.prevHref,
                        nextHref: result.nextHref
                    ),
                    forKey: cacheKey
                )
            }

        } catch {
            guard requestEpoch == listEpoch else { return }
            self.isLoading = false  // 始终重置，包括取消
            print("[EhVM] fetchPage: ERROR \(error)")
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                print("[EhVM] fetchPage: cancelled, no errorMessage set")
                return
            }
            self.errorMessage = EhError.localizedMessage(for: error)
        }
    }

    private func listRequestDescriptor(for mode: GalleryListRequest.Source) -> GalleryListRequest {
        workspaceRoute?.request(extra: searchText, filters: currentFilters)
            ?? .init(source: mode, filters: currentFilters, favoriteKeyword: favSearchKeyword)
    }
}

#if os(iOS)
// iOS already has secondarySystemBackground
#else
extension NSColor {
    static var secondarySystemBackground: NSColor { .controlBackgroundColor }
}
#endif

// MARK: - Right Drawer Overlay (对齐 Android EhDrawerLayout 右侧抽屉)

private struct RightDrawerOverlay<DrawerContent: View>: View {
    @Binding var isOpen: Bool
    @Binding var edgeDragProgress: CGFloat
    let allowsEdgeOpening: Bool
    @ViewBuilder let drawerContent: () -> DrawerContent

    /// 实时拖拽偏移 (正值 = 向右拖, 负值 = 向左拖)
    @State private var dragOffset: CGFloat = 0
    #if os(macOS)
    private let edgeSwipeWidth: CGFloat = 30
    #endif

    /// 抽屉实际偏移量 (0 = 完全打开, drawerWidth = 完全关闭)
    private func currentOffset(drawerWidth: CGFloat) -> CGFloat {
        if isOpen {
            // 打开状态: 向右拖拽关闭
            return max(0, dragOffset)
        } else {
            // 关闭状态: 边缘拖拽打开
            return drawerWidth * (1 - edgeDragProgress)
        }
    }

    /// 遮罩透明度
    private func overlayOpacity(drawerWidth: CGFloat) -> Double {
        let progress = 1 - (currentOffset(drawerWidth: drawerWidth) / max(1, drawerWidth))
        return Double(max(0, min(0.3, progress * 0.3)))
    }

    var body: some View {
        GeometryReader { geometry in
            drawer(width: ResponsiveLayout.quickSearchDrawerWidth(in: geometry.size.width))
        }
    }

    private func closeDrawer() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { isOpen = false }
    }

    private func drawer(width drawerWidth: CGFloat) -> some View {
        let overlayOpacity = overlayOpacity(drawerWidth: drawerWidth)
        return ZStack(alignment: .trailing) {
            Color.black.opacity(overlayOpacity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if isOpen {
                HStack(spacing: 0) {
                    Button(action: closeDrawer) {
                        Rectangle().fill(.clear)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭右侧抽屉")
                    .accessibilityIdentifier("gallery-right-drawer-scrim")
                    .overlay(alignment: .leading) {
                        Rectangle().fill(.clear)
                            .frame(width: 24)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                                let delta = value.translation
                                if delta.width >= 80, delta.width > abs(delta.height) * 1.6 { closeDrawer() }
                            })
                            .accessibilityHidden(true)
                    }
                    Color.clear.frame(width: drawerWidth)
                        .allowsHitTesting(false)
                }
                .ignoresSafeArea(edges: .vertical)
            }

            // ★ 懒加载抽屉内容: 仅在打开或拖拽时才渲染 drawerContent，避免每次父视图重渲染时创建 QuickSearchDrawerContent
            Group {
                if isOpen || edgeDragProgress > 0 {
                    drawerContent()
                } else {
                    Color.clear
                }
            }
                .frame(width: drawerWidth)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(.regularMaterial)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12))
                .shadow(color: .black.opacity(overlayOpacity > 0.05 ? 0.15 : 0), radius: 8, x: -3)
                .overlay(alignment: .leading) {
                    if isOpen {
                        Rectangle().fill(.clear)
                            .frame(width: 12)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                                .onChanged { value in
                                    dragOffset = max(0, value.translation.width)
                                }
                                .onEnded { value in
                                    if dragOffset > drawerWidth * 0.3 || value.predictedEndTranslation.width > 200 {
                                        closeDrawer()
                                    } else {
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
                                            dragOffset = 0
                                        }
                                    }
                                })
                            .accessibilityHidden(true)
                    }
                }
                .offset(x: currentOffset(drawerWidth: drawerWidth))
                .accessibilityAction(.escape) { closeDrawer() }

            #if os(macOS)
            // 右侧边缘滑动感应区 (关闭时: 从右向左滑动打开)
            if !isOpen && allowsEdgeOpening {
                HStack {
                    Spacer()
                    Color.clear
                        .frame(width: min(edgeSwipeWidth, drawerWidth))
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 5, coordinateSpace: .global)
                                .onChanged { value in
                                    let translation = -value.translation.width  // 向左为正
                                    if translation > 0 {
                                        edgeDragProgress = min(1, translation / max(1, drawerWidth))
                                    }
                                }
                                .onEnded { value in
                                    let velocity = -value.predictedEndTranslation.width
                                    if edgeDragProgress > 0.3 || velocity > 200 {
                                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                            isOpen = true
                                        }
                                    }
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
                                        edgeDragProgress = 0
                                    }
                                }
                        )
                }
            }
            #endif
        }
        .onChange(of: isOpen) { _, newValue in
            dragOffset = 0
            edgeDragProgress = 0
        }
    }
}

private struct RightDrawerModifier<DrawerContent: View>: ViewModifier {
    @Binding var isOpen: Bool
    let allowsEdgeOpening: Bool
    let allowsContentOpening: Bool
    let drawerContent: () -> DrawerContent
    let progress: Binding<CGFloat>?
    @State private var standaloneProgress: CGFloat = 0

    private var dragProgress: Binding<CGFloat> { progress ?? $standaloneProgress }

    func body(content: Content) -> some View {
        drawerGesture(on: content)
            .overlay {
                RightDrawerOverlay(isOpen: $isOpen, edgeDragProgress: dragProgress,
                                   allowsEdgeOpening: allowsEdgeOpening, drawerContent: drawerContent)
            }
            .onChange(of: allowsEdgeOpening) { _, allowed in
                if !allowed { dragProgress.wrappedValue = 0 }
            }
    }

    @ViewBuilder private func drawerGesture(on content: Content) -> some View {
        #if os(iOS)
        if allowsContentOpening {
            content
        } else if #available(iOS 18, *), !ReaderLegacyGesturePath.forceForFixture {
            content.gesture(RightDrawerEdgePan(enabled: !isOpen && allowsEdgeOpening, onChange: updateDrag))
        } else {
            content.background {
                ReaderLegacyEdgePan(leading: false, edgeWidth: 30, enabled: !isOpen && allowsEdgeOpening,
                                    limitsToWindowSafeArea: true, onChange: updateDrag)
                    .allowsHitTesting(false)
            }
        }
        #else
        content
        #endif
    }

    #if os(iOS)
    private func updateDrag(_ recognizer: UIPanGestureRecognizer) {
        guard allowsEdgeOpening, let view = recognizer.view else {
            dragProgress.wrappedValue = 0
            return
        }
        let width = ResponsiveLayout.quickSearchDrawerWidth(in: view.bounds.width)
        let distance = max(0, -recognizer.translation(in: view).x)
        switch recognizer.state {
        case .began, .changed:
            dragProgress.wrappedValue = min(1, distance / max(1, width))
        case .ended:
            let projected = distance - recognizer.velocity(in: view).x * 0.2
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                if distance > width * 0.3 || projected > 200 { isOpen = true }
                dragProgress.wrappedValue = 0
            }
        case .cancelled, .failed:
            withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
                dragProgress.wrappedValue = 0
            }
        default: break
        }
    }
    #endif
}

#if os(iOS)
/// Install on this waterfall's own scroll view, not on the window or a
/// SwiftUI hosting ancestor. This is also available on iPadOS 17.
private struct GalleryContentDrawerBridge: UIViewRepresentable {
    let enabled: Bool
    let onChange: (GalleryContentDrawerGesture) -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.onChange = onChange
        if anchor.pan.isEnabled != enabled { anchor.pan.isEnabled = enabled }
        anchor.attach()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    @MainActor final class Anchor: UIView, UIGestureRecognizerDelegate {
        var onChange: (GalleryContentDrawerGesture) -> Void = { _ in }
        lazy var pan: GalleryContentDrawerGesture = {
            let recognizer = GalleryContentDrawerGesture(target: self, action: #selector(changed(_:)))
            recognizer.delegate = self
            return recognizer
        }()

        override init(frame: CGRect = .zero) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            attach()
        }

        func attach() {
            guard window != nil else { detach(); return }
            var parent = superview
            while let view = parent {
                if let scroll = view as? UIScrollView {
                    if pan.view !== scroll {
                        detach()
                        scroll.addGestureRecognizer(pan)
                    }
                    return
                }
                parent = view.superview
            }
            detach()
        }

        func detach() { pan.view?.removeGestureRecognizer(pan) }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scroll = gesture.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }

        @objc private func changed(_ gesture: GalleryContentDrawerGesture) { onChange(gesture) }
    }
}

@MainActor
private final class GalleryContentDrawerGesture: UIGestureRecognizer {
    private weak var tracked: UITouch?
    private var start = CGPoint.zero
    private(set) var distance: CGFloat = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, touches.count == 1, let touch = touches.first else {
            state = state == .possible ? .failed : .cancelled
            return
        }
        tracked = touch
        start = touch.location(in: view)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        let point = tracked.location(in: view)
        let x = start.x - point.x, y = abs(point.y - start.y)
        distance = max(0, x)
        if state == .possible {
            guard max(abs(x), y) >= 8 else { return }
            state = x > y ? .began : .failed
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        distance = max(0, start.x - tracked.location(in: view).x)
        state = state == .began || state == .changed ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .began || state == .changed ? .cancelled : .failed
    }

    override func reset() {
        super.reset()
        tracked = nil
        distance = 0
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

@available(iOS 18, *)
private struct RightDrawerEdgePan: UIGestureRecognizerRepresentable {
    var enabled: Bool
    let onChange: (UIPanGestureRecognizer) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.isEnabled != enabled { recognizer.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        onChange(recognizer)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view = gestureRecognizer.view else { return false }
            let point = touch.location(in: view)
            let pane = safeInteractionBounds(of: view)
            return pane.contains(point) && point.x >= pane.maxX - 30
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let recognizer = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = recognizer.velocity(in: recognizer.view)
            return -velocity.x > abs(velocity.y)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
#endif

extension View {
    /// 右侧抽屉修饰器 (对齐 Android EhDrawerLayout)
    func rightDrawer<Content: View>(isOpen: Binding<Bool>, edgeDragProgress: Binding<CGFloat>? = nil,
                                   allowsEdgeOpening: Bool = true, allowsContentOpening: Bool = false,
                                   @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(RightDrawerModifier(isOpen: isOpen, allowsEdgeOpening: allowsEdgeOpening,
                                     allowsContentOpening: allowsContentOpening, drawerContent: content,
                                     progress: edgeDragProgress))
    }
}

#Preview {
    GalleryListView(mode: .home)
}
