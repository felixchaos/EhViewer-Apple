//
//  DownloadsView.swift
//  ehviewer apple
//
//  下载管理视图 (对齐 Android DownloadsScene: 标签分组、搜索、批量操作、状态过滤)
//

import SwiftUI
import Combine
import UniformTypeIdentifiers
import EhModels
import EhDownload
import EhDatabase
import EhSettings
#if os(macOS)
import AppKit
#endif

// MARK: - 状态过滤枚举

enum DownloadStatusFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case active = "进行中"
    case downloading = "下载中"
    case waiting = "等待中"
    case paused = "已暂停"
    case finished = "已完成"
    case failed = "失败"

    var id: String { rawValue }

    func includes(_ task: DownloadTask) -> Bool {
        switch self {
        case .all: return true
        case .active: return task.state == DownloadManager.stateDownload || task.state == DownloadManager.stateWait
        case .downloading: return task.state == DownloadManager.stateDownload
        case .waiting: return task.state == DownloadManager.stateWait
        case .paused: return task.state == DownloadManager.stateNone
        case .finished: return task.state == DownloadManager.stateFinish
        case .failed: return task.state == DownloadManager.stateFailed
        }
    }
}

private extension DownloadListOrder.Key {
    var title: String {
        switch self {
        case .queue: return "默认顺序"
        case .galleryID: return "画廊编号"
        case .created: return "创建时间"
        case .rating: return "评分"
        case .title: return "标题"
        case .fileSize: return "占用空间"
        }
    }
}

private extension DownloadListCategory {
    var title: String {
        switch self {
        case .all: return "全部分类"
        case .known(let category): return category.displayName
        case .unknown: return "未知分类"
        }
    }
}

struct DownloadsView: View {
    @Environment(\.ehAppearance) private var appearance
    @Environment(\.ehTagWorkspaceNavigation) private var workspaceNavigation
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    #if os(iOS)
    @Environment(\.galleryViewportSize) private var viewport
    @Environment(\.displayScale) private var displayScale
    @Environment(\.ehWorkspaceBackRequest) private var backRequest
    @AppStorage(AppSettings.detailCardWidthKey) private var detailCardWidth = 0
    @State private var paneWidth: CGFloat = 0
    @State private var reflowPosition = LibraryReflowPosition()
    @State private var pendingReflow: LibraryReflowPosition.Restoration?
    @State private var fastScrollCaptures: Set<UUID> = []
    @State private var showsLabelDrawer = false

    private var canOpenLabelDrawer: Bool {
        workspaceIsActive && inheritedControls?.label == nil
            && !isSelectMode && !isSearching && fastScrollCaptures.isEmpty
    }
    #endif

    private var usesWideCards: Bool {
        #if os(iOS)
        return paneWidth >= 600
        #else
        return false
        #endif
    }
    private let workspaceRoute: TagWorkspaceRoute?
    private let persistsPreferences: Bool
    private let notification: DownloadNotificationDestination?
    @State private var didResolveNotification = false
    @State private var notificationScrollGID: Int64?
    @State private var notificationPageScope: PageScope?
    private var inheritedControls: TagWorkspaceOrigin.DownloadControls? { workspaceRoute?.origin.downloadControls }
    @State private var vm = DownloadsViewModel()

    // MARK: - 标签/搜索/过滤
    @State private var labels: [DownloadLabelRecord] = []
    /// nil = 全部, "" = 默认(无标签), 其他 = 具体标签
    /// 当前标签筛选。nil = 全部，"" = 默认(无标签)。
    /// 初值取自上次退出时的选择（对齐 Android Settings.getRecentDownloadLabel）——
    /// 这个设置此前声明了但从没被读写过，下载页每次打开都回到「全部」。
    @State private var selectedLabel: String? = AppSettings.shared.recentDownloadLabel
    @State private var queryEditor = WorkspaceQueryEditor("")
    private var searchText: String { queryEditor.applied }
    @State private var isSearching = false
    @State private var statusFilter: DownloadStatusFilter = .all
    @State private var categoryFilter: DownloadListCategory = .all
    @State private var listOrder = DownloadListOrder()
    @AppStorage(DownloadManualDisplayOrder.storageKey) private var manualOrderData = Data()
    @AppStorage(DownloadManualDisplayOrder.enabledKey) private var coverDragEnabled = false
    @State private var activeCoverDrag: CoverDrag?
    @State private var coverDragScopeID = UUID()
    @State private var coverDropFrames: [Int64: CGRect] = [:]
    @State private var coverDragTarget: Int64?
    @State private var coverDropViewport = CGRect.zero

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

    private struct CoverDrag {
        let source: Int64
        let scope: PageScope
        let pageIndex: Int
        let visibleRecords: [UUID]
    }

    private var canReorderCovers: Bool {
        workspaceIsActive && coverDragEnabled && !isSelectMode && listOrder.key == .queue
    }

    @State private var requestedDownloadPage = 0
    @State private var localDownloadPageSize: Int?

    private var downloadPageSize: Int { localDownloadPageSize ?? AppSettings.shared.downloadPageSize }

    private func downloadPage(count: Int) -> DownloadPagination {
        DownloadPagination(count: count, requestedPage: requestedDownloadPage, pageSize: downloadPageSize,
                           enabled: AppSettings.shared.downloadListPagination)
    }

    private struct PageScope: Equatable {
        let label: String?
        let status: DownloadStatusFilter
        let category: DownloadListCategory
        let search: String
        let order: DownloadListOrder
    }

    private var pageScope: PageScope {
        .init(label: selectedLabel, status: statusFilter, category: categoryFilter, search: searchText, order: listOrder)
    }

    // MARK: - 批量操作
    @State private var isSelectMode = false
    @State private var selectedGids: Set<Int64> = []
    @State private var showBatchDeleteConfirm = false
    @State private var pendingBatchDeletion: DeletionRequest?
    @State private var showClearFinishedConfirm = false
    @State private var finishedDeletionRequest: DeletionRequest?

    private struct DeletionRequest {
        let targets: [Int64: UUID]
        let root: URL
    }
    @State private var showResetProgressConfirm = false
    /// 标签管理页：在标签列表中处理重命名和删除确认。
    @State private var showLabelManager = false
    @State private var showMoveLabelSheet = false

    // MARK: - 单项删除确认 (Fix: 从 Row 移至父视图，避免 Timer 刷新销毁 @State)
    @State private var deletingTaskGid: Int64? = nil
    @State private var showSingleDeleteConfirm = false
    // 分享 (issue #2)
    @State private var showOfflineImportPicker = false
    @State private var offlineImportMode: OfflineImportMode = .folder
    @State private var isImportingOfflineImages = false
    @State private var offlineImportError: String?
    private enum OfflineImportMode {
        case folder, archive

        var types: [UTType] {
            switch self {
            case .folder: [.folder]
            case .archive: [UTType.zip] + [UTType(filenameExtension: "cbz")].compactMap { $0 }
            }
        }
    }
    @State private var isExporting = false
    @State private var exportError: String?
    @State private var exportedZip: ExportedArchive?

    // MARK: - 标签管理
    @State private var showNewLabelAlert = false
    @State private var newLabelName = ""
    @State private var showRenameLabelAlert = false
    @State private var renamingLabel: DownloadLabelRecord?
    @State private var renameText = ""
    @State private var labelManagementError: String?
    @State private var showDeleteLabelConfirm = false
    @State private var deletingLabel: DownloadLabelRecord?

    // MARK: - 阅读器 (fullScreenCover 呈现，隐藏导航栏)
    @State private var readerGallery: GalleryInfo?
    @State private var coverDetail: WorkspaceGalleryDestination?
    @State private var localCoverInfo: GalleryInfo?

    // MARK: - 存储信息
    @State private var storage = DownloadStorageSnapshot()
    @State private var readingProgress: [Int64: Int] = [:]  // gid -> page index

    init(workspaceRoute: TagWorkspaceRoute? = nil, persistsPreferences: Bool = true,
         notification: DownloadNotificationDestination? = nil) {
        self.workspaceRoute = workspaceRoute
        self.notification = notification
        self.persistsPreferences = persistsPreferences && workspaceRoute == nil
        if let controls = workspaceRoute?.origin.downloadControls {
            _selectedLabel = State(initialValue: controls.label)
            _statusFilter = State(initialValue: DownloadStatusFilter(rawValue: controls.status) ?? .all)
            _categoryFilter = State(initialValue: controls.category)
            var order = DownloadListOrder()
            order.key = DownloadListOrder.Key(rawValue: controls.order) ?? .queue
            order.ascending = controls.ascending
            _listOrder = State(initialValue: order)
        }
    }

    var body: some View {
        let base = tasksMatchingLabelCategoryAndSearch
        let all = shownTasks(in: base)
        let page = downloadPage(count: all.count)
        let visible = Array(all[page.range])
        let displayGids = visible.map(\.gallery.gid)
        let visibleGids = Set(displayGids)
        // Reordering the screen does not reprioritize already waiting or
        // explicitly batch-started transfers.
        let orderedGids = listOrder.key == .queue
            ? availableTasks.map(\.gallery.gid).filter { visibleGids.contains($0) }
            : displayGids
        let selected = selectedGids.intersection(visibleGids)

        NavigationStack {
            VStack(spacing: 0) {
                // 紧凑页头：标题与动作同一行，避免系统大标题那条空导航栏带
                EhPageHeader(title: "下载") {
                    Button(action: openDownloadSearch) {
                        Label("搜索下载", systemImage: "magnifyingglass").labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("downloads-search-open")
                    .disabled(isSelectMode)
                    #if os(iOS)
                    if inheritedControls?.label == nil {
                        Button { showsLabelDrawer = true } label: {
                            Label("下载分组", systemImage: "line.3.horizontal")
                                .labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("downloads-label-open")
                        .accessibilityValue(labelTitle(selectedLabel))
                        .disabled(!canOpenLabelDrawer)
                    }
                    #endif
                    if usesWideCards && !isSelectMode && !visible.isEmpty {
                        Button { coverDragEnabled.toggle() } label: {
                            Label(coverDragEnabled ? "关闭拖动排序" : "开启拖动排序",
                                  systemImage: coverDragEnabled ? "hand.draw.fill" : "hand.draw")
                                .labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityIdentifier("downloads-reorder-toggle")
                        .disabled(listOrder.key != .queue)
                        Button(action: enterSelectMode) {
                            Label("批量操作", systemImage: "checkmark.circle").labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("downloads-select-wide")
                    }
                    mainToolbarMenu(base: base, visibleGids: visibleGids, orderedGids: orderedGids, selected: selected)
                }

                // 标签选择栏
                labelPicker(base: base).disabled(isSelectMode)
                if !searchText.isEmpty {
                    HStack(spacing: 8) {
                        Button(action: openDownloadSearch) {
                            Label(searchText, systemImage: "magnifyingglass")
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("downloads-search-current")

                        Button {
                            applyDownloadSearch("")
                        } label: {
                            Label("清除筛选", systemImage: "xmark.circle.fill")
                                .labelStyle(.iconOnly)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("downloads-search-clear-applied")
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, EhSpacing.page)
                    .disabled(isSelectMode)
                }

                // 存储空间概览
                if !vm.tasks.isEmpty {
                    storageOverview
                }

                // 内容
                if visible.isEmpty {
                    EhStateView(kind: .empty(
                        symbol: "arrow.down.circle",
                        title: emptyTitle,
                        message: emptyDescription
                    ))
                    .frame(maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        downloadContent(visible, scope: all)
                            #if os(iOS)
                            .ehWorkspaceFastScroll(.downloads, enabled: visible.count > 1 && !isExporting)
                            #endif
                            #if os(iOS)
                            .task(id: pendingReflow?.id) {
                                guard let request = pendingReflow else { return }
                                await Task.yield()
                                guard !Task.isCancelled, pendingReflow?.id == request.id else { return }
                                if visibleGids.contains(request.gid), notificationScrollGID == nil {
                                    proxy.scrollTo(request.gid, anchor: request.anchor)
                                }
                                pendingReflow = nil
                            }
                            #endif
                            .task(id: notificationScrollGID) {
                                guard let gid = notificationScrollGID,
                                      visible.contains(where: { $0.gallery.gid == gid }) else { return }
                                proxy.scrollTo(gid, anchor: .center)
                                notificationScrollGID = nil
                            }
                    }
                    .id(page.index)
                }

                if page.isPaginated {
                    Divider()
                    downloadPageBar(page, count: all.count)
                        .accessibilityHidden(!workspaceIsActive)
                }

                // 批量操作底栏
                if isSelectMode {
                    batchActionBar(visibleGids: visibleGids, orderedGids: orderedGids, selected: selected)
                }
            }
            .ehCompactHeader()
            .coordinateSpace(name: DownloadManualDisplayOrder.coordinateSpace)
            .onPreferenceChange(CoverDropFrames.self) { coverDropFrames = $0 }
            .onPreferenceChange(CoverDropViewport.self) { coverDropViewport = $0 }
            #if os(iOS)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
                let wasWide = paneWidth >= 600
                if paneWidth > 0, wasWide != (width >= 600), workspaceIsActive {
                    pendingReflow = reflowPosition.restore(fromWide: wasWide, orderedGids: displayGids)
                }
                paneWidth = width
            }
            #endif
            .accessibilityHidden(!workspaceIsActive)
            .ehWorkspaceBatchSelection(isSelectMode)
            #if os(iOS)
            .ehHidesTabBar(isSelectMode)
            .ehWorkspaceLocalBack(isSelectMode || showsLabelDrawer)
            .onChange(of: backRequest) { _, _ in
                guard workspaceIsActive else { return }
                if showsLabelDrawer { showsLabelDrawer = false }
                else if isSelectMode { exitSelectMode() }
            }
            .ehFastScrollCapture(in: $fastScrollCaptures)
            .rightDrawer(isOpen: $showsLabelDrawer, allowsEdgeOpening: canOpenLabelDrawer) {
                downloadLabelDrawer
            }
            .onChange(of: canOpenLabelDrawer) { _, allowed in
                if !allowed { showsLabelDrawer = false }
            }
            #endif
            .sheet(isPresented: $isSearching, onDismiss: { queryEditor.cancel() }) {
                DownloadSearchEditor(
                    query: Binding(get: { queryEditor.draft }, set: { queryEditor.edit($0) }),
                    onApply: submitDownloadSearch
                )
            }
            // 批量移动标签 Sheet
            .sheet(isPresented: $showMoveLabelSheet) {
                batchMoveLabelSheet
            }
            // 批量删除确认
            .sheet(isPresented: $showLabelManager) {
                labelManagerSheet
            }
            .confirmationDialog(
                "将所有已下载画廊的阅读进度重置为第 1 页。已下载文件不变。",
                isPresented: $showResetProgressConfirm, titleVisibility: .visible
            ) {
                Button("重置", role: .destructive) { resetAllReadingProgress() }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("确认删除 \(pendingBatchDeletion?.targets.count ?? 0) 个下载？", isPresented: $showBatchDeleteConfirm, titleVisibility: .visible) {
                Button("仅删除记录", role: .destructive) { batchDelete(withFiles: false) }
                Button("删除记录和文件", role: .destructive) { batchDelete(withFiles: true) }
                Button("取消", role: .cancel) { pendingBatchDeletion = nil }
            }
            .confirmationDialog(
                "删除 \(finishedDeletionRequest?.targets.count ?? 0) 个已完成的下载？",
                isPresented: $showClearFinishedConfirm, titleVisibility: .visible
            ) {
                Button("删除记录和文件", role: .destructive) {
                    guard let request = finishedDeletionRequest else { return }
                    finishedDeletionRequest = nil
                    vm.clearFinished(matching: request.targets, in: request.root)
                }
                Button("取消", role: .cancel) {
                    finishedDeletionRequest = nil
                }
            } message: {
                Text("包含其他标签分组。下载记录和本地文件将被删除，此操作无法撤销。")
            }
            // 单项删除确认 (Fix: 放在父视图，不受 Timer 刷新影响)
            .confirmationDialog("确认删除下载？", isPresented: $showSingleDeleteConfirm, titleVisibility: .visible) {
                Button("仅删除记录", role: .destructive) {
                    if let gid = deletingTaskGid {
                        vm.deleteTask(gid: gid, withFiles: false)
                        storage.remove(gid: gid, withFiles: false)
                    }
                    deletingTaskGid = nil
                }
                Button("删除记录和文件", role: .destructive) {
                    if let gid = deletingTaskGid {
                        vm.deleteTask(gid: gid, withFiles: true)
                        storage.remove(gid: gid, withFiles: true)
                    }
                    deletingTaskGid = nil
                }
            }
            .navigationDestination(item: $coverDetail) { $0.view() }
            .alert("本地导入信息", isPresented: Binding(
                get: { localCoverInfo != nil },
                set: { if !$0 { localCoverInfo = nil } }
            ), presenting: localCoverInfo) { _ in
                Button("好", role: .cancel) { localCoverInfo = nil }
            } message: { gallery in
                Text("此项目从本地存储导入。\n\n\(gallery.bestTitle) · \(gallery.pages) 页")
            }

        }
        .onChange(of: pageScope) { _, scope in
            #if os(iOS)
            pendingReflow = nil
            reflowPosition.clearFallback()
            #endif
            // Initial notification positioning sets the group and page together.
            let isNotificationScope = scope == notificationPageScope
            notificationPageScope = nil
            invalidateCoverDrag()
            if !isNotificationScope { requestedDownloadPage = 0 }
        }
        .onChange(of: page.index) {
            #if os(iOS)
            pendingReflow = nil
            reflowPosition.clearFallback()
            #endif
            invalidateCoverDrag()
            if requestedDownloadPage != page.index { requestedDownloadPage = page.index }
        }
        .onChange(of: canReorderCovers) {
            if !canReorderCovers { invalidateCoverDrag() }
        }
        .onChange(of: selectedGids) { old, current in
            if !old.isEmpty && current.isEmpty && isSelectMode { exitSelectMode() }
        }
        .onChange(of: visibleGids) { _, current in
            // Bulk actions must never pick up hidden rows after a scope change.
            selectedGids.formIntersection(current)
        }
        .onChange(of: listOrder.key) { _, key in
            if key == .fileSize, storage.sizes.isEmpty {
                Task { await calculateStorageSizes() }
            }
        }
        .fileImporter(isPresented: $showOfflineImportPicker, allowedContentTypes: offlineImportMode.types) { result in
            importOfflineImages(result, fromArchive: offlineImportMode == .archive)
        }
        .alert("无法导入图片", isPresented: Binding(
            get: { offlineImportError != nil },
            set: { if !$0 { offlineImportError = nil } }
        )) {
            Button("好", role: .cancel) { offlineImportError = nil }
        } message: {
            Text(offlineImportError ?? "")
        }
        .onChange(of: selectedLabel) { _, newValue in
            if persistsPreferences { AppSettings.shared.recentDownloadLabel = newValue }
        }
        .task {
            await vm.loadTasks()
            resolveNotification()
            if loadLabels(), persistsPreferences, notification == nil {
                reconcileRememberedLabels()
            }
            await loadReadingProgress()
            await calculateStorageSizes()
        }
        // 在别处点了下载要立刻出现在这一页。
        // 此前只有 .task 会拉一次列表，从首页下载完切过来什么都没有，
        // 得杀掉进程重进才看得到。
        .onReceive(NotificationCenter.default.publisher(for: .galleryDownloadChanged).receive(on: DispatchQueue.main)) { _ in
            Task {
                await vm.loadTasks()
                await calculateStorageSizes()
            }
        }
    }

    // MARK: - 存储空间概览

    /// 汇总条：正在下载 N 本 · 速度 · 剩余时间 · 网络 | 全部暂停
    ///
    /// 设计稿把这一条放在过滤胶囊下方。它回答的是「现在到底在干什么、还要多久」，
    /// 此前只有「总计 xx MB / N 已完成」——那是静态统计，正在下载时最想知道的
    /// 速度与剩余时间都没有。
    private var storageOverview: some View {
        let active = vm.tasks.filter {
            $0.state == DownloadManager.stateDownload || $0.state == DownloadManager.stateWait
        }
        let speed = active.reduce(0) { $0 + $1.speed }
        let remainingBytes = active.reduce(Int64(0)) { sum, t in
            guard t.gallery.pages > 0, t.downloadedPages < t.gallery.pages else { return sum }
            // 用已下载页的平均大小估算剩余量；没有已完成页时按 300KB/页 兜底
            let avg = t.downloadedPages > 0
                ? Int64(1_200_000 / max(t.downloadedPages, 1))
                : Int64(300_000)
            return sum + avg * Int64(t.gallery.pages - t.downloadedPages)
        }

        return HStack(spacing: EhSpacing.meta) {
            if active.isEmpty {
                Image(systemName: "internaldrive")
                    .font(.system(size: 11))
                    .foregroundStyle(EhColor.tertiaryLabel)
                if storage.isScanning {
                    ProgressView().controlSize(.mini)
                } else {
                    Text("共 \(vm.tasks.count) 本 · \(Self.formatFileSize(storage.total))")
                        .font(EhFont.mono(11))
                        .foregroundStyle(EhColor.secondaryLabel)
                }
            } else {
                Text("正在下载 \(active.count) 本")
                    .font(EhFont.mono(11, weight: .medium))
                    .foregroundStyle(EhColor.accent)
                if speed > 0 {
                    Text("· \(DownloadTaskRow.formatSpeed(speed))")
                        .font(EhFont.mono(11))
                        .foregroundStyle(EhColor.secondaryLabel)
                    if remainingBytes > 0 {
                        Text("· 剩余约 \(Self.formatDuration(seconds: Double(remainingBytes) / Double(speed)))")
                            .font(EhFont.mono(11))
                            .foregroundStyle(EhColor.secondaryLabel)
                    }
                }
                Text("· \(NetworkReachability.isConstrainedOrCellular ? "蜂窝" : "Wi-Fi")")
                    .font(EhFont.mono(11))
                    .foregroundStyle(EhColor.tertiaryLabel)
            }

            Spacer(minLength: 8)

            if !active.isEmpty {
                Button("全部暂停") {
                    Haptics.tap()
                    vm.pauseAll()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(EhColor.accent)
                .buttonStyle(.plain)
            } else {
                Button {
                    Task { await calculateStorageSizes() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12))
                        .foregroundStyle(EhColor.tertiaryLabel)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, EhSpacing.page)
        .padding(.vertical, 8)
    }

    /// 把秒数说成人能读的时长
    private static func formatDuration(seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "—" }
        if seconds < 60 { return "\(Int(seconds)) 秒" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟" }
        return String(format: "%.1f 小时", seconds / 3600)
    }

    // MARK: - 批量操作底栏

    private func batchActionBar(visibleGids: Set<Int64>, orderedGids: [Int64], selected: Set<Int64>) -> some View {
        // 浮起玻璃条而非通栏工具栏：与底部导航条同一语言，
        // 且多选态下它是临时出现的，浮条更像「临时接管」而不是常驻结构
        HStack(spacing: 0) {
            let isAll = !visibleGids.isEmpty && selected == visibleGids

            batchButton(symbol: "checkmark", title: "完成", enabled: true) {
                exitSelectMode()
            }
            .accessibilityIdentifier("downloads-selection-done")

            batchButton(
                symbol: isAll ? "checkmark.circle.fill" : "checkmark.circle",
                title: isAll ? "取消全选" : "全选",
                enabled: !visibleGids.isEmpty
            ) {
                selectedGids = isAll ? [] : visibleGids
            }

            batchButton(symbol: "play.fill", title: "开始", enabled: !eligibleForResume(selected).isEmpty) {
                batchResume(orderedGids.filter { selected.contains($0) })
            }
            batchButton(symbol: "pause.fill", title: "暂停", enabled: !eligibleForPause(selected).isEmpty) {
                batchPause(selected)
            }
            batchButton(symbol: "tag", title: "标签", enabled: !selected.isEmpty) {
                showMoveLabelSheet = true
            }
            batchButton(
                symbol: "trash", title: "删除",
                enabled: !selected.isEmpty, tint: EhColor.danger
            ) {
                requestBatchDeletion(selected)
            }
        }
        .frame(height: EhSize.tabBarHeight)
        .ehGlass(cornerRadius: EhSize.tabBarRadius)
        .padding(.horizontal, EhSize.tabBarSideInset)
        .padding(.bottom, EhSize.tabBarBottomInset)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("downloads-selection-bar")
    }

    private func batchButton(
        symbol: String, title: String, enabled: Bool,
        tint: Color = EhColor.accent, action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 17))
                Text(title)
                    .font(EhFont.tiny)
            }
            .foregroundStyle(enabled ? tint : EhColor.tertiaryLabel)
            .frame(maxWidth: .infinity)
            .frame(height: EhSize.tabBarHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - 存储计算

    private func calculateStorageSizes() async {
        let request = storage.begin()
        let tasks = vm.tasks
        let manager = DownloadManager.shared
        let root = manager.finishedDeletionRoot
        let scan = Task.detached(priority: .utility) {
            var sizes: [Int64: Int64] = [:]
            for task in tasks {
                guard !Task.isCancelled else { return (sizes, Int64(0)) }
                let gid = task.gallery.gid
                let name = DownloadManager.galleryDirectoryName(gid: gid, title: task.gallery.bestTitle)
                sizes[gid] = StorageUtils.directorySize(at: root.appendingPathComponent(name))
            }
            // Include files outside the current rows, such as retained files and metadata.
            return (sizes, StorageUtils.directorySize(at: root))
        }
        let (sizes, total) = await withTaskCancellationHandler {
            await scan.value
        } onCancel: {
            scan.cancel()
        }
        guard !Task.isCancelled, manager.finishedDeletionRoot == root else {
            storage.cancel(request)
            return
        }
        storage.finish(request, sizes: sizes, total: total)
    }

    /// 递归计算目录大小
    static func directorySize(at url: URL) -> Int64 {
        StorageUtils.directorySize(at: url)
    }

    /// 格式化文件大小
    static func formatFileSize(_ bytes: Int64) -> String {
        StorageUtils.formatFileSize(bytes)
    }

    // MARK: - 阅读进度

    private func loadReadingProgress() async {
        let tasks = vm.tasks
        let progress: [Int64: Int] = await Task.detached {
            var result: [Int64: Int] = [:]
            for task in tasks {
                let key = "reading_progress_\(task.gallery.gid)"
                if let page = UserDefaults.standard.object(forKey: key) as? Int {
                    result[task.gallery.gid] = page
                }
            }
            return result
        }.value
        readingProgress = progress
    }

    // MARK: - 过滤后的任务列表

    private enum ArchiveDestination {
        case share, airDrop
    }

    private func shareGallery(_ gallery: GalleryInfo, via destination: ArchiveDestination = .share) async {
        guard !isExporting, exportedZip == nil else { return }
        isExporting = true
        defer { isExporting = false }
        do {
            let url = try await GalleryArchiveExporter.exportZip(for: gallery)
            try Task.checkCancellation()
            #if os(macOS)
            if destination == .airDrop {
                guard let service = NSSharingService(named: .sendViaAirDrop),
                      service.canPerform(withItems: [url]) else {
                    exportError = String(localized: "隔空投送不可用。可改用 ZIP 分享。")
                    return
                }
                service.perform(withItems: [url])
                return
            }
            #endif
            // On iOS the system share sheet lets the user choose AirDrop and select a recipient.
            exportedZip = ExportedArchive(url: url)
        } catch is CancellationError {
            return
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func resolveNotification() {
        guard !didResolveNotification, case let .task(gid) = notification else { return }
        didResolveNotification = true
        guard let target = availableTasks.first(where: { $0.gallery.gid == gid }) else { return }
        let targetLabel = target.label ?? ""
        if selectedLabel != targetLabel {
            selectedLabel = targetLabel
            notificationPageScope = pageScope
        }
        let group = shownTasks(in: tasksMatchingLabelCategoryAndSearch)
        guard let index = group.firstIndex(where: { $0.gallery.gid == gid }) else { return }
        requestedDownloadPage = downloadPage(count: group.count).isPaginated ? index / downloadPageSize : 0
        notificationScrollGID = gid
    }

    private var availableTasks: [DownloadTask] {
        var tasks = vm.tasks
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.downloadPaginationFixture {
            tasks = tasks.filter { EhOfflineUIFixture.downloadPaginationIDs.contains($0.gallery.gid)
                || (EhOfflineUIFixture.downloadCoverRouteFixture && $0.gallery.gid == EhOfflineUIFixture.localDownloadCoverGID) }
            if EhOfflineUIFixture.downloadCoverRouteFixture {
                tasks.removeAll { $0.gallery.gid == 900030000052 }
            }
        }
        if let ids = EhOfflineUIFixture.downloadSearchIDs {
            tasks = tasks.filter { ids.contains($0.gallery.gid) }
        }
        if let ids = EhOfflineUIFixture.downloadSortIDs {
            let archiveTitle = EhOfflineUIFixture.downloadSortArchiveTitle
            tasks = tasks.filter { ids.contains($0.gallery.gid) ||
                (archiveTitle != nil && $0.gallery.title == archiveTitle) }
        }
        #endif

        return tasks
    }

    private var tasksInDefaultDisplayOrder: [DownloadTask] {
        let tasks = availableTasks
        guard !manualOrderData.isEmpty else { return tasks }
        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.gallery.gid, $0) })
        return DownloadManualDisplayOrder(data: manualOrderData)
            .applying(to: tasks.map(\.gallery.gid)).compactMap { byID[$0] }
    }

    private var tasksMatchingLabelCategoryAndSearch: [DownloadTask] {
        var tasks = listOrder.key == .queue ? tasksInDefaultDisplayOrder : availableTasks
        // 标签过滤
        if let label = inheritedControls?.label ?? selectedLabel {
            if label.isEmpty {
                // "默认" = 无标签
                tasks = tasks.filter { $0.label == nil || $0.label?.isEmpty == true }
            } else {
                tasks = tasks.filter { $0.label == label }
            }
        }

        if let controls = inheritedControls {
            let status = DownloadStatusFilter(rawValue: controls.status) ?? .all
            tasks = tasks.filter { controls.category.includes($0.gallery.category) && status.includes($0) }
        }
        if categoryFilter != .all {
            tasks = tasks.filter { categoryFilter.includes($0.gallery.category) }
        }

        if let workspaceRoute {
            let candidates = tasks.map { task -> GalleryInfo in
                var gallery = task.gallery
                if gallery.simpleTags?.isEmpty != false {
                    gallery.simpleTags = EhDatabase.shared.searchableTags(gid: gallery.gid)
                }
                return gallery
            }
            let filter = workspaceRoute.retargeted(to: .downloads, candidates: candidates)
            let ids = Set(filter.localList(extra: "", filters: filter.origin.filters).galleries.map(\.gid))
            tasks = tasks.filter { ids.contains($0.gallery.gid) }
        }

        let queries = (workspaceRoute?.origin.downloadQueries ?? []) + [searchText]
        let criteria = queries.map(DownloadLocalSearch.init).filter { !$0.query.isEmpty }
        if !criteria.isEmpty {
            tasks = tasks.filter { task in
                // Avoid a second database read for a nested workspace's
                // inherited queries on the same record.
                var stored: [String]?
                return criteria.allSatisfy { criterion in
                    criterion.matches(task.gallery) {
                        if let stored { return stored }
                        let tags = EhDatabase.shared.searchableTags(gid: task.gallery.gid)
                        stored = tags
                        return tags
                    }
                }
            }
        }

        return tasks
    }

    private func shownTasks(in base: [DownloadTask]) -> [DownloadTask] {
        listOrder.apply(to: base.filter { statusFilter.includes($0) }, measuredSizes: storage.sizes)
    }

    private var emptyTitle: String {
        if workspaceRoute != nil || selectedLabel != nil || statusFilter != .all || categoryFilter != .all || !searchText.isEmpty {
            return "无匹配下载"
        }
        return "暂无下载"
    }

    private var emptyDescription: String {
        if workspaceRoute != nil || selectedLabel != nil || statusFilter != .all || categoryFilter != .all || !searchText.isEmpty {
            return "试试更换筛选条件"
        }
        return "在画廊详情页点击下载按钮"
    }

    // MARK: - 下载状态和标签

    /// iOS 在右侧抽屉切换分组。顶部保留状态筛选和当前分组。
    private func labelPicker(base: [DownloadTask]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                statusChip(.all, title: "全部", count: base.count)
                statusChip(.active, title: "进行中", count: countForFilter(.active, in: base))
                statusChip(.finished, title: "已完成", count: countForFilter(.finished, in: base))

                #if os(iOS)
                let hasLabelControls = selectedLabel != nil
                #else
                let hasLabelControls = !labels.isEmpty || selectedLabel != nil
                #endif
                if hasLabelControls {
                    Rectangle()
                        .fill(EhColor.hairline)
                        .frame(width: 1, height: 18)
                        .padding(.horizontal, 2)
                }

                if let inherited = inheritedControls?.label {
                    labelChip(title: inherited.isEmpty ? "默认" : inherited, isSelected: true) {}
                        .disabled(true)
                        .accessibilityIdentifier("downloads-pinned-label")
                } else {
                    #if os(macOS)
                    labelChip(title: "默认", isSelected: selectedLabel == "") {
                        selectedLabel = selectedLabel == "" ? nil : ""
                        exitSelectMode()
                    }
                    ForEach(labels, id: \.id) { label in
                        labelChip(title: label.label, isSelected: selectedLabel == label.label) {
                            selectedLabel = selectedLabel == label.label ? nil : label.label
                            exitSelectMode()
                        }
                    }
                    #else
                    if let selectedLabel {
                        Text(labelTitle(selectedLabel))
                            .font(EhFont.meta)
                            .foregroundStyle(EhColor.secondaryLabel)
                            .accessibilityIdentifier("downloads-current-label")
                    }
                    #endif
                }
            }
            .padding(.horizontal, EhSpacing.page)
        }
        .frame(height: 46)
    }

    #if os(iOS)
    private func labelTitle(_ label: String?) -> String {
        guard let label else { return "全部" }
        return label.isEmpty ? "默认" : label
    }

    private var downloadLabelDrawer: some View {
        let counts = Dictionary(grouping: availableTasks) { $0.label ?? "" }.mapValues(\.count)
        return VStack(spacing: 0) {
            HStack(spacing: EhSpacing.meta) {
                Text("下载分组").font(.system(size: 20, weight: .bold))
                Spacer(minLength: 0)
                Button {
                    showsLabelDrawer = false
                    showLabelManager = true
                } label: {
                    Label("管理标签", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("downloads-manage-labels")
                Button { showsLabelDrawer = false } label: {
                    Label("关闭下载分组", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("downloads-label-close")
            }
            .padding(.leading, EhSpacing.page)
            .padding(.trailing, EhSpacing.meta)

            EhHairline(inset: EhSpacing.page)
            List {
                downloadLabelRow(nil, id: "all", count: availableTasks.count)
                downloadLabelRow("", id: "default", count: counts["", default: 0])
                ForEach(labels, id: \.id) { record in
                    downloadLabelRow(record.label, id: "custom-\(record.label)", count: counts[record.label, default: 0])
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .background(EhColor.background)
    }

    private func downloadLabelRow(_ label: String?, id: String, count: Int) -> some View {
        let selected = label == selectedLabel
        return Button {
            guard canOpenLabelDrawer, !selected else { return }
            // A label changes the candidate list, not the applied search.
            selectedLabel = label
            showsLabelDrawer = false
            Haptics.tap()
        } label: {
            HStack {
                Text(labelTitle(label))
                Spacer()
                Text(count.formatted()).font(EhFont.meta).foregroundStyle(EhColor.secondaryLabel)
                if selected { Image(systemName: "checkmark").foregroundStyle(EhColor.accent) }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("downloads-label-\(id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    #endif

    private func statusChip(_ filter: DownloadStatusFilter, title: String, count: Int) -> some View {
        let isSelected = statusFilter == filter
        return Button {
            statusFilter = filter
            exitSelectMode()
            Haptics.tap()
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                if count > 0 {
                    Text("\(count)")
                        .font(EhFont.mono(11))
                        .foregroundStyle(
                            isSelected ? EhColor.onAccentFill.opacity(0.7) : EhColor.tertiaryLabel
                        )
                }
            }
            .foregroundStyle(isSelected ? EhColor.onAccentFill : EhColor.secondaryLabel)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background { Capsule().fill(isSelected ? EhColor.accentFill : EhColor.fill) }
        }
        .buttonStyle(.plain)
    }

    private func labelChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            Haptics.tap()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? EhColor.onAccentFill : EhColor.secondaryLabel)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background { Capsule().fill(isSelected ? EhColor.accentFill : EhColor.fill) }
        }
        .buttonStyle(.plain)
    }

    private func countForFilter(_ filter: DownloadStatusFilter, in base: [DownloadTask]) -> Int {
        base.reduce(into: 0) { count, task in
            if filter.includes(task) { count += 1 }
        }
    }

    private func importOfflineImages(_ result: Result<URL, Error>, fromArchive: Bool) {
        guard !isImportingOfflineImages else { return }
        switch result {
        case .failure(let error):
            offlineImportError = error.localizedDescription
        case .success(let folder):
            isImportingOfflineImages = true
            Task {
                defer { isImportingOfflineImages = false }
                do {
                    let gallery = if fromArchive {
                        try await DownloadManager.shared.importImageArchive(folder)
                    } else {
                        try await DownloadManager.shared.importImageFolder(folder)
                    }
                    await vm.loadTasks()
                    selectedLabel = nil
                    statusFilter = .all
                    if !categoryFilter.includes(gallery.category) { categoryFilter = .all }
                    queryEditor.apply("")
                    isSearching = false
                    EhToast.success("已导入 \(gallery.pages) 页图片")
                    await calculateStorageSizes()
                } catch is CancellationError {
                    return
                } catch {
                    offlineImportError = error.localizedDescription
                }
            }
        }
    }

    // MARK: - 主工具栏菜单

    private func openDownloadSearch() {
        guard workspaceIsActive, !isSelectMode else { return }
        queryEditor.cancel()
        isSearching = true
    }

    private func submitDownloadSearch() {
        guard workspaceIsActive, isSearching, !isSelectMode else { return }
        let query = DownloadLocalSearch(queryEditor.draft).query
        _ = GallerySearchHistory.record(query)
        applyDownloadSearch(query)
    }

    private func applyDownloadSearch(_ query: String) {
        if queryEditor.apply(query) { exitSelectMode() }
    }

    private func enterSelectMode() {
        isSelectMode = true
        selectedGids.removeAll()
    }

    private func mainToolbarMenu(base: [DownloadTask], visibleGids: Set<Int64>, orderedGids: [Int64], selected: Set<Int64>) -> some View {
        Menu {
            if isSelectMode {
                // 选择模式工具
                Button {
                    selectedGids = selected == visibleGids ? [] : visibleGids
                } label: {
                    let allSelected = !visibleGids.isEmpty && selected == visibleGids
                    Label(allSelected ? "取消全选" : "全选", systemImage: allSelected ? "square" : "checkmark.square")
                }
                .disabled(visibleGids.isEmpty)

                Divider()

                Button {
                    batchResume(orderedGids.filter { selected.contains($0) })
                } label: {
                    Label("批量开始 (\(eligibleForResume(selected).count))", systemImage: "play")
                }
                .disabled(eligibleForResume(selected).isEmpty)

                Button {
                    batchPause(selected)
                } label: {
                    Label("批量暂停 (\(eligibleForPause(selected).count))", systemImage: "pause")
                }
                .disabled(eligibleForPause(selected).isEmpty)

                // 移动标签
                if !labels.isEmpty {
                    Button {
                        showMoveLabelSheet = true
                    } label: {
                        Label("移动标签 (\(selected.count))", systemImage: "tag")
                    }
                    .disabled(selected.isEmpty)
                }

                Divider()

                Button(role: .destructive) {
                    requestBatchDeletion(selected)
                } label: {
                    Label("批量删除 (\(selected.count))", systemImage: "trash")
                }
                .disabled(selected.isEmpty)

                Divider()

                Button {
                    exitSelectMode()
                } label: {
                    Label("退出选择", systemImage: "xmark.circle")
                }
            } else {
                // 普通模式

                // 状态过滤 (对齐 Android DownloadsScene 状态筛选)
                Picker("状态过滤", selection: $statusFilter) {
                    ForEach(DownloadStatusFilter.allCases) { filter in
                        let count = countForFilter(filter, in: base)
                        if filter == .all {
                            Text(filter.rawValue).tag(filter)
                        } else {
                            Text("\(filter.rawValue) (\(count))").tag(filter)
                        }
                    }
                }

                Menu {
                    Picker("画廊分类", selection: $categoryFilter) {
                        ForEach(DownloadListCategory.options, id: \.self) { category in
                            Text(category.title).tag(category)
                        }
                    }
                } label: {
                    Label("分类：\(categoryFilter.title)", systemImage: "square.grid.2x2")
                }
                .accessibilityIdentifier("downloads-category")

                Menu {
                    Picker("排序依据", selection: $listOrder.key) {
                        ForEach(DownloadListOrder.Key.allCases, id: \.self) { key in
                            Text(key.title).tag(key)
                        }
                    }
                    if listOrder.key != .queue {
                        Picker("方向", selection: $listOrder.ascending) {
                            Text("升序").tag(true)
                            Text("降序").tag(false)
                        }
                    }
                } label: {
                    Label("排序：\(listOrder.key.title)", systemImage: "arrow.up.arrow.down")
                }
                .accessibilityIdentifier("downloads-order")

                Divider()

                if !usesWideCards {
                    Button { coverDragEnabled.toggle() } label: {
                        Label(coverDragEnabled ? "关闭拖动排序" : "开启拖动排序", systemImage: "hand.draw")
                    }
                    .accessibilityIdentifier("downloads-reorder-toggle")
                    .disabled(listOrder.key != .queue)
                    Button(action: enterSelectMode) {
                        Label("批量操作", systemImage: "checkmark.circle")
                    }
                }

                Button {
                    offlineImportMode = .folder
                    showOfflineImportPicker = true
                } label: {
                    Label(isImportingOfflineImages ? "正在导入图片…" : "导入图片文件夹",
                          systemImage: "folder.badge.plus")
                }
                .disabled(isImportingOfflineImages)

                Button {
                    offlineImportMode = .archive
                    showOfflineImportPicker = true
                } label: {
                    Label("导入 ZIP / CBZ", systemImage: "archivebox")
                }
                .disabled(isImportingOfflineImages)

                // 默认下载标签：随时可改，不必等到下一次下载时用「记住」勾选。
                // 对齐 Android DownloadsScene 抽屉里的 action_default_download_label。
                Menu {
                    Button {
                        AppSettings.shared.hasDefaultDownloadLabel = false
                        AppSettings.shared.defaultDownloadLabel = nil
                        EhToast.info("下载时会重新询问标签")
                    } label: {
                        Label("每次询问", systemImage: "questionmark.circle")
                    }
                    Button {
                        AppSettings.shared.hasDefaultDownloadLabel = true
                        AppSettings.shared.defaultDownloadLabel = nil
                        EhToast.success("默认下载到「默认分组」")
                    } label: {
                        Label("默认分组", systemImage: "tray")
                    }
                    ForEach(labels, id: \.label) { record in
                        Button {
                            AppSettings.shared.hasDefaultDownloadLabel = true
                            AppSettings.shared.defaultDownloadLabel = record.label
                            EhToast.success("默认下载到「\(record.label)」")
                        } label: {
                            Label(record.label, systemImage: "tag")
                        }
                    }
                } label: {
                    let name = AppSettings.shared.hasDefaultDownloadLabel
                        ? (AppSettings.shared.defaultDownloadLabel ?? "默认分组")
                        : "每次询问"
                    Label("默认下载标签：\(name)", systemImage: "tag")
                }

                Button {
                    showLabelManager = true
                } label: {
                    Label("管理下载标签", systemImage: "tag")
                }

                if workspaceRoute == nil {
                    // 批量重置阅读进度 (对齐 Android action_reset_reading_progress)
                    Button {
                        showResetProgressConfirm = true
                    } label: {
                        Label("重置全部阅读进度", systemImage: "arrow.counterclockwise")
                    }

                    Divider()

                    Button {
                        vm.resumeAll()
                    } label: {
                        Label("全部开始", systemImage: "play.fill")
                    }

                    Button {
                        vm.pauseAll()
                    } label: {
                        Label("全部暂停", systemImage: "pause.fill")
                    }

                    Divider()
                }

                let completed = vm.finishedDeletionSnapshot.filter { workspaceRoute == nil || visibleGids.contains($0.key) }
                Button(role: .destructive) {
                    guard !completed.isEmpty else { return }
                    finishedDeletionRequest = .init(targets: completed, root: DownloadManager.shared.finishedDeletionRoot)
                    showClearFinishedConfirm = true
                } label: {
                    Label(workspaceRoute == nil ? "清空已完成" : "清空当前已完成", systemImage: "trash")
                }
                .disabled(completed.isEmpty)
            }
        } label: {
            Image(systemName: isSelectMode ? "checkmark.circle.fill" : "ellipsis.circle")
        }
        .accessibilityIdentifier("downloads-actions")
    }

    // MARK: - 下载列表

    private func downloadOrigin(visible: [DownloadTask]) -> TagWorkspaceOrigin {
        // Carry the effective constraint, not a child's "all" display choice.
        let inheritedStatus = inheritedControls.flatMap { DownloadStatusFilter(rawValue: $0.status) } ?? .all
        let effectiveStatus = (inheritedStatus == .all || (inheritedStatus == .active && statusFilter != .all))
            ? statusFilter : inheritedStatus
        let inheritedCategory = inheritedControls?.category ?? .all
        let controls = TagWorkspaceOrigin.DownloadControls(
            label: inheritedControls?.label ?? selectedLabel,
            status: effectiveStatus.rawValue,
            category: inheritedCategory == .all ? categoryFilter : inheritedCategory,
            order: listOrder.key.rawValue, ascending: listOrder.ascending
        )
        var origin = TagWorkspaceOrigin(scope: .downloads, query: workspaceRoute?.origin.query ?? "",
                                       candidates: visible.map(\.gallery), downloadControls: controls)
        origin.downloadQueries = workspaceRoute?.origin.downloadQueries ?? []
        if !searchText.isEmpty, !origin.downloadQueries.contains(searchText) {
            origin.downloadQueries.append(searchText)
        }
        if let workspaceRoute { origin.filters = workspaceRoute.origin.filters }
        return origin
    }

    private func downloadTagRoute(_ tag: String, visible: [DownloadTask]) -> TagWorkspaceRoute {
        let origin = downloadOrigin(visible: visible)
        if let workspaceRoute {
            let tags = workspaceRoute.tags
            return TagWorkspaceRoute(origin: origin, tags: tags.contains(tag) ? tags : tags + [tag])
        }
        return origin.selecting(tag)
    }

    private func downloadPageBar(_ page: DownloadPagination, count: Int) -> some View {
        let total = Text("共 \(count) 本")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityValue("第 \(page.index + 1) / \(page.pageCount) 页")
            .accessibilityIdentifier(workspaceIsActive ? "downloads-page-indicator" : "downloads-inactive-page-indicator")

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                total.fixedSize()
                downloadPageButtons(page).fixedSize()
                downloadPageSizeMenu().fixedSize()
            }
            VStack(spacing: 0) {
                downloadPageButtons(page)
                HStack {
                    total
                    Spacer(minLength: 4)
                    downloadPageSizeMenu()
                }
            }
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, EhSpacing.page)
        .padding(.vertical, 2)
        .background(appearance.windowBackground)
    }

    private func downloadPageButtons(_ page: DownloadPagination) -> some View {
        HStack(spacing: 2) {
            Button { requestedDownloadPage = page.index - 1 } label: {
                Image(systemName: "chevron.left").frame(width: 34, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("上一页")
            .accessibilityIdentifier("downloads-page-previous")
            .disabled(page.index == 0 || isSelectMode)

            ForEach(page.pageButtons, id: \.self) { index in
                let current = index == page.index
                Button {
                    requestedDownloadPage = index
                } label: {
                    Text((index + 1).formatted(.number.grouping(.never)))
                        .font(.footnote.monospacedDigit().weight(current ? .bold : .regular))
                        .padding(.horizontal, 4)
                        .frame(minWidth: 30, minHeight: 44)
                        .background {
                            if current {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(EhColor.accent.opacity(0.15))
                                    .padding(.vertical, 8)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("第 \(index + 1) 页")
                .accessibilityAddTraits(current ? .isSelected : [])
                .accessibilityIdentifier("downloads-page-number-\(index + 1)")
                .disabled(isSelectMode)
            }

            Button { requestedDownloadPage = page.index + 1 } label: {
                Image(systemName: "chevron.right").frame(width: 34, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("下一页")
            .accessibilityIdentifier("downloads-page-next")
            .disabled(page.index + 1 >= page.pageCount || isSelectMode)
        }
    }

    private func downloadPageSizeMenu() -> some View {
        Menu {
            ForEach(AppSettings.downloadPageSizes, id: \.self) { size in
                Button("每页 \(size) 本") {
                    guard size != downloadPageSize else { return }
                    requestedDownloadPage = 0
                    if persistsPreferences { AppSettings.shared.downloadPageSize = size }
                    else { localDownloadPageSize = size }
                }
            }
        } label: {
            Label("每页 \(downloadPageSize) 本", systemImage: "chevron.down")
                .font(.caption)
                .padding(.vertical, 8)
        }
        .accessibilityIdentifier("downloads-page-size")
        .disabled(isSelectMode)
    }

    private func coverDragPage() -> (index: Int, tasks: [DownloadTask]) {
        let all = shownTasks(in: tasksMatchingLabelCategoryAndSearch)
        let page = downloadPage(count: all.count)
        return (page.index, Array(all[page.range]))
    }

    private func coverDragChanged(gid: Int64, point: CGPoint, scopeID: UUID) {
        guard scopeID == coverDragScopeID, canReorderCovers else { return }
        if activeCoverDrag?.source != gid {
            let page = coverDragPage()
            guard page.tasks.contains(where: { $0.gallery.gid == gid }) else { return }
            activeCoverDrag = CoverDrag(source: gid, scope: pageScope, pageIndex: page.index,
                                        visibleRecords: page.tasks.map(\.recordIdentity))
        }
        let target = coverDropTarget(at: point)
        if coverDragTarget != target { coverDragTarget = target }
    }

    private func coverDropTarget(at point: CGPoint) -> Int64? {
        guard coverDropViewport.contains(point) else { return nil }
        return coverDropFrames.first { $0.value.contains(point) }?.key
    }

    private func cancelCoverDrag() {
        activeCoverDrag = nil
        coverDragTarget = nil
    }

    private func invalidateCoverDrag() {
        coverDragScopeID = UUID()
        cancelCoverDrag()
    }

    private func finishCoverDrag(gid: Int64, point: CGPoint?, scopeID: UUID) {
        guard scopeID == coverDragScopeID else { return }
        let drag = activeCoverDrag
        cancelCoverDrag()
        guard canReorderCovers, let drag, drag.source == gid, let point,
              let target = coverDropTarget(at: point) else { return }
        let page = coverDragPage()
        guard pageScope == drag.scope, page.index == drag.pageIndex,
              page.tasks.map(\.recordIdentity) == drag.visibleRecords,
              let updated = DownloadManualDisplayOrder.moving(
                    drag.source, onto: target, in: tasksInDefaultDisplayOrder.map(\.gallery.gid),
                    visible: page.tasks.map(\.gallery.gid)
              ) else { return }
        manualOrderData = updated
    }

    @ViewBuilder
    private func dropTarget<Content: View>(_ content: Content, gid: Int64) -> some View {
        if canReorderCovers {
            content.background {
                GeometryReader { geometry in
                    Color.clear.preference(key: CoverDropFrames.self, value: [
                        gid: geometry.frame(in: .named(DownloadManualDisplayOrder.coordinateSpace))
                    ])
                }
            }
            .overlay {
                if coverDragTarget == gid {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(EhColor.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
        } else {
            content
        }
    }

    private func downloadsInPane(_ visible: [DownloadTask], scope: [DownloadTask]) -> some View {
        #if os(iOS)
        GeometryReader { geometry in
            let width = geometry.size.width
            if width >= 600 {
                let metrics = GalleryDetailGridMetrics(paneWidth: width,
                    viewport: viewport ?? CGSize(width: width, height: geometry.size.height),
                    scale: displayScale, detailSize: detailCardWidth)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: metrics.spacing),
                                              count: metrics.columns), spacing: metrics.spacing) {
                        ForEach(visible, id: \.gallery.gid) { task in
                            dropTarget(downloadCell(task, scope: scope), gid: task.gallery.gid)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(EhColor.card, in: RoundedRectangle(cornerRadius: 6))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 6).strokeBorder(EhColor.cardStroke)
                                        .allowsHitTesting(false)
                                }
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier("download-card-\(task.gallery.gid)")
                                .padding(2)
                                .modifier(LibraryReflowSample(gid: task.gallery.gid, wide: true, position: reflowPosition))
                                .id(task.gallery.gid)
                        }
                    }
                    .padding(.horizontal, metrics.inset)
                    .padding(.vertical, 4)
                }
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                    reflowPosition.setViewport($0, wide: true)
                }
                .accessibilityIdentifier(workspaceIsActive ? "downloads-active-grid" : "downloads-inactive-grid")
                .ehTabBarAutoHide(enabled: !isSelectMode)
            } else {
                downloadList(visible, scope: scope)
            }
        }
        #else
        downloadList(visible, scope: scope)
        #endif
    }

    @ViewBuilder
    private func downloadCell(_ task: DownloadTask, scope: [DownloadTask]) -> some View {
        let gid = task.gallery.gid
        if isSelectMode {
            Button {
                toggleSelection(gid: gid)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: selectedGids.contains(gid) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selectedGids.contains(gid) ? Color.accentColor : Color.secondary)
                    DownloadTaskRow(task: task, readingPage: readingProgress[gid], storageSize: storage.sizes[gid])
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            let open: () -> Void = { readerGallery = task.gallery }
            let tagTap: ((String) -> Void)? = task.gallery.simpleTags?.isEmpty == false
                ? workspaceNavigation.map { navigation in
                    { tag in navigation.open(downloadTagRoute(tag, visible: scope)) }
                }
                : nil
            let imported = OfflineGallery.isImported(gid: gid, token: task.gallery.token)
            let scopeID = coverDragScopeID
            DownloadTaskRow(
                task: task, readingPage: readingProgress[gid], storageSize: storage.sizes[gid],
                onTagTap: tagTap,
                coverAction: .init(
                    title: imported ? "本地导入信息" : "查看画廊详情",
                    identifier: "download-cover-\(gid)",
                    perform: {
                        if imported { localCoverInfo = task.gallery }
                        else {
                            coverDetail = WorkspaceGalleryDestination(
                                gallery: task.gallery, origin: downloadOrigin(visible: scope), route: workspaceRoute
                            )
                        }
                    },
                    reorderDrag: canReorderCovers ? .init(
                        space: DownloadManualDisplayOrder.coordinateSpace,
                        identity: scopeID,
                        changed: { coverDragChanged(gid: gid, point: $0, scopeID: scopeID) },
                        ended: { finishCoverDrag(gid: gid, point: $0, scopeID: scopeID) }
                    ) : nil
                ),
                onRead: open,
                actions: .init(
                    pause: { vm.pauseTask(gid: gid) },
                    resume: { vm.resumeTask(gid: gid) },
                    requestDelete: {
                        deletingTaskGid = gid
                        showSingleDeleteConfirm = true
                    },
                    share: { Task { await shareGallery(task.gallery) } },
                    airDrop: { Task { await shareGallery(task.gallery, via: .airDrop) } }
                )
            )
        }
    }

    private func downloadList(_ visible: [DownloadTask], scope: [DownloadTask]) -> some View {
        List {
            ForEach(visible, id: \.gallery.gid) { task in
                dropTarget(downloadCell(task, scope: scope), gid: task.gallery.gid)
                    #if os(iOS)
                    .modifier(LibraryReflowSample(gid: task.gallery.gid, wide: false, position: reflowPosition))
                    .id(task.gallery.gid)
                    #endif
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier(workspaceIsActive ? "downloads-active-list" : "downloads-inactive-list")
        #if os(iOS)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
            reflowPosition.setViewport($0, wide: false)
        }
        .ehTabBarAutoHide(enabled: !isSelectMode)
        #endif
    }

    private func downloadContent(_ visible: [DownloadTask], scope: [DownloadTask]) -> some View {
        downloadsInPane(visible, scope: scope)
        .background {
            if canReorderCovers {
                GeometryReader { geometry in
                    Color.clear.preference(key: CoverDropViewport.self,
                        value: geometry.frame(in: .named(DownloadManualDisplayOrder.coordinateSpace)))
                }
            }
        }
        .overlay {
            if isExporting {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在打包…").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .alert("分享失败", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("好") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
        .sheet(item: $exportedZip) { archive in
            #if os(iOS)
            ShareSheet(items: [archive.url])
            #else
            // macOS: 直接在 Finder 里定位打包好的 zip
            Color.clear.onAppear {
                NSWorkspace.shared.activateFileViewerSelecting([archive.url])
                exportedZip = nil
            }
            #endif
        }
        #if os(iOS)
        .fullScreenCover(item: $readerGallery) { gallery in
            ImageReaderView(gid: gallery.gid, token: gallery.token, pages: gallery.pages, galleryHint: gallery)
                .id(gallery.gid)
                .presentationBackground(.clear)
        }
        #else
        .sheet(item: $readerGallery) { gallery in
            ImageReaderView(gid: gallery.gid, token: gallery.token, pages: gallery.pages, galleryHint: gallery)
                .id(gallery.gid)
                .frame(minWidth: 800, minHeight: 600)
        }
        #endif
    }

    // MARK: - 批量移动标签 Sheet

    private var batchMoveLabelSheet: some View {
        NavigationStack {
            List {
                // 移到默认 (无标签)
                Button {
                    batchChangeLabel(nil)
                    showMoveLabelSheet = false
                } label: {
                    Label("默认", systemImage: "tray")
                }

                // 具体标签
                ForEach(labels, id: \.id) { label in
                    Button {
                        batchChangeLabel(label.label)
                        showMoveLabelSheet = false
                    } label: {
                        Label(label.label, systemImage: "tag")
                    }
                }
            }
            .navigationTitle("移动到标签")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showMoveLabelSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - 辅助

    private func toggleSelection(gid: Int64) {
        if selectedGids.contains(gid) {
            selectedGids.remove(gid)
        } else {
            selectedGids.insert(gid)
        }
    }

    private func exitSelectMode() {
        isSelectMode = false
        selectedGids.removeAll()
    }

    // MARK: - 标签管理

    /// 标签管理（对齐 Android DownloadLabelsScene：重命名 / 删除 / 拖动排序）
    private var labelManagerSheet: some View {
        NavigationStack {
            List {
                if let labelManagementError {
                    Text(labelManagementError)
                        .foregroundStyle(EhColor.secondaryLabel)
                        .accessibilityIdentifier("download-label-management-error")
                }
                if labels.isEmpty {
                    Text("无下载标签。可新建标签以分组下载。")
                        .font(EhFont.caption)
                        .foregroundStyle(EhColor.secondaryLabel)
                } else {
                    ForEach(labels, id: \.id) { record in
                        Button {
                            labelManagementError = nil
                            renamingLabel = record
                            renameText = record.label
                            showRenameLabelAlert = true
                        } label: {
                            HStack {
                                Image(systemName: "tag")
                                    .foregroundStyle(EhColor.accent)
                                Text(record.label).foregroundStyle(EhColor.label)
                                Spacer()
                                Text("\(taskCount(for: record.label))")
                                    .font(EhFont.mono(12))
                                    .foregroundStyle(EhColor.tertiaryLabel)
                            }
                        }
                        .accessibilityIdentifier("manage-download-label-\(record.label)")
                    }
                    .onMove { source, destination in
                        var reordered = labels
                        reordered.move(fromOffsets: source, toOffset: destination)
                        try? EhDatabase.shared.reorderDownloadLabels(reordered)
                        loadLabels()
                    }
                    .onDelete { offsets in
                        guard offsets.count == 1, let index = offsets.first,
                              labels.indices.contains(index) else { return }
                        labelManagementError = nil
                        deletingLabel = labels[index]
                        showDeleteLabelConfirm = true
                    }
                }
            }
            .navigationTitle("下载标签")
            .alert("重命名标签", isPresented: $showRenameLabelAlert) {
                TextField("新名称", text: $renameText)
                Button("取消", role: .cancel) { renameText = "" }
                Button("确定") {
                    if let label = renamingLabel {
                        renameLabel(label, newName: renameText)
                    }
                    renameText = ""
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .navigationBarLeading) { EditButton() }
                #endif
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        labelManagementError = nil
                        newLabelName = ""
                        showNewLabelAlert = true
                    } label: {
                        Label("新建标签", systemImage: "plus")
                    }
                    .accessibilityIdentifier("download-label-manager-add")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showLabelManager = false }
                        .accessibilityIdentifier("download-label-manager-done")
                }
            }
        }
        .alert("删除下载标签", isPresented: $showDeleteLabelConfirm, presenting: deletingLabel) { record in
            Button("取消", role: .cancel) { deletingLabel = nil }
            Button("删除标签", role: .destructive) {
                deletingLabel = nil
                deleteLabel(record)
            }
        } message: { record in
            Text("删除「\(record.label)」后，组内下载将移至默认分组。文件不会删除。")
        }
        .alert("新建标签", isPresented: $showNewLabelAlert) {
            TextField("标签名称", text: $newLabelName)
            Button("取消", role: .cancel) { newLabelName = "" }
            Button("创建") {
                createLabel(newLabelName)
                newLabelName = ""
            }
        }
        .onDisappear { labelManagementError = nil }
    }

    private func taskCount(for label: String) -> Int {
        vm.tasks.filter { $0.label == label }.count
    }

    /// 重置所有下载画廊的阅读进度 (对齐 Android DownloadManager.resetAllReadingProgress)
    ///
    /// 阅读进度存在 UserDefaults 的 reading_progress_<gid> 里，
    /// 只清进度，不动已下载的文件。
    private func resetAllReadingProgress() {
        for task in vm.tasks {
            UserDefaults.standard.removeObject(forKey: "reading_progress_\(task.gallery.gid)")
        }
        Task {
            await loadReadingProgress()
            EhToast.success("已重置 \(vm.tasks.count) 本的阅读进度")
        }
    }

    @discardableResult
    private func loadLabels() -> Bool {
        guard let loaded = try? EhDatabase.shared.getAllDownloadLabels() else { return false }
        labels = loaded
        return true
    }

    private func reconcileRememberedLabels() {
        let known = Set(labels.map(\.label))
        if let selection = selectedLabel, !selection.isEmpty, !known.contains(selection),
           !vm.tasks.contains(where: { $0.label == selection }) {
            selectedLabel = nil
        }
        if let remembered = AppSettings.shared.defaultDownloadLabel, !known.contains(remembered) {
            AppSettings.shared.defaultDownloadLabel = nil
        }
    }

    private func createLabel(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != "默认", name != "全部" else {
            labelManagementError = "标签名称无效"
            return
        }
        do {
            if try EhDatabase.shared.containsDownloadLabel(name) {
                labelManagementError = "标签名称已存在"
                return
            }
            try EhDatabase.shared.insertDownloadLabel(name)
            loadLabels()
        } catch {
            labelManagementError = "无法创建标签"
        }
    }

    private func renameLabel(_ record: DownloadLabelRecord, newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = record.id, name != record.label else { return }
        guard !name.isEmpty, name != "默认", name != "全部" else {
            labelManagementError = "标签名称无效"
            return
        }
        Task {
            do {
                try await DownloadManager.shared.renameLabel(id: id, from: record.label, to: name)
                if AppSettings.shared.recentDownloadLabel == record.label {
                    AppSettings.shared.recentDownloadLabel = name
                }
                if AppSettings.shared.defaultDownloadLabel == record.label {
                    AppSettings.shared.defaultDownloadLabel = name
                }
                if selectedLabel == record.label { selectedLabel = name }
                loadLabels()
                await vm.loadTasks()
            } catch EhDatabase.DownloadLabelMutationError.duplicateName {
                labelManagementError = "标签名称已存在"
            } catch {
                labelManagementError = "无法重命名标签"
                loadLabels()
            }
        }
    }

    private func deleteLabel(_ record: DownloadLabelRecord) {
        guard let id = record.id else { return }
        Task {
            do {
                try await DownloadManager.shared.deleteLabel(id: id, expectedName: record.label)
                if AppSettings.shared.recentDownloadLabel == record.label {
                    AppSettings.shared.recentDownloadLabel = ""
                }
                if AppSettings.shared.defaultDownloadLabel == record.label {
                    AppSettings.shared.defaultDownloadLabel = nil
                }
                if selectedLabel == record.label { selectedLabel = "" }
                loadLabels()
                await vm.loadTasks()
            } catch {
                labelManagementError = "无法删除标签"
                loadLabels()
            }
        }
    }

    // MARK: - 批量操作

    private func eligibleForPause(_ targets: Set<Int64>) -> Set<Int64> {
        Set(vm.tasks.compactMap { task in
            guard targets.contains(task.gallery.gid),
                  task.canPause else { return nil }
            return task.gallery.gid
        })
    }

    private func eligibleForResume(_ targets: Set<Int64>) -> Set<Int64> {
        Set(vm.tasks.compactMap { task in
            guard targets.contains(task.gallery.gid),
                  task.canResume else { return nil }
            return task.gallery.gid
        })
    }

    private func batchPause(_ selected: Set<Int64>) {
        let targets = eligibleForPause(selected)
        guard !targets.isEmpty else { return }
        Task {
            for gid in targets {
                await DownloadManager.shared.pauseDownload(gid: gid)
            }
            await vm.loadTasks()
            exitSelectMode()
        }
    }

    private func batchResume(_ selectedInDisplayOrder: [Int64]) {
        let targets = eligibleForResume(Set(selectedInDisplayOrder))
        guard !targets.isEmpty else { return }
        let ordered = selectedInDisplayOrder.filter { targets.contains($0) }
        Task {
            await DownloadManager.shared.resumeBatch(gids: ordered, ascending: AppSettings.shared.downloadOrderAscending)
            await vm.loadTasks()
            exitSelectMode()
        }
    }

    private func requestBatchDeletion(_ selected: Set<Int64>) {
        let targets = Dictionary(uniqueKeysWithValues: vm.tasks.compactMap { task in
            selected.contains(task.gallery.gid) ? (task.gallery.gid, task.recordIdentity) : nil
        })
        guard !targets.isEmpty else { return }
        pendingBatchDeletion = .init(targets: targets, root: DownloadManager.shared.finishedDeletionRoot)
        showBatchDeleteConfirm = true
    }

    private func batchDelete(withFiles: Bool) {
        guard let request = pendingBatchDeletion else { return }
        pendingBatchDeletion = nil
        Task {
            await DownloadManager.shared.deleteConfirmedDownloads(matching: request.targets, in: request.root, withFiles: withFiles)
            await vm.loadTasks()
            exitSelectMode()
        }
    }

    private func batchChangeLabel(_ label: String?) {
        let matches = shownTasks(in: tasksMatchingLabelCategoryAndSearch)
        let visibleGids = Set(matches[downloadPage(count: matches.count).range].map(\.gallery.gid))
        let targets = selectedGids.intersection(visibleGids)
        Task {
            await DownloadManager.shared.changeLabel(gids: Array(targets), label: label)
            await vm.loadTasks()
            exitSelectMode()
        }
    }
}

// MARK: - Download Task Row

struct DownloadTaskRow: View {
    let task: DownloadTask
    let readingPage: Int?      // 阅读进度 (当前页索引)
    let storageSize: Int64?    // 画廊占用空间 (字节)
    var onTagTap: ((String) -> Void)? = nil
    var coverAction: EhGalleryRow.CoverAction? = nil
    var onRead: (() -> Void)? = nil
    // Without actions the row is a passive label inside the selection button.
    var actions: Actions? = nil

    struct Actions {
        let pause: () -> Void
        let resume: () -> Void
        let requestDelete: () -> Void
        let share: () -> Void
        let airDrop: () -> Void
    }

    /// 已读比例，画在封面底部
    private var readProgressFraction: Double? {
        guard let page = readingPage, task.gallery.pages > 0 else { return nil }
        return Double(page + 1) / Double(task.gallery.pages)
    }

    /// 状态色：完成绿 / 下载中琥珀 / 失败红 / 其余次级
    private var statusColor: Color {
        switch task.state {
        case DownloadManager.stateFinish:   return EhColor.success
        case DownloadManager.stateDownload: return EhColor.accent
        case DownloadManager.stateFailed:   return EhColor.danger
        default:                            return EhColor.secondaryLabel
        }
    }

    private func circleActionButton(symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(EhColor.accent)
                .frame(width: 28, height: 28)
                .background(Circle().fill(EhColor.fill))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    var body: some View {
        if let actions, let onRead {
            Group {
                if coverAction?.reorderDrag != nil { rowContent }
                else { rowContent.contextMenu { contextActions(actions) } }
            }
                .onTapGesture(perform: onRead)
                .accessibilityAction(named: Text("阅读"), onRead)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive, action: actions.requestDelete) {
                        Label("删除", systemImage: "trash")
                    }
                    .accessibilityIdentifier("download-row-swipe-delete")
                }
                .swipeActions(edge: .leading) { leadingActions(actions) }
        } else {
            rowContent
        }
    }

    private var rowContent: some View {
        EhGalleryRow(
            gallery: task.gallery,
            // 下载状态排在页数、评分这些通用信息前面
            extraMeta: statusMeta,
            // 下载中那条 meta 已经是「12/50」，再补一个「50P」就是同一个
            // 数字在同一行出现两遍
            hidesPageCount: isActive,
            progress: isActive ? downloadProgress : nil,
            progressLabel: isActive ? "\(Int(downloadProgress * 100))%" : nil,
            // 暂停/继续是这一行最常按的东西，此前只能长按出上下文菜单
            coverAction: coverAction,
            textContextMenu: coverAction?.reorderDrag != nil
                ? actions.map { AnyView(contextActions($0)) } : nil,
            accessory: AnyView(
                Group {
                    if let actions {
                        if isActive {
                            EhRowActionButton(symbol: "pause.fill", size: 28, action: actions.pause)
                                .accessibilityLabel("暂停")
                                .accessibilityIdentifier("download-row-accessory-pause")
                        } else if task.state != DownloadManager.stateFinish {
                            EhRowActionButton(symbol: "arrow.clockwise", size: 28, action: actions.resume)
                                .accessibilityLabel("继续")
                                .accessibilityIdentifier("download-row-accessory-resume")
                        }
                    }
                }
            ),
            onTagTap: onTagTap
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func contextActions(_ actions: Actions) -> some View {
        // 暂停/恢复
        if task.state == DownloadManager.stateDownload || task.state == DownloadManager.stateWait {
            Button {
                actions.pause()
            } label: {
                Label("暂停", systemImage: "pause")
            }
        } else if task.state != DownloadManager.stateFinish {
            Button {
                actions.resume()
            } label: {
                Label("继续", systemImage: "play")
            }
        }

        // 分享 (issue #2: 打包成 zip 交给系统分享)
        if task.state == DownloadManager.stateFinish {
            Button {
                actions.share()
            } label: {
                Label("分享 (打包为 zip)", systemImage: "square.and.arrow.up")
            }
            Button(action: actions.airDrop) {
                Label("隔空投送…", systemImage: "dot.radiowaves.left.and.right")
            }
            .accessibilityIdentifier("download-row-airdrop")
        }

        Divider()

        // 删除 (请求父视图弹出确认)
        Button(role: .destructive) {
            actions.requestDelete()
        } label: {
            Label("删除", systemImage: "trash")
        }

        #if os(macOS)
        // Mac: 在 Finder 中显示 (Fix A-3: 使用统一路径算法)
        if task.state == DownloadManager.stateFinish {
            Button {
                let dirName = DownloadManager.galleryDirectoryName(gid: task.gallery.gid, title: task.gallery.bestTitle)
                let dir = DownloadManager.shared.downloadDirectory
                    .appendingPathComponent(dirName)
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dir.path)
            } label: {
                Label("在 Finder 中显示", systemImage: "folder")
            }
        }
        #endif
    }

    @ViewBuilder
    private func leadingActions(_ actions: Actions) -> some View {
        if task.state == DownloadManager.stateDownload || task.state == DownloadManager.stateWait {
            Button {
                actions.pause()
            } label: {
                Label("暂停", systemImage: "pause")
            }
            .tint(.orange)
        } else if task.state != DownloadManager.stateFinish {
            Button {
                actions.resume()
            } label: {
                Label("继续", systemImage: "play")
            }
            .tint(.green)
            .accessibilityIdentifier("download-row-swipe-resume")
        }
    }

    private var isActive: Bool {
        task.state == DownloadManager.stateDownload || task.state == DownloadManager.stateWait
    }

    /// 下载页独有的元信息：状态与占用空间。
    /// 页数/评分/标签这些通用字段由 EhGalleryRow(gallery:) 统一补，
    /// 不在这里重复——重复的结果就是各页面显示的东西对不上。
    /// 状态用颜色表达而非灰字：「失败」和「已完成」在一列灰字里分辨不出来。
    private var statusMeta: [EhGalleryRow.MetaItem] {
        var items: [EhGalleryRow.MetaItem] = [
            .init(statusText, color: statusColor, isMonospaced: false),
        ]
        if let size = storageSize, size > 0 {
            items.append(.init(DownloadsView.formatFileSize(size), color: EhColor.tertiaryLabel))
        }
        if isActive {
            // 下载中显示「已完成/总页数」。这条已经含总页数了，
            // 组件那边的「N 页」会重复，所以下面用 hidesPageCount 关掉它。
            items.append(.init("\(task.downloadedPages)/\(task.gallery.pages)",
                               color: EhColor.tertiaryLabel))
            if task.speed > 0 {
                items.append(.init(Self.formatSpeed(task.speed), color: EhColor.info))
            }
        }
        return items
    }


    private var statusIcon: some View {
        Group {
            switch task.state {
            case DownloadManager.stateDownload:
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.blue)
            case DownloadManager.stateWait:
                Image(systemName: "clock.fill")
                    .foregroundStyle(.orange)
            case DownloadManager.stateFinish:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case DownloadManager.stateFailed:
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
            default:
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }

    private var statusText: String {
        switch task.state {
        case DownloadManager.stateDownload: return "下载中"
        case DownloadManager.stateWait: return "等待中"
        case DownloadManager.stateFinish: return "已完成"
        case DownloadManager.stateFailed: return "失败"
        default: return "已暂停"
        }
    }

    private var downloadProgress: Double {
        guard task.gallery.pages > 0 else { return 0 }
        return Double(task.downloadedPages) / Double(task.gallery.pages)
    }

    /// 自适应格式化下载速度 (KB/s 或 MB/s)
    static func formatSpeed(_ bytesPerSecond: Int64) -> String {
        let kb = Double(bytesPerSecond) / 1024.0
        if kb < 1024 {
            return String(format: "%.1f KB/s", kb)
        }
        let mb = kb / 1024.0
        return String(format: "%.2f MB/s", mb)
    }
}

// MARK: - ViewModel

@Observable
class DownloadsViewModel {
    var tasks: [DownloadTask] = []
    /// 进度刷新定时器 (有活跃下载时每秒刷新)
    private var refreshTimer: Timer?

    func loadTasks() async {
        tasks = await DownloadManager.shared.getAllTasks()
        updateRefreshTimer()
    }

    /// 检查是否有活跃下载，有则启动定时刷新
    private func updateRefreshTimer() {
        let hasActive = tasks.contains(where: {
            $0.state == DownloadManager.stateDownload || $0.state == DownloadManager.stateWait
        })

        if hasActive && refreshTimer == nil {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    self.tasks = await DownloadManager.shared.getAllTasks()
                    // 如果没有活跃下载了，停止定时器
                    let stillActive = self.tasks.contains(where: {
                        $0.state == DownloadManager.stateDownload || $0.state == DownloadManager.stateWait
                    })
                    if !stillActive {
                        self.refreshTimer?.invalidate()
                        self.refreshTimer = nil
                    }
                }
            }
        } else if !hasActive {
            refreshTimer?.invalidate()
            refreshTimer = nil
        }
    }

    func pauseTask(gid: Int64) {
        Task {
            await DownloadManager.shared.pauseDownload(gid: gid)
            await loadTasks()
        }
    }

    func resumeTask(gid: Int64) {
        Task {
            await DownloadManager.shared.resumeDownload(gid: gid)
            await loadTasks()
        }
    }

    func deleteTask(gid: Int64, withFiles: Bool = false) {
        Task {
            await DownloadManager.shared.deleteDownload(gid: gid, deleteFiles: withFiles)
            await loadTasks()
        }
    }

    func pauseAll() {
        Task {
            // 使用 DownloadManager 的批量暂停，避免逐个暂停时 processQueue 不断启动下一个
            await DownloadManager.shared.pauseAllDownloads()
            await loadTasks()
        }
    }

    func resumeAll() {
        Task {
            await DownloadManager.shared.resumeBatch(ascending: AppSettings.shared.downloadOrderAscending)
            await loadTasks()
        }
    }

    var finishedDeletionSnapshot: [Int64: UUID] {
        tasks.reduce(into: [:]) { snapshot, task in
            guard task.state == DownloadManager.stateFinish else { return }
            snapshot[task.gallery.gid] = task.recordIdentity
        }
    }

    func clearFinished(matching targets: [Int64: UUID], in root: URL) {
        guard !targets.isEmpty else { return }
        Task {
            await DownloadManager.shared.deleteFinishedDownloads(matching: targets, in: root)
            await loadTasks()
        }
    }
}

// MARK: - 存储工具 (非 MainActor，可在后台线程安全调用)

enum StorageUtils: Sendable {
    /// 递归计算目录大小
    nonisolated static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else { return 0 }
        var totalSize: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let resourceValues = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  resourceValues.isRegularFile == true,
                  let fileSize = resourceValues.fileSize else { continue }
            totalSize += Int64(fileSize)
        }
        return totalSize
    }

    /// 格式化文件大小
    nonisolated static func formatFileSize(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }
}

#Preview {
    DownloadsView()
}

private struct DownloadSearchEditor: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @Binding var query: String
    @State private var history = GallerySearchHistory.load()
    let onApply: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    TextField("搜索标题或标签", text: $query)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit(apply)
                        .accessibilityIdentifier("downloads-search-field")
                    if !query.isEmpty {
                        Button {
                            query = ""
                            focused = true
                        } label: {
                            Label("清除输入", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                        }
                        .accessibilityIdentifier("downloads-search-clear-draft")
                    }
                }
                .padding(16)
                Divider()
                ScrollView {
                    GalleryQuerySuggestionRows(
                        query: query, completionText: query, history: history,
                        identifierPrefix: "downloads-query",
                        onRemoveHistory: { history = GallerySearchHistory.remove($0) },
                        onPickHistory: { query = $0; focused = true },
                        onPickTag: {
                            query = GallerySearchQuery.insertingSuggestion($0, into: query, localDownload: true)
                            focused = true
                        },
                        onOpenLink: nil
                    )
                }
                .scrollDismissesKeyboard(.never)
            }
            .navigationTitle("搜索下载")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: close)
                        .accessibilityIdentifier("downloads-search-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("搜索", action: apply)
                        .accessibilityIdentifier("downloads-search-apply")
                }
            }
            .onAppear { focused = true }
        }
    }

    private func apply() {
        onApply()
        close()
    }

    private func close() {
        focused = false
        dismiss()
    }
}
