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

    private struct SearchKey: Equatable {
        let queries: [String]
        let gids: Set<Int64>
    }

    /// A drag in progress: the page it started on and the rows' live order.
    private struct CoverDrag {
        let source: Int64
        let scope: Scope
        let pageIndex: Int
        let original: [Int64]
    }

    enum CoverDragPhase { case began, changed, ended, cancelled }

    /// The floating card: where the finger holds it.
    struct CoverDragLift: Equatable {
        let gid: Int64
        let size: CGSize
        /// The finger's offset from the card's top-left corner.
        let grab: CGSize
    }

    /// What the page index belongs to; a change starts again from the first page.
    private struct Scope: Equatable {
        let label: String?
        let status: DownloadStatusFilter
        let category: DownloadListCategory
        let search: String
        let order: DownloadListOrder
    }

    let persistsPreferences: Bool
    let notification: DownloadNotificationDestination?

    private(set) var tasks: [DownloadTask] = []
    /// nil is 默认, the unlabelled downloads (DownloadsScene.mLabel). There is no 全部 list.
    private(set) var label: String?
    /// The status, kind, sort and search of the label's list: one at a time, as Android.
    private(set) var controls = DownloadListControls()
    var statusFilter: DownloadStatusFilter { controls.status }
    var categoryFilter: DownloadListCategory { controls.category }
    var listOrder: DownloadListOrder { controls.order }
    /// The search the list shows; "" when none is applied or a filter replaced it.
    var appliedSearch: String { controls.isSearchApplied ? controls.searchKey : "" }
    /// mSearchKey: the search dialog opens on it even after a filter replaced the results.
    var searchKey: String { controls.searchKey }

    /// A search is matching titles and tags off the main thread (DownloadsScene.searching).
    private(set) var isSearchRunning = false
    private var searchMatches: Set<Int64>?
    @ObservationIgnored private var runningSearch: SearchKey?
    @ObservationIgnored private var searchJob: Task<Void, Never>?

    var requestedPage = 0
    private var localPageSize: Int?

    private(set) var isSelecting = false
    private(set) var selection: Set<Int64> = []

    /// The drag FAB (DownloadAdapter.DRAG_ENABLE, persisted like Settings.setDragDownloadGallery).
    private(set) var dragEnabled: Bool
    /// The page's rows while a cover is dragged (the RecyclerView moves them live).
    private(set) var coverDragOrder: [Int64]?
    private(set) var coverDragLift: CoverDragLift?
    /// Read only by the floating card, so the page does not redraw with every move.
    private(set) var coverDragLocation = CGPoint.zero
    @ObservationIgnored private var activeCoverDrag: CoverDrag?
    /// Card frames in `.global`, while drag is on.
    @ObservationIgnored var coverFrames: [Int64: CGRect] = [:]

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

    private var catalog: DownloadLabelCatalog { .shared }

    init(persistsPreferences: Bool, notification: DownloadNotificationDestination?) {
        self.notification = notification
        self.persistsPreferences = persistsPreferences
        let defaults = UserDefaults.standard
        dragEnabled = defaults.bool(forKey: DownloadCoverDrag.enabledKey)
        importedArchives = DownloadsImportedArchives.load(from: defaults)
        label = DownloadLabelCatalog.shared.recentLabel
    }

    // MARK: - Queue

    func observeQueue() async {
        let manager = AppDownloadRuntime.manager
        await DownloadCoverDrag.migrateLegacyOrder(manager)
        let changes = await manager.observeQueueChanges()
        var isInitial = true
        for await _ in changes {
            guard !Task.isCancelled else { return }
            let snapshot = await manager.getAllTasks()
            guard !Task.isCancelled else { return }
            tasks = snapshot
            // An archive opened from another app is imported outside this scene.
            importedArchives = DownloadsImportedArchives.load(from: .standard)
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

    /// 默认: newest first by the download's time (EhDB.getAllDownloadInfo).
    private var tasksInDisplayOrder: [DownloadTask] {
        DownloadTimeOrder.newestFirst(availableTasks)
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
        if let name = label {
            tasks = tasks.filter { $0.label == name }
        } else {
            tasks = tasks.filter { $0.label?.isEmpty ?? true }
        }
        if categoryFilter != .all {
            tasks = tasks.filter { categoryFilter.includes($0.gallery) }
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

    /// `scene_download_title_new`: "<标签名 or 默认>(<mList.size()>)". updateTitle runs only in
    /// updateForLabel, so the count is the label's whole list, not what a filter, sort or search
    /// shows.
    func title() -> String {
        "\(label ?? "默认")(\(labelCounts[label ?? "", default: 0]))"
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
        guard name != label else { return }
        label = name
        if persistsPreferences { catalog.recentLabel = name }
        // updateForLabel drops the filter or sort; a search key searches the new label again.
        var next = controls
        next.labelChanged()
        apply(next)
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

    /// gotoFilterAndSort: each choice transforms the label's whole list (mBackList), so it
    /// replaces the previous filter, sort or search; 全部 and 默认 show the list as it is.
    func setStatus(_ filter: DownloadStatusFilter) {
        var next = controls
        next.setStatus(filter)
        apply(next)
    }

    func setCategory(_ category: DownloadListCategory) {
        var next = controls
        next.setCategory(category)
        apply(next)
    }

    func setOrder(_ order: DownloadListOrder) {
        var next = controls
        next.setOrder(order)
        apply(next)
    }

    private func apply(_ next: DownloadListControls) {
        guard next != controls else { return }
        let searchChanged = next.isSearchApplied != controls.isSearchApplied || next.searchKey != controls.searchKey
        controls = next
        if searchChanged {
            searchMatches = nil
            refreshSearch()
        }
        scopeDidChange()
    }

    var sortsByFileSize: Bool { listOrder.key == .fileSize }

    private var searchQueries: [String] {
        [DownloadLocalSearch(appliedSearch).query].filter { !$0.isEmpty }
    }

    /// The search dialog's 确定; its 取消 applies an empty search (DownloadSearchController.gotoSearch).
    func applySearch(_ raw: String) {
        let query = DownloadLocalSearch(raw).query
        if !query.isEmpty { _ = GallerySearchHistory.record(query) }
        // startSearching: updateForLabel first, so the search replaces a filter or sort.
        var next = controls
        next.applySearch(query)
        apply(next)
    }

    /// Matches every download against the queries off the main thread, again whenever the set
    /// of downloads changes. Tags missing from a record come from the database.
    private func refreshSearch() {
        let queries = searchQueries
        guard !queries.isEmpty else {
            searchJob?.cancel()
            searchJob = nil
            runningSearch = nil
            if searchMatches != nil { searchMatches = nil }
            if isSearchRunning { isSearchRunning = false }
            return
        }
        let galleries = availableTasks.map(\.gallery)
        let key = SearchKey(queries: queries, gids: Set(galleries.map(\.gid)))
        guard key != runningSearch else { return }
        runningSearch = key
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
        UserDefaults.standard.set(dragEnabled, forKey: DownloadCoverDrag.enabledKey)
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
            coverDetail = WorkspaceGalleryDestination(gallery: gallery)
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

    /// 重置阅读进度: every download's saved page; files and History stay. Android toasts
    /// reset_reading_progress_processing, resets off the main thread, then toasts done.
    func resetReadingProgress() {
        EhToast.info("正在重置阅读进度...")
        let gids = Set(tasks.map(\.gallery.gid))
        Task {
            await Task.yield()
            if ReaderProgressStore().resetSavedPages(for: gids) {
                NotificationCenter.default.post(name: .continueReadingChanged, object: nil)
            }
            readProgressRevision &+= 1
            EhToast.success("阅读进度重置完毕")
        }
    }

    /// 导入本地压缩包 / 导入本地相册 (DownloadArchiveImporter / DownloadAlbumImporter). An archive
    /// is unlabelled (label = null); an album takes the shown label (mHost.label). Both then
    /// run updateForLabel: the list stays on its label and drops the filter, sort and search.
    /// Every outcome is a toast.
    func importFiles(_ result: Result<URL, Error>, kind: ImportKind) {
        guard !isImporting else { return }
        let url: URL
        switch result {
        case .failure:
            EhToast.failure(kind == .archive ? "压缩包导入失败" : "相册导入失败")
            return
        case .success(let picked):
            url = picked
        }
        EhToast.info(kind == .archive ? "正在处理压缩包…" : "正在导入相册…")
        // DownloadAlbumImporter.isAlreadyImported: a download still holds this folder as its
        // source. DownloadArchiveImporter's check looks up a new timestamp gid, so an archive
        // always imports again.
        if kind == .album, Self.holdsImportSource(url, gids: Set(tasks.map(\.gallery.gid)), in: .standard) {
            EhToast.info("相册已导入")
            return
        }
        isImporting = true
        Task {
            defer { isImporting = false }
            do {
                let gallery: GalleryInfo
                if kind == .archive {
                    gallery = try await LocalArchiveImport.importArchive(url)
                    importedArchives.insert(gallery.gid)
                } else {
                    gallery = try await AppDownloadRuntime.manager.importImageFolder(url, label: label)
                    DownloadsImportSources.record(url, for: gallery.gid, in: .standard)
                }
                var next = controls
                next.reload()
                apply(next)
                EhToast.success(kind == .archive ? "压缩包导入成功" : "成功导入 \(gallery.pages) 张图片")
            } catch is CancellationError {
                return
            } catch {
                EhToast.failure(Self.importFailureText(error, kind: kind))
            }
        }
    }

    /// import_archive_invalid_format / import_album_no_images /
    /// settings_download_invalid_download_location, else import_archive_failed / import_album_failed.
    nonisolated static func importFailureText(_ error: Error, kind: ImportKind) -> String {
        switch (kind, error as? OfflineGalleryImportError) {
        case (.archive, .unsupportedArchive?), (.archive, .invalidArchive?): "不支持的压缩包格式"
        case (.album, .noImages?): "所选文件夹中没有支持的图片"
        case (.album, .unavailable?): "无效的下载路径"
        case (.archive, _): "压缩包导入失败"
        case (.album, _): "相册导入失败"
        }
    }

    nonisolated static func holdsImportSource(_ url: URL, gids: Set<Int64>, in defaults: UserDefaults) -> Bool {
        DownloadsImportSources.gids(for: url, in: defaults).contains { gids.contains($0) }
    }

    /// imported_archive_info_message, then "\n\n" and the item's archiveUri: where it came from.
    func importInfoMessage(for gallery: GalleryInfo) -> String {
        let source = DownloadsImportSources.source(for: gallery.gid, in: .standard) ?? gallery.bestTitle
        return "这是从本地存储中导入的项目\n\n\(source)"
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

    /// onCheckCanStartDrag: the thumb drags while the drag FAB is on. Only the default list,
    /// where the rows are in time order, shows what the drop wrote.
    var canReorderCovers: Bool {
        dragEnabled && listOrder.key == .queue
    }

    /// The page with a dragged cover's rows in their live order.
    func arranged(_ visible: [DownloadTask]) -> [DownloadTask] {
        guard let order = coverDragOrder, order.count == visible.count else { return visible }
        let byID = Dictionary(visible.map { ($0.gallery.gid, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = order.compactMap { byID[$0] }
        return rows.count == visible.count ? rows : visible
    }

    /// One pan drives one drag: only its start names the card, since the lazy grid may hand
    /// the recognizer's anchor to another card while the rows move.
    func coverDrag(_ phase: CoverDragPhase, gid: Int64, location: CGPoint) {
        switch phase {
        case .began: beginCoverDrag(gid: gid, location: location)
        case .changed: moveCoverDrag(location: location)
        case .ended: finishCoverDrag()
        case .cancelled: cancelCoverDrag()
        }
    }

    private func beginCoverDrag(gid: Int64, location: CGPoint) {
        guard canReorderCovers, activeCoverDrag == nil, let frame = coverFrames[gid] else { return }
        let page = listing
        let ids = page.visible.map(\.gallery.gid)
        guard ids.contains(gid) else { return }
        activeCoverDrag = CoverDrag(source: gid, scope: scope, pageIndex: page.page.index, original: ids)
        coverDragOrder = ids
        coverDragLocation = location
        coverDragLift = CoverDragLift(gid: gid, size: frame.size,
                                      grab: CGSize(width: location.x - frame.minX, height: location.y - frame.minY))
    }

    /// The rows make room under the finger as it passes over them.
    private func moveCoverDrag(location: CGPoint) {
        guard let gid = activeCoverDrag?.source, var order = coverDragOrder else { return }
        coverDragLocation = location
        guard let target = coverFrames.first(where: { $0.key != gid && $0.value.contains(location) })?.key,
              let from = order.firstIndex(of: gid), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(gid, at: to)
        coverDragOrder = order
    }

    /// onMoveItem at the drop: the times of the rows between the start and the drop.
    private func finishCoverDrag() {
        guard let drag = activeCoverDrag, let order = coverDragOrder else { return }
        let gid = drag.source
        activeCoverDrag = nil
        coverDragLift = nil
        let page = listing
        guard canReorderCovers, scope == drag.scope, page.page.index == drag.pageIndex,
              page.visible.map(\.gallery.gid) == drag.original,
              let target = order.firstIndex(of: gid).map({ drag.original[$0] }),
              let arrangement = DownloadTimeOrder.moved(gid, to: target, in: drag.original) else {
            coverDragOrder = nil
            return
        }
        // The live order stays until the queue reports the new times.
        let manager = AppDownloadRuntime.manager
        Task {
            try? await manager.reorderDownloads(arrangement)
            tasks = await manager.getAllTasks()
            if activeCoverDrag == nil { coverDragOrder = nil }
        }
    }

    func invalidateCoverDrag() {
        cancelCoverDrag()
    }

    private func cancelCoverDrag() {
        activeCoverDrag = nil
        coverDragLift = nil
        coverDragOrder = nil
    }
}

/// DownloadInfo.archiveUri: the archive or folder an import was copied from, for 本地导入信息.
enum DownloadsImportSources {
    private static let key = "downloads_import_sources"

    static func record(_ url: URL, for gid: Int64, in defaults: UserDefaults) {
        var sources = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        sources[String(gid)] = url.path(percentEncoded: false)
        defaults.set(sources, forKey: key)
    }

    static func source(for gid: Int64, in defaults: UserDefaults) -> String? {
        (defaults.dictionary(forKey: key) as? [String: String])?[String(gid)]
    }

    static func gids(for url: URL, in defaults: UserDefaults) -> [Int64] {
        let path = url.path(percentEncoded: false)
        return (defaults.dictionary(forKey: key) as? [String: String] ?? [:])
            .compactMap { $0.value == path ? Int64($0.key) : nil }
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
