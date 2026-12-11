//
//  DownloadsSceneModel.swift
//  ehviewer apple
//
//  The data and actions of Android's DownloadsScene: the label's list, the status, kind and
//  sort menu, the search, pagination, selection, cover drag reorder and the requests the
//  dialogs confirm. `DownloadsScene` only draws it.
//

import Foundation
import CoreGraphics
import Observation
import EhModels
import EhDownload
import EhDatabase
import EhSettings

@MainActor
@Observable
final class DownloadsSceneModel {
    /// One pass over the queue for the current label, filters, search and page.
    struct Listing {
        /// Every row the label, filters and search keep, in display order (Android mList).
        let all: [DownloadTask]
        let page: DownloadPagination
        let visible: [DownloadTask]
        let visibleGids: Set<Int64>
        /// The page in queue order when unsorted: starting a selection must not reprioritise
        /// transfers that are already waiting.
        let orderedGids: [Int64]
    }

    struct DeletionRequest: Identifiable {
        let id = UUID()
        let targets: [Int64: UUID]
        let root: URL
    }

    struct MoveRequest: Identifiable {
        let id = UUID()
        let selection: [Int64: UUID]
    }

    enum ImportKind {
        case archive, album
    }

    struct ImportFailure: Identifiable {
        let id = UUID()
        let kind: ImportKind
        let message: String
    }

    private struct SearchKey: Equatable {
        let queries: [String]
        let gids: Set<Int64>
    }

    private struct CoverDrag {
        let source: Int64
        let scope: Scope
        let pageIndex: Int
        let visibleRecords: [UUID]
    }

    /// What the page index belongs to; a change starts again from the first page.
    private struct Scope: Equatable {
        let label: String?
        let status: DownloadStatusFilter
        let category: DownloadListCategory
        let search: String
        let order: DownloadListOrder
    }

    let workspaceRoute: TagWorkspaceRoute?
    let persistsPreferences: Bool
    let notification: DownloadNotificationDestination?

    private(set) var tasks: [DownloadTask] = []
    /// nil is 默认, the unlabelled downloads (DownloadsScene.mLabel). There is no 全部 list.
    private(set) var label: String?
    private(set) var statusFilter: DownloadStatusFilter = .all
    private(set) var categoryFilter: DownloadListCategory = .all
    private(set) var listOrder = DownloadListOrder()

    private(set) var appliedSearch = ""
    /// A search is matching titles and tags off the main thread (DownloadsScene.searching).
    private(set) var isSearchRunning = false
    private var searchMatches: Set<Int64>?
    @ObservationIgnored private var searchKey: SearchKey?
    @ObservationIgnored private var searchJob: Task<Void, Never>?

    var requestedPage = 0
    private var localPageSize: Int?

    private(set) var isSelecting = false
    private(set) var selection: Set<Int64> = []

    /// The drag FAB (DownloadAdapter.DRAG_ENABLE, persisted like Settings.setDragDownloadGallery).
    private(set) var dragEnabled: Bool
    private var manualOrderData: Data
    private(set) var coverDragScopeID = UUID()
    private(set) var coverDragTarget: Int64?
    @ObservationIgnored private var activeCoverDrag: CoverDrag?
    @ObservationIgnored var coverDropFrames: [Int64: CGRect] = [:]
    @ObservationIgnored var coverDropViewport = CGRect.zero

    /// Measured only while the list sorts by file size.
    private var storage = DownloadStorageSnapshot()

    var notificationScrollGID: Int64?
    @ObservationIgnored private var didResolveNotification = false

    /// Bumped when saved reading pages may have changed (the reader closed, a reset).
    private(set) var readProgressRevision = 0
    private(set) var importedArchives: Set<Int64>
    private(set) var isImporting = false

    var readerLaunch: ReaderLaunch?
    var coverDetail: WorkspaceGalleryDestination?
    var importInfo: GalleryInfo?
    var pendingDeletion: DeletionRequest?
    var pendingMove: MoveRequest?
    var importFailure: ImportFailure?

    private var catalog: DownloadLabelCatalog { .shared }
    private var inheritedControls: TagWorkspaceOrigin.DownloadControls? { workspaceRoute?.origin.downloadControls }

    init(workspaceRoute: TagWorkspaceRoute?, persistsPreferences: Bool,
         notification: DownloadNotificationDestination?) {
        self.workspaceRoute = workspaceRoute
        self.notification = notification
        self.persistsPreferences = persistsPreferences && workspaceRoute == nil
        let defaults = UserDefaults.standard
        dragEnabled = defaults.bool(forKey: DownloadManualDisplayOrder.enabledKey)
        manualOrderData = defaults.data(forKey: DownloadManualDisplayOrder.storageKey) ?? Data()
        importedArchives = DownloadsImportedArchives.load(from: defaults)
        if let controls = workspaceRoute?.origin.downloadControls {
            label = controls.label.flatMap { $0.isEmpty ? nil : $0 }
            statusFilter = DownloadStatusFilter(rawValue: controls.status) ?? .all
            categoryFilter = controls.category
            listOrder = DownloadListOrder(DownloadListOrder.Key(rawValue: controls.order) ?? .queue,
                                          ascending: controls.ascending)
        } else {
            label = DownloadLabelCatalog.shared.recentLabel
        }
    }

    // MARK: - Queue

    func observeQueue() async {
        let manager = AppDownloadRuntime.manager
        let changes = await manager.observeQueueChanges()
        var isInitial = true
        for await _ in changes {
            guard !Task.isCancelled else { return }
            let snapshot = await manager.getAllTasks()
            guard !Task.isCancelled else { return }
            tasks = snapshot
            refreshSearch()
            if isInitial {
                isInitial = false
                resolveNotification()
                if catalog.reload(), persistsPreferences, notification == nil { reconcileRememberedLabel() }
            }
            // Fast progress bursts coalesce without a repeating timer; the first read is immediate.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        }
    }

    func observeStorage() async {
        let changes = await AppDownloadRuntime.manager.observeStorageChanges()
        for await _ in changes {
            guard !Task.isCancelled else { return }
            await measureStorage()
        }
    }

    private func measureStorage() async {
        let request = storage.begin()
        let manager = AppDownloadRuntime.manager
        let root = manager.finishedDeletionRoot
        let tasks = await manager.getAllTasks()
        guard !Task.isCancelled else {
            storage.cancel(request)
            return
        }
        let scan = Task.detached(priority: .utility) {
            var sizes: [Int64: Int64] = [:]
            for task in tasks {
                guard !Task.isCancelled else { return sizes }
                let gid = task.gallery.gid
                let name = DownloadManager.galleryDirectoryName(gid: gid, title: task.gallery.bestTitle)
                sizes[gid] = StorageUtils.directorySize(at: root.appendingPathComponent(name))
            }
            return sizes
        }
        let sizes = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
        guard !Task.isCancelled, manager.finishedDeletionRoot == root else {
            storage.cancel(request)
            return
        }
        storage.finish(request, sizes: sizes, total: 0)
    }

    /// The queue as this page may show it; offline UI fixtures narrow it to their rows.
    private var availableTasks: [DownloadTask] {
        var tasks = tasks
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

    private var tasksInDisplayOrder: [DownloadTask] {
        let tasks = availableTasks
        guard !manualOrderData.isEmpty else { return tasks }
        let byID = Dictionary(tasks.map { ($0.gallery.gid, $0) }, uniquingKeysWith: { first, _ in first })
        return DownloadManualDisplayOrder(data: manualOrderData)
            .applying(to: tasks.map(\.gallery.gid)).compactMap { byID[$0] }
    }

    // MARK: - Listing

    var pageSize: Int { localPageSize ?? AppSettings.shared.downloadPageSize }

    var listing: Listing {
        let base = tasksMatchingLabelKindAndSearch
        let all = listOrder.apply(to: base.filter { statusFilter.includes($0) }, measuredSizes: storage.sizes)
        let page = DownloadPagination(count: all.count, requestedPage: requestedPage, pageSize: pageSize,
                                      enabled: AppSettings.shared.downloadListPagination)
        let visible = Array(all[page.range])
        let displayGids = visible.map(\.gallery.gid)
        let visibleGids = Set(displayGids)
        let orderedGids = listOrder.key == .queue
            ? availableTasks.map(\.gallery.gid).filter { visibleGids.contains($0) }
            : displayGids
        return Listing(all: all, page: page, visible: visible, visibleGids: visibleGids, orderedGids: orderedGids)
    }

    private var tasksMatchingLabelKindAndSearch: [DownloadTask] {
        var tasks = listOrder.key == .queue ? tasksInDisplayOrder : availableTasks
        // An inherited label that was deleted does not widen into another list or bind to a
        // label recreated under the same name.
        if let id = inheritedControls?.labelID, !catalog.records.contains(where: { $0.id == id }) { return [] }
        if let name = shownLabel {
            tasks = tasks.filter { $0.label == name }
        } else {
            tasks = tasks.filter { $0.label?.isEmpty ?? true }
        }
        if let controls = inheritedControls {
            let status = DownloadStatusFilter(rawValue: controls.status) ?? .all
            tasks = tasks.filter { controls.category.includes($0.gallery) && status.includes($0) }
        }
        if categoryFilter != .all {
            tasks = tasks.filter { categoryFilter.includes($0.gallery) }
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
        if !searchQueries.isEmpty {
            // Until the first match set arrives the list is empty, as Android hides it.
            guard let matches = searchMatches else { return [] }
            tasks = tasks.filter { matches.contains($0.gallery.gid) }
        }
        return tasks
    }

    private var scope: Scope {
        .init(label: label, status: statusFilter, category: categoryFilter, search: appliedSearch, order: listOrder)
    }

    // MARK: - Labels

    /// The parent's label in a nested workspace, "" for 默认.
    private var inheritedLabel: String? {
        guard let controls = inheritedControls else { return nil }
        guard let id = controls.labelID else { return controls.label }
        return catalog.records.first(where: { $0.id == id })?.label ?? controls.label
    }

    /// The label the list shows; nil is 默认.
    private var shownLabel: String? {
        if let inherited = inheritedLabel { return inherited.isEmpty ? nil : inherited }
        return label
    }

    /// A nested workspace keeps its parent's label; the drawer cannot change it.
    var canChangeLabel: Bool { inheritedControls?.label == nil }

    /// `scene_download_title_new`: "<标签名 or 默认>(<当前列表条数>)".
    func title(count: Int) -> String {
        "\(shownLabel ?? "默认")(\(count))"
    }

    /// Drawer rows after 默认: the saved labels, then labels that only downloads still carry
    /// (Android adds those to its label list when it loads, DownloadManager constructor).
    var drawerLabels: [String] {
        let saved = catalog.records.map(\.label)
        var seen = Set(saved)
        let carried = availableTasks.compactMap(\.label).filter { !$0.isEmpty && seen.insert($0).inserted }
        return saved + carried
    }

    /// Rows per label; "" counts 默认.
    var labelCounts: [String: Int] {
        availableTasks.reduce(into: [:]) { counts, task in counts[task.label ?? "", default: 0] += 1 }
    }

    /// Labels a move can target (the 移动 dialog lists 默认 and these).
    var movableLabels: [DownloadLabelRecord] { catalog.records.filter { $0.id != nil } }

    func selectLabel(_ name: String?) {
        let name = name.flatMap { $0.isEmpty ? nil : $0 }
        guard canChangeLabel, name != label else { return }
        label = name
        if persistsPreferences { catalog.recentLabel = name }
        scopeDidChange()
    }

    /// A label renamed or deleted elsewhere keeps this list on the same downloads.
    func labelAssignmentsChanged(_ change: DownloadLabelCatalog.Change?) {
        guard let change, label == change.oldName else { return }
        label = change.newName
    }

    /// Android falls back to 默认 when the remembered label is gone (updateForLabel).
    private func reconcileRememberedLabel() {
        guard let name = label, !catalog.records.contains(where: { $0.label == name }),
              !tasks.contains(where: { $0.label == name }) else { return }
        selectLabel(nil)
    }

    // MARK: - Filters, sort and search

    func setStatus(_ filter: DownloadStatusFilter) {
        guard filter != statusFilter else { return }
        statusFilter = filter
        scopeDidChange()
    }

    func setCategory(_ category: DownloadListCategory) {
        guard category != categoryFilter else { return }
        categoryFilter = category
        scopeDidChange()
    }

    func setOrder(_ order: DownloadListOrder) {
        guard order.choice != listOrder.choice else { return }
        listOrder = order.choice
        scopeDidChange()
    }

    var sortsByFileSize: Bool { listOrder.key == .fileSize }

    private var searchQueries: [String] {
        ((workspaceRoute?.origin.downloadQueries ?? []) + [appliedSearch])
            .map { DownloadLocalSearch($0).query }.filter { !$0.isEmpty }
    }

    /// The search dialog's 确定; its 取消 applies an empty search (DownloadSearchController.gotoSearch).
    func applySearch(_ raw: String) {
        let query = DownloadLocalSearch(raw).query
        if !query.isEmpty { _ = GallerySearchHistory.record(query) }
        guard query != appliedSearch else { return }
        appliedSearch = query
        searchMatches = nil
        refreshSearch()
        scopeDidChange()
    }

    /// Matches every download against the queries off the main thread, again whenever the set
    /// of downloads changes. Tags missing from a record come from the database.
    private func refreshSearch() {
        let queries = searchQueries
        guard !queries.isEmpty else {
            searchJob?.cancel()
            searchJob = nil
            searchKey = nil
            if searchMatches != nil { searchMatches = nil }
            if isSearchRunning { isSearchRunning = false }
            return
        }
        let galleries = availableTasks.map(\.gallery)
        let key = SearchKey(queries: queries, gids: Set(galleries.map(\.gid)))
        guard key != searchKey else { return }
        searchKey = key
        searchJob?.cancel()
        isSearchRunning = true
        searchJob = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                DownloadsSceneModel.matches(queries, in: galleries)
            }
            let matches = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.searchMatches = matches
            self.isSearchRunning = false
        }
    }

    nonisolated private static func matches(_ queries: [String], in galleries: [GalleryInfo]) -> Set<Int64> {
        let criteria = queries.map(DownloadLocalSearch.init)
        var result = Set<Int64>()
        for gallery in galleries {
            guard !Task.isCancelled else { break }
            // One database read per gallery, however many queries a nested workspace carries.
            var stored: [String]?
            let hit = criteria.allSatisfy { criterion in
                criterion.matches(gallery) {
                    if let stored { return stored }
                    let tags = EhDatabase.shared.searchableTags(gid: gallery.gid)
                    stored = tags
                    return tags
                }
            }
            if hit { result.insert(gallery.gid) }
        }
        return result
    }

    // MARK: - Pagination

    func showPage(_ index: Int) {
        requestedPage = index
    }

    func setPageSize(_ size: Int) {
        guard size != pageSize else { return }
        requestedPage = 0
        if persistsPreferences { AppSettings.shared.downloadPageSize = size } else { localPageSize = size }
    }

    /// Keeps the requested page on the page the listing clamped it to.
    func pageDidSettle(_ index: Int) {
        invalidateCoverDrag()
        if requestedPage != index { requestedPage = index }
    }

    private func scopeDidChange() {
        requestedPage = 0
        invalidateCoverDrag()
    }

    // MARK: - Notification

    /// A download notification opens its download: its label, its page, scrolled to it.
    private func resolveNotification() {
        guard !didResolveNotification, case let .task(gid) = notification else { return }
        didResolveNotification = true
        guard let target = availableTasks.first(where: { $0.gallery.gid == gid }) else { return }
        // Set together with the page, so the label change does not reset it.
        label = target.label.flatMap { $0.isEmpty ? nil : $0 }
        let shown = listing.all
        guard let index = shown.firstIndex(where: { $0.gallery.gid == gid }) else { return }
        let page = DownloadPagination(count: shown.count, requestedPage: 0, pageSize: pageSize,
                                      enabled: AppSettings.shared.downloadListPagination)
        requestedPage = page.isPaginated ? index / pageSize : 0
        notificationScrollGID = gid
    }

    // MARK: - Selection (MyEasyRecyclerView custom choice)

    func toggleSelectionMode() {
        if isSelecting { exitSelection() } else { enterSelection() }
    }

    func enterSelection() {
        isSelecting = true
        selection = []
        invalidateCoverDrag()
    }

    func exitSelection() {
        isSelecting = false
        selection = []
    }

    /// Long press: enter selection and check the row (DownloadsScene.onItemLongClick).
    func beginSelection(with gid: Int64) {
        if !isSelecting { enterSelection() }
        toggle(gid)
    }

    /// Unchecking the last row leaves selection (DownloadChoiceListener).
    func toggle(_ gid: Int64) {
        if selection.remove(gid) == nil {
            selection.insert(gid)
        } else if selection.isEmpty {
            exitSelection()
        }
    }

    /// Bulk actions never pick up rows a scope or page change hid.
    func pruneSelection(to visible: Set<Int64>) {
        guard !selection.isSubset(of: visible) else { return }
        selection.formIntersection(visible)
        if selection.isEmpty && isSelecting { exitSelection() }
    }

    func selectAll() {
        selection = listing.visibleGids
    }

    private func selectedIdentities() -> [Int64: UUID] {
        Dictionary(tasks.compactMap { task in
            selection.contains(task.gallery.gid) ? (task.gallery.gid, task.recordIdentity) : nil
        }, uniquingKeysWith: { first, _ in first })
    }

    /// 开始所选: starts in display order, then leaves selection (DownloadBatchActions position 1).
    func startSelected() {
        let ordered = listing.orderedGids.filter { selection.contains($0) }
        guard !ordered.isEmpty else { return }
        exitSelection()
        let resumable = Set(tasks.filter(\.canResume).map(\.gallery.gid))
        let targets = ordered.filter { resumable.contains($0) }
        guard !targets.isEmpty else { return }
        Task {
            let outcome = await AppDownloadRuntime.manager.resumeBatch(
                gids: targets, ascending: AppSettings.shared.downloadOrderAscending)
            Self.report(outcome, failure: "无法恢复下载。")
        }
    }

    /// 停止所选, then leaves selection (position 2).
    func stopSelected() {
        guard !selection.isEmpty else { return }
        let targets = Set(tasks.filter { $0.canPause && selection.contains($0.gallery.gid) }.map(\.gallery.gid))
        exitSelection()
        guard !targets.isEmpty else { return }
        Task {
            let outcome = await AppDownloadRuntime.manager.pauseBatch(gids: targets)
            Self.report(outcome, failure: "无法暂停下载。")
        }
    }

    /// 删除所选 asks first (position 3).
    func requestDeletion() {
        let targets = selectedIdentities()
        guard !targets.isEmpty else { return }
        pendingDeletion = .init(targets: targets, root: AppDownloadRuntime.manager.finishedDeletionRoot)
    }

    /// The dialog's OK: leaves selection, removes the rows and, if checked, their files
    /// (DeleteRangeDialogHelper). The checkbox is remembered.
    func confirmDeletion(_ request: DeletionRequest, removingFiles: Bool) {
        guard pendingDeletion?.id == request.id else { return }
        pendingDeletion = nil
        UserDefaults.standard.removesDownloadImageFiles = removingFiles
        exitSelection()
        Task {
            let outcome = await AppDownloadRuntime.manager.deleteConfirmedDownloads(
                matching: request.targets, in: request.root, withFiles: removingFiles)
            outcome.reportFailure()
            switch outcome {
            case .deleted, .filesRemain: forgetImportedArchives(Set(request.targets.keys))
            case .stale, .failed: break
            }
        }
    }

    /// 移动 lists 默认 and the labels (position 4).
    func requestMove() {
        let targets = selectedIdentities()
        guard !targets.isEmpty else { return }
        pendingMove = .init(selection: targets)
    }

    /// Picking a label leaves selection at once (MoveDialogHelper).
    func move(_ request: MoveRequest, toGroupID id: Int64?) {
        guard pendingMove?.id == request.id else { return }
        pendingMove = nil
        exitSelection()
        Task {
            switch await catalog.move(request.selection, toGroupID: id) {
            case .moved: break
            case .staleSelection: EhToast.failure("所选下载已更改，请重新选择。")
            case .missingDestination: EhToast.failure("目标分组已删除，下载分组未更改。")
            case .failed: EhToast.failure("无法移动下载，原分组未更改。")
            }
        }
    }

    /// 随机: leaves selection and reads a random row of the list (DownloadBatchActions.viewRandom).
    func readRandom() {
        guard let task = listing.all.randomElement() else { return }
        exitSelection()
        read(task)
    }

    func toggleDrag() {
        dragEnabled.toggle()
        UserDefaults.standard.set(dragEnabled, forKey: DownloadManualDisplayOrder.enabledKey)
        if !dragEnabled { invalidateCoverDrag() }
    }

    // MARK: - Rows

    func read(_ task: DownloadTask) {
        guard readerLaunch == nil else { return }
        readerLaunch = ReaderLaunch(gallery: task.gallery)
    }

    func readerClosed() {
        readProgressRevision &+= 1
    }

    /// The cover opens detail; an import has none and shows 本地导入信息.
    func openCover(_ task: DownloadTask) {
        let gallery = task.gallery
        if OfflineGallery.isImported(gid: gallery.gid, token: gallery.token) {
            importInfo = gallery
        } else {
            coverDetail = WorkspaceGalleryDestination(gallery: gallery, origin: origin(listing.all),
                                                      route: workspaceRoute)
        }
    }

    func start(_ gid: Int64) {
        Task {
            let outcome = await AppDownloadRuntime.manager.resumeDownload(gid: gid)
            Self.report(outcome, failure: "无法恢复下载。")
        }
    }

    func stop(_ gid: Int64) {
        Task {
            let outcome = await AppDownloadRuntime.manager.pauseDownload(gid: gid)
            Self.report(outcome, failure: "无法暂停下载。")
        }
    }

    /// `起始页/总页数` (DownloadAdapter.onBindViewHolder): the saved page counted from 1.
    func readProgress(for task: DownloadTask) -> String? {
        _ = readProgressRevision
        let pages = task.gallery.pages
        guard pages > 0 else { return nil }
        let saved = ReaderProgressStore().savedPage(for: task.gallery.gid) ?? 0
        return "\(min(max(saved, 0), pages - 1) + 1)/\(pages)"
    }

    /// Detail opened from a row keeps this list's label, filters and searches for its tags.
    private func origin(_ shown: [DownloadTask]) -> TagWorkspaceOrigin {
        let inheritedStatus = inheritedControls.flatMap { DownloadStatusFilter(rawValue: $0.status) } ?? .all
        let inheritedCategory = inheritedControls?.category ?? .all
        let pinned = shownLabel ?? ""
        let controls = TagWorkspaceOrigin.DownloadControls(
            label: pinned,
            labelID: inheritedControls?.labelID ?? catalog.records.first(where: { $0.label == pinned })?.id,
            status: (inheritedStatus == .all ? statusFilter : inheritedStatus).rawValue,
            category: inheritedCategory == .all ? categoryFilter : inheritedCategory,
            order: listOrder.key.rawValue, ascending: listOrder.ascending
        )
        var origin = TagWorkspaceOrigin(scope: .downloads, query: workspaceRoute?.origin.query ?? "",
                                        candidates: shown.map(\.gallery), downloadControls: controls)
        origin.downloadQueries = workspaceRoute?.origin.downloadQueries ?? []
        if !appliedSearch.isEmpty, !origin.downloadQueries.contains(appliedSearch) {
            origin.downloadQueries.append(appliedSearch)
        }
        if let workspaceRoute { origin.filters = workspaceRoute.origin.filters }
        return origin
    }

    // MARK: - Toolbar and overflow

    func startAll() {
        Task {
            let outcome = await AppDownloadRuntime.manager.resumeBatch(
                ascending: AppSettings.shared.downloadOrderAscending)
            Self.report(outcome, failure: "无法恢复下载。")
        }
    }

    func stopAll() {
        Task {
            let outcome = await AppDownloadRuntime.manager.pauseAllDownloads()
            Self.report(outcome, failure: "无法暂停下载。")
        }
    }

    /// 重置阅读进度: every download's saved page; files and History stay.
    func resetReadingProgress() {
        let gids = Set(tasks.map(\.gallery.gid))
        if ReaderProgressStore().resetSavedPages(for: gids) {
            NotificationCenter.default.post(name: .continueReadingChanged, object: nil)
        }
        readProgressRevision &+= 1
        EhToast.success("阅读进度重置完毕")
    }

    /// 导入本地压缩包 / 导入本地相册. The import is unlabelled, so the list moves to 默认 and
    /// drops the filters that would hide it.
    func importFiles(_ result: Result<URL, Error>, kind: ImportKind) {
        guard !isImporting else { return }
        let url: URL
        switch result {
        case .failure(let error):
            importFailure = .init(kind: kind, message: error.localizedDescription)
            return
        case .success(let picked):
            url = picked
        }
        isImporting = true
        EhToast.info(kind == .archive ? "正在处理压缩包…" : "正在导入相册…")
        Task {
            defer { isImporting = false }
            do {
                let manager = AppDownloadRuntime.manager
                let gallery = kind == .archive
                    ? try await manager.importImageArchive(url)
                    : try await manager.importImageFolder(url)
                if kind == .archive {
                    importedArchives.insert(gallery.gid)
                    DownloadsImportedArchives.save(importedArchives, to: .standard)
                }
                selectLabel(nil)
                setStatus(.all)
                if !categoryFilter.includes(gallery) { setCategory(.all) }
                applySearch("")
                EhToast.success(kind == .archive ? "压缩包导入成功" : "成功导入 \(gallery.pages) 张图片")
            } catch is CancellationError {
                return
            } catch {
                importFailure = .init(kind: kind, message: error.localizedDescription)
            }
        }
    }

    private func forgetImportedArchives(_ gids: Set<Int64>) {
        guard !importedArchives.isDisjoint(with: gids) else { return }
        importedArchives.subtract(gids)
        DownloadsImportedArchives.save(importedArchives, to: .standard)
    }

    private static func report(_ outcome: DownloadManager.QueueCommandOutcome, failure message: String) {
        if outcome == .failed { EhToast.failure(message) }
    }

    // MARK: - Cover drag reorder (DownloadAdapter.onMoveItem)

    /// Covers drag only in the unsorted list outside selection.
    var canReorderCovers: Bool {
        dragEnabled && !isSelecting && listOrder.key == .queue
    }

    func coverDragChanged(gid: Int64, point: CGPoint, scopeID: UUID) {
        guard scopeID == coverDragScopeID, canReorderCovers else { return }
        if activeCoverDrag?.source != gid {
            let page = listing
            guard page.visible.contains(where: { $0.gallery.gid == gid }) else { return }
            activeCoverDrag = CoverDrag(source: gid, scope: scope, pageIndex: page.page.index,
                                        visibleRecords: page.visible.map(\.recordIdentity))
        }
        let target = coverDropTarget(at: point)
        if coverDragTarget != target { coverDragTarget = target }
    }

    /// Moves within the page only; rows other filters hide keep their places in the library.
    func finishCoverDrag(gid: Int64, point: CGPoint?, scopeID: UUID) {
        guard scopeID == coverDragScopeID else { return }
        let drag = activeCoverDrag
        cancelCoverDrag()
        guard canReorderCovers, let drag, drag.source == gid, let point,
              let target = coverDropTarget(at: point) else { return }
        let page = listing
        guard scope == drag.scope, page.page.index == drag.pageIndex,
              page.visible.map(\.recordIdentity) == drag.visibleRecords,
              let updated = DownloadManualDisplayOrder.moving(
                drag.source, onto: target, in: tasksInDisplayOrder.map(\.gallery.gid),
                visible: page.visible.map(\.gallery.gid)
              ) else { return }
        manualOrderData = updated
        UserDefaults.standard.set(updated, forKey: DownloadManualDisplayOrder.storageKey)
    }

    func invalidateCoverDrag() {
        coverDragScopeID = UUID()
        cancelCoverDrag()
    }

    private func cancelCoverDrag() {
        activeCoverDrag = nil
        if coverDragTarget != nil { coverDragTarget = nil }
    }

    private func coverDropTarget(at point: CGPoint) -> Int64? {
        guard coverDropViewport.contains(point) else { return nil }
        return coverDropFrames.first { $0.value.contains(point) }?.key
    }
}

/// Which imports came from an archive (📦) rather than a folder (📁). The import itself does
/// not record its source, so the scene keeps the archive imports it made.
enum DownloadsImportedArchives {
    private static let key = "downloads_imported_archive_gids"

    static func load(from defaults: UserDefaults) -> Set<Int64> {
        Set((defaults.array(forKey: key) as? [NSNumber] ?? []).map(\.int64Value))
    }

    static func save(_ gids: Set<Int64>, to defaults: UserDefaults) {
        defaults.set(gids.sorted().map { NSNumber(value: $0) }, forKey: key)
    }
}

extension UserDefaults {
    /// 删除图片文件 in the remove dialog (Settings.getRemoveImageFiles, `include_pic`, default true).
    var removesDownloadImageFiles: Bool {
        get { object(forKey: "include_pic") as? Bool ?? true }
        set { set(newValue, forKey: "include_pic") }
    }
}
