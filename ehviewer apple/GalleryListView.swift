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
import EhDownload
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct GalleryListView: View {
    let mode: ListMode

    typealias ListMode = GalleryListRequest.Source

    @Environment(\.ehBrowseOriginIsCurrent) private var browseOriginIsCurrent
    @Environment(\.ehBrowsePageVisible) private var browsePageVisible
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    #if os(macOS)
    @Environment(\.ehMacWorkspaceCommandGate) private var macCommandGate
    @State private var macBrowseVisible = false

    private var canUseMacBrowseCommands: Bool {
        guard macBrowseVisible, workspaceIsActive,
              macCommandGate.allows(), browsePageVisible, !embeddedFavorites else { return false }
        return !searchPanelShown && !showQuickSearch && !showTagSelector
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
    @Environment(\.ehDownloadStart) private var downloadSetup
    #if os(iOS)
    @Environment(\.ehWindowMetrics) private var windowMetrics
    @Environment(\.ehSceneChrome) private var sceneChrome
    @Environment(\.ehSceneNavigation) private var sceneNavigation
    @Environment(\.ehWorkspaceBackRequest) private var workspaceBackRequest
    @Environment(\.displayScale) private var displayScale
    @AppStorage(AppSettings.detailCardWidthKey) private var detailCardWidth = 0
    @State private var listPaneWidth: CGFloat = 0
    /// The card list's scroll-position anchor, kept across column reflows.
    @State private var listAnchor = EhScrollAnchor()
    #endif
    @State private var needsSiteRefresh = false
    /// What the rows ask of this list (`GalleryRowActions`): the rows of the card list, the
    /// waterfall and the grid, and the plainer rows of the sidebar list.
    @State private var rowActions = GalleryRowActions()
    @State private var sidebarRowActions = GalleryRowActions()
    private var workspaceRoute: TagWorkspaceRoute?
    private var selectedOrigin: ((WorkspaceGalleryDestination) -> Void)?
    @State private var viewModel = GalleryListViewModel()
    @State private var showQuickSearch = false
    /// GalleryListScene STATE_SEARCH / STATE_SEARCH_SHOW_LIST: while the SearchBar searches,
    /// the SearchLayout panel takes the list's place (the SearchBar's + opens it).
    @State private var searchPanelShown = false
    /// The panel's own state. Like Android's SearchLayout view it outlives ←, until a search
    /// is applied; the next panel then starts from the applied request.
    @State private var searchPanelDraft: AdvancedSearchState?
    @State private var showTagSelector = false
    @State private var advancedSearch = AdvancedSearchState()
    @State private var selectedQuickSearch: QuickSearchRecord?
    @State private var standalonePreset: GalleryBrowseSearch?
    @State private var selectedGallery: GalleryInfo?
    @State private var internalSelectedOrigin: WorkspaceGalleryDestination?
    @State private var selectedGridDestination: WorkspaceGalleryDestination?
    @State private var selectedSearchLink: GallerySearchLink?
    #if os(iOS)
    /// list_thumb_popupwindow: the open popup, the gallery it was opened for (popupWindowPosition),
    /// and the dialogs its long presses open.
    @State private var thumbPopup: GalleryThumbTagPopupAnchor?
    @State private var thumbPopupGid: Int64?
    @State private var thumbPopupTag: String?
    @State private var thumbPopupItem: GalleryInfo?
    #endif

    /// 搜索框聚焦态。用 @State 而非 @FocusState：焦点实际由
    /// UISearchTextField 持有，这里只是把它的状态镜像出来供布局使用。
    @State private var isSearchFocused: Bool = false
    /// Keyboard focus of the SearchBar card's field. Android keeps the SearchBar in its
    /// search state when the keyboard goes away; only ←, a submit or leaving the page ends
    /// it. So `isSearchFocused` is the search state and this is only the keyboard.
    @State private var searchFieldHasFocus = false
    @State private var usesShortBrowseSearchPrompt = false
    #if os(iOS)
    /// Android FabLayout on the list (docs/android-spec/gallery-list.md §A.3).
    @State private var isFabExpanded = false
    @State private var suggestionHeight: CGFloat = 0
    #endif
    /// 跳页模式切换 (对齐 Android JumpDateSelector: DATE_PICKER_TYPE / DATE_NODE_TYPE)
    /// 跳页模式: 0 = 快捷跳转, 1 = 日期选择, 2 = 页码跳转
    @State private var pageJumpText = ""
    /// GalleryListScene keeps its one date-jump dialog, so it opens on the last choice.
    @State private var dateJumpChoice = GalleryDateJumpChoice()
    @State private var pageJumpError: String?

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
    /// 提交搜索时交给父容器处理（切到独立的搜索页），而不是就地把
    /// 当前数据源变成搜索结果。只有浏览容器会传它。
    private var onSearchSubmit: ((GalleryBrowseSearch) -> Void)?
    private var onRequestDirectRead: ((GalleryInfo) -> Void)?
    private var onSearchReplay: ((GalleryBrowseSearch) -> Void)?
    /// Retain the independently applied saved options when editing its query.
    private var initialSavedSearch: GalleryBrowseSearch?
    private var detailSearchTitle: String?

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
    /// One list at every width, as on Android's tablet: wide windows get more columns
    /// (GalleryDetailGridMetrics), never a split view.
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
    init(mode: ListMode, browseSource: Binding<BrowseSource>,
         initialBrowseSearch: GalleryBrowseSearch? = nil,
         onSearchSubmit: ((GalleryBrowseSearch) -> Void)? = nil,
         onSearchReplay: ((GalleryBrowseSearch) -> Void)? = nil,
         onRequestDirectRead: ((GalleryInfo) -> Void)? = nil) {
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

    /// The gallery list a tag opens (GalleryDetailScene.onTagClick → GalleryListScene, MODE_TAG).
    init(workspace route: TagWorkspaceRoute, selection: Binding<GalleryInfo?>? = nil,
         selectedOrigin: ((WorkspaceGalleryDestination) -> Void)? = nil,
         onRequestDirectRead: ((GalleryInfo) -> Void)? = nil,
         browseSource: Binding<BrowseSource>? = nil) {
        workspaceRoute = route
        self.browseSource = browseSource
        externalSelection = selection
        self.selectedOrigin = selectedOrigin
        self.onRequestDirectRead = onRequestDirectRead
        mode = route.request(extra: "", filters: .init()).source
        _viewModel = State(initialValue: GalleryListViewModel(workspaceRoute: route))
    }

    /// 收藏搜索模式
    init(mode: ListMode, searchKeyword: String?, hidesOwnSearchBar: Bool = false,
         hidesEmptyState: Bool = false, embeddedFavorites: Bool = false,
         isSelecting: Binding<Bool>? = nil,
         selectedGids: Binding<Set<Int64>>? = nil,
         visibleGalleries: Binding<[GalleryInfo]>? = nil) {
        self.mode = mode
        self.favSearchKeyword = searchKeyword
        self.externalSelection = nil
        self.hidesOwnSearchBar = hidesOwnSearchBar
        self.hidesEmptyState = hidesEmptyState
        self.embeddedFavorites = embeddedFavorites
        self.visibleGalleries = visibleGalleries
        if let isSelecting, let selectedGids {
            self.selectionBindings = (isSelecting, selectedGids)
        }
    }

    /// 收藏搜索模式 (嵌入)
    init(mode: ListMode, selection: Binding<GalleryInfo?>, searchKeyword: String?,
         hidesOwnSearchBar: Bool = false, hidesEmptyState: Bool = false,
         selectedOrigin: ((WorkspaceGalleryDestination) -> Void)? = nil) {
        self.mode = mode
        self.externalSelection = selection
        self.selectedOrigin = selectedOrigin
        self.favSearchKeyword = searchKeyword
        self.hidesOwnSearchBar = hidesOwnSearchBar
        self.hidesEmptyState = hidesEmptyState
    }

    // A subscription chosen in the drawer replaces this scene's request.
    @State private var drawerTag: String?
    /// An image search applied from this list's panel (MODE_IMAGE_SEARCH) replaces its request.
    @State private var imageSearch: ImageSearchQuery?
    /// Settings.getGuideQuickSearch: the right drawer's first-run guide.
    @AppStorage("guide_quick_search") private var showsQuickSearchGuide = true

    /// 当前实际运行模式 — 如果搜索框有内容，则为搜索模式
    /// 但收藏夹模式下搜索应保持在收藏夹内 (对齐 Android: 收藏夹搜索只搜收藏内容)
    private var effectiveMode: ListMode {
        if let imageSearch { return .imageSearch(imageSearch) }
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




    var body: some View {
        let _ = EhBodyCounter.count("GalleryListView")
        let _ = updateRowActions()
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
        .ehAddToFavorites($pendingFavorite)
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

    private var keyboardDoneToolbar: KeyboardDoneToolbar { KeyboardDoneToolbar(isShown: isSearchFocused) }

    @ViewBuilder
    private var compactListBody: some View {
        VStack(spacing: 0) {
            // 数据源由左侧抽屉切换（docs/ios-shell-architecture.md），列表上方不再有切页条；
            // 排行榜的时间范围在搜索栏右侧的菜单里。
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
        // Favorites owns the trailing edge for its categories and fast scroller.
        if case .favorites = effectiveMode { return false }
        // GalleryListScene.onExpand locks both drawers while the FAB column is open.
        // SearchBar STATE_SEARCH_LIST (typing, suggestions) locks them too (GLS:1863-1868);
        // the panel without the keyboard does not.
        let typing = isSearchFocused && (!searchPanelShown || searchFieldHasFocus)
        return browsePageVisible && workspaceIsActive && !showTagSelector && !typing && !isFabExpanded
            && selectionBindings?.isSelecting.wrappedValue != true
        #else
        true
        #endif
    }

    private var quickSearchDrawer: some ViewModifier {
        // Android opens the right drawer from the screen edge only (gallery-list.md §A, GLS:888).
        RightDrawerModifier(isOpen: $showQuickSearch, allowsEdgeOpening: canSlideGalleryDrawer,
                            scope: AnyHashable(effectiveMode), drawerContent: { galleryRightDrawer })
    }

    @ViewBuilder
    private var compactFrame: some View {
        #if os(iOS)
        // Android GalleryListScene: the list under a floating SearchBar card, FABs in the corner.
        listSceneFrame { compactListBody }
            .overlay(alignment: .bottomLeading) { standaloneListFixtureEntry.padding(16) }
        #else
        VStack(spacing: 0) {
            if !hidesOwnSearchBar { searchBarView }
            standaloneListFixtureEntry
            withSearchFocusPanel { compactListBody }
        }
        #endif
    }

    // iPhone 布局
    private var compactContent: some View {
        Group {
            compactFrame
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            .navigationDestination(for: StandaloneListFixture.self) { _ in StandaloneListFixture.page }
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
            .modifier(keyboardDoneToolbar)
            .modifier(quickSearchDrawer)
            .modifier(searchPresentations)
            .onChange(of: selectedQuickSearch) { _, newValue in
                if let search = newValue {
                    applyQuickSearch(search)
                    selectedQuickSearch = nil
                }
            }
        }
        .ehNavigationStackUnlessScene(opensScenes)
        // ★ 已移除 compactContent 级 .task — 避免与 body .task 重复加载，由 body .task 统一管理
        .ehWindowOverlay(isPresented: viewModel.showJumpDialog) { jumpDialog }
    }

    /// 被推入导航栈时的内容 — 不包装 NavigationStack，避免嵌套
    @ViewBuilder
    private var standaloneListFixtureEntry: some View {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if browseSource != nil, browseOriginIsCurrent,
           EhOfflineUIFixture.enabled, StandaloneListFixture.enabled {
            if opensScenes {
                Button("Fixture standalone list") {
                    sceneNavigation?.open(EhScenePage(kind: "list") { AnyView(StandaloneListFixture.page) })
                }
            } else {
                NavigationLink("Fixture standalone list", value: StandaloneListFixture.route)
            }
        }
        #endif
    }

    @ViewBuilder
    private var pushedListBody: some View {
        if viewModel.galleries.isEmpty && viewModel.errorMessage != nil && !viewModel.isLoading {
            errorView
        } else {
            galleryList
        }
    }

    private var pushedContent: some View {
        Group {
            #if os(iOS)
            listSceneFrame { pushedListBody }
            #else
            VStack(spacing: 0) {
                searchBarView
                withSearchFocusPanel { pushedListBody }
            }
            #endif
        }
        .navigationTitle(navigationTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { galleryToolbar }
        .modifier(keyboardDoneToolbar)
        .modifier(quickSearchDrawer)
        .modifier(searchPresentations)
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
        .ehWindowOverlay(isPresented: viewModel.showJumpDialog) { jumpDialog }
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
        case .imageSearch: return "搜索"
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
            // GalleryAdapterNew: the staggered thumb grid, or list cards in as many columns
            // as fit. A selection always shows the cards (a checked one is activated).
            if presentation == .grid && !isBatchSelecting {
                waterfallList(thumbnailSize: thumbnailSize)
            } else {
                responsiveGalleryList(showJpn: showJpn, isBatchSelecting: isBatchSelecting)
            }
            #else
            standardGalleryList(showJpn: showJpn, presentation: presentation, isBatchSelecting: isBatchSelecting)
            #endif
        }
        .ehGalleryDestination(item: $selectedGridDestination)
    }

    /// In the iOS shell this list's pushes are scene pages (docs/ios-shell-architecture.md).
    private var opensScenes: Bool {
        #if os(iOS)
        sceneNavigation != nil
        #else
        false
        #endif
    }

    /// Detail opens as a scene page in the shell (Android startScene); elsewhere in this list's stack.
    private func showGallery(_ destination: WorkspaceGalleryDestination) {
        #if os(iOS)
        if let sceneNavigation {
            sceneNavigation.openGallery(destination)
            return
        }
        #endif
        selectedGridDestination = destination
    }

    /// Hands the rows this pass's handlers (see `GalleryRowActions`).
    private func updateRowActions() {
        let open: (GalleryInfo) -> Void = { showGallery(galleryDestination($0)) }
        rowActions.read = onRequestDirectRead
        rowActions.download = requestDownload
        rowActions.favorite = toggleFavorite
        rowActions.searchTag = searchTag
        rowActions.openDetail = open
        #if os(iOS)
        rowActions.thumbTap = { thumbTapped($0, thumb: $1, card: $2) }
        #endif
        // The sidebar (embedded or split view) selects the tapped card; elsewhere a tap checks
        // the card in a selection or opens its detail.
        let showsSidebar = !embeddedFavorites && (isEmbedded || (!isPushed && isRegularWidth))
        rowActions.tap = showsSidebar ? { selectionBinding.wrappedValue = $0 } : { rowTapped($0) }
        sidebarRowActions.download = requestDownload
        sidebarRowActions.favorite = toggleFavorite
        sidebarRowActions.searchTag = searchTag
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator) && os(iOS)
        if EhFixtureAutoNavigate.isAsked, EhFixtureAutoNavigate.openFirstRow == nil,
           let first = viewModel.galleries.first {
            EhFixtureAutoNavigate.openFirstRow = { [rowActions] in rowActions.tap(first) }
            EhFixtureAutoNavigate.setRightDrawer = { open in
                withAnimation(DrawerMotion.animation()) { showQuickSearch = open }
            }
        }
        #endif
    }

    private func rowTapped(_ gallery: GalleryInfo) {
        let isBatchSelecting = selectionBindings?.isSelecting.wrappedValue == true
        #if os(iOS)
        tapCard(gallery, isBatchSelecting: isBatchSelecting)
        #else
        if isBatchSelecting, let selection = selectionBindings?.selected {
            if selection.wrappedValue.contains(gallery.gid) {
                selection.wrappedValue.remove(gallery.gid)
            } else {
                selection.wrappedValue.insert(gallery.gid)
            }
        } else {
            showGallery(galleryDestination(gallery))
        }
        #endif
    }

    private func openSearchLink(_ link: GallerySearchLink) {
        #if os(iOS)
        if let sceneNavigation {
            let destination = galleryDestination
            sceneNavigation.open(EhScenePage(kind: "list") {
                AnyView(GallerySearchLinkPage(link: link, destination: destination))
            })
            return
        }
        #endif
        selectedSearchLink = link
    }

    #if os(iOS)
    private func detailMetrics(width: CGFloat, size: Int) -> GalleryDetailGridMetrics {
        GalleryDetailGridMetrics(paneWidth: width,
            window: windowMetrics,
            scale: displayScale, detailSize: size)
    }

    private func responsiveGalleryList(showJpn: Bool, isBatchSelecting: Bool) -> some View {
        let metrics = detailMetrics(width: listPaneWidth, size: detailCardWidth)
        return cardList(showJpn: showJpn, isBatchSelecting: isBatchSelecting, metrics: metrics)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
                if width > 0, abs(width - listPaneWidth) >= 1 { listPaneWidth = width }
            }
            // A new request starts at its top.
            .onChange(of: viewModel.galleries.first?.gid) { _, _ in listAnchor.id = nil }
    }

    /// The RecyclerView of `item_gallery_list` cards: 2dp card margins, `gallery_list_margin_*`
    /// padding and as many `detail_size` columns as fit (GalleryAdapterNew.setType).
    private func cardList(showJpn: Bool, isBatchSelecting: Bool, metrics: GalleryDetailGridMetrics) -> some View {
        let canReselect = browseSource != nil && !isPushed
        let list = ScrollView {
            VStack(spacing: 0) {
                if canReselect {
                    Color.clear.frame(height: 0)
                        .accessibilityHidden(true)
                        .id(EhCompactHomeScrollOnReselect.topAnchor)
                }
                if viewModel.isLoading && viewModel.galleries.isEmpty {
                    // ContentLayout's ProgressView while the first page loads.
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                        .accessibilityLabel("正在加载…")
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: metrics.spacing),
                                         count: metrics.columns), alignment: .leading, spacing: metrics.spacing) {
                    ForEach(viewModel.galleries, id: \.gid) { gallery in
                        let selected = isBatchSelecting
                            && selectionBindings?.selected.wrappedValue.contains(gallery.gid) == true
                        GalleryRow(gallery: gallery, showJpnTitle: showJpn, showsContextMenu: !isBatchSelecting,
                                   isActivated: selected, actions: rowActions,
                                   opensThumbPopup: !isBatchSelecting, handlesTap: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("gallery-list-card-\(gallery.gid)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityAction(named: Text(isBatchSelecting ? "选择" : "查看详情")) {
                            tapCard(gallery, isBatchSelecting: isBatchSelecting)
                        }
                        .id(gallery.gid)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, metrics.inset)
                .padding(.vertical, 4)
                galleryScrollPagination
            }
            .ehCardGridSafeAreaContent()
            .background(EhColor.windowBackground)
        }
        .ehCardGridSafeArea()
        // RecyclerView keeps its anchor child when the columns change (GalleryAdapterNew.setType).
        .ehScrollAnchor(listAnchor, width: listPaneWidth, lastID: viewModel.galleries.last?.gid)
        .accessibilityIdentifier("gallery-responsive-list")
        .ehTabBarAutoHide(enabled: !isBatchSelecting, fillsWindow: browseSource != nil)
        .scrollDismissesKeyboard(.immediately)
        .ehWorkspaceFastScroll(.favorites, enabled: canFastScrollFavorites)
        .refreshable {
            guard !isBatchSelecting else { return }
            await viewModel.refreshAsync(mode: effectiveMode)
        }
        .modifier(EhCompactHomeScrollOnReselect(enabled: canReselect))
        return withThumbPopups(list, showJpn: showJpn)
    }

    /// The thumbnail tag popup over the card list, and the dialogs its long presses open.
    private func withThumbPopups(_ list: some View, showJpn: Bool) -> some View {
        list
        .ehWindowOverlay(isPresented: thumbPopup != nil, modal: false) {
            if let thumbPopup { thumbTagPopup(thumbPopup) }
        }
        .ehWindowOverlay(isPresented: thumbPopupTag != nil) {
            if let tag = thumbPopupTag { GalleryTagDialog(fullTag: tag, onClose: { thumbPopupTag = nil }) }
        }
        .ehWindowOverlay(isPresented: thumbPopupItem != nil) {
            if let gallery = thumbPopupItem {
                GalleryItemDialog(gallery: gallery, showJpnTitle: showJpn,
                                  onRead: onRequestDirectRead, onDownload: requestDownload,
                                  onFavorite: toggleFavorite, onTag: searchTag,
                                  onOpen: { showGallery(galleryDestination($0)) },
                                  onClose: { thumbPopupItem = nil })
            }
        }
        .onChange(of: listPaneWidth) { dismissThumbPopup() }
        .onChange(of: viewModel.galleries.first?.gid) { dismissThumbPopup() }
    }

    /// GalleryListScene.onThumbItemClick: a tap on the thumbnail that opened the popup closes
    /// it (popupWindowPosition outlives a dismissal by an outside touch); a gallery without list
    /// tags opens its detail; otherwise the popup of its tags opens beside the thumbnail.
    private func thumbTapped(_ gallery: GalleryInfo, thumb: CGRect, card: CGRect) {
        EhDiagnostics.log("list thumb tap gid=\(gallery.gid)")
        let reopened = thumbPopupGid == gallery.gid
        withAnimation(.easeInOut(duration: 0.2)) {
            thumbPopupGid = nil
            thumbPopup = nil
        }
        if reopened { return }
        guard let tags = gallery.simpleTags, !tags.isEmpty else {
            showGallery(galleryDestination(gallery))
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            thumbPopup = GalleryThumbTagPopupAnchor(gallery: gallery, thumb: thumb, card: card)
        }
        thumbPopupGid = gallery.gid
    }

    private func dismissThumbPopup() {
        thumbPopupGid = nil
        thumbPopup = nil
    }

    private func thumbTagPopup(_ anchor: GalleryThumbTagPopupAnchor) -> some View {
        GalleryThumbTagPopup(
            anchor: anchor,
            onTag: { tag in
                // onTagClick resets the position and dismisses the popup.
                dismissThumbPopup()
                searchTag(tag)
            },
            onTagLongPress: { thumbPopupTag = $0 },
            onOpen: {
                dismissThumbPopup()
                showGallery(galleryDestination(anchor.gallery))
            },
            onItemLongPress: {
                Haptics.impact()
                thumbPopupItem = anchor.gallery
            },
            onOutsideTouch: {
                // PopupWindow.dismiss() only: popupWindowPosition stays.
                withAnimation(.easeInOut(duration: 0.2)) { thumbPopup = nil }
            })
    }

    private func tapCard(_ gallery: GalleryInfo, isBatchSelecting: Bool) {
        EhDiagnostics.log("list card tap gid=\(gallery.gid) selecting=\(isBatchSelecting) scenes=\(opensScenes)")
        guard isBatchSelecting, let selection = selectionBindings?.selected else {
            showGallery(galleryDestination(gallery))
            return
        }
        Haptics.tap()
        if selection.wrappedValue.contains(gallery.gid) {
            selection.wrappedValue.remove(gallery.gid)
        } else {
            selection.wrappedValue.insert(gallery.gid)
        }
    }

    private var canFastScrollFavorites: Bool {
        guard case .favorites = effectiveMode else { return false }
        return viewModel.galleries.count > 1 && !showQuickSearch
    }
    #endif

    #if os(macOS)
    @ViewBuilder private func standardGalleryList(showJpn: Bool, presentation: EhSettings.ListMode,
                                                  isBatchSelecting: Bool) -> some View {
        List {
            if viewModel.isLoading && viewModel.galleries.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowSeparator(.hidden)
                    .ehPlainListRow()
            }

            if presentation == .grid && !isBatchSelecting {
                galleryGridRows { gallery in
                    // Two value-based links in one native row can both push.
                    // Route explicitly from this card's own hit region instead.
                    makeGridCard(gallery)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("gallery-grid-\(gallery.gid)")
                }
            } else {
                ForEach(viewModel.galleries, id: \.gid) { gallery in
                    let selected = isBatchSelecting
                        && selectionBindings?.selected.wrappedValue.contains(gallery.gid) == true
                    GalleryRow(gallery: gallery, showJpnTitle: showJpn, showsContextMenu: !isBatchSelecting,
                               isActivated: selected, actions: rowActions, handlesTap: true)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .ehPlainListRow()
                }
            }

            if allLoadedGalleriesHidden && !viewModel.isLoading {
                filteredGalleryFooter.listRowSeparator(.hidden).ehPlainListRow()
            } else if viewModel.hasMore && !allLoadedGalleriesHidden {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding()
                    .task {
                        await viewModel.loadMore(mode: effectiveMode)
                    }
                    .listRowSeparator(.hidden)
                    .ehPlainListRow()
            }
        }
        .listStyle(.plain)
        .ehThemeListBackground()
        .refreshable {
            guard selectionBindings?.isSelecting.wrappedValue != true else { return }
            await viewModel.refreshAsync(mode: effectiveMode)
        }
    }
    #endif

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
                if viewModel.isLoading && viewModel.galleries.isEmpty {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("正在加载…").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                }
                GalleryWaterfallView(galleries: viewModel.galleries, thumbnailSize: thumbnailSize) { gallery, size in
                    // Not a Button: it would open the detail after the long press too.
                    GalleryRow(gallery: gallery, showJpnTitle: AppSettings.shared.showJpnTitle,
                               presentation: .grid, actions: rowActions,
                               waterfallCoverSize: size, handlesTap: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(gallery.suitableTitle(preferJpn: AppSettings.shared.showJpnTitle))
                    .accessibilityIdentifier("gallery-grid-\(gallery.gid)")
                }
                galleryScrollPagination
            }
            // Gaps between covers are part of the scrolling surface too.
            .contentShape(Rectangle())
            .background(EhColor.windowBackground)
        }
        .accessibilityIdentifier("gallery-waterfall-scroll")
        .ehTabBarAutoHide(fillsWindow: browseSource != nil)
        .scrollDismissesKeyboard(.immediately)
        .ehWorkspaceFastScroll(.favorites, enabled: canFastScrollFavorites)
        .refreshable { await viewModel.refreshAsync(mode: effectiveMode) }
        return scroll.modifier(EhCompactHomeScrollOnReselect(enabled: canReselect))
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
                   presentation: .grid, actions: rowActions, handlesTap: true)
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
                                makeGridCard(gallery)
                                    .accessibilityElement(children: .combine)
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAddTraits(selectionBinding.wrappedValue?.gid == gallery.gid ? .isSelected : [])
                            }
                        } else {
                            ForEach(viewModel.galleries, id: \.gid) { gallery in
                                GalleryRow(gallery: gallery, showJpnTitle: showJpn,
                                           presentation: presentation, actions: sidebarRowActions)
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
        .modifier(keyboardDoneToolbar)
        .modifier(quickSearchDrawer)
        .modifier(searchPresentations)
        .onChange(of: selectedQuickSearch) { _, newValue in
            if let search = newValue {
                applyQuickSearch(search)
                selectedQuickSearch = nil
            }
        }
        .ehWindowOverlay(isPresented: viewModel.showJumpDialog) { jumpDialog }
    }

    // MARK: - 搜索栏 (对齐 Android SearchBar，从 toolbar 移到 body header 以获得完整宽度)

    /// 等待选择收藏夹的画廊（没有设默认收藏夹时）
    @State private var pendingFavorite: GalleryInfo?
    /// The FAB's multi-tag filter (GalleryListScene `filterOpen` / `filterTagList`).
    @State private var tagFilterOpen = false
    @State private var tagFilterKeys: [String] = []
    /// 待选下载标签的画廊（对齐 Android 的下载标签对话框）



    private var searchesSubscriptions: Bool {
        if workspaceRoute != nil || drawerTag != nil { return false }
        if let standalonePreset { return standalonePreset.initialFilters.mode == .subscription }
        if case .subscription = mode { return true }
        return initialSavedSearch?.initialFilters.mode == .subscription
    }

    private var usesBrowseRowNavigation: Bool {
        #if os(iOS)
        // Only the list that is the layer's own page carries the layer's back/drawer
        // buttons. Lists pushed inside a page or embedded in Favorites do not.
        sceneChrome != nil && browsePageVisible && workspaceIsActive && !embeddedFavorites
            && (browseSource != nil || workspaceRoute != nil || isPushed)
        #else
        false
        #endif
    }

    #if os(iOS)
    // MARK: - Android GalleryListScene chrome (docs/android-spec/gallery-list.md §A)

    @ViewBuilder
    private func listSceneFrame<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        if hidesOwnSearchBar {
            content()
        } else {
            // A retained browse source that is not on screen keeps its rows but not its
            // SearchBar or FAB: the scene has one of each, like Android's single scene.
            EhListSceneFrame(hidesChromeOnScroll: browseSource != nil && !isSearchFocused,
                             isFabExpanded: $isFabExpanded,
                             fabItems: listFabItems, showsFab: showsListFab && browsePageVisible,
                             content: { searchStateContent(content) }) {
                if browsePageVisible { searchCard }
            }
            // selectSearchFab: the search FAB replaces the primary one while searching.
            .overlay(alignment: .bottomTrailing) {
                if isSearchFocused && browsePageVisible {
                    EhSearchFab { searchPanelShown ? applySearchPanel() : submitSearch() }
                }
            }
            .animation(.easeInOut(duration: EhFabMetrics.animation),
                       value: isSearchFocused && browsePageVisible)
            // A retained source that leaves the screen takes its search state with it. A scene
            // opened on top (a gallery link from the suggestions) keeps it, as Android's does.
            .onChange(of: browsePageVisible) { _, visible in
                if !visible { isSearchFocused = false }
            }
            // guideQuickSearch: once per install; 知道了 opens the right drawer.
            .ehWindowOverlay(isPresented: showsQuickSearchGuide && browsePageVisible && workspaceIsActive) {
                EhShowcaseGuide(title: "书签栏", text: "从右侧滑动打开书签栏面板", identifier: "quick-search-guide") {
                    showsQuickSearchGuide = false
                    showQuickSearch = true
                }
            }
            // onBackPressed: an expanded FAB column collapses; with the multi-tag filter on, the
            // last collected tag is dropped; then SEARCH_SHOW_LIST returns to SEARCH and the
            // other search states to NORMAL.
            .ehWorkspaceLocalBack(handlesLocalBack && browsePageVisible)
            .onChange(of: workspaceBackRequest) { _, _ in
                guard workspaceIsActive, browsePageVisible else { return }
                if isFabExpanded {
                    isFabExpanded = false
                    return
                }
                if tagFilterOpen && tagFilterKeys.count > 1 {
                    tagFilterKeys.removeLast()
                    submitSearch(tagFilterKeys.joined(separator: "  "), fullSite: true, recordsHistory: false)
                    return
                }
                guard isSearchFocused else { return }
                if searchPanelShown && searchFieldHasFocus {
                    searchFieldHasFocus = false
                } else {
                    exitSearch()
                }
            }
        }
    }

    private var handlesLocalBack: Bool {
        isSearchFocused || isFabExpanded || (tagFilterOpen && tagFilterKeys.count > 1)
    }

    /// ViewTransition between the list (0) and the SearchLayout (1). The list stays mounted
    /// under the panel so it comes back at the same scroll position.
    @ViewBuilder
    private func searchStateContent<Content: View>(_ content: () -> Content) -> some View {
        let showsPanel = isSearchFocused && searchPanelShown && browsePageVisible
        ZStack {
            content()
                .opacity(showsPanel ? 0 : 1)
                .allowsHitTesting(!showsPanel)
                .accessibilityHidden(showsPanel)
                .ehSuspendTabBarDriver(showsPanel)
            if showsPanel {
                SearchLayout(state: searchPanelDraftBinding, onTagSelector: { showTagSelector = true })
            }
        }
    }

    /// The SearchBar's ←: back to the list with the applied keyword (GLS onClickLeftIcon).
    private func exitSearch() {
        isSearchFocused = false
        restoreAppliedSearchField()
    }

    /// The SearchBar title (GalleryListScene.getSuitableTitleForUrlBuilder).
    private var sceneTitle: String {
        if let detailSearchTitle { return detailSearchTitle }
        // getSuitableTitleForUrlBuilder has no title for MODE_IMAGE_SEARCH: R.string.search.
        if case .imageSearch = effectiveMode { return "搜索" }
        if let workspaceRoute { return workspaceRoute.tags.joined(separator: " ") }
        var filters = viewModel.appliedFilters
        let keyword: String
        switch mode {
        case .toplist: return "排行"
        case .imageSearch: return "搜索"
        case .favorites: return navigationTitle
        case .subscription:
            filters.mode = .subscription
            keyword = viewModel.searchText
        case .search(let modeKeyword), .tag(let modeKeyword):
            keyword = viewModel.searchText.isEmpty ? modeKeyword : viewModel.searchText
        case .home, .popular:
            keyword = viewModel.searchText
        }
        return GalleryListSceneTitle.title(keyword: keyword, filters: filters, isWhatsHot: mode == .popular)
    }

    /// The edit hint: 搜索 E-Hentai / 搜索 ExHentai by the current site.
    private var searchHint: String {
        GallerySiteSession.effectiveSite == .exHentai ? "搜索 ExHentai" : "搜索 E-Hentai"
    }

    private var searchCard: some View {
        EhSearchBarCard(
            title: sceneTitle,
            isEditing: isSearchFocused,
            navigationDisabled: selectionBindings?.isSelecting.wrappedValue == true,
            onTitleTap: {
                guard browsePageVisible && workspaceIsActive else { return }
                isFabExpanded = false
                isSearchFocused = true
                searchFieldHasFocus = true
            },
            onRestingAction: { openSearchPanel() },
            onExitEditing: { exitSearch() },
            onClear: { viewModel.editQuery(.init(tokens: [], text: "")) },
            field: { searchCardField },
            below: { searchCardSuggestions }
        )
        .onChange(of: isSearchFocused) { _, focused in
            if focused {
                viewModel.loadSearchHistory()
            } else {
                searchFieldHasFocus = false
                searchPanelShown = false
            }
        }
    }

    @ViewBuilder
    private var searchCardField: some View {
        if browsePageVisible && workspaceIsActive {
            HStack(spacing: 4) {
                // The hint leads with a magnifier 1.25 × the text size (GalleryListScene hint span).
                if viewModel.queryDraft.text.isEmpty && viewModel.queryDraft.tokens.isEmpty {
                    EhSearchHintMagnifier()
                }
                searchCardTextField
            }
        } else {
            Color.clear.frame(height: 24).accessibilityHidden(true)
        }
    }

    private var searchCardTextField: some View {
            EhTokenSearchField(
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
                placeholder: searchHint,
                accessibilityID: "browse-query-field",
                isFocused: Binding(
                    get: { searchFieldHasFocus && isSearchFocused && browsePageVisible && workspaceIsActive },
                    set: { searchFieldHasFocus = $0 && browsePageVisible && workspaceIsActive }
                ),
                // The field exists only after a tap on the title asked for it.
                allowsProgrammaticFocus: true,
                onSubmit: { searchPanelShown ? applySearchPanel() : submitSearch() }
            )
            .frame(height: 24)
    }

    /// Android SearchBar suggestions: they drop out of the card over the list
    /// (a gallery link, then search history, then tag completions).
    @ViewBuilder
    private var searchCardSuggestions: some View {
        // SearchBar STATE_SEARCH_LIST: title entry, or the panel's field while typing.
        if isSearchFocused && (!searchPanelShown || searchFieldHasFocus) {
            EhHairline()
            ScrollView {
                GalleryQuerySuggestionRows(
                    query: viewModel.queryDraft.suggestionQuery,
                    completionText: viewModel.queryDraft.text,
                    history: viewModel.searchHistory,
                    identifierPrefix: "browse-query",
                    onRemoveHistory: { viewModel.removeSearchHistory($0) },
                    onPickHistory: { viewModel.editQuery(.init(tokens: [], text: $0)) },
                    onPickTag: {
                        let draft = viewModel.queryDraft
                        viewModel.editQuery(.init(tokens: draft.tokens,
                                                  text: GallerySearchQuery.insertingSuggestion($0, into: draft.text)))
                    },
                    onOpenLink: { link in
                        // SuggestionClick: SEARCH_SHOW_LIST collapses to SEARCH with its draft,
                        // SIMPLE_SEARCH returns to NORMAL (GLS:1995-2003).
                        if searchPanelShown { searchFieldHasFocus = false } else { exitSearch() }
                        openSearchLink(link)
                    }
                )
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { suggestionHeight = $0 }
            }
            .scrollDismissesKeyboard(.never)
            .frame(height: min(suggestionHeight, 400))
        }
    }

    /// Android hides the primary FAB while searching (GalleryListScene.selectActionFab).
    private var showsListFab: Bool {
        !isSearchFocused && selectionBindings?.isSelecting.wrappedValue != true
    }

    /// FabLayout secondaries, top to bottom: multi-tag filter, go to, refresh, random
    /// (scene_gallery_list.xml; GalleryListScene.onClickSecondaryFab). All four always show;
    /// go to and random do nothing when they cannot act, as on Android.
    private var listFabItems: [EhFabItem] {
        let isToplist: Bool = { if case .toplist = mode { return true }; return false }()
        // An image search's pages come only from its cursor; a page jump would upload again.
        let canGoTo = !viewModel.galleries.isEmpty && !isToplist
            && !(isImageSearch && viewModel.totalPages > 0)
        return [
            EhFabItem(id: "tag-filter", drawable: tagFilterDrawable,
                      label: tagFilterOpen ? "关闭多标签搜索" : "开启多标签搜索") {
                isFabExpanded = false
                tagFilterOpen.toggle()
                // onFilter(false): closing forgets the collected tags.
                if !tagFilterOpen { tagFilterKeys = [] }
            },
            EhFabItem(id: "go-to", drawable: "v_go_to_dark_x24", label: "跳页") {
                isFabExpanded = false
                if canGoTo { requestGoTo() }
            },
            EhFabItem(id: "refresh", drawable: "v_refresh_dark_x24", label: "刷新") {
                isFabExpanded = false
                viewModel.refresh(mode: effectiveMode)
            },
            EhFabItem(id: "random", drawable: "v_random_dark_x24", label: "随机打开", mirrored: true) {
                isFabExpanded = false
                if let gallery = viewModel.galleries.randomElement() {
                    showGallery(galleryDestination(gallery))
                }
            },
        ]
    }

    /// GalleryListScene.onFilter: the icon counts the collected tags while the filter is on.
    private var tagFilterDrawable: String {
        guard tagFilterOpen else { return "ic_baseline_filter_none_24" }
        switch tagFilterKeys.count {
        case 0: return "ic_baseline_filter_24"
        case 1...9: return "ic_baseline_filter_\(tagFilterKeys.count)_24"
        default: return "ic_baseline_filter_9_plus_24"
        }
    }
    #endif

    private var browseSearchPrompt: String {
        // Android shows a tag search's keyword as the search bar title.
        if let workspaceRoute { return workspaceRoute.tags.joined(separator: " · ") }
        if searchesSubscriptions { return "搜索订阅" }
        return usesShortBrowseSearchPrompt ? "搜索" : "搜索标签或标题"
    }

    private var searchBarView: some View {
        HStack(spacing: 0) {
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
            if browseSource != nil || usesBrowseRowNavigation, !isSearchFocused {
                Button {
                    openSearchPanel()
                } label: {
                    Label("高级搜索", systemImage: "line.3.horizontal.decrease.circle")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("gallery-advanced-options")
                // Tag and related lists lost their navigation bar, which held page jump.
                // (Android keeps it in the FAB; ported with the list page.)
                if browseSource == nil {
                    Button {
                        requestGoTo()
                    } label: {
                        Label("跳页", systemImage: "arrow.up.arrow.down")
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.galleries.isEmpty)
                    .accessibilityIdentifier("gallery-list-jump")
                }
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
    private var isImageSearch: Bool {
        if case .imageSearch = effectiveMode { return true }
        return false
    }

    private var currentQuickSearchRecord: QuickSearchRecord? {
        if isImageSearch { return nil }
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
        imageSearch = nil
        defer { followAppliedSearchMode() }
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

    private func galleryDestination(_ gallery: GalleryInfo) -> WorkspaceGalleryDestination {
        WorkspaceGalleryDestination(gallery: gallery)
    }

    private func searchTag(_ tag: String) {
        if tagFilterOpen {
            // GalleryListScene.searchTagBuild: collect the tag's value (the part after a single
            // namespace colon) and search all collected values, two spaces apart (MODE_FILTER).
            let parts = tag.components(separatedBy: ":")
            let key = parts.count == 2 ? parts[1] : parts[0]
            if !tagFilterKeys.contains(key) { tagFilterKeys.append(key) }
            // onTagClick never goes through SearchBar.applySearch, so it writes no history.
            submitSearch(tagFilterKeys.joined(separator: "  "), fullSite: true, recordsHistory: false)
            return
        }
        applyTag(tag)
    }

    /// GalleryListScene.onTagClick, for a row's tag and a subscription in the drawer alike:
    /// the list itself turns into the tag's list (ListUrlBuilder.set(tag), MODE_TAG) and the
    /// search state returns to NORMAL; no new scene opens.
    private func applyTag(_ tag: String) {
        imageSearch = nil
        drawerTag = tag
        standalonePreset = nil
        advancedSearch = .init()
        isSearchFocused = false
        restoreAppliedSearchField()
        viewModel.applyDrawerTag(tag)
        followAppliedSearchMode()
        showQuickSearch = false
    }

    static func exactTagQuery(for tag: String) -> String {
        GallerySearchQuery.exactTag(tag)
    }

    private func requestDownload(_ gallery: GalleryInfo) {
        guard workspaceIsActive else { return }
        downloadSetup?(DownloadStartRequest(galleries: [gallery]))
    }

    /// The SearchBar's +: STATE_SEARCH, the field without the keyboard over the SearchLayout
    /// (GLS onClickRightIcon; SearchBar.setState only requests focus).
    private func openSearchPanel() {
        guard browsePageVisible && workspaceIsActive else { return }
        #if os(iOS)
        isFabExpanded = false
        #endif
        if searchPanelDraft == nil { searchPanelDraft = searchPanelSeed }
        searchPanelShown = true
        #if os(iOS)
        isSearchFocused = true
        searchFieldHasFocus = false
        #endif
    }

    /// What the panel shows before it is edited: the applied request (GLS:589-592 presets the
    /// mode from it). A browse source opens a separate results list, so it starts from its scope.
    private var searchPanelSeed: AdvancedSearchState {
        if workspaceRoute != nil { return .init(filters: viewModel.appliedFilters) }
        if onSearchSubmit != nil {
            return .init(filters: initialSavedSearch?.initialFilters
                         ?? (searchesSubscriptions ? .subscriptionSearch : .init()))
        }
        return advancedSearch
    }

    /// GLS.onUpdateUrlBuilder: a new request only moves the panel's mode radio to 订阅搜索 or
    /// 全站搜索; every other choice in the SearchLayout stays as the user left it.
    private func followAppliedSearchMode() {
        guard searchPanelDraft != nil else { return }
        searchPanelDraft?.searchMode = searchPanelSeed.searchMode == .subscription ? .subscription : .normal
    }

    private var searchPanelDraftBinding: Binding<AdvancedSearchState> {
        Binding(get: { searchPanelDraft ?? searchPanelSeed }, set: { searchPanelDraft = $0 })
    }

    /// onApplySearch in STATE_SEARCH: the request is formatted from the panel and the keyword
    /// (SearchLayout.formatListUrlBuilder), then the scene returns to NORMAL.
    private func applySearchPanel() {
        let draft = searchPanelDraft ?? searchPanelSeed
        if draft.showsImageSearch {
            applyImageSearch(draft)
            return
        }
        let query = ListUrlBuilder.sanitizeKeyword(viewModel.queryDraft.submittedQuery)
        let search = GalleryBrowseSearch(query: query, applying: draft.appliedListFilters)
        defer { followAppliedSearchMode() }
        searchPanelShown = false
        isSearchFocused = false
        viewModel.addSearchToHistory(query)
        if workspaceRoute != nil {
            viewModel.applyQuickSearchSnapshot(search)
        } else if let onSearchSubmit {
            restoreAppliedSearchField()
            onSearchSubmit(search)
        } else {
            drawerTag = nil
            imageSearch = nil
            standalonePreset = nil
            advancedSearch = draft
            viewModel.performSearch(query: query, filters: search.initialFilters)
        }
    }

    /// SearchLayout SEARCH_MODE_IMAGE: ImageSearchLayout.formatListUrlBuilder needs a picked
    /// image (请先选择图片 keeps the panel open), then the list runs MODE_IMAGE_SEARCH.
    private func applyImageSearch(_ draft: AdvancedSearchState) {
        guard let query = draft.imageSearchQuery else {
            EhToast.info("请先选择图片")
            return
        }
        searchPanelShown = false
        isSearchFocused = false
        if let onSearchSubmit {
            restoreAppliedSearchField()
            onSearchSubmit(GalleryBrowseSearch(imageSearch: query))
        } else {
            drawerTag = nil
            standalonePreset = nil
            advancedSearch = draft
            imageSearch = query
            viewModel.performImageSearch(query)
        }
    }

    /// TagSelectorActivity's result replaces the search text and is applied at once (GLS:503-521).
    private func applyTagSelection(_ tags: [String]) {
        guard !tags.isEmpty else { return }
        if searchPanelShown {
            viewModel.editQuery(.init(tokens: [], text: tags.joined(separator: " ")))
            applySearchPanel()
        } else {
            tags.forEach(pickSearchTag)
        }
    }

    private var searchPresentations: SearchPresentations<AnyView> {
        SearchPresentations(showsTagSelector: $showTagSelector, showsPanelSheet: $searchPanelShown,
                            onTags: applyTagSelection) {
            #if os(macOS)
            AnyView(macSearchPanel)
            #else
            AnyView(EmptyView())
            #endif
        }
    }

    #if os(macOS)
    /// macOS has no SearchBar card to search in place, so the panel is a sheet there.
    private var macSearchPanel: some View {
        NavigationStack {
            SearchLayout(state: searchPanelDraftBinding, onTagSelector: { showTagSelector = true })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { searchPanelShown = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("搜索") { applySearchPanel() }
                    }
                }
        }
        .frame(minWidth: 420, minHeight: 520)
    }
    #endif

    /// Only already-applied saved options cross the browse route. Ordinary
    /// searches keep their previous behavior and advanced-form rules.
    /// GalleryListScene.onApplySearch outside the search panel: mUrlBuilder.reset() keeps only
    /// MODE_SUBSCRIPTION; the keyword replaces every other option.
    private var simpleSearchFilters: GalleryListRequest.Filters {
        searchesSubscriptions || viewModel.appliedFilters.mode == .subscription ? .subscriptionSearch : .init()
    }

    private func pickSearchTag(_ tag: String) {
        if let query = viewModel.queryPickingTag(tag) {
            submitSearch(query)
        }
    }

    private func submitSearch() {
        submitSearch(viewModel.queryDraft.submittedQuery)
    }

    private func submitSearch(_ query: String, fullSite: Bool = false, recordsHistory: Bool = true) {
        isSearchFocused = false
        imageSearch = nil
        defer { followAppliedSearchMode() }
        if recordsHistory { viewModel.addSearchToHistory(query) }
        if workspaceRoute != nil {
            viewModel.applyQuickSearchSnapshot(GalleryBrowseSearch(query: query, applying: simpleSearchFilters))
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
                onSearchSubmit(query.isEmpty ? .init(query: "") : .init(query: query, applying: simpleSearchFilters))
            }
        } else {
            drawerTag = nil
            standalonePreset = nil
            viewModel.performSearch(query: query, filters: simpleSearchFilters, recordsHistory: recordsHistory)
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
            isImageSearch: isImageSearch,
            currentKeyword: appliedKeyword,
            onTag: applyTag,
            onDismiss: { showQuickSearch = false }
        )
    }

    /// ListUrlBuilder.getKeyword of the applied request (the drawer's 添加标签 subscribes it):
    /// what's hot has none; a search or tag list falls back to the keyword it opened with.
    private var appliedKeyword: String? {
        let keyword: String
        switch mode {
        case .popular, .toplist, .favorites, .imageSearch: return nil
        case .search(let modeKeyword), .tag(let modeKeyword):
            keyword = viewModel.searchText.isEmpty ? modeKeyword : viewModel.searchText
        case .home, .subscription:
            keyword = viewModel.searchText
        }
        return keyword.isEmpty ? nil : keyword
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
                   isPushed || isEmbedded || isRegularWidth {
                    Button {
                        openSearchPanel()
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
                    requestGoTo()
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("跳页")
                .accessibilityIdentifier("gallery-list-jump")
                .disabled(viewModel.galleries.isEmpty)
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
        .ehStackDestination(item: $selectedSearchLink) { link in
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
                onOpenAdvancedSearch: { openSearchPanel() },
                onOpenQuickSearch: { showQuickSearch = true },
                isAdvancedActive: advancedSearch.isEnabled,
                onSearchFullSite: searchesSubscriptions && onSearchSubmit != nil && !viewModel.queryDraft.submittedQuery.isEmpty
                    ? { submitSearch(viewModel.queryDraft.submittedQuery, fullSite: true) }
                    : nil,
                onOpenLink: { link in
                    isSearchFocused = false
                    restoreAppliedSearchField()
                    openSearchLink(link)
                }
            )
            .transition(.opacity)
        }
    }

    // MARK: - 跳页 (GalleryListScene.showGoToDialog)

    /// A numbered list asks for the page (showPageJumpDialog); a cursor-paged one (mPages < 0)
    /// opens the date jump selector, unless it has nowhere further to go.
    private func requestGoTo() {
        if viewModel.totalPages <= 0, viewModel.nextHref?.isEmpty ?? true {
            EhToast.info("当前列表没有更多数据")
            return
        }
        pageJumpText = ""
        pageJumpError = nil
        viewModel.showJumpDialog = true
    }

    @ViewBuilder
    private var jumpDialog: some View {
        let close = { viewModel.showJumpDialog = false }
        if viewModel.totalPages > 0 {
            EhTextFieldDialog(title: "跳页", text: $pageJumpText,
                              hint: "第 \(viewModel.pageForTop + 1) 页，共 \(viewModel.totalPages) 页",
                              error: pageJumpError, keyboard: .numberPad,
                              identifier: "gallery-list-page-jump", fieldIdentifier: "gallery-list-page-jump-field",
                              buttons: [EhDialogButton("确定", identifier: "gallery-list-page-jump-go",
                                                       dismisses: false) { commitPageJump() }],
                              onCancel: close)
        } else {
            GalleryDateJumpDialog(resultCount: viewModel.resultCount, identifier: "gallery-list-date-jump",
                                  choice: $dateJumpChoice,
                                  onJump: { append in
                                      guard !append.isEmpty else { return }
                                      close()
                                      viewModel.goToJump(append, mode: effectiveMode)
                                  },
                                  onCancel: close)
        }
    }

    private func commitPageJump() {
        guard let page = Int(pageJumpText.trimmingCharacters(in: .whitespaces)) else {
            pageJumpError = "非法数字"
            return
        }
        guard page >= 1, page <= viewModel.totalPages else {
            pageJumpError = "越界"
            return
        }
        pageJumpError = nil
        viewModel.showJumpDialog = false
        viewModel.goToPage(page - 1, mode: effectiveMode)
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

    /// The empty tip (GalleryListScene.onGetGalleryListSuccess): 什么都没有找到, or the
    /// subscription hint when the site reports no watched tags. A tap reloads (ContentLayout).
    @ViewBuilder
    private var emptyStateView: some View {
        if case .favorites = mode {
            EhStateView(kind: .empty(
                symbol: "heart",
                title: "这个收藏夹是空的",
                message: "可从画廊详情添加收藏。云端收藏需要登录。"
            ))
        } else {
            EhTip(text: searchesSubscriptions && viewModel.noWatchedTags
                      ? "请至 设置->EH->我的标签 订阅标签" : "什么都没有找到") {
                viewModel.refresh(mode: effectiveMode)
            }
        }
    }

    /// ContentLayout's error tip: the readable error under `big_sad_pandroid`; a tap retries.
    private var errorView: some View {
        EhTip(text: viewModel.errorMessage ?? "奇怪的错误") {
            viewModel.refresh(mode: effectiveMode)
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
                    .foregroundStyle(EhColor.ratingStar)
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

/// What a gallery row asks of its list: read, download, favourite, search a tag, open the detail,
/// the thumbnail's tag popup, the row's tap.
///
/// One object per list, kept for the list's lifetime, and the list hands it its current handlers
/// on each of its body passes. A row's inputs are then plain data and this one reference, so a
/// list pass that changes nothing about a row does not run the row's body again, and a row whose
/// body did not run still calls the list's latest handlers.
@MainActor
final class GalleryRowActions {
    /// For rows that ask nothing of a list.
    static let none = GalleryRowActions()

    /// 由父视图处理：收藏可能需要弹收藏夹选择器，下载需要移动网络确认，
    /// 这些都不是一行自己能决定的。
    var read: ((GalleryInfo) -> Void)?
    var download: (GalleryInfo) -> Void = { _ in }
    var favorite: (GalleryInfo) -> Void = { _ in }
    /// 点标签直接按这个标签搜
    var searchTag: ((String) -> Void)?
    /// The dialog's thumb opens the detail, as a tap on the row does.
    var openDetail: ((GalleryInfo) -> Void)?
    /// The list card's thumbnail tap (GalleryListScene.onThumbItemClick), with the thumbnail's
    /// and the card's global frames.
    var thumbTap: (GalleryInfo, CGRect, CGRect) -> Void = { _, _, _ in }
    /// The row's tap, for rows that take one (`GalleryRow.handlesTap`).
    var tap: (GalleryInfo) -> Void = { _ in }
}

struct GalleryRow: View {
    let gallery: GalleryInfo
    let showJpnTitle: Bool
    var showsContextMenu = true
    var presentation: EhSettings.ListMode = .list
    /// Checked in a selection (`contentColorReactive` activated).
    var isActivated = false
    var actions: GalleryRowActions = .none
    /// The list card's thumbnail opens the tag popup (`GalleryRowActions.thumbTap`).
    var opensThumbPopup = false
    var waterfallCoverSize: CGSize? = nil
    /// The row takes its tap (`GalleryRowActions.tap`). It is attached here, under the long press:
    /// up to iOS 17 a long press on a descendant keeps an ancestor's tap from firing, so a tap
    /// added around the row was dead.
    var handlesTap = false
    @State private var showsItemDialog = false

    @ViewBuilder
    private var tappableContent: some View {
        if handlesTap {
            rowContent.contentShape(Rectangle()).onTapGesture { actions.tap(gallery) }
        } else {
            rowContent
        }
    }

    @ViewBuilder
    var body: some View {
        let _ = EhBodyCounter.count("GalleryRow")
        if showsContextMenu {
            tappableContent
                .onLongPressGesture(minimumDuration: 0.5) {
                    EhDiagnostics.log("list card long press gid=\(gallery.gid)")
                    Haptics.impact()
                    showsItemDialog = true
                }
                .accessibilityAction(named: Text("更多操作")) { showsItemDialog = true }
                .ehWindowOverlay(isPresented: showsItemDialog) { itemDialog }
        } else {
            tappableContent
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
            let settings = AppSettings.shared
            EhGalleryListCard(gallery: gallery, preferJpnTitle: showJpnTitle,
                              pages: Self.pagesText(gallery, settings: settings),
                              isDownloaded: GalleryStatusCache.shared.isDownloaded(gid: gallery.gid),
                              isFavourited: GalleryStatusCache.shared.isFavorited(gallery),
                              isActivated: isActivated,
                              showsRating: settings.showGalleryRating,
                              onThumbTap: opensThumbPopup ? { [actions, gallery] in actions.thumbTap(gallery, $0, $1) } : nil)
        }
    }

    /// GalleryAdapterNew.onBindViewHolder: "NP" only with `show_gallery_pages`; with
    /// `show_read_progress` it becomes "page/NP", or "0/NP" before any reading.
    private static func pagesText(_ gallery: GalleryInfo, settings: AppSettings) -> String? {
        guard gallery.pages > 0, settings.showGalleryPages else { return nil }
        guard settings.showReadProgress else { return "\(gallery.pages)P" }
        let start = ReaderProgressStore().savedPage(for: gallery.gid) ?? 0
        return "\(start > 0 ? start + 1 : 0)/\(gallery.pages)P"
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
                .foregroundStyle(EhColor.textPrimary)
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
            .foregroundStyle(EhColor.textSecondary)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EhColor.controlHighlight, in: RoundedRectangle(cornerRadius: EhRadius.thumbnail))
        .contentShape(Rectangle())
    }

    private var itemDialog: some View {
        GalleryItemDialog(gallery: gallery, showJpnTitle: showJpnTitle,
                          onRead: actions.read == nil ? nil : { [actions] in actions.read?($0) },
                          onDownload: { [actions] in actions.download($0) },
                          onFavorite: { [actions] in actions.favorite($0) },
                          onTag: actions.searchTag == nil ? nil : { [actions] in actions.searchTag?($0) },
                          onOpen: actions.openDetail == nil ? nil : { [actions] in actions.openDetail?($0) },
                          onClose: { showsItemDialog = false })
    }
}

/// GalleryListScene.onItemLongClick: an AlertDialog whose custom title is
/// gallery_item_dialog_coustom_title.xml (the title, which copies itself; the 80 x 120 thumb,
/// which opens the detail; the tag chips, which search), over SelectItemWithIconAdapter's
/// 阅读 / 下载 (删除下载) / 收藏 (移除收藏).
struct GalleryItemDialog: View {
    let gallery: GalleryInfo
    let showJpnTitle: Bool
    let onRead: ((GalleryInfo) -> Void)?
    let onDownload: (GalleryInfo) -> Void
    let onFavorite: (GalleryInfo) -> Void
    let onTag: ((String) -> Void)?
    let onOpen: ((GalleryInfo) -> Void)?
    let onClose: () -> Void

    private enum Item { case read, download, favorite }
    /// 删除下载's confirmation, once the list dialog is gone.
    @State private var removal: (identity: UUID, root: URL)?

    var body: some View {
        if let removal {
            EhMessageDialog(
                title: "移除下载项",
                message: "从下载列表移除 \(title) ？",
                identifier: "gallery-row-download-remove-dialog",
                buttons: [EhDialogButton("确定", identifier: "gallery-row-download-remove-confirm") {
                    onClose()
                    let gid = gallery.gid
                    Task {
                        let outcome = await AppDownloadRuntime.manager.deleteConfirmedDownloads(
                            matching: [gid: removal.identity], in: removal.root, withFiles: false)
                        outcome.reportFailure()
                    }
                }],
                onCancel: onClose)
        } else {
            list
        }
    }

    private var title: String { gallery.suitableTitle(preferJpn: showJpnTitle) }

    private var list: some View {
        let downloaded = GalleryStatusCache.shared.isDownloaded(gid: gallery.gid)
        let favourited = GalleryStatusCache.shared.isFavorited(gallery)
        var items: [(Item, String, String, String)] = []
        if onRead != nil { items.append((.read, "阅读", "v_book_open_x24", "gallery-row-read-directly")) }
        items.append(downloaded ? (.download, "删除下载", "v_delete_x24", "gallery-row-download")
                                : (.download, "下载", "v_download_x24", "gallery-row-download"))
        items.append(favourited ? (.favorite, "移除收藏", "v_heart_broken_x24", "gallery-row-favorite")
                                : (.favorite, "收藏", "v_heart_x24", "gallery-row-favorite"))
        return EhListDialog(title: nil, items: items.map(\.1), icons: items.map(\.2),
                            header: AnyView(header), identifier: "gallery-row-dialog",
                            itemIdentifiers: items.map(\.3),
                            onSelect: { index in
                                switch items[index].0 {
                                case .read:
                                    onClose()
                                    onRead?(gallery)
                                case .download where downloaded:
                                    Task { await prepareRemoval() }
                                case .download:
                                    onClose()
                                    onDownload(gallery)
                                case .favorite:
                                    onClose()
                                    onFavorite(gallery)
                                }
                            },
                            onCancel: onClose)
    }

    private func prepareRemoval() async {
        let manager = AppDownloadRuntime.manager
        let root = manager.finishedDeletionRoot
        let tasks = await manager.getAllTasks()
        guard let task = tasks.first(where: { $0.gallery.gid == gallery.gid }),
              root.path == manager.finishedDeletionRoot.path else {
            onClose()
            return
        }
        removal = (task.recordIdentity, root)
    }

    private var header: some View {
        VStack(spacing: 0) {
            // title_text: 18sp, centred, at most three lines, 6dp from the top.
            Button {
                GalleryActionService.shared.copyGalleryText(title)
                EhToast.info("标题文本已复制")
            } label: {
                Text(title)
                    .font(.system(size: 18))
                    .foregroundStyle(EhColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, minHeight: EhDialogMetrics.rowHeight)
                    .padding(.top, 6)
                    .padding(.horizontal, EhDialogMetrics.padding)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("gallery-row-dialog-title")
            HStack(alignment: .top, spacing: 0) {
                Button { onClose(); onOpen?(gallery) } label: {
                    EhCoverThumbnail(url: gallery.thumb, size: CGSize(width: 80, height: 120), cornerRadius: 0)
                        .frame(width: 80, height: 120)
                        .clipped()
                }
                .buttonStyle(.plain)
                .disabled(onOpen == nil)
                .accessibilityLabel("查看详情")
                .accessibilityIdentifier("gallery-row-dialog-thumb")
                ScrollView {
                    GalleryTagChipGroup(gallery: gallery,
                                        onTag: onTag.map { search in { tag in onClose(); search(tag) } })
                }
                .frame(height: 120)
            }
            .padding(.horizontal, EhDialogMetrics.padding)
        }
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

/// The tag selector (TagSelectorActivity) and, on macOS, the search panel's sheet.
private struct SearchPresentations<Panel: View>: ViewModifier {
    @Binding var showsTagSelector: Bool
    @Binding var showsPanelSheet: Bool
    let onTags: ([String]) -> Void
    @ViewBuilder let panel: () -> Panel

    func body(content: Content) -> some View {
        content
            // TagSelectorActivity: a full-window scene, not a sheet.
            .ehActivity(isPresented: $showsTagSelector) {
                TagSelectorView(confirmLabel: "搜索", onConfirm: onTags)
            }
            #if os(macOS)
            .sheet(isPresented: $showsPanelSheet, content: panel)
            #endif
    }
}

/// A Done key over the keyboard: it only hides the keyboard (the page-range fields have no
/// return key); the SearchBar keeps its search state. Only while this list is searching: a
/// retained list under another scene would otherwise put 完成 over every keyboard in the
/// window (dialogs included).
private struct KeyboardDoneToolbar: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        content.toolbar {
            if isShown {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                        to: nil, from: nil, for: nil)
                    }
                }
            }
        }
        #else
        content
        #endif
    }
}

#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
private enum StandaloneListFixture: Hashable {
    case route

    static let enabled = ProcessInfo.processInfo.environment["EH_FIXTURE_STANDALONE_LIST"] == "1"

    @MainActor static var page: some View {
        let mode: GalleryListRequest.Source = ProcessInfo.processInfo.environment["EH_FIXTURE_LIST_JUMP"] == "1"
            ? .search(keyword: "neutral route") : .home
        return GalleryListView(mode: mode, isPushed: true)
            .task {
                AppSettings.shared.defaultFavSlot = -2
                AppSettings.shared.hasDefaultDownloadLabel = false
                try? EhDatabase.shared.insertDownloadLabel("Fixture download label")
            }
    }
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
    func prependLoadedGalleries(_ galleries: [GalleryInfo]) -> Int {
        let unique = uniqueGalleries(galleries, excluding: loadedGalleries)
        if !unique.isEmpty { loadedGalleries.insert(contentsOf: unique, at: 0) }
        return unique.count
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

    private func fetchImageSearch(_ query: ImageSearchQuery) async throws -> GalleryListResult {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled { return try await EhOfflineUIFixture.imageSearchResponse(query) }
        #endif
        return try await EhAPI.shared.imageSearch(
            imageData: query.imageData, filename: query.filename, useSimilarity: query.useSimilarity,
            onlyCovers: query.onlyCovers, searchExpunged: query.showExpunged)
    }

    var isLoading = false
    var errorMessage: String?
    /// The site said this account watches no tags (GalleryListParser), which picks
    /// the subscription empty text (GalleryListScene.onGetGalleryListSuccess).
    var noWatchedTags = false
    var hasMore = false
    var totalPages = 0 // 总页数 (对齐 Android mHelper.mPages)
    var showJumpDialog = false // 跳页对话框 (对齐 Android showGoToDialog)
    /// SearchNav's 找到 N 个结果, shown by the date jump selector.
    private(set) var resultCount: String?
    /// The page shown at the top, for 跳页's hint (getPageForTop).
    var pageForTop: Int { currentPage }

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
    /// The first loaded page and the site's link to the page before it: a list that starts
    /// after its first page (go to, a date jump) loads that page on a pull at the top.
    @ObservationIgnored private var headPage = 0
    @ObservationIgnored private var headPrevHref: String?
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
        guard !isLoading else { return }
        startFirstPage(mode: mode, useCache: true)
    }

    private func startFirstPage(mode: GalleryListRequest.Source, useCache: Bool) {
        let plan = firstPagePlan(mode: mode, clearRows: false)
        if useCache, let key = plan.cacheKey,
           let cached = GalleryCache.shared.getListResult(forKey: key), !cached.galleries.isEmpty {
            replaceLoadedGalleries(cached.galleries)
            hasMore = cached.hasMore
            totalPages = cached.totalPages ?? 0
            prevHref = cached.prevHref
            nextHref = cached.nextHref
            isLoading = false
            return
        }

        Task {
            let fetch = Task { await execute(plan) }
            let timeout = Task {
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                guard plan.epoch == listEpoch, isLoading, !hasLoadedGalleries else { return }
                listEpoch &+= 1
                fetch.cancel()
                isLoading = false
                errorMessage = "网络请求超时。检查网络或 VPN 设置后重试。"
            }
            await fetch.value
            timeout.cancel()
        }
    }

    /// Keep workspaces, queries and local rows; only clear account-owned data.
    @discardableResult
    func retireAccountRows(mode: GalleryListRequest.Source) -> Bool {
        if case .favorites = mode {
            listEpoch &+= 1
            isLoading = false
            errorMessage = nil
            hasMore = false
            nextHref = nil
            prevHref = nil
            replaceLoadedGalleries([])
            return true
        }
        for index in loadedGalleries.indices where loadedGalleries[index].favoriteSlot >= 0 {
            loadedGalleries[index].favoriteSlot = -1
        }
        return false
    }

    func reloadFavoriteSearch(mode: GalleryListRequest.Source) {
        startFirstPage(mode: mode, useCache: true)
    }

    func refresh(mode: GalleryListRequest.Source) {
        if let key = currentCacheKey { GalleryCache.shared.removeListResult(forKey: key) }
        startFirstPage(mode: mode, useCache: false)
    }

    /// 异步刷新 — 用于 .refreshable ，等待网络请求完成后才结束下拉动画
    ///
    /// ContentLayout.onRefresh: with rows that start after the first page, the pull loads the
    /// page before them and puts it above (GalleryListHelper TYPE_PREVIOUS_PAGE_KEEP_POS);
    /// only on the first page does it reload the list.
    func refreshAsync(mode: GalleryListRequest.Source) async {
        if !loadedGalleries.isEmpty, let plan = previousPagePlan(mode: mode) {
            await execute(plan)
            return
        }
        if let key = currentCacheKey { GalleryCache.shared.removeListResult(forKey: key) }
        await execute(firstPagePlan(mode: mode, clearRows: false))
    }

    private func previousPagePlan(mode: GalleryListRequest.Source) -> ListPlan? {
        guard !isLoading else { return nil }
        let descriptor = listRequestDescriptor(for: mode)
        let site = AppSettings.shared.gallerySite
        if let prev = headPrevHref {
            let href: String?
            switch mode {
            case .toplist: href = EhURL.topListNavigationUrl(prev)
            case .imageSearch: href = EhURL.imageSearchNavigationURL(prev, site: site)?.absoluteString
            default: href = prev
            }
            if let href {
                return makePlan(url: href, source: descriptor.source, writes: .prepend, cursor: .hrefOnly)
            }
        }
        guard headPage > 0 else { return nil }
        return makePlan(url: descriptor.pageURL(headPage - 1, site: site), source: descriptor.source,
                        writes: .prepend, cursor: .page(headPage - 1))
    }

    func performSearch(query: String, filters: GalleryListRequest.Filters, recordsHistory: Bool = true) {
        let query = ListUrlBuilder.sanitizeKeyword(query)
        if recordsHistory && !query.isEmpty { addSearchToHistory(query) }
        let source: GalleryListRequest.Source = query.isEmpty ? .home : .search(keyword: query)
        replaceList(source: source, query: query, filters: filters)
    }

    @discardableResult
    func applyQuickSearchSnapshot(_ preset: GalleryBrowseSearch) -> Task<Void, Never> {
        let source = workspaceRoute?.request(extra: preset.query, filters: preset.initialFilters).source
            ?? GalleryListRequest.Source.search(keyword: preset.query)
        return replaceList(source: source, query: preset.query, filters: preset.initialFilters)
    }

    /// MODE_IMAGE_SEARCH: the first page uploads the image; later pages follow its cursor.
    func performImageSearch(_ query: ImageSearchQuery) {
        replaceList(source: .imageSearch(query), query: "", filters: .init())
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
        querySession.commit(query, filters: filters)
        let plan = firstPagePlan(mode: source, clearRows: true)
        return Task { await execute(plan) }
    }

    @discardableResult
    func applyQuickSearch(
        _ preset: GalleryBrowseSearch, storedCategory: Int, legacyAdvanced: Bool
    ) -> Task<Void, Never> {
        querySession.commit(preset.query, filters: preset.initialFilters)
        let url = preset.standaloneURL(site: AppSettings.shared.gallerySite, storedCategory: storedCategory,
                                       legacyAdvanced: legacyAdvanced)
        return startJump(url, source: .search(keyword: preset.query), cursor: .page(0), markFavoriteSync: false)
    }

    func loadMore(mode: GalleryListRequest.Source) async {
        guard !isLoading, hasMore else { return }
        let descriptor = listRequestDescriptor(for: mode)
        let href: String?
        if case .toplist = mode { href = nextHref.flatMap(EhURL.topListNavigationUrl) }
        else if case .imageSearch = mode {
            href = nextHref.flatMap { EhURL.imageSearchNavigationURL($0, site: AppSettings.shared.gallerySite) }?
                .absoluteString
            guard href != nil else {
                hasMore = false
                return
            }
        }
        else { href = nextHref }

        let nextPage = currentPage + 1
        let plan = makePlan(url: href ?? descriptor.pageURL(nextPage, site: AppSettings.shared.gallerySite),
                            source: descriptor.source, writes: .append,
                            cursor: href == nil ? .page(nextPage) : .cursorPage)
        await execute(plan)
    }

    /// A manual page selection replaces rows; it is never an append.
    func goToPage(_ page: Int, mode: GalleryListRequest.Source) {
        guard page >= 0 && page < totalPages else { return }
        let descriptor = listRequestDescriptor(for: mode)
        startJump(descriptor.pageURL(page, site: AppSettings.shared.gallerySite), source: descriptor.source,
                  cursor: .page(page), markFavoriteSync: page == 0)
    }

    @discardableResult
    func goToDate(_ date: Date, mode: GalleryListRequest.Source) -> Task<Void, Never>? {
        let descriptor = listRequestDescriptor(for: mode)
        let site = AppSettings.shared.gallerySite
        if case .favorites = mode {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            guard let url = descriptor.favoritesDateURL(day: formatter.string(from: date), site: site) else { return nil }
            return startJump(url, source: descriptor.source, cursor: .hrefOnly, markFavoriteSync: false)
        }
        guard let base = descriptor.dateSeekBaseURL(site: site) else { return nil }
        let separator = base.contains("?") ? "&" : "?"
        let url = "\(base)\(separator)next=\(Int(date.timeIntervalSince1970))"
        return startJump(url, source: descriptor.source, cursor: .seek)
    }

    @discardableResult
    func goToFavoritesHref(_ href: String, mode: GalleryListRequest.Source) -> Task<Void, Never> {
        startJump(href, source: listRequestDescriptor(for: mode).source, cursor: .hrefOnly)
    }

    @discardableResult
    func goToJump(_ appendParam: String, mode: GalleryListRequest.Source) -> Task<Void, Never> {
        startJump(buildJumpUrl(appendParam, mode: mode), source: listRequestDescriptor(for: mode).source, cursor: .seek)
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

    private enum ListWrites {
        case replace
        case append
        case prepend
    }

    private enum ListCursor {
        case page(Int)
        case cursorPage
        case seek
        case hrefOnly

        func allowsNext(_ result: GalleryListResult, source: GalleryListRequest.Source) -> Bool {
            switch self {
            case .hrefOnly: return result.nextHref != nil
            case .seek: return result.nextHref != nil || (result.nextPage ?? 0) > 0
            case .cursorPage:
                return result.pages < 0 ? result.nextHref != nil : (result.nextPage ?? 0) > 0
            case .page(let number):
                if case .popular = source { return false }
                if case .favorites = source { return result.nextHref != nil }
                return result.pages < 0 ? result.nextHref != nil : (result.nextPage ?? 0) > number
            }
        }
    }

    private struct ListPlan {
        let epoch: UInt64
        let source: GalleryListRequest.Source
        let writes: ListWrites
        let cursor: ListCursor
        let scopedURL: String
        let query: String
        let filters: GalleryListRequest.Filters
        let account: CloudFavoriteContext?
        let cacheKey: String?
        let markFavoriteSync: Bool
    }

    private func firstPagePlan(mode: GalleryListRequest.Source, clearRows: Bool) -> ListPlan {
        let descriptor = listRequestDescriptor(for: mode)
        let key = listRequest == nil ? descriptor.cacheKey(page: 0) : nil
        return makePlan(url: descriptor.pageURL(0, site: AppSettings.shared.gallerySite), source: descriptor.source,
                        writes: .replace, cursor: .page(0),
                        clearRows: clearRows, cacheKey: key, markFavoriteSync: true)
    }

    @discardableResult
    private func startJump(_ url: String, source: GalleryListRequest.Source, cursor: ListCursor,
                           markFavoriteSync: Bool = true) -> Task<Void, Never> {
        let plan = makePlan(url: url, source: source, writes: .replace,
                            cursor: cursor, clearRows: true, markFavoriteSync: markFavoriteSync)
        return Task { await execute(plan) }
    }

    private func makePlan(url: String, source: GalleryListRequest.Source, writes: ListWrites, cursor: ListCursor,
                          clearRows: Bool = false, cacheKey: String? = nil, markFavoriteSync: Bool = false) -> ListPlan {
        listEpoch &+= 1
        isLoading = true
        errorMessage = nil
        currentMode = source
        if case .replace = writes {
            prevHref = nil
            nextHref = nil
            headPrevHref = nil
            headPage = 0
            hasMore = false
            currentPage = 0
            currentCacheKey = cacheKey
            if clearRows {
                replaceLoadedGalleries([])
                totalPages = 0
            }
        }
        let query = searchText
        let filters = currentFilters
        // An image search's upload URL is not a list URL a workspace could rescope.
        let scopedURL: String
        if case .imageSearch = source { scopedURL = url } else {
            scopedURL = workspaceRoute?.preservingScope(of: url, extra: query, filters: filters,
                                                        site: AppSettings.shared.gallerySite) ?? url
        }
        return ListPlan(epoch: listEpoch, source: source, writes: writes, cursor: cursor, scopedURL: scopedURL,
                        query: query, filters: filters, account: GalleryActionService.shared.cloudFavoriteContext,
                        cacheKey: cacheKey, markFavoriteSync: markFavoriteSync)
    }

    private func execute(_ plan: ListPlan) async {
        guard plan.epoch == listEpoch else { return }
        do {
            try checkListCancellation(plan)
            let result: GalleryListResult
            if case .imageSearch(let query) = plan.source, plan.scopedURL.contains("image_lookup.php") {
                result = try await fetchImageSearch(query)
            } else {
                result = try await fetchListResponse(plan.scopedURL)
            }
            guard plan.epoch == listEpoch else { return }
            try checkListCancellation(plan)
            publish(result, from: plan)
        } catch {
            guard plan.epoch == listEpoch else { return }
            isLoading = false
            guard !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            let message = EhError.localizedMessage(for: error)
            // ContentLayout.onGetException: with rows shown the error is a toast and the rows stay.
            if hasLoadedGalleries {
                EhToast.failure(message)
            } else {
                errorMessage = message
            }
        }
    }

    private func checkListCancellation(_ plan: ListPlan) throws {
        try Task.checkCancellation()
        if let account = plan.account, account != GalleryActionService.shared.cloudFavoriteContext {
            throw CancellationError()
        }
    }

    private func publish(_ result: GalleryListResult, from plan: ListPlan) {
        switch plan.writes {
        case .replace:
            replaceLoadedGalleries(result.galleries)
            headPrevHref = result.prevHref
            if case .page(let page) = plan.cursor { headPage = page }
        case .prepend:
            prependLoadedGalleries(result.galleries)
            headPrevHref = result.prevHref
            headPage = 0
            if case .page(let page) = plan.cursor { headPage = page }
            isLoading = false
            return
        case .append:
            if appendLoadedGalleries(result.galleries) == 0 && !result.galleries.isEmpty {
                hasMore = false
                nextHref = nil
                isLoading = false
                return
            }
        }
        if case .page(let page) = plan.cursor { currentPage = page }
        if case .replace = plan.writes { noWatchedTags = result.noWatchedTags }
        totalPages = result.pages
        if case .replace = plan.writes { resultCount = result.resultCount }
        prevHref = result.prevHref
        hasMore = plan.cursor.allowsNext(result, source: plan.source)
        nextHref = hasMore ? result.nextHref : nil
        if plan.markFavoriteSync { recordFavoriteSyncIfNeeded(mode: plan.source) }
        if let key = plan.cacheKey {
            GalleryCache.shared.putListResult(.init(galleries: loadedGalleries, hasMore: hasMore,
                nextPage: hasMore ? result.nextPage : nil, totalPages: totalPages,
                prevHref: prevHref, nextHref: nextHref), forKey: key)
        }
        isLoading = false
    }

    private func listRequestDescriptor(for mode: GalleryListRequest.Source) -> GalleryListRequest {
        if case .imageSearch = mode { return .init(source: mode) }
        return workspaceRoute?.request(extra: searchText, filters: currentFilters)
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

#Preview {
    GalleryListView(mode: .home)
}

