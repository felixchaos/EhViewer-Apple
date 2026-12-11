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
    @State private var isResetConfirming = false
    @State private var isChoosingDefaultLabel = false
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
        .overlay { removeDialog }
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
        .modifier(dialogs)
        .fileImporter(isPresented: $isImportPickerPresented, allowedContentTypes: importTypes) { result in
            model.importFiles(result, kind: importKind)
        }
        .sheet(isPresented: $isLabelManagerSheetPresented) {
            NavigationStack { DownloadsLabelsScene() }.ehSheetSurface()
        }
    }

    // MARK: - Toolbar (menu/scene_download.xml)

    private func header(count: Int) -> some View {
        EhPageHeader(title: model.title(count: count), navigationDisabled: model.isSelecting) {
            // Menu items are ignored in selection (DownloadsScene.onMenuItemClick).
            Group {
                Button { model.startAll() } label: {
                    Image(systemName: "play.fill").frame(minWidth: 28, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("全部开始")
                .accessibilityIdentifier("downloads-start-all")
                Button { model.stopAll() } label: {
                    Image(systemName: "pause.fill").frame(minWidth: 28, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("全部停止")
                .accessibilityIdentifier("downloads-stop-all")
                sortFilterMenu
                overflowMenu
            }
            .disabled(model.isSelecting || !workspaceIsActive)
        }
    }

    /// `sort_download_list` (排序): three submenus of single choices.
    private var sortFilterMenu: some View {
        Menu {
            Menu("根据状态过滤") {
                Picker("根据状态过滤", selection: Binding(get: { model.statusFilter }, set: { model.setStatus($0) })) {
                    ForEach(DownloadStatusFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .accessibilityIdentifier("downloads-filter-status")
            Menu("根据类型过滤") {
                Picker("根据类型过滤", selection: Binding(get: { model.categoryFilter }, set: { model.setCategory($0) })) {
                    ForEach(DownloadListCategory.options, id: \.self) { Text($0.menuTitle).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .accessibilityIdentifier("downloads-filter-kind")
            Menu("对内容排序") {
                Picker("对内容排序", selection: Binding(get: { model.listOrder.choice }, set: { model.setOrder($0) })) {
                    ForEach(DownloadListOrder.choices, id: \.self) { Text($0.menuTitle).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .accessibilityIdentifier("downloads-sort-order")
        } label: {
            Image(systemName: "line.3.horizontal.decrease").frame(minWidth: 28, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("排序")
        .accessibilityIdentifier("downloads-sort-filter")
    }

    private var overflowMenu: some View {
        Menu {
            Button("重置阅读进度") {
                if model.isSearchRunning { EhToast.info("正在搜索请稍候") } else { isResetConfirming = true }
            }
            .accessibilityIdentifier("downloads-reset-progress")
            Button("搜索画廊", action: openSearch)
                .accessibilityIdentifier("downloads-search-open")
            Button("导入本地压缩包") { pickImport(.archive) }
                .accessibilityIdentifier("downloads-import-archive")
                .disabled(model.isImporting)
            Button("导入本地相册") { pickImport(.album) }
                .accessibilityIdentifier("downloads-import-album")
                .disabled(model.isImporting)
        } label: {
            Image(systemName: "ellipsis").frame(minWidth: 28, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("更多选项")
        .accessibilityIdentifier("downloads-overflow")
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
            EhContentTip(symbol: "arrow.down.circle", text: "这里是下载项目")
                .accessibilityIdentifier("downloads-empty")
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
            .ehWorkspaceFastScroll(.downloads, enabled: listing.visible.count > 1)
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
            EhFabItem(id: "select-all", symbol: "checklist", label: "全选") { model.selectAll() },
            EhFabItem(id: "start", symbol: "play.fill", label: "开始所选") { model.startSelected() },
            EhFabItem(id: "stop", symbol: "pause.fill", label: "停止所选") { model.stopSelected() },
            EhFabItem(id: "delete", symbol: "trash", label: "删除所选") {
                removesImageFiles = UserDefaults.standard.removesDownloadImageFiles
                model.requestDeletion()
            },
            EhFabItem(id: "move", symbol: "folder", label: "移动") { model.requestMove() },
            EhFabItem(id: "random", symbol: "shuffle", label: "随机", mirrored: true) { model.readRandom() },
            EhFabItem(id: "drag", symbol: model.dragEnabled ? "hand.draw.fill" : "hand.draw",
                      label: model.dragEnabled ? "关闭拖拽" : "开启拖拽") { model.toggleDrag() },
        ]
    }

    // MARK: - Right drawer (DownloadLabelDraw)

    private var labelDrawer: some View {
        let counts = model.labelCounts
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("下载标签")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(EhColor.textPrimary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { isChoosingDefaultLabel = true } label: {
                    Image(systemName: "tray.and.arrow.down").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("默认下载标签")
                .accessibilityIdentifier("downloads-default-label")
                Button(action: openLabelManager) {
                    Image(systemName: "gearshape").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("设置")
                .accessibilityIdentifier("downloads-manage-labels")
            }
            .buttonStyle(.plain)
            .foregroundStyle(EhColor.drawablePrimary)
            .font(.system(size: 18))
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(height: 56)
            ScrollView {
                LazyVStack(spacing: 0) {
                    labelRow(nil, count: counts["", default: 0], id: "downloads-label-default")
                    ForEach(model.drawerLabels, id: \.self) { name in
                        labelRow(name, count: counts[name, default: 0], id: "downloads-label-\(name)")
                    }
                }
            }
        }
        .confirmationDialog("默认下载标签", isPresented: $isChoosingDefaultLabel, titleVisibility: .visible) {
            Button("让我选择") { DownloadLabelCatalog.shared.setDefault(.ask) }
            Button("默认") { DownloadLabelCatalog.shared.setDefault(.ungrouped) }
            ForEach(model.movableLabels, id: \.label) { record in
                Button(record.label) { DownloadLabelCatalog.shared.setDefault(.named(record.label)) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    /// item_download_label_list: the name, then its count at the end.
    private func labelRow(_ name: String?, count: Int, id: String) -> some View {
        let selected = name == model.label
        return Button {
            guard canOpenLabelDrawer else { return }
            if model.isSearchRunning {
                EhToast.info("正在搜索请稍候")
                return
            }
            guard !selected else { return }
            model.selectLabel(name)
            showsLabelDrawer = false
        } label: {
            HStack(spacing: 16) {
                Text(name ?? "默认").lineLimit(1)
                Spacer(minLength: 0)
                Text(count.formatted())
            }
            .font(.system(size: 16))
            .foregroundStyle(EhColor.textPrimary)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { EhHairline() }
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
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

    private var dialogs: DownloadsSceneDialogs {
        DownloadsSceneDialogs(model: model, isSearchDialogPresented: $isSearchDialogPresented,
                              searchDraft: $searchDraft, isResetConfirming: $isResetConfirming)
    }

    /// download_remove_dialog: a checkbox dialog, which an iOS alert cannot hold.
    @ViewBuilder
    private var removeDialog: some View {
        if let request = model.pendingDeletion {
            DownloadsRemoveDialog(count: request.targets.count, removesFiles: $removesImageFiles,
                                  onCancel: { model.pendingDeletion = nil },
                                  onConfirm: { model.confirmDeletion(request, removingFiles: removesImageFiles) })
        }
    }
}

/// The scene's alerts and lists, kept out of its body.
private struct DownloadsSceneDialogs: ViewModifier {
    @Bindable var model: DownloadsSceneModel
    @Binding var isSearchDialogPresented: Bool
    @Binding var searchDraft: String
    @Binding var isResetConfirming: Bool

    func body(content: Content) -> some View {
        content
            // download_search_dialog: 取消 clears the search, 确定 applies it
            // (DownloadSearchController.gotoSearch).
            .alert("搜索画廊", isPresented: $isSearchDialogPresented) {
                TextField("输入关键字", text: $searchDraft)
                    .accessibilityIdentifier("downloads-search-field")
                Button("取消", role: .cancel) { model.applySearch("") }
                    .accessibilityIdentifier("downloads-search-cancel")
                Button("确定") { model.applySearch(searchDraft) }
                    .accessibilityIdentifier("downloads-search-apply")
            }
            .alert("重置所有已下载画廊的阅读进度？", isPresented: $isResetConfirming) {
                Button("取消", role: .cancel) {}
                Button("确定") { model.resetReadingProgress() }
                    .accessibilityIdentifier("downloads-reset-confirm")
            }
            .confirmationDialog("移动", isPresented: Binding(
                get: { model.pendingMove != nil },
                set: { if !$0 { model.pendingMove = nil } }
            ), titleVisibility: .visible, presenting: model.pendingMove) { request in
                Button("默认") { model.move(request, toGroupID: nil) }
                ForEach(model.movableLabels, id: \.label) { record in
                    Button(record.label) { model.move(request, toGroupID: record.id) }
                }
                Button("取消", role: .cancel) { model.pendingMove = nil }
            }
            .alert("本地导入信息", isPresented: Binding(
                get: { model.importInfo != nil },
                set: { if !$0 { model.importInfo = nil } }
            ), presenting: model.importInfo) { _ in
                Button("好", role: .cancel) { model.importInfo = nil }
            } message: { gallery in
                Text("此项目从本地存储导入。\n\n\(gallery.bestTitle) · \(gallery.pages) 页")
            }
            .alert(model.importFailure.map { $0.kind == .archive ? "压缩包导入失败" : "相册导入失败" } ?? "",
                   isPresented: Binding(
                       get: { model.importFailure != nil },
                       set: { if !$0 { model.importFailure = nil } }
                   ), presenting: model.importFailure) { _ in
                Button("好", role: .cancel) { model.importFailure = nil }
            } message: { failure in
                Text(failure.message)
            }
    }
}

/// Android's CheckBoxDialogBuilder for 移除下载项: a message, 删除图片文件 and OK. Android
/// cancels by a tap outside; this adds 取消 as well.
private struct DownloadsRemoveDialog: View {
    let count: Int
    @Binding var removesFiles: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("移除下载项")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(EhColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 16)
                Text("从下载列表移除 \(count) 项？")
                    .font(.system(size: 16))
                    .foregroundStyle(EhColor.textSecondary)
                    .padding(.bottom, 12)
                Button { removesFiles.toggle() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: removesFiles ? "checkmark.square.fill" : "square")
                            .font(.system(size: 20))
                            .foregroundStyle(removesFiles ? EhColor.accent : EhColor.textSecondary)
                        Text("删除图片文件")
                            .font(.system(size: 16))
                            .foregroundStyle(EhColor.textPrimary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(removesFiles ? .isSelected : [])
                .accessibilityValue(removesFiles ? "已选中" : "未选中")
                .accessibilityIdentifier("downloads-remove-files")
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button("取消", action: onCancel)
                        .accessibilityIdentifier("downloads-remove-cancel")
                    Button("确定", action: onConfirm)
                        .accessibilityIdentifier("downloads-remove-confirm")
                }
                // AlertDialog buttons are `colorPrimary`.
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(EhColor.primary)
                .buttonStyle(.borderless)
                .controlSize(.large)
                .padding(.top, 8)
            }
            .padding(24)
            .frame(maxWidth: 320)
            .background(EhColor.card, in: RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.24), radius: 12, y: 4)
            .padding(.horizontal, 32)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityIdentifier("downloads-remove-dialog")
        }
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
