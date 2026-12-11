//
//  FavoritesScene.swift
//  ehviewer apple
//
//  Android FavoritesScene (docs/android-spec/library.md §A): the list fills the
//  page under a floating SearchBar card titled with the 收藏夹, the FAB column
//  holds every action, and the 收藏夹 list is a right drawer opened by a swipe
//  from the right edge. FavoritesSceneModel owns the state.
//

#if os(iOS)
import SwiftUI
import EhModels
import EhSettings

struct FavoritesScene: View {
    @State private var model: FavoritesSceneModel
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ehWorkspaceBackRequest) private var backRequest
    @Environment(\.ehDownloadSetupNavigation) private var downloadSetup
    @Environment(\.ehTabBarScrollVisibility) private var chromeVisibility
    @Environment(\.galleryViewportSize) private var viewport
    @Environment(\.displayScale) private var displayScale
    @AppStorage(AppSettings.detailCardWidthKey) private var detailCardWidth = 0
    @State private var paneWidth: CGFloat = 0
    @State private var fieldFocus = false
    @State private var suggestionHeight: CGFloat = 0
    @State private var fastScrollCaptures: Set<UUID> = []
    @State private var pageJumpText = ""
    @State private var isLoadingMore = false
    @State private var isPullRefreshing = false

    init(workspaceRoute: TagWorkspaceRoute? = nil) {
        _model = State(initialValue: FavoritesSceneModel(workspaceRoute: workspaceRoute))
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
        .overlay { dialogLayer }
        .alert("删除收藏", isPresented: isShowing(.delete)) {
            Button("取消", role: .cancel) { model.cancelModify() }
            Button("确定") { model.confirmDelete() }
        } message: {
            Text("删除 \(model.modifyCount) 项收藏？")
        }
        .alert("跳页", isPresented: isShowing(.pageJump)) {
            TextField(model.pageJumpHint, text: $pageJumpText)
                .keyboardType(.numberPad)
                .accessibilityIdentifier("favorites-page-jump-field")
            Button("取消", role: .cancel) {}
            Button("确定") { model.jump(toPage: pageJumpText) }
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

    private func isShowing(_ dialog: FavoritesSceneModel.Dialog) -> Binding<Bool> {
        Binding(get: { model.dialog == dialog },
                set: { if !$0 && model.dialog == dialog { model.dialog = nil } })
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
            EhFabItem(id: "go-to", symbol: "arrow.up.arrow.down", label: "跳页", isHidden: selecting) {
                model.goTo()
            },
            EhFabItem(id: "refresh", symbol: "arrow.clockwise", label: "刷新", isHidden: selecting) {
                model.isFabExpanded = false
                model.refresh()
            },
            EhFabItem(id: "download", symbol: "arrow.down.to.line", label: "下载", isHidden: !selecting) {
                model.download(using: downloadSetup)
            },
            EhFabItem(id: "delete", symbol: "trash", label: "删除", isHidden: !selecting) {
                model.askDelete()
            },
            EhFabItem(id: "move", symbol: "folder", label: "移动收藏", isHidden: !selecting) {
                model.askMove()
            },
            EhFabItem(id: "random", symbol: "shuffle", label: "随机打开", isHidden: selecting) {
                model.randomAll()
            },
            // The same icon mirrored (scaleX = -1): random from the loaded rows.
            EhFabItem(id: "random-page", symbol: "shuffle", label: "从当前页随机打开", mirrored: true,
                      isHidden: selecting) {
                model.randomFromPage()
            },
            EhFabItem(id: "sort", symbol: "line.3.horizontal.decrease", label: "排序", isHidden: selecting) {
                model.showSort()
            },
            // v_check ↔ v_check_all as everything gets checked.
            EhFabItem(id: "select-all", symbol: allChecked ? "checklist.checked" : "checkmark",
                      label: allChecked ? "全取消" : "全选", isHidden: !selecting) {
                model.selectAll()
            },
        ]
    }

    // MARK: - Content (ContentLayout)

    @ViewBuilder
    private var content: some View {
        let rows = model.rows
        if rows.isEmpty {
            if model.isLoading || model.isWorking {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("favorites-progress")
            } else {
                tip
            }
        } else {
            Group {
                if AppSettings.shared.listMode == .grid {
                    waterfall(rows)
                } else {
                    cardList(rows)
                }
            }
            .overlay(alignment: .top) {
                // SwipeRefreshLayout's header while a refresh or a batch change runs over shown rows.
                if (model.isLoading && !isLoadingMore && !isPullRefreshing) || model.isWorking {
                    ProgressView()
                        .padding(10)
                        .background(EhColor.card, in: Circle())
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        .padding(.top, EhSearchBarMetrics.contentTopInset + 8)
                        .accessibilityIdentifier("favorites-refreshing")
                }
            }
        }
    }

    /// The empty or error tip; tapping it refreshes (ContentLayout.java:364).
    private var tip: some View {
        let text = model.errorText.map { $0.isEmpty ? "奇怪的错误" : $0 } ?? "什么都没有找到"
        return Button { model.refresh() } label: {
            EhContentTip(symbol: "text.magnifyingglass", text: text)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("favorites-tip")
    }

    /// One RecyclerView of gallery cards: the detail-card columns, one on phones.
    private func cardList(_ rows: [GalleryInfo]) -> some View {
        let metrics = GalleryDetailGridMetrics(
            paneWidth: paneWidth, viewport: viewport ?? CGSize(width: paneWidth, height: paneWidth),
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
            pagination
        }
        .scrollPosition(id: $model.scrollAnchor, anchor: .top)
        .ehReflowAnchor($model.scrollAnchor, width: paneWidth, lastID: rows.last?.gid)
        .modifier(FavoritesListBehavior(rowCount: rows.count, refresh: pullRefresh))
        .accessibilityIdentifier("favorites-list")
    }

    /// TYPE_GRID: the covers in the waterfall.
    private func waterfall(_ rows: [GalleryInfo]) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                GalleryWaterfallView(galleries: rows, thumbnailSize: AppSettings.shared.thumbSize) { gallery, size in
                    GalleryWaterfallCover(gallery: gallery, size: size)
                        .overlay { checkedOverlay(gallery) }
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
                          isFavourited: false)
            .overlay { checkedOverlay(gallery) }
            .modifier(FavoritesRowInput(model: model, gallery: gallery))
            .accessibilityElement(children: .contain)
            .modifier(FavoritesRowAccessibility(model: model, gallery: gallery))
    }

    /// CardView.Reactive: a checked card takes content_activated (grey_300 / grey_600).
    @ViewBuilder
    private func checkedOverlay(_ gallery: GalleryInfo) -> some View {
        if model.isChecked(gallery) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Self.activated)
                .allowsHitTesting(false)
        }
    }

    private static let activated = Color.ehDynamic(light: 0x000000, lightAlpha: 0.12,
                                                   dark: 0xFFFFFF, darkAlpha: 0.2)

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
            // Toolbar titled 收藏夹 with one action, the heart box (menu/drawer_favorites.xml).
            HStack(spacing: EhSpacing.meta) {
                Text("收藏夹")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(EhColor.label)
                Spacer()
                Button { model.dialog = .defaultSlot } label: {
                    Image(systemName: "heart.square")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(EhColor.accent)
                .accessibilityLabel("默认收藏夹")
                .accessibilityIdentifier("favorites-default-slot")
            }
            .padding(.horizontal, EhSpacing.page)
            .padding(.top, 14)
            .padding(.bottom, 10)
            EhHairline()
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

    /// item_drawer_favorites.xml: the name and the count, divided by DividerItemDecoration.
    private func drawerRow(slot: Int, count: Int) -> some View {
        VStack(spacing: 0) {
            Button { model.chooseSlot(slot) } label: {
                HStack(spacing: 16) {
                    Text(model.name(of: slot))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(count)")
                }
                .font(.system(size: 16))
                .foregroundStyle(EhColor.label)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(slot == model.slot ? .isSelected : [])
            .accessibilityIdentifier("favorites-slot-\(slot)")
            EhHairline()
        }
    }

    // MARK: - Dialogs

    @ViewBuilder
    private var dialogLayer: some View {
        switch model.dialog {
        case .move:
            FavoritesChoiceDialog(title: "移动收藏", items: model.moveItems, identifier: "favorites-move",
                                  onSelect: { model.move(toItem: $0) }, onCancel: { model.cancelModify() })
        case .sort:
            FavoritesChoiceDialog(title: "排序", items: ["按收藏时间", "按上传时间"], checked: model.sortChecked,
                                  identifier: "favorites-sort",
                                  onSelect: { model.chooseSort(item: $0) }, onCancel: { model.dialog = nil })
        case .defaultSlot:
            FavoritesChoiceDialog(title: "默认收藏夹", items: model.defaultSlotItems,
                                  identifier: "favorites-default-slot-dialog",
                                  onSelect: { model.chooseDefaultSlot(item: $0) }, onCancel: { model.dialog = nil })
        case .dateJump:
            FavoritesDateJumpDialog(resultCount: model.resultCount,
                                    onJump: { model.jump(append: $0) }, onCancel: { model.dialog = nil })
        case .delete, .pageJump, nil:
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

    func body(content: Content) -> some View {
        content
            .ehTabBarAutoHide(fillsWindow: true)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await refresh() }
            .ehWorkspaceFastScroll(.favorites, enabled: rowCount > 1)
    }
}

// MARK: - AlertDialog lists

/// AlertDialog.setItems / setSingleChoiceItems: a title over one row per item.
/// Tapping outside cancels it.
private struct FavoritesChoiceDialog: View {
    let title: String
    let items: [String]
    /// Single choice: the checked row; nil is a plain list.
    var checked: Int? = nil
    let identifier: String
    let onSelect: (Int) -> Void
    let onCancel: () -> Void

    var body: some View {
        FavoritesDialogFrame(identifier: identifier, onCancel: onCancel) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(EhColor.label)
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 12)
                ViewThatFits(in: .vertical) {
                    rows
                    ScrollView { rows }
                }
                .padding(.bottom, 8)
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                Button { onSelect(index) } label: {
                    HStack(spacing: 24) {
                        if let checked {
                            Image(systemName: index == checked ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(index == checked ? EhColor.accent : EhColor.secondaryLabel)
                        }
                        Text(items[index])
                            .font(.system(size: 16))
                            .foregroundStyle(EhColor.label)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 24)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == checked ? .isSelected : [])
                .accessibilityIdentifier("\(identifier)-item-\(index)")
            }
        }
    }
}

/// gallery_list_date_jump_dialog.xml → JumpDateSelector: date nodes or a date picker,
/// the toggle between them, and 立即跳转.
private struct FavoritesDateJumpDialog: View {
    let resultCount: String?
    let onJump: (String) -> Void
    let onCancel: () -> Void

    @State private var picksDate = false
    @State private var node: String?
    @State private var date = Date()

    /// The radio buttons and their `jump=` values.
    private static let nodes: [(value: String, title: String)] = [
        ("1d", "昨天"), ("3d", "三天前"), ("1w", "一周前"), ("2w", "两周前"),
        ("1m", "一个月前"), ("6m", "半年前"), ("1y", "一年前"), ("2y", "两年前"),
    ]

    /// The picker's range: 2007-04-20 to today.
    private static let earliest = DateComponents(calendar: .current, year: 2007, month: 4, day: 20).date ?? .distantPast

    var body: some View {
        FavoritesDialogFrame(identifier: "favorites-date-jump", onCancel: onCancel) {
            VStack(alignment: .leading, spacing: 12) {
                Text("跳转选择器")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(EhColor.label)
                if let resultCount, !resultCount.isEmpty {
                    Text("找到 \(resultCount) 个结果")
                        .font(.system(size: 14))
                        .foregroundStyle(EhColor.secondaryLabel)
                }
                if picksDate {
                    DatePicker("", selection: $date, in: Self.earliest...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .accessibilityIdentifier("favorites-date-jump-picker")
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), alignment: .leading)], spacing: 4) {
                        ForEach(Self.nodes, id: \.value) { option in
                            Button { node = option.value } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: node == option.value ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(node == option.value ? EhColor.accent : EhColor.secondaryLabel)
                                    Text(option.title)
                                        .foregroundStyle(node == option.value ? EhColor.accent : EhColor.label)
                                }
                                .font(.system(size: 15))
                                .frame(minHeight: 40)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(node == option.value ? .isSelected : [])
                            .accessibilityIdentifier("favorites-date-jump-\(option.value)")
                        }
                    }
                }
                HStack(spacing: 8) {
                    Spacer()
                    Button(picksDate ? "选择节点" : "选择日期") { picksDate.toggle() }
                        .accessibilityIdentifier("favorites-date-jump-mode")
                    Button("立即跳转") { onJump(append) }
                        .accessibilityIdentifier("favorites-date-jump-go")
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(EhColor.accent)
                .buttonStyle(.plain)
            }
            .padding(24)
        }
    }

    /// buildJumpParamAndGoto: `seek=Y-M-D` from the picker, `jump=<node>` otherwise;
    /// no node chosen is an empty append, which does nothing.
    private var append: String {
        if picksDate {
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return String(format: "seek=%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        return node.map { "jump=\($0)" } ?? ""
    }
}

/// A centred dialog card over a dimmed page; a tap outside or Escape cancels it.
private struct FavoritesDialogFrame<Content: View>: View {
    let identifier: String
    let onCancel: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onCancel)
                .accessibilityHidden(true)
            content()
                .frame(maxWidth: 400, alignment: .leading)
                .background(EhColor.sheetBackground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .shadow(color: .black.opacity(0.24), radius: 12, y: 4)
                .padding(.horizontal, 24)
                .padding(.vertical, 40)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityIdentifier(identifier)
                .accessibilityAction(.escape, onCancel)
        }
    }
}
#endif
