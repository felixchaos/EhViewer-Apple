//
//  DownloadsScene.swift
//  ehviewer apple
//
//  Android DownloadsScene (docs/android-spec/library.md §B): a Toolbar page titled
//  "<标签>(<条数>)" with ▶ ⏸, the sort-filter menu and an overflow menu, the download cards in
//  the detail-card columns, Android's PaginationIndicator, the FabLayout that drives selection
//  and the 下载标签 right drawer. Data and actions live in DownloadsSceneModel.
//

#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import EhModels
import EhDownload
import EhSettings
import EhDatabase

struct DownloadsScene: View {
    @State private var model: DownloadsSceneModel
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ehWorkspaceBackRequest) private var backRequest
    @Environment(\.ehSceneNavigation) private var sceneNavigation
    @Environment(\.galleryViewportSize) private var viewport
    @Environment(\.displayScale) private var displayScale
    @AppStorage(AppSettings.detailCardWidthKey) private var detailCardWidth = 0
    @State private var paneWidth: CGFloat = 0
    @State private var gridAnchor: Int64?
    @State private var fastScrollCaptures: Set<UUID> = []
    @State private var showsLabelDrawer = false
    @State private var isSearchDialogPresented = false
    @State private var searchDraft = ""
    @State private var popup: Popup?
    @State private var dialog: Dialog?
    @AppStorage(EhLibraryGuide.downloadThumb.rawValue) private var showsThumbGuide = true
    @AppStorage(EhLibraryGuide.downloadLabels.rawValue) private var showsLabelsGuide = true
    /// The first card's thumb, the target of the thumb guide.
    @State private var firstThumbCenter: CGPoint?
    @State private var isImportPickerPresented = false
    @State private var importKind = DownloadsSceneModel.ImportKind.album
    @State private var removesImageFiles = true
    @State private var isLabelManagerSheetPresented = false

    init(workspaceRoute: TagWorkspaceRoute?, persistsPreferences: Bool,
         notification: DownloadNotificationDestination?) {
        _model = State(initialValue: DownloadsSceneModel(workspaceRoute: workspaceRoute,
                                                         persistsPreferences: persistsPreferences,
                                                         notification: notification))
    }

    private var observesQueue: Bool { workspaceIsActive && scenePhase == .active }

    /// The drawer opens only on a page that may change its label and is not busy
    /// (selection, a fast-scroll drag: DownloadsScene.onStartDragHandler).
    private var canOpenLabelDrawer: Bool {
        workspaceIsActive && model.canChangeLabel && !model.isSelecting && fastScrollCaptures.isEmpty
    }

    var body: some View {
        let listing = model.listing
        VStack(spacing: 0) {
            header(count: listing.all.count)
            content(listing)
            if listing.page.isPaginated {
                paginationBar(listing.page, count: listing.all.count)
                    .accessibilityHidden(!workspaceIsActive)
            }
        }
        .ehTopAlignedPage()
        .ehCompactHeader()
        .overlay(alignment: .bottomTrailing) { fab }
        .coordinateSpace(name: DownloadManualDisplayOrder.coordinateSpace)
        .onPreferenceChange(CoverDropFrames.self) { model.coverDropFrames = $0 }
        .onPreferenceChange(CoverDropViewport.self) { model.coverDropViewport = $0 }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { paneWidth = $0 }
        .accessibilityHidden(!workspaceIsActive)
        .ehWorkspaceBatchSelection(model.isSelecting)
        // Back closes the drawer, then leaves selection (DownloadsScene.onBackPressed).
        .ehWorkspaceLocalBack(model.isSelecting || showsLabelDrawer)
        .onChange(of: backRequest) { _, _ in
            guard workspaceIsActive else { return }
            if showsLabelDrawer { showsLabelDrawer = false }
            else if model.isSelecting { model.exitSelection() }
        }
        .ehFastScrollCapture(in: $fastScrollCaptures)
        .rightDrawer(isOpen: $showsLabelDrawer, allowsEdgeOpening: canOpenLabelDrawer) { labelDrawer }
        // In the window layer, above the drawer: the default-label list opens over it (shot 30).
        .ehWindowOverlay(isPresented: popup != nil) { popupMenu }
        .ehWindowOverlay(isPresented: isDialogShown) { dialogLayer }
        .ehWindowOverlay(isPresented: isGuideShown) { guide }
        .onChange(of: workspaceIsActive) { _, active in
            if !active { popup = nil }
        }
        .onChange(of: canOpenLabelDrawer) { _, allowed in
            if !allowed { showsLabelDrawer = false }
        }
        .onChange(of: listing.visibleGids) { _, visible in model.pruneSelection(to: visible) }
        .onChange(of: listing.page.index) { _, index in
            gridAnchor = nil
            model.pageDidSettle(index)
        }
        .onChange(of: model.canReorderCovers && workspaceIsActive) { _, allowed in
            if !allowed { model.invalidateCoverDrag() }
        }
        .onReceive(NotificationCenter.default.publisher(for: DownloadLabelCatalog.assignmentsDidChange)) { note in
            model.labelAssignmentsChanged(note.object as? DownloadLabelCatalog.Change)
        }
        .task(id: observesQueue) {
            guard observesQueue else { return }
            await model.observeQueue()
        }
        .task(id: observesQueue && model.sortsByFileSize) {
            guard observesQueue && model.sortsByFileSize else { return }
            await model.observeStorage()
        }
        .ehReaderModal($model.readerLaunch) { model.readerClosed() }
        .ehGalleryDestination(item: $model.coverDetail)
        .fileImporter(isPresented: $isImportPickerPresented, allowedContentTypes: importTypes) { result in
            model.importFiles(result, kind: importKind)
        }
        .sheet(isPresented: $isLabelManagerSheetPresented) {
            NavigationStack { DownloadsLabelsScene() }.ehSheetSurface()
        }
    }

    // MARK: - Toolbar (menu/scene_download.xml)

    /// The popup menus of the toolbar; a submenu replaces its parent (MenuPopupHelper).
    enum Popup { case overflow, sort, status, kind, order }

    /// `stop_all` is `ifRoom`: ActionBarPolicy keeps three action slots under 500dp (sort,
    /// start all and the overflow, shot 25) and four from 500dp, where it gets its own icon.
    private var showsStopAllAction: Bool { paneWidth >= 500 }

    private func header(count: Int) -> some View {
        EhPageHeader(title: model.title(count: count), navigationDisabled: model.isSelecting) {
            // Menu items are ignored in selection (DownloadsScene.onMenuItemClick).
            Group {
                Button { popup = .sort } label: { EhDrawableIcon("ic_sort_filter") }
                    .accessibilityLabel("排序")
                    .accessibilityIdentifier("downloads-sort-filter")
                Button { model.startAll() } label: { EhDrawableIcon("v_play_dark_x24") }
                    .accessibilityLabel("全部开始")
                    .accessibilityIdentifier("downloads-start-all")
                if showsStopAllAction {
                    Button { model.stopAll() } label: { EhDrawableIcon("v_pause_dark_x24") }
                        .accessibilityLabel("全部停止")
                        .accessibilityIdentifier("downloads-stop-all")
                }
                Button { popup = .overflow } label: { EhDrawableIcon("abc_ic_menu_overflow_material") }
                    .accessibilityLabel("更多选项")
                    .accessibilityIdentifier("downloads-overflow")
            }
            .disabled(model.isSelecting || !workspaceIsActive)
        }
    }

    @ViewBuilder
    private var popupMenu: some View {
        switch popup {
        case .overflow:
            EhPopupMenu(items: overflowItems, identifier: "downloads-overflow-menu") { popup = nil }
        case .sort:
            // sort_download_list: three submenus of single choices.
            EhPopupMenu(items: [
                EhPopupMenuItem(id: "downloads-filter-status", title: "根据状态过滤", kind: .submenu) { popup = .status },
                EhPopupMenuItem(id: "downloads-filter-kind", title: "根据类型过滤", kind: .submenu) { popup = .kind },
                EhPopupMenuItem(id: "downloads-sort-order", title: "对内容排序", kind: .submenu) { popup = .order },
            ], identifier: "downloads-sort-menu") { popup = nil }
        case .status:
            EhPopupMenu(title: "根据状态过滤", items: DownloadStatusFilter.allCases.map { filter in
                EhPopupMenuItem(id: "downloads-status-\(filter.rawValue)", title: filter.rawValue,
                                kind: .radio(isChecked: model.statusFilter == filter)) {
                    popup = nil
                    model.setStatus(filter)
                }
            }, identifier: "downloads-status-menu") { popup = nil }
        case .kind:
            EhPopupMenu(title: "根据类型过滤", items: DownloadListCategory.options.map { category in
                EhPopupMenuItem(id: "downloads-kind-\(category.menuTitle)", title: category.menuTitle,
                                kind: .radio(isChecked: model.categoryFilter == category)) {
                    popup = nil
                    model.setCategory(category)
                }
            }, identifier: "downloads-kind-menu") { popup = nil }
        case .order:
            EhPopupMenu(title: "对内容排序", items: DownloadListOrder.choices.map { order in
                EhPopupMenuItem(id: "downloads-order-\(order.menuTitle)", title: order.menuTitle,
                                kind: .radio(isChecked: model.listOrder.choice == order)) {
                    popup = nil
                    model.setOrder(order)
                }
            }, identifier: "downloads-order-menu") { popup = nil }
        case nil:
            EmptyView()
        }
    }

    /// The `never` items, after 全部停止 while it has no room of its own.
    private var overflowItems: [EhPopupMenuItem] {
        var items: [EhPopupMenuItem] = []
        if !showsStopAllAction {
            items.append(EhPopupMenuItem(id: "downloads-stop-all", title: "全部停止") {
                popup = nil
                model.stopAll()
            })
        }
        items += [
            EhPopupMenuItem(id: "downloads-reset-progress", title: "重置阅读进度") {
                popup = nil
                if model.isSearchRunning { EhToast.info("正在搜索请稍候") } else { dialog = .resetProgress }
            },
            EhPopupMenuItem(id: "downloads-search-open", title: "搜索画廊") {
                popup = nil
                openSearch()
            },
            EhPopupMenuItem(id: "downloads-import-archive", title: "导入本地压缩包", isEnabled: !model.isImporting) {
                popup = nil
                pickImport(.archive)
            },
            EhPopupMenuItem(id: "downloads-import-album", title: "导入本地相册", isEnabled: !model.isImporting) {
                popup = nil
                pickImport(.album)
            },
        ]
        return items
    }

    private func openSearch() {
        searchDraft = model.appliedSearch
        isSearchDialogPresented = true
    }

    private func pickImport(_ kind: DownloadsSceneModel.ImportKind) {
        importKind = kind
        isImportPickerPresented = true
    }

    private var importTypes: [UTType] {
        switch importKind {
        case .archive: [UTType.zip] + [UTType(filenameExtension: "cbz")].compactMap { $0 }
        case .album: [.folder]
        }
    }

    // MARK: - List

    @ViewBuilder
    private func content(_ listing: DownloadsSceneModel.Listing) -> some View {
        if !listing.all.isEmpty {
            grid(listing)
        } else if model.isSearchRunning {
            // download_progress_view while a search runs.
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("downloads-searching")
        } else {
            EhTip(drawable: "big_download", text: "这里是下载项目", drawablePadding: 16, identifier: "downloads-empty")
        }
    }

    /// One RecyclerView at every width: the detail-card columns, one on phones
    /// (AutoStaggeredGridLayoutManager + MarginItemDecoration).
    private func grid(_ listing: DownloadsSceneModel.Listing) -> some View {
        let metrics = GalleryDetailGridMetrics(paneWidth: paneWidth,
            viewport: viewport ?? CGSize(width: paneWidth, height: paneWidth),
            scale: displayScale, detailSize: detailCardWidth)
        let canDrag = model.canReorderCovers && workspaceIsActive
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: metrics.spacing),
                                         count: max(1, metrics.columns)), spacing: metrics.spacing) {
                    ForEach(listing.visible, id: \.gallery.gid) { task in
                        card(task, canDrag: canDrag).id(task.gallery.gid)
                            .background {
                                if showsThumbGuide && task.gallery.gid == listing.visible.first?.gallery.gid {
                                    thumbGuideTarget
                                }
                            }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, metrics.inset)
                .padding(.vertical, 4)
            }
            .scrollPosition(id: $gridAnchor, anchor: .top)
            .ehReflowAnchor($gridAnchor, width: paneWidth, lastID: listing.visible.last?.gallery.gid)
            .background {
                if canDrag {
                    GeometryReader { geometry in
                        Color.clear.preference(key: CoverDropViewport.self,
                            value: geometry.frame(in: .named(DownloadManualDisplayOrder.coordinateSpace)))
                    }
                }
            }
            .accessibilityIdentifier(workspaceIsActive ? "downloads-grid" : "downloads-inactive-grid")
            .ehWorkspaceFastScroll(.downloads, enabled: listing.visible.count > 1,
                                   position: .init(ids: listing.visible.map(\.gallery.gid), binding: $gridAnchor))
            .task(id: model.notificationScrollGID) {
                guard let gid = model.notificationScrollGID,
                      listing.visibleGids.contains(gid) else { return }
                proxy.scrollTo(gid, anchor: .center)
                model.notificationScrollGID = nil
            }
        }
        // A new page starts at its top.
        .id(listing.page.index)
    }

    /// The first card's thumb centre, for guideDownloadThumb.
    private var thumbGuideTarget: some View {
        Color.clear.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
            // The card's 2dp margin, then the thumb at its leading edge.
            let thumb = EhGalleryListCard.thumbSize
            firstThumbCenter = CGPoint(x: frame.minX + 2 + thumb.width / 2, y: frame.minY + 2 + thumb.height / 2)
        }
    }

    private func card(_ task: DownloadTask, canDrag: Bool) -> some View {
        let gid = task.gallery.gid
        let imported = OfflineGallery.isImported(gid: gid, token: task.gallery.token)
        let scopeID = model.coverDragScopeID
        return DownloadsListCard(
            task: task,
            isArchiveImport: model.importedArchives.contains(gid),
            readProgress: model.readProgress(for: task),
            isSelecting: model.isSelecting,
            isSelected: model.selection.contains(gid),
            isDropTarget: model.coverDragTarget == gid,
            coverAction: .init(
                title: imported ? "本地导入信息" : "查看画廊详情",
                identifier: "download-cover-\(gid)",
                perform: { model.openCover(task) },
                reorderDrag: canDrag ? .init(
                    space: DownloadManualDisplayOrder.coordinateSpace,
                    identity: scopeID,
                    changed: { model.coverDragChanged(gid: gid, point: $0, scopeID: scopeID) },
                    ended: { model.finishCoverDrag(gid: gid, point: $0, scopeID: scopeID) }
                ) : nil
            ),
            onRead: { model.read(task) },
            onStart: { model.start(gid) },
            onStop: { model.stop(gid) },
            onLongPress: { model.beginSelection(with: gid) },
            onToggle: { model.toggle(gid) }
        )
        .background {
            if canDrag {
                GeometryReader { geometry in
                    Color.clear.preference(key: CoverDropFrames.self, value: [
                        gid: geometry.frame(in: .named(DownloadManualDisplayOrder.coordinateSpace))
                    ])
                }
            }
        }
    }

    // MARK: - PaginationIndicator (40dp, five 30dp tips, 14sp)

    private func paginationBar(_ page: DownloadPagination, count: Int) -> some View {
        HStack(spacing: 6) {
            Text("共 \(count) 条")
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityValue("第 \(page.index + 1) / \(page.pageCount) 页")
                .accessibilityIdentifier(workspaceIsActive ? "downloads-page-indicator" : "downloads-inactive-page-indicator")
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                pageTip(symbol: "chevron.left", label: "上一页", id: "downloads-page-previous",
                        enabled: page.index > 0) { model.showPage(page.index - 1) }
                ForEach(page.pageButtons, id: \.self) { index in
                    let current = index == page.index
                    Button { model.showPage(index) } label: {
                        Text((index + 1).formatted(.number.grouping(.never)))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            // PaginationIndicator: selected `drawableColorThemePrimary`,
                            // unselected `drawableColorSecondary`.
                            .foregroundStyle(current ? EhColor.windowBackground : EhColor.textPrimary)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 2)
                                .fill(current ? EhColor.drawableThemePrimary : EhColor.drawableSecondary.opacity(0.5)))
                            .frame(height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("第 \(index + 1) 页")
                    .accessibilityAddTraits(current ? .isSelected : [])
                    .accessibilityIdentifier("downloads-page-number-\(index + 1)")
                }
                pageTip(symbol: "chevron.right", label: "下一页", id: "downloads-page-next",
                        enabled: page.index + 1 < page.pageCount) { model.showPage(page.index + 1) }
            }
            .fixedSize()
            Spacer(minLength: 0)
            Menu {
                ForEach(AppSettings.downloadPageSizes, id: \.self) { size in
                    Button("\(size)条/页") { model.setPageSize(size) }
                }
            } label: {
                Text("\(model.pageSize)条/页")
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(minHeight: 40)
            }
            .accessibilityIdentifier("downloads-page-size")
        }
        .font(.system(size: 14))
        .foregroundStyle(EhColor.textPrimary)
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(EhColor.windowBackground)
        .disabled(model.isSelecting)
    }

    private func pageTip(symbol: String, label: String, id: String, enabled: Bool,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 30, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? EhColor.textPrimary : EhColor.textTertiary)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    // MARK: - FabLayout (scene_download.xml: right 3dp, bottom 70dp, autoCancel off)

    private var fab: some View {
        EhFabLayout(
            isExpanded: Binding(get: { model.isSelecting }, set: { if !$0 { model.exitSelection() } }),
            items: fabItems,
            // The primary enters selection, which opens the column, or leaves it.
            primaryAction: { model.toggleSelectionMode() },
            primaryLabel: "批量操作",
            identifierPrefix: "fab",
            autoCancel: false,
            trailingInset: 3,
            bottomInset: 70
        )
    }

    /// DownloadBatchActions.onClickSecondaryFab, top to bottom.
    private var fabItems: [EhFabItem] {
        [
            EhFabItem(id: "select-all", drawable: "v_check_all_dark_x24", label: "全选") { model.selectAll() },
            EhFabItem(id: "start", drawable: "v_play_dark_x24", label: "开始所选") { model.startSelected() },
            EhFabItem(id: "stop", drawable: "v_pause_dark_x24", label: "停止所选") { model.stopSelected() },
            EhFabItem(id: "delete", drawable: "v_delete_dark_x24", label: "删除所选") {
                removesImageFiles = UserDefaults.standard.removesDownloadImageFiles
                model.requestDeletion()
            },
            EhFabItem(id: "move", drawable: "v_folder_move_dark_x24", label: "移动") { model.requestMove() },
            EhFabItem(id: "random", drawable: "v_random_dark_x24", label: "随机", mirrored: true) { model.readRandom() },
            // DRAG_ENABLE picks v_mobile_hand_left_x24, else the crossed-out one.
            EhFabItem(id: "drag", drawable: model.dragEnabled ? "v_mobile_hand_left_x24" : "v_mobile_hand_left_off_x24",
                      label: model.dragEnabled ? "关闭拖拽" : "开启拖拽") { model.toggleDrag() },
        ]
    }

    // MARK: - Right drawer (DownloadLabelDraw)

    private var labelDrawer: some View {
        let counts = model.labelCounts
        return VStack(spacing: 0) {
            // bookmarks_draw.xml: Toolbar 下载标签, menu/drawer_download.xml.
            EhDrawerToolbar(title: "下载标签") {
                Button {
                    popup = nil
                    dialog = .defaultLabel
                } label: { EhDrawableIcon("v_download_box_dark_x24") }
                    .accessibilityLabel("默认下载标签")
                    .accessibilityIdentifier("downloads-default-label")
                Button(action: openLabelManager) { EhDrawableIcon("v_settings_dark_x24") }
                    .accessibilityLabel("设置")
                    .accessibilityIdentifier("downloads-manage-labels")
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    labelRow(nil, count: counts["", default: 0], id: "downloads-label-default")
                    ForEach(model.drawerLabels, id: \.self) { name in
                        labelRow(name, count: counts[name, default: 0], id: "downloads-label-\(name)")
                    }
                }
            }
        }
    }

    /// item_download_label_list: the name, then its count at the end.
    private func labelRow(_ name: String?, count: Int, id: String) -> some View {
        let selected = name == model.label
        return EhDrawerListRow(title: name ?? "默认", count: count, isSelected: selected, identifier: id) {
            guard canOpenLabelDrawer else { return }
            if model.isSearchRunning {
                EhToast.info("正在搜索请稍候")
                return
            }
            guard !selected else { return }
            model.selectLabel(name)
            showsLabelDrawer = false
        }
    }

    /// action_settings opens DownloadLabelsScene as a scene of its own.
    private func openLabelManager() {
        showsLabelDrawer = false
        if let sceneNavigation {
            sceneNavigation.open(EhScenePage { AnyView(DownloadsLabelsScene()) })
        } else {
            isLabelManagerSheetPresented = true
        }
    }

    // MARK: - Dialogs

    enum Dialog { case resetProgress, defaultLabel }

    private var isDialogShown: Bool {
        model.pendingDeletion != nil || model.pendingMove != nil || dialog != nil || isSearchDialogPresented
            || model.importInfo != nil || model.importFailure != nil
    }

    /// The AlertDialogs, drawn as Android's (EhAlertDialog).
    @ViewBuilder
    private var dialogLayer: some View {
        if isSearchDialogPresented {
            // download_search_dialog: 取消 clears the search, 确定 applies it
            // (DownloadSearchController.gotoSearch).
            EhTextFieldDialog(title: "搜索画廊", text: $searchDraft, hint: "输入关键字",
                              identifier: "downloads-search-dialog", fieldIdentifier: "downloads-search-field",
                              buttons: [
                                  EhDialogButton("取消", identifier: "downloads-search-cancel") {
                                      isSearchDialogPresented = false
                                      model.applySearch("")
                                  },
                                  EhDialogButton("确定", identifier: "downloads-search-apply") {
                                      isSearchDialogPresented = false
                                      model.applySearch(searchDraft)
                                  },
                              ],
                              onCancel: { isSearchDialogPresented = false })
        } else if let gallery = model.importInfo {
            EhMessageDialog(title: "本地导入信息",
                            message: "此项目从本地存储导入。\n\n\(gallery.bestTitle) · \(gallery.pages) 页",
                            identifier: "downloads-import-info",
                            buttons: [EhDialogButton("好") { model.importInfo = nil }],
                            onCancel: { model.importInfo = nil })
        } else if let failure = model.importFailure {
            EhMessageDialog(title: failure.kind == .archive ? "压缩包导入失败" : "相册导入失败",
                            message: failure.message, identifier: "downloads-import-failure",
                            buttons: [EhDialogButton("好") { model.importFailure = nil }],
                            onCancel: { model.importFailure = nil })
        } else if let request = model.pendingDeletion {
            DownloadsRemoveDialog(count: request.targets.count, removesFiles: $removesImageFiles,
                                  onCancel: { model.pendingDeletion = nil },
                                  onConfirm: { model.confirmDeletion(request, removingFiles: removesImageFiles) })
        } else if let request = model.pendingMove {
            // download_move_dialog_title: 默认, then every label.
            let labels = model.movableLabels
            EhListDialog(title: "移动", items: ["默认"] + labels.map(\.label), identifier: "downloads-move-dialog",
                         onSelect: { index in
                             model.move(request, toGroupID: index == 0 ? nil : labels[index - 1].id)
                         },
                         onCancel: { model.pendingMove = nil })
        } else if dialog == .resetProgress {
            EhMessageDialog(message: "重置所有已下载画廊的阅读进度？", identifier: "downloads-reset-dialog",
                            buttons: [
                                EhDialogButton("取消", identifier: "downloads-reset-cancel") { dialog = nil },
                                EhDialogButton("确定", identifier: "downloads-reset-confirm") {
                                    dialog = nil
                                    model.resetReadingProgress()
                                },
                            ],
                            onCancel: { dialog = nil })
        } else if dialog == .defaultLabel {
            // DownloadLabelDraw: 让我选择, 默认, then every label.
            let labels = model.movableLabels
            EhListDialog(title: "默认下载标签", items: ["让我选择", "默认"] + labels.map(\.label),
                         identifier: "downloads-default-label-dialog",
                         onSelect: { index in
                             dialog = nil
                             switch index {
                             case 0: DownloadLabelCatalog.shared.setDefault(.ask)
                             case 1: DownloadLabelCatalog.shared.setDefault(.ungrouped)
                             default: DownloadLabelCatalog.shared.setDefault(.named(labels[index - 2].label))
                             }
                         },
                         onCancel: { dialog = nil })
        }
    }

    // MARK: - Guides (DownloadGuideHelper)

    private var isGuideShown: Bool {
        (showsThumbGuide && firstThumbCenter != nil)
            || (showsLabelsGuide && (!showsThumbGuide || model.listing.visible.isEmpty))
    }

    /// guideDownloadThumb on the first card, then guideDownloadLabels, whose 知道了 opens the
    /// 下载标签 drawer.
    @ViewBuilder
    private var guide: some View {
        if showsThumbGuide, let firstThumbCenter {
            EhShowcaseGuide(title: "画廊详情", text: "点击缩略图查看画廊详情", target: firstThumbCenter,
                            identifier: "downloads-thumb-guide") { showsThumbGuide = false }
        } else if showsLabelsGuide && (!showsThumbGuide || model.listing.visible.isEmpty) {
            EhShowcaseGuide(title: "下载标签", text: "从右侧滑动打开下载标签面板",
                            identifier: "downloads-labels-guide") {
                showsLabelsGuide = false
                if canOpenLabelDrawer { showsLabelDrawer = true }
            }
        }
    }
}

/// Android's CheckBoxDialogBuilder for 移除下载项: the message, 删除图片文件 and OK. Android
/// cancels by a tap outside; 取消 is kept as well.
private struct DownloadsRemoveDialog: View {
    let count: Int
    @Binding var removesFiles: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        EhAlertDialog(title: "移除下载项", identifier: "downloads-remove-dialog",
                      buttons: [
                          EhDialogButton("取消", identifier: "downloads-remove-cancel", action: onCancel),
                          EhDialogButton("确定", identifier: "downloads-remove-confirm", action: onConfirm),
                      ],
                      onCancel: onCancel) {
            VStack(alignment: .leading, spacing: 8) {
                Text("从下载列表移除 \(count) 项？")
                    .font(.system(size: EhDialogMetrics.messageSize))
                    .foregroundStyle(EhColor.textSecondary)
                Button { removesFiles.toggle() } label: {
                    HStack(spacing: 12) {
                        DownloadsCheckMark(isOn: removesFiles)
                        Text("删除图片文件")
                            .font(.system(size: EhDialogMetrics.messageSize))
                            .foregroundStyle(EhColor.textPrimary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(removesFiles ? .isSelected : [])
                .accessibilityValue(removesFiles ? "已选中" : "未选中")
                .accessibilityIdentifier("downloads-remove-files")
            }
            .padding(.horizontal, EhDialogMetrics.padding)
            .padding(.bottom, 8)
        }
    }
}

/// An AppCompat CheckBox: a 2dp-rounded box, `colorControlActivated` with a white tick when on.
private struct DownloadsCheckMark: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(isOn ? EhColor.accent : EhColor.textSecondary, lineWidth: 2)
            if isOn {
                RoundedRectangle(cornerRadius: 2).fill(EhColor.accent)
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(EhColor.windowBackground)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

private struct CoverDropFrames: PreferenceKey {
    static let defaultValue: [Int64: CGRect] = [:]
    static func reduce(value: inout [Int64: CGRect], nextValue: () -> [Int64: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newer in newer })
    }
}

private struct CoverDropViewport: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let candidate = nextValue()
        if !candidate.isEmpty { value = candidate }
    }
}

private extension DownloadListCategory {
    /// 根据类型过滤: the site's upper-case names, then 本地导入.
    var menuTitle: String {
        switch self {
        case .all: "全部"
        case .known(let category): category.displayName.uppercased()
        case .unknown: "UNKNOWN"
        case .localImport: "本地导入"
        }
    }
}

private extension DownloadListOrder {
    /// The 对内容排序 radio items.
    var menuTitle: String {
        let direction = ascending ? "升序" : "降序"
        switch key {
        case .queue: return "默认"
        case .galleryID: return "按ID\(direction)"
        case .created: return "按创建时间\(direction)"
        case .rating: return "按评分\(direction)"
        case .title: return "按名称\(direction)"
        case .fileSize: return "按文件大小\(direction)"
        }
    }
}
#endif
