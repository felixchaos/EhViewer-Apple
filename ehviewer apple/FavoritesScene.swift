//
//  FavoritesScene.swift
//  ehviewer apple
//
//  Android FavoritesScene (docs/android-spec/library.md §A): the list fills the
//  page under a floating SearchBar card titled with the 收藏夹, the FAB column
//  holds every action, and the 收藏夹 list is a right drawer opened by a swipe
//  from the right edge. FavoritesSceneModel owns the state.
//

import SwiftUI
#if os(iOS)
import EhModels
import EhSettings

struct FavoritesScene: View {
    @State private var model: FavoritesSceneModel
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ehWorkspaceBackRequest) private var backRequest
    @Environment(\.ehDownloadStart) private var downloadSetup
    @Environment(\.ehTabBarScrollVisibility) private var chromeVisibility
    @Environment(\.ehWindowMetrics) private var windowMetrics
    @Environment(\.displayScale) private var displayScale
    @AppStorage(AppSettings.detailCardWidthKey) private var detailCardWidth = 0
    @State private var paneWidth: CGFloat = 0
    @State private var fieldFocus = false
    @State private var suggestionHeight: CGFloat = 0
    @State private var fastScrollCaptures: Set<UUID> = []
    @State private var pageJumpText = ""
    @State private var isLoadingMore = false
    @State private var isPullRefreshing = false
    @AppStorage(EhLibraryGuide.collections.rawValue) private var showsCollectionsGuide = true

    init() {
        _model = State(initialValue: FavoritesSceneModel())
    }

    /// The local list and the drawer's count are read only while the page is on screen.
    private var isObserving: Bool { workspaceIsActive && scenePhase == .active }

    /// SearchBarMover: scrolling down moves the card away; search keeps it.
    private var isChromeHidden: Bool {
        !model.isSearching && !model.rows.isEmpty && chromeVisibility?.fillsWindow == true
    }

    /// The drawer is locked while selecting (onIntoCustomChoice) and while the fast
    /// scroller is dragged (onStartDragHandler).
    private var canOpenDrawer: Bool {
        workspaceIsActive && model.canOpenDrawer && fastScrollCaptures.isEmpty
    }

    var body: some View {
        EhListSceneFrame(
            isChromeHidden: isChromeHidden, isFabExpanded: $model.isFabExpanded, fabItems: fabItems,
            fabPrimaryAction: { model.primaryFab() },
            fabPrimaryLabel: model.isSelecting ? "退出选择" : "更多操作",
            // onIntoCustomChoice: the column stays open while selecting.
            fabAutoCancel: !model.isSelecting,
            // Favorites keeps its primary FAB while scrolling (no hideActionFab).
            hidesFabOnScroll: false,
            content: { content },
            card: { searchCard }
        )
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { paneWidth = $0 }
        .ehGalleryDestination(item: $model.openedGallery)
        .ehWorkspaceBatchSelection(model.isSelecting)
        .ehWorkspaceLocalBack(model.handlesBack)
        .onChange(of: backRequest) { _, _ in
            guard workspaceIsActive else { return }
            model.back()
        }
        .ehFastScrollCapture(in: $fastScrollCaptures)
        .rightDrawer(isOpen: $model.isDrawerOpen, allowsEdgeOpening: canOpenDrawer) { drawer }
        .ehWindowOverlay(isPresented: model.dialog != nil) { dialogLayer }
        .onChange(of: showsCollectionsGuide, initial: true) { _, shown in model.isGuideShown = shown }
        .ehWindowOverlay(isPresented: showsCollectionsGuide) {
            // guideCollections: once, then 知道了 opens the 收藏夹 drawer.
            EhShowcaseGuide(title: "收藏夹", text: "从右侧滑动来选择收藏夹", identifier: "favorites-guide") {
                showsCollectionsGuide = false
                model.isDrawerOpen = true
            }
        }
        .ehCompactHeader()
        .task { model.start() }
        .task(id: model.localQuery(active: isObserving)) {
            guard let query = model.localQuery(active: isObserving) else { return }
            await model.observeLocal(query)
        }
        .task(id: isObserving) {
            guard isObserving else { return }
            await model.observeLocalCount()
        }
        .onChange(of: workspaceIsActive) { _, active in model.activeChanged(active) }
        .onChange(of: canOpenDrawer) { _, allowed in
            if !allowed { model.isDrawerOpen = false }
        }
        .onChange(of: model.isSearching) { _, searching in fieldFocus = searching }
        .onChange(of: model.rows.isEmpty) { _, empty in
            // A tip has no list to scroll the card back with.
            if empty && workspaceIsActive { chromeVisibility?.reset() }
        }
        .onChange(of: model.dialog) { _, dialog in
            if dialog == .pageJump { pageJumpText = "" }
        }
        .onChange(of: model.errorText) { _, text in
            // ContentLayout.onGetException: a toast while rows are shown, else the tip.
            if let text, !model.rows.isEmpty { EhToast.failure(text.isEmpty ? "奇怪的错误" : text) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .galleryCloudFavoriteChanged)) { notification in
            guard let gid = notification.userInfo?["gid"] as? Int64,
                  let slot = notification.userInfo?["cloudSlot"] as? Int else { return }
            model.cloudFavoriteChanged(gid: gid, slot: slot)
        }
        .onReceive(NotificationCenter.default.publisher(for: AccountProfileStore.sessionDidChange)) { _ in
            model.accountChanged(active: workspaceIsActive)
        }
        .onReceive(NotificationCenter.default.publisher(for: GallerySiteSession.didChange)) { _ in
            model.siteChanged(active: workspaceIsActive)
        }
    }

    // MARK: - SearchBar

    private var searchCard: some View {
        EhSearchBarCard(
            title: model.title,
            isEditing: model.isSearching,
            // v_magnify_x24: enters search.
            restingAction: .init(symbol: "magnifyingglass", label: "搜索", identifier: "search-bar-action"),
            navigationDisabled: model.isSelecting || !workspaceIsActive,
            onTitleTap: { model.enterSearch() },
            onRestingAction: { model.enterSearch() },
            onExitEditing: { model.exitSearch() },
            onClear: { model.draft = "" },
            // onClickRightIcon in search mode: applySearch.
            editingAction: .init(symbol: "magnifyingglass", label: "搜索", identifier: "search-bar-submit"),
            onEditingAction: { model.submitSearch() },
            field: {
                HStack(spacing: 4) {
                    // The hint leads with the magnifier (FavoritesScene's hint ImageSpan).
                    if model.draft.isEmpty { EhSearchHintMagnifier() }
                    EhTokenSearchField(
                        text: $model.draft, tokens: .constant([]), placeholder: model.hint,
                        accessibilityID: "browse-query-field",
                        isFocused: Binding(get: { fieldFocus && workspaceIsActive },
                                           set: { fieldFocus = $0 && workspaceIsActive }),
                        // The field exists only after a tap asked for it.
                        allowsProgrammaticFocus: true,
                        onSubmit: { model.submitSearch() }
                    )
                    .frame(height: 24)
                }
            },
            below: { suggestions }
        )
    }

    /// SearchBar.updateSuggestions: search history, then tag completions.
    @ViewBuilder
    private var suggestions: some View {
        if model.isSearching {
            EhHairline()
            ScrollView {
                GalleryQuerySuggestionRows(
                    query: model.draft, completionText: model.draft, history: model.searchHistory,
                    identifierPrefix: "favorites-query",
                    onRemoveHistory: { model.removeHistory($0) },
                    onPickHistory: { model.pickHistory($0) },
                    onPickTag: { model.pickTag($0) },
                    onOpenLink: nil
                )
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { suggestionHeight = $0 }
            }
            .scrollDismissesKeyboard(.never)
            .frame(height: min(suggestionHeight, 400))
        }
    }

    // MARK: - FAB (scene_favorites.xml:38-120)

    /// The nine secondaries in XML order; normal and selection modes show different ones.
    private var fabItems: [EhFabItem] {
        let selecting = model.isSelecting
        let allChecked = model.isAllChecked
        return [
            EhFabItem(id: "go-to", drawable: "v_go_to_dark_x24", label: "跳页", isHidden: selecting) {
                model.goTo()
            },
            EhFabItem(id: "refresh", drawable: "v_refresh_dark_x24", label: "刷新", isHidden: selecting) {
                model.isFabExpanded = false
                model.refresh()
            },
            EhFabItem(id: "download", drawable: "v_download_dark_x24", label: "下载", isHidden: !selecting) {
                model.download(using: downloadSetup)
            },
            EhFabItem(id: "delete", drawable: "v_delete_dark_x24", label: "删除", isHidden: !selecting) {
                model.askDelete()
            },
            EhFabItem(id: "move", drawable: "v_folder_move_dark_x24", label: "移动收藏", isHidden: !selecting) {
                model.askMove()
            },
            EhFabItem(id: "random", drawable: "v_random_dark_x24", label: "随机打开", isHidden: selecting) {
                model.randomAll()
            },
            // The same icon mirrored (scaleX = -1): random from the loaded rows.
            EhFabItem(id: "random-page", drawable: "v_random_dark_x24", label: "从当前页随机打开", mirrored: true,
                      isHidden: selecting) {
                model.randomFromPage()
            },
            EhFabItem(id: "sort", drawable: "ic_twotone_sort_24", label: "排序", isHidden: selecting) {
                model.showSort()
            },
            // v_check ↔ v_check_all as everything gets checked.
            EhFabItem(id: "select-all", drawable: allChecked ? "v_check_all_dark_x24" : "v_check_dark_x24",
                      label: allChecked ? "全取消" : "全选", isHidden: !selecting) {
                model.selectAll()
            },
        ]
    }

    // MARK: - Content (ContentLayout)

    @ViewBuilder
    private var content: some View {
        let rows = model.rows
        // ContentHelper.refresh / goTo: the progress view replaces the list until the page
        // arrives (REFRESH_TYPE_PROGRESS_VIEW); the next page and a pull keep the list.
        if (model.isLoading && !isLoadingMore && !isPullRefreshing) || model.isWorking {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("favorites-progress")
        } else if rows.isEmpty {
            tip
        } else if AppSettings.shared.listMode == .grid {
            waterfall(rows)
        } else {
            cardList(rows)
        }
    }

    /// The empty or error tip; tapping it refreshes (ContentLayout.java:364).
    private var tip: some View {
        let text = model.errorText.map { $0.isEmpty ? "奇怪的错误" : $0 } ?? "什么都没有找到"
        return EhTip(text: text, identifier: "favorites-tip") { model.refresh() }
    }

    /// One RecyclerView of gallery cards: the detail-card columns, one on phones.
    private func cardList(_ rows: [GalleryInfo]) -> some View {
        let metrics = GalleryDetailGridMetrics(
            paneWidth: paneWidth, window: windowMetrics,
            scale: displayScale, detailSize: detailCardWidth)
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: metrics.spacing),
                                     count: max(1, metrics.columns)), spacing: metrics.spacing) {
                ForEach(rows, id: \.gid) { gallery in
                    card(gallery).id(gallery.gid)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, metrics.inset)
            .padding(.vertical, 4)
            .ehCardGridSafeAreaContent()
            pagination
                .ehCardGridSafeAreaContent()
        }
        .ehCardGridSafeArea()
        .scrollPosition(id: $model.scrollAnchor, anchor: .top)
        .ehReflowAnchor($model.scrollAnchor, width: paneWidth, lastID: rows.last?.gid)
        .modifier(FavoritesListBehavior(rowCount: rows.count, refresh: pullRefresh,
                                        position: .init(ids: rows.map(\.gid), binding: $model.scrollAnchor)))
        .accessibilityIdentifier("favorites-list")
    }

    /// TYPE_GRID: the covers in the waterfall.
    private func waterfall(_ rows: [GalleryInfo]) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                GalleryWaterfallView(galleries: rows, thumbnailSize: AppSettings.shared.thumbSize) { gallery, size in
                    GalleryWaterfallCover(gallery: gallery, size: size)
                        .overlay {
                            // tile_background: a checked tile is overlaid with #7F9C27B0.
                            if model.isChecked(gallery) {
                                EhColor.tileActivated.allowsHitTesting(false)
                            }
                        }
                        .modifier(FavoritesRowInput(model: model, gallery: gallery))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(gallery.suitableTitle(preferJpn: AppSettings.shared.showJpnTitle))
                        .accessibilityAddTraits(.isButton)
                        .modifier(FavoritesRowAccessibility(model: model, gallery: gallery))
                }
                pagination
            }
            .contentShape(Rectangle())
        }
        .modifier(FavoritesListBehavior(rowCount: rows.count, refresh: pullRefresh))
        .accessibilityIdentifier("favorites-waterfall")
    }

    /// FavoritesAdapter (GalleryAdapter with showFavourited = false).
    private func card(_ gallery: GalleryInfo) -> some View {
        EhGalleryListCard(gallery: gallery, preferJpnTitle: AppSettings.shared.showJpnTitle,
                          pages: model.pagesText(gallery),
                          isDownloaded: GalleryStatusCache.shared.isDownloaded(gid: gallery.gid),
                          isFavourited: false, isActivated: model.isChecked(gallery))
            .modifier(FavoritesRowInput(model: model, gallery: gallery))
            .accessibilityElement(children: .contain)
            .modifier(FavoritesRowAccessibility(model: model, gallery: gallery))
    }

    /// SwipeRefreshLayout: pull to refresh, shown by the system's own indicator.
    private func pullRefresh() async {
        isPullRefreshing = true
        await model.refreshAsync()
        isPullRefreshing = false
    }

    /// The next cloud page loads as the end comes near.
    @ViewBuilder
    private var pagination: some View {
        if model.hasMore {
            GalleryWaterfallPagination(pageEnd: model.rows.last?.gid) {
                isLoadingMore = true
                await model.loadMore()
                isLoadingMore = false
            }
        }
    }

    // MARK: - Right drawer (FavoritesScene.onCreateDrawerView)

    private var drawer: some View {
        VStack(spacing: 0) {
            // Toolbar 收藏夹 with one action, 默认收藏夹 (menu/drawer_favorites.xml).
            EhDrawerToolbar(title: "收藏夹") {
                Button { model.dialog = .defaultSlot } label: { EhDrawableIcon("v_heart_box_dark_x24") }
                    .accessibilityLabel("默认收藏夹")
                    .accessibilityIdentifier("favorites-default-slot")
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    drawerRow(slot: FavoritesSceneModel.localSlot, count: model.localCount)
                    drawerRow(slot: FavoritesSceneModel.cloudSlot, count: model.cloudCount)
                    ForEach(0..<10, id: \.self) { slot in
                        drawerRow(slot: slot, count: model.counts[slot])
                    }
                }
            }
            .accessibilityIdentifier("favorites-slot-list")
        }
    }

    /// item_drawer_favorites.xml, divided by DividerItemDecoration.
    private func drawerRow(slot: Int, count: Int) -> some View {
        EhDrawerListRow(title: model.name(of: slot), count: count, isSelected: slot == model.slot,
                        identifier: "favorites-slot-\(slot)") { model.chooseSlot(slot) }
    }

    // MARK: - Dialogs

    @ViewBuilder
    private var dialogLayer: some View {
        switch model.dialog {
        case .move:
            EhListDialog(title: "移动收藏", items: model.moveItems, identifier: "favorites-move",
                         onSelect: { model.move(toItem: $0) }, onCancel: { model.cancelModify() })
        case .sort:
            // FavoriteListSortDialog: setIcon(ic_launcher) + setTitle(order).
            EhListDialog(title: nil, items: ["按收藏时间", "按上传时间"],
                         header: AnyView(EhDialogIconTitle(icon: "AppLogo", title: "排序")),
                         checked: model.sortChecked,
                         identifier: "favorites-sort",
                         onSelect: { model.chooseSort(item: $0) }, onCancel: { model.dialog = nil })
        case .defaultSlot:
            EhListDialog(title: "默认收藏夹", items: model.defaultSlotItems,
                         identifier: "favorites-default-slot-dialog",
                         onSelect: { model.chooseDefaultSlot(item: $0) }, onCancel: { model.dialog = nil })
        case .dateJump:
            GalleryDateJumpDialog(resultCount: model.resultCount, choice: $model.dateJumpChoice,
                                  onJump: { model.jump(append: $0) }, onCancel: { model.dialog = nil })
        case .delete:
            // DeleteDialogHelper: OK only; a tap outside or Back cancels and keeps the selection.
            EhMessageDialog(title: "删除收藏", message: "删除 \(model.modifyCount) 项收藏？",
                            identifier: "favorites-delete-dialog",
                            buttons: [
                                EhDialogButton("确定", identifier: "favorites-delete-confirm") { model.confirmDelete() },
                            ],
                            onCancel: { model.cancelModify() })
        case .pageJump:
            // GoToDialog: the page number, 1 to the page count. OK only; a bad number is
            // shown under the field and the dialog stays open.
            EhTextFieldDialog(title: "跳页", text: $pageJumpText, hint: model.pageJumpHint,
                              error: model.pageJumpError,
                              keyboard: .numberPad, identifier: "favorites-page-jump",
                              fieldIdentifier: "favorites-page-jump-field",
                              buttons: [
                                  EhDialogButton("确定", identifier: "favorites-page-jump-go", dismisses: false) {
                                      model.jump(toPage: pageJumpText)
                                  },
                              ],
                              onCancel: { model.dialog = nil })
        case nil:
            EmptyView()
        }
    }
}

// MARK: - Row input

/// A tap opens the detail or toggles the row while selecting; a long press enters selection.
private struct FavoritesRowInput: ViewModifier {
    let model: FavoritesSceneModel
    let gallery: GalleryInfo

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .gesture(LongPressGesture(minimumDuration: 0.5).exclusively(before: TapGesture()).onEnded { result in
                switch result {
                case .first: model.longPress(gallery)
                case .second: model.tap(gallery)
                }
            })
    }
}

private struct FavoritesRowAccessibility: ViewModifier {
    let model: FavoritesSceneModel
    let gallery: GalleryInfo

    func body(content: Content) -> some View {
        content
            .accessibilityAddTraits(model.isChecked(gallery) ? .isSelected : [])
            .accessibilityIdentifier("favorites-card-\(gallery.gid)")
            .accessibilityAction(named: Text(model.isSelecting ? (model.isChecked(gallery) ? "取消选择" : "选择")
                                             : "查看详情")) {
                model.tap(gallery)
            }
            .accessibilityAction(named: Text("多选")) { model.longPress(gallery) }
    }
}

/// The list's scroll behaviour: the card and tab chrome follow the scroll, pull refreshes,
/// and the fast scroller appears once there is more than one row.
private struct FavoritesListBehavior: ViewModifier {
    let rowCount: Int
    let refresh: @MainActor () async -> Void
    /// The card grid's position binding; the waterfall has none.
    var position: WorkspaceFastScrollPosition? = nil

    func body(content: Content) -> some View {
        content
            .ehTabBarAutoHide(fillsWindow: true)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await refresh() }
            // The handle stays below the SearchBar card (FavoritesScene: gallery_padding_top_search_bar).
            .ehWorkspaceFastScroll(.favorites, enabled: rowCount > 1,
                                   topInset: EhSearchBarMetrics.contentTopInset, position: position)
    }
}

#endif

/// gallery_list_date_jump_dialog.xml → JumpDateSelector: date nodes or a date picker,
/// the toggle between them, and 立即跳转. Favorites and the gallery lists show it for a
/// cursor-paged list (GalleryListScene.showDateJumpDialog, FavoritesScene.showGoToDialog).
struct GalleryDateJumpDialog: View {
    let resultCount: String?
    var identifier = "favorites-date-jump"
    /// The scene keeps its one dialog (jumpSelectorDialog), so it opens on the last choice.
    @Binding var choice: GalleryDateJumpChoice
    let onJump: (String) -> Void
    let onCancel: () -> Void

    private var picksDate: Bool {
        get { choice.picksDate }
        nonmutating set { choice.picksDate = newValue }
    }
    private var node: String? {
        get { choice.node }
        nonmutating set { choice.node = newValue }
    }

    /// The radio buttons and their `jump=` values.
    private static let nodes: [(value: String, title: String)] = [
        ("1d", "昨天"), ("3d", "三天前"), ("1w", "一周前"), ("2w", "两周前"),
        ("1m", "一个月前"), ("6m", "半年前"), ("1y", "一年前"), ("2y", "两年前"),
    ]

    /// The picker's range: 2007-04-20 to today.
    private static let earliest = DateComponents(calendar: .current, year: 2007, month: 4, day: 20).date ?? .distantPast

    var body: some View {
        EhAlertDialog(title: "跳转选择器", identifier: identifier,
                      buttons: [
                          EhDialogButton(picksDate ? "选择节点" : "选择日期",
                                         identifier: "\(identifier)-mode") { picksDate.toggle() },
                          EhDialogButton("立即跳转", identifier: "\(identifier)-go") { onJump(append) },
                      ],
                      onCancel: onCancel) {
            VStack(alignment: .leading, spacing: 12) {
                if let resultCount, !resultCount.isEmpty {
                    Text("找到 \(resultCount) 个结果")
                        .font(.system(size: 14))
                        .foregroundStyle(EhColor.textSecondary)
                }
                if picksDate {
                    DatePicker("", selection: $choice.date, in: Self.earliest...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .accessibilityIdentifier("\(identifier)-picker")
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), alignment: .leading)], spacing: 4) {
                        ForEach(Self.nodes, id: \.value) { option in
                            Button { node = option.value } label: {
                                HStack(spacing: 8) {
                                    EhRadioMark(isOn: node == option.value)
                                    Text(option.title)
                                        .foregroundStyle(node == option.value ? EhColor.accent : EhColor.textPrimary)
                                }
                                .font(.system(size: 15))
                                .frame(minHeight: 40)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(node == option.value ? .isSelected : [])
                            .accessibilityIdentifier("\(identifier)-\(option.value)")
                        }
                    }
                }
            }
            .padding(.horizontal, EhDialogMetrics.padding)
            .padding(.bottom, 8)
        }
    }

    /// buildJumpParamAndGoto: `seek=Y-M-D` from the picker, `jump=<node>` otherwise;
    /// no node chosen is an empty append, which does nothing.
    private var append: String {
        if picksDate {
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: choice.date)
            return String(format: "seek=%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        return node.map { "jump=\($0)" } ?? ""
    }
}

/// JumpDateSelector's state: the mode, the chosen node and the picker's date.
struct GalleryDateJumpChoice: Equatable {
    var picksDate = false
    var node: String?
    var date = Date()
}
