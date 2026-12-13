import Foundation
import EhModels
import EhDatabase
import EhSpider
import EhSettings
#if canImport(UIKit)
import UIKit
#endif

// MARK: - DownloadManager (对应 Android DownloadManager.java)
// 下载队列管理 Actor

public actor DownloadManager {
    // MARK: - 状态常量

    public static let stateInvalid = -1
    public static let stateNone    = 0
    public static let stateWait    = 1
    public static let stateDownload = 2
    public static let stateFinish  = 3
    public static let stateFailed  = 4

    // MARK: - 属性

    /// 下载队列
    /// ⚠️ lazy: 首次访问时同步从数据库加载。
    ///   以前是 init 里 `Task { await loadFromDatabase() }` —— Actor 不保证 Task 之间的
    ///   执行顺序，App 启动后立刻打开已下载画廊时队列可能还是空的，
    ///   于是被判定为"未下载"、整本走网络 (issue #8 问题二)
    private lazy var downloadQueue = Self.tasksFromDatabase(
        database: database, downloadDirectory: downloadDirectory
    ) {
        didSet {
            for observer in queueObservers.values { observer.yield(()) }
        }
    }

    private var queueObservers: [UUID: AsyncStream<Void>.Continuation] = [:]

    /// A wake-up means to read the complete current queue (or one gallery's
    /// current state), never to apply a per-row delta. Collapsing progress
    /// bursts cannot lose adds, removals or changes to another row.
    public func observeQueueChanges() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeQueueObserver(id) }
        }
        queueObservers[id] = continuation
        continuation.yield(())
        return stream
    }

    private func removeQueueObserver(_ id: UUID) {
        queueObservers[id] = nil
    }

    // Membership is separate from queue progress and disk occupancy. A paused
    // or failed record still belongs to Downloads; kept files alone do not.
    private var registrationRevision: UInt64 = 0
    private var registrationObservers: [UUID: AsyncStream<UInt64>.Continuation] = [:]

    public func observeRegisteredDownloads() -> AsyncStream<UInt64> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<UInt64>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeRegistrationObserver(id) }
        }
        registrationObservers[id] = continuation
        continuation.yield(registrationRevision)
        return stream
    }

    public func registeredDownloadIDs() -> Set<Int64> {
        Set(downloadQueue.map { $0.gallery.gid })
    }

    private func removeRegistrationObserver(_ id: UUID) {
        registrationObservers[id] = nil
    }

    private func registeredDownloadsDidChange() {
        registrationRevision &+= 1
        for observer in registrationObservers.values { observer.yield(registrationRevision) }
    }

    private func insertRegisteredTask(_ task: DownloadTask, atFront: Bool = false) {
        if atFront { downloadQueue.insert(task, at: 0) }
        else { downloadQueue.append(task) }
        registeredDownloadsDidChange()
    }

    // Storage invalidation is deliberately separate from queue progress.
    // A retained workspace can resume with an initial sample without being
    // subscribed while offscreen. Slow scans only need the latest revision.
    private var storageRevision: UInt64 = 0
    private var storageObservers: [UUID: AsyncStream<UInt64>.Continuation] = [:]

    public func observeStorageChanges() -> AsyncStream<UInt64> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<UInt64>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeStorageObserver(id) }
        }
        storageObservers[id] = continuation
        continuation.yield(storageRevision)
        return stream
    }

    private func removeStorageObserver(_ id: UUID) {
        storageObservers[id] = nil
    }

    private func invalidateStorageSnapshot() {
        storageRevision &+= 1
        for observer in storageObservers.values { observer.yield(storageRevision) }
    }

    fileprivate struct Attempt: Equatable, Sendable {
        let gid: Int64
        let batchID: UUID
        private let identity: UUID

        init(gid: Int64, batchID: UUID) {
            self.gid = gid
            self.batchID = batchID
            self.identity = UUID()
        }
    }

    private struct FileDeletion: Hashable, Sendable {
        let gid: Int64
        let pages: Int
        let directory: URL
    }

    // Batch execution order is independent of display and persisted metadata.
    // The identities prevent a removed record from giving its slot to a replacement.
    private var batchWaitingOrder: [UUID] = []
    private var suspendedAfterDiskFull = false
    private var activeAttempt: Attempt?
    private var notificationBatchID: UUID?
    // A retired attempt no longer accepts updates, but keeps the transfer
    // slot until its structured children finish touching the download files.
    private var runner: (attempt: Attempt, task: Task<Void, Never>)?
    private var startQueueAfterDrain = false
    private var recoverForegroundAfterDrain = false
    private struct BackgroundRun {
        let didDrain: AsyncStream<Void>.Continuation
        var transferFailed = false
    }
    private var backgroundRun: BackgroundRun?
    // One transfer holds the file-writing slot. Identical requests share a
    // cleanup receipt; different confirmed roots are not conflated.
    private var pendingFileDeletions: [FileDeletion: [CheckedContinuation<Bool, Never>]] = [:]

    private func hasPendingFileDeletion(gid: Int64) -> Bool {
        pendingFileDeletions.keys.contains { $0.gid == gid }
    }
    private let database: EhDatabase
    private let removeGalleryDirectory: @Sendable (URL) throws -> Void
    private nonisolated let directoryOverride: URL?
    private let isApplicationActive: @MainActor @Sendable () -> Bool
    private let makeTransfer: (@Sendable (GalleryInfo, SpiderInfo, DownloadQuality?) -> any DownloadTransfer)?
    private let resolvePageCount: (@Sendable (GalleryInfo) async throws -> Int)?

    /// 下载监听器（用于通知集成）
    private weak var listener: DownloadListener?

    /// 下载目录
    public nonisolated var downloadDirectory: URL {
        if let directoryOverride { return directoryOverride }
        // macOS: 支持用户自定义路径
        #if os(macOS)
        if let customPath = UserDefaults.standard.string(forKey: "downloadPath"),
           !customPath.isEmpty {
            return URL(fileURLWithPath: customPath)
        }
        #endif
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("download")
    }

    /// Capture the physical destination when offering a completed-download deletion.
    public nonisolated var finishedDeletionRoot: URL {
        downloadDirectory.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Compose the queue with its internal event consumer before any caller
    /// can start work. Notification permission is a platform concern.
    /// `resolvePageCount` looks up the page count of a download listed without one (a record
    /// from 导入数据: Android's DOWNLOADS table has no page count) when it starts.
    public init(listener: DownloadListener,
                resolvePageCount: (@Sendable (GalleryInfo) async throws -> Int)? = nil) {
        self.init(database: .shared, listener: listener, resolvePageCount: resolvePageCount)
    }

    #if targetEnvironment(simulator)
    @_spi(OfflineFixtures) public init(listener: DownloadListener, fixtureDirectory: URL,
                                      blockedRemovalGID: Int64? = nil) {
        self.init(directory: fixtureDirectory, listener: listener, removeGalleryDirectory: { folder in
            if let blockedRemovalGID, folder.lastPathComponent.hasPrefix("\(blockedRemovalGID)-") {
                throw CocoaError(.fileWriteNoPermission)
            }
            try FileManager.default.removeItem(at: folder)
        })
    }
    #endif

    init(
        database: EhDatabase = .shared,
        directory: URL? = nil,
        listener: DownloadListener? = nil,
        isApplicationActive: @escaping @MainActor @Sendable () -> Bool = {
            #if os(iOS)
            UIApplication.shared.applicationState == .active
            #else
            false
            #endif
        },
        makeTransfer: (@Sendable (GalleryInfo, SpiderInfo, DownloadQuality?) -> any DownloadTransfer)? = nil,
        resolvePageCount: (@Sendable (GalleryInfo) async throws -> Int)? = nil,
        removeGalleryDirectory: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) {
        self.database = database
        self.listener = listener
        self.directoryOverride = directory
        self.makeTransfer = makeTransfer
        self.resolvePageCount = resolvePageCount
        self.isApplicationActive = isApplicationActive
        self.removeGalleryDirectory = removeGalleryDirectory
        // 确保下载目录存在
        var dir = downloadDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // iOS/iPadOS: 排除 iCloud 备份
        #if os(iOS)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? dir.setResourceValues(resourceValues)
        #endif
    }

    /// 从数据库加载已有下载任务 (nonisolated static: 供 lazy 属性同步初始化)
    private nonisolated static func tasksFromDatabase(database: EhDatabase, downloadDirectory: URL) -> [DownloadTask] {
        do {
            let records = try database.getAllDownloads()
            return records.map { record in
                var task = DownloadTaskPersistence.restore(record) { gallery in
                    let dir = downloadDirectory.appendingPathComponent(
                        Self.galleryDirectoryName(gid: gallery.gid, title: gallery.bestTitle)
                    )
                    if let quality = record.quality.flatMap(DownloadQuality.init(rawValue:)),
                       DownloadFolderQuality.recorded(in: dir) != quality { return 0 }
                    return SpiderInfoFile.getDownloadedPages(in: dir, totalPages: gallery.pages).count
                }
                if record.state == Self.stateFinish, let quality = task.quality {
                    let dir = downloadDirectory.appendingPathComponent(
                        Self.galleryDirectoryName(gid: task.gallery.gid, title: task.gallery.bestTitle)
                    )
                    if DownloadFolderQuality.recorded(in: dir) != quality { task.downloadedPages = 0 }
                }
                return task
            }
        } catch {
            print("Failed to load downloads from database: \(error)")
            return []
        }
    }

    // MARK: - 公共接口

    /// Imports a flat image folder as a completed, offline-only gallery under `label`
    /// (DownloadAlbumImporter: the label the list shows; nil is 默认).
    /// Copying occurs outside the queue actor; registration is synchronous and serialized.
    public func importImageFolder(_ folder: URL, label: String? = nil) async throws -> GalleryInfo {
        try await importOfflineGallery(label: label) { try OfflineGalleryFolderImport.stage(folder: folder, under: $0) }
    }

    public func importImageArchive(_ archive: URL) async throws -> GalleryInfo {
        try await importOfflineGallery { try OfflineGalleryFolderImport.stage(archive: archive, under: $0) }
    }

    private func importOfflineGallery(
        label: String? = nil,
        stage: @escaping @Sendable (URL) throws -> OfflineGalleryFolderImport.Stage
    ) async throws -> GalleryInfo {
        guard !database.isDegraded else { throw OfflineGalleryImportError.unavailable }
        let root = finishedDeletionRoot
        let worker = Task.detached(priority: .userInitiated) { try stage(root) }
        let staged = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        defer { try? FileManager.default.removeItem(at: staged.directory) }
        try Task.checkCancellation()
        guard staged.root == finishedDeletionRoot else { throw OfflineGalleryImportError.unavailable }

        let fm = FileManager.default
        var galleryID: Int64?
        for _ in 0..<4 {
            let gid = Int64.random(in: (Int64.min + 1)...(-1))
            guard try database.getDownload(gid: gid) == nil,
                  !downloadQueue.contains(where: { $0.gallery.gid == gid }),
                  !fm.fileExists(atPath: staged.root.appendingPathComponent(
                    Self.galleryDirectoryName(gid: gid, title: staged.title)
                  ).path) else { continue }
            galleryID = gid
            break
        }
        guard let galleryID else { throw OfflineGalleryImportError.failed }

        let gallery = GalleryInfo(gid: galleryID, token: OfflineGallery.token,
                                  title: staged.title, pages: staged.pages)
        let target = staged.root.appendingPathComponent(
            Self.galleryDirectoryName(gid: gallery.gid, title: gallery.bestTitle), isDirectory: true
        )
        var task = DownloadTask(gallery: gallery, label: label.flatMap { $0.isEmpty ? nil : $0 },
                                state: Self.stateFinish)
        task.downloadedPages = staged.pages
        try SpiderInfoFile.write(SpiderInfo(gid: gallery.gid, token: gallery.token, pages: gallery.pages),
                                 to: staged.directory)
        // Same-volume move publishes a complete folder. It does not replace an existing destination.
        try fm.moveItem(at: staged.directory, to: target)
        do {
            try database.insertDownload(DownloadTaskPersistence.record(for: task))
        } catch {
            try? fm.removeItem(at: target)
            throw error
        }
        insertRegisteredTask(task, atFront: true)
        invalidateStorageSnapshot()
        return gallery
    }

    /// The file scan is read-only and runs off the queue. Confirmation does
    /// not walk the tree again or treat newly discovered paths as consent.
    /// 导入数据 (EhDB.importDB): merges the file into the library with Android's rules and,
    /// as DownloadManager.addDownload(List) does, lists each added download. Only records
    /// arrive; their files are not in the export, so each shows as a download whose pages are
    /// missing until it is started.
    public func importAndroidData(_ data: AndroidData, historyLimit: Int) throws {
        // Load the queue before the write, or its first load would already include the rows
        // appended below.
        _ = downloadQueue.count
        let added = try database.mergeAndroidData(data, historyLimit: historyLimit)
        guard !added.isEmpty else { return }
        downloadQueue.append(contentsOf: added.map { DownloadTaskPersistence.restore($0) { _ in 0 } })
        registeredDownloadsDidChange()
    }

    /// 导出数据 (EhDB.exportDB): writes the library as Android's export at `url`.
    public func exportAndroidData(to url: URL) throws {
        let data = try database.androidData { Self.galleryDirectoryName(gid: $0.gid, title: $0.title) }
        try data.write(to: url)
    }

    public func previewUnregisteredDownloadCleanup() async throws -> DownloadCleanupPreview {
        let root = try DownloadDirectoryInventory.Root(finishedDeletionRoot)
        let protected = try maintenanceProtectedIDs()
        return try await Task.detached(priority: .utility) {
            let entries = try DownloadDirectoryInventory.scan(root).filter { $0.gid > 0 && !protected.contains($0.gid) }
            return DownloadCleanupPreview(root: root, candidates: entries,
                                          allocatedBytes: DownloadDirectoryInventory.allocatedBytes(in: entries))
        }.value
    }

    public func cleanUnregisteredDownloads(_ preview: DownloadCleanupPreview) throws -> DownloadCleanupResult {
        guard preview.root.stillMatches(finishedDeletionRoot) else { throw DownloadMaintenanceError.directoryChanged }
        let protected = try maintenanceProtectedIDs()
        var result = DownloadCleanupResult()
        for candidate in preview.candidates {
            guard preview.root.stillMatches(finishedDeletionRoot), candidate.isUnchanged,
                  !protected.contains(candidate.gid) else {
                result.changed += 1
                continue
            }
            do {
                // No suspension between revalidation and this mutation:
                // queue registration or transfer start cannot interleave.
                try FileManager.default.removeItem(at: candidate.url)
                result.deleted += 1
            } catch {
                result.failed += 1
            }
        }
        if result.deleted > 0 || result.failed > 0 { invalidateStorageSnapshot() }
        return result
    }

    /// Reuse the same directory inventory and the existing actor-owned
    /// registration paths. One corrupt sidecar must not hide valid restores.
    public func restoreUnregisteredDownloads() async throws -> DownloadRestoreResult {
        let root = try DownloadDirectoryInventory.Root(finishedDeletionRoot)
        guard !database.isDegraded else { throw DownloadMaintenanceError.libraryUnavailable }
        let entries = try await Task.detached(priority: .utility) { try DownloadDirectoryInventory.scan(root) }.value
        guard root.stillMatches(finishedDeletionRoot) else { throw DownloadMaintenanceError.directoryChanged }
        var protected = try maintenanceProtectedIDs()
        var result = DownloadRestoreResult()
        for entry in entries where !protected.contains(entry.gid) {
            guard root.stillMatches(finishedDeletionRoot), entry.isUnchanged else {
                result.failed += 1
                continue
            }
            let sidecar = entry.url.appendingPathComponent(SpiderInfoFile.filename)
            let attributes: [FileAttributeKey: Any]
            do { attributes = try FileManager.default.attributesOfItem(atPath: sidecar.path) }
            catch let error as NSError where error.domain == NSCocoaErrorDomain &&
                [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) { continue }
            catch { result.unreadable += 1; continue }
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let info = SpiderInfoFile.readHeader(from: entry.url), info.gid == entry.gid,
                  info.pages > 0, !info.token.isEmpty else {
                result.unreadable += 1
                continue
            }
            do {
                let restored = try OfflineGallery.isImported(gid: info.gid, token: info.token)
                    ? restoreOfflineGallery(info, from: entry.url)
                    : restoreRetainedDownload(info, from: entry.url)
                if restored {
                    result.restored += 1
                    protected.insert(entry.gid)
                } else { result.failed += 1 }
            } catch { result.failed += 1 }
        }
        return result
    }

    /// Android 清空无效的下载项 (CleanInvalidDownloadTask): an empty gallery folder is
    /// removed; a registered download whose folder lacks pages loses its partial images and
    /// starts over (state 未开始, as Android resets it to STATE_NONE). A download with every
    /// page is never touched, nor one that is waiting or transferring, an imported gallery,
    /// or an unregistered folder (清理下载冗余 owns those).
    public func cleanInvalidDownloads() async throws -> DownloadInvalidCleanupResult {
        let root = try DownloadDirectoryInventory.Root(finishedDeletionRoot)
        guard !database.isDegraded else { throw DownloadMaintenanceError.libraryUnavailable }
        let entries = try await Task.detached(priority: .utility) { try DownloadDirectoryInventory.scan(root) }.value
        guard root.stillMatches(finishedDeletionRoot) else { throw DownloadMaintenanceError.directoryChanged }
        let fm = FileManager.default
        var result = DownloadInvalidCleanupResult()
        for entry in entries where entry.isUnchanged {
            let gid = entry.gid
            guard runner?.attempt.gid != gid, !hasPendingFileDeletion(gid: gid) else { continue }
            guard let contents = try? fm.contentsOfDirectory(at: entry.url, includingPropertiesForKeys: nil) else {
                result.failed += 1
                continue
            }
            if contents.isEmpty {
                do { try fm.removeItem(at: entry.url); result.cleaned += 1 } catch { result.failed += 1 }
                continue
            }
            guard let index = downloadQueue.firstIndex(where: { $0.gallery.gid == gid }) else { continue }
            let task = downloadQueue[index]
            let pages = task.gallery.pages
            guard task.state != Self.stateWait, task.state != Self.stateDownload, pages > 0,
                  !OfflineGallery.isImported(gid: gid, token: task.gallery.token),
                  entry.url.lastPathComponent == Self.galleryDirectoryName(gid: gid, title: task.gallery.bestTitle),
                  SpiderInfoFile.getDownloadedPages(in: entry.url, totalPages: pages).count < pages
            else { continue }
            var changed = false
            var failed = false
            // Images only: the hidden .ehviewer and quality marker stay, as Android keeps .ehviewer.
            for file in contents where !file.lastPathComponent.hasPrefix(".") {
                do { try fm.removeItem(at: file); changed = true } catch { failed = true }
            }
            if task.state != Self.stateNone {
                if commitQueueStates([index], state: Self.stateNone) { changed = true } else { failed = true }
            }
            if downloadQueue[index].downloadedPages != 0 {
                downloadQueue[index].downloadedPages = 0
                changed = true
            }
            if failed { result.failed += 1 } else if changed { result.cleaned += 1 }
        }
        if result.cleaned > 0 || result.failed > 0 { invalidateStorageSnapshot() }
        return result
    }

    private func maintenanceProtectedIDs() throws -> Set<Int64> {
        guard !database.isDegraded else { throw DownloadMaintenanceError.libraryUnavailable }
        do {
            var ids = Set(try database.getAllDownloads().map(\.gid))
            ids.formUnion(downloadQueue.map { $0.gallery.gid })
            if let gid = runner?.attempt.gid { ids.insert(gid) }
            ids.formUnion(pendingFileDeletions.keys.map(\.gid))
            return ids
        } catch {
            throw DownloadMaintenanceError.libraryUnavailable
        }
    }

    /// Re-registers an imported copy after the user retained its files.
    public func restoreOfflineGallery(_ info: SpiderInfo, from directory: URL) throws -> Bool {
        guard !database.isDegraded else { throw OfflineGalleryImportError.unavailable }
        let parent = directory.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        guard parent.path == finishedDeletionRoot.path, OfflineGallery.canRestore(info, from: directory),
              try database.getDownload(gid: info.gid) == nil,
              !downloadQueue.contains(where: { $0.gallery.gid == info.gid })
        else { return false }
        let title = String(directory.lastPathComponent.dropFirst("\(info.gid)-".count))
        guard !title.isEmpty, directory.lastPathComponent == Self.galleryDirectoryName(gid: info.gid, title: title)
        else { return false }
        let gallery = GalleryInfo(gid: info.gid, token: info.token, title: title, pages: info.pages)
        var task = DownloadTask(gallery: gallery, label: nil, state: Self.stateFinish)
        task.downloadedPages = info.pages
        try database.insertDownload(DownloadTaskPersistence.record(for: task))
        insertRegisteredTask(task, atFront: true)
        invalidateStorageSnapshot()
        return true
    }

    /// Re-register kept files without assigning an unverified download policy.
    public func restoreRetainedDownload(_ info: SpiderInfo, from directory: URL) throws -> Bool {
        guard !database.isDegraded else { throw OfflineGalleryImportError.unavailable }
        let parent = directory.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let prefix = "\(info.gid)-"
        guard parent.path == finishedDeletionRoot.path, info.gid > 0, !info.token.isEmpty, info.pages > 0,
              directory.lastPathComponent.hasPrefix(prefix),
              runner?.attempt.gid != info.gid,
              try database.getDownload(gid: info.gid) == nil,
              !downloadQueue.contains(where: { $0.gallery.gid == info.gid }) else { return false }
        let title = String(directory.lastPathComponent.dropFirst(prefix.count))
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true,
              directory.lastPathComponent == Self.galleryDirectoryName(gid: info.gid, title: title) else { return false }
        let gallery = GalleryInfo(gid: info.gid, token: info.token, title: title, pages: info.pages)
        let pages = SpiderInfoFile.getDownloadedPages(in: directory, totalPages: info.pages).count
        var task = DownloadTask(gallery: gallery, state: pages == info.pages ? Self.stateFinish : Self.stateNone,
                                quality: DownloadFolderQuality.recorded(in: directory))
        task.downloadedPages = pages
        try database.insertDownload(DownloadTaskPersistence.record(for: task))
        insertRegisteredTask(task, atFront: true)
        invalidateStorageSnapshot()
        return true
    }

    public enum StartOutcome: Equatable, Sendable {
        case enqueued, resumed
        case alreadyWaiting, alreadyDownloading, alreadyFinished
        case offlineImport, retainedFiles, unavailable
    }

    /// Non-mutating preflight for the download setup page. The queue repeats
    /// the same check at submission, and the runner checks again before IO.
    public func retainedDownloadConflicts(galleries: [GalleryInfo], quality: DownloadQuality) -> [GalleryInfo] {
        let existing = Set(downloadQueue.map { $0.gallery.gid })
        var seen = Set<Int64>()
        return galleries.filter { gallery in
            guard seen.insert(gallery.gid).inserted,
                  !OfflineGallery.isImported(gid: gallery.gid, token: gallery.token),
                  !existing.contains(gallery.gid) else { return false }
            return (try? retainedDownloadConflicts(with: gallery, quality: quality)) == true
        }
    }

    private func retainedDownloadConflicts(with gallery: GalleryInfo, quality: DownloadQuality) throws -> Bool {
        if hasPendingFileDeletion(gid: gallery.gid) { return false }
        let directory = galleryDirectory(gid: gallery.gid, title: gallery.bestTitle)
        // A retired transfer can still finish writing. Use only the same
        // proven policy until that runner has drained.
        if runner?.attempt.gid == gallery.gid,
           DownloadFolderQuality.recorded(in: directory) != quality { return true }
        return try !DownloadFolderQuality.canUse(directory, quality: quality)
    }

    public enum StartPlacement: Equatable, Sendable {
        case ungrouped
        case group(Int64)
        case existingOnly
    }

    public func hasNewGallery(in galleries: [GalleryInfo]) -> Bool {
        let existing = Set(downloadQueue.map { $0.gallery.gid })
        return galleries.contains {
            !existing.contains($0.gid) && !OfflineGallery.isImported(gid: $0.gid, token: $0.token)
        }
    }

    /// Resolve a stable group identity inside the same actor turn as enqueueing.
    /// A removed group falls back to ungrouped, never to the current default.
    public func startDownload(gallery: GalleryInfo, placement: StartPlacement,
                              quality: DownloadQuality? = nil) -> StartOutcome {
        startDownload(gallery: gallery, quality: quality, allowsNew: placement != .existingOnly) {
            if case .group(let id) = placement { return try database.downloadLabelName(id: id) }
            return nil
        }
    }

    /// Classify and apply the request under one actor turn. An existing
    /// transfer retains its label, progress and files.
    @discardableResult
    public func startDownload(gallery: GalleryInfo, label: String? = nil, quality: DownloadQuality? = nil,
                              requiresExistingLabel: Bool = false) async -> StartOutcome {
        startDownload(gallery: gallery, quality: quality, allowsNew: true) {
            if requiresExistingLabel, let label {
                return try database.containsDownloadLabel(label) ? label : nil
            }
            return label
        }
    }

    private func startDownload(gallery: GalleryInfo, quality: DownloadQuality?, allowsNew: Bool,
                               resolveLabel: () throws -> String?) -> StartOutcome {
        guard !OfflineGallery.isImported(gid: gallery.gid, token: gallery.token) else {
            return .offlineImport
        }
        if let index = downloadQueue.firstIndex(where: { $0.gallery.gid == gallery.gid }) {
            let task = downloadQueue[index]
            guard !OfflineGallery.isImported(gid: task.gallery.gid, token: task.gallery.token) else {
                return .offlineImport
            }
            switch task.state {
            case Self.stateNone, Self.stateFailed: return resumeDownload(gid: gallery.gid) == .applied(1) ? .resumed : .unavailable
            case Self.stateWait: return .alreadyWaiting
            case Self.stateDownload: return .alreadyDownloading
            case Self.stateFinish: return .alreadyFinished
            default: return .unavailable
            }
        }

        guard allowsNew else { return .unavailable }
        let selected = quality ?? AppSettings.shared.defaultDownloadQuality
        let task: DownloadTask
        do {
            if try retainedDownloadConflicts(with: gallery, quality: selected) { return .retainedFiles }
            task = DownloadTask(gallery: gallery, label: try resolveLabel(), quality: selected)
            try database.insertDownload(DownloadTaskPersistence.record(for: task))
        } catch {
            return .unavailable
        }
        insertRegisteredTask(task)
        suspendedAfterDiskFull = false
        processQueue()
        return .enqueued
    }

    public enum QueueCommandOutcome: Equatable, Sendable {
        case applied(Int)
        case unchanged
        case failed
    }

    @discardableResult
    public func pauseDownload(gid: Int64) -> QueueCommandOutcome {
        pauseBatch(gids: [gid])
    }

    /// Save the selected states together before cancelling any owned transfer.
    @discardableResult
    public func pauseBatch(gids: Set<Int64>) -> QueueCommandOutcome {
        pause(gids: gids)
    }

    @discardableResult
    public func pauseAllDownloads() -> QueueCommandOutcome {
        pause(gids: nil)
    }

    private func pause(gids: Set<Int64>?) -> QueueCommandOutcome {
        let targets = downloadQueue.indices.filter { index in
            let task = downloadQueue[index]
            return task.canPause && (gids?.contains(task.gallery.gid) ?? true)
        }
        guard !targets.isEmpty else { return .unchanged }
        guard commitQueueStates(targets, state: Self.stateNone) else { return .failed }
        let paused = Set(targets.map { downloadQueue[$0].recordIdentity })
        let activeWasPaused = targets.contains { downloadQueue[$0].gallery.gid == activeAttempt?.gid }
        batchWaitingOrder.removeAll { paused.contains($0) }
        if activeWasPaused { retireActiveAttempt() }
        for index in targets {
            downloadQueue[index].spider = nil
            downloadQueue[index].speed = 0
        }
        if gids == nil {
            startQueueAfterDrain = false
            recoverForegroundAfterDrain = false
            batchWaitingOrder.removeAll()
        }
        _ = closeNotificationBatchIfIdle()
        if activeWasPaused && gids != nil { processQueue() }
        return .applied(targets.count)
    }

    @discardableResult
    public func resumeDownload(gid: Int64) -> QueueCommandOutcome {
        resumeBatch(gids: [gid], ascending: true)
    }

    /// A selected batch follows visible order; all-start follows normal queue
    /// order. Global reverse-start puts the new batch ahead of existing waiters.
    @discardableResult
    public func resumeBatch(gids: [Int64]? = nil, ascending: Bool) -> QueueCommandOutcome {
        let existingOrder = orderedWaitingIndices().map { downloadQueue[$0].recordIdentity }
        let chosen: [Int]
        if let gids {
            let byID = Dictionary(downloadQueue.enumerated().map { ($0.element.gallery.gid, $0.offset) },
                                  uniquingKeysWith: { first, _ in first })
            var seen = Set<Int64>()
            chosen = gids.compactMap { gid in
                guard seen.insert(gid).inserted else { return nil }
                return byID[gid]
            }
        } else {
            chosen = Array(downloadQueue.indices)
        }
        let order = ascending ? chosen : Array(chosen.reversed())
        let targets = order.filter { downloadQueue[$0].canResume }
        if !targets.isEmpty {
            guard commitQueueStates(targets, state: Self.stateWait) else { return .failed }
            let added = targets.map { downloadQueue[$0].recordIdentity }
            batchWaitingOrder = gids == nil && !ascending ? added + existingOrder : existingOrder + added
        }
        if gids == nil || !targets.isEmpty { suspendedAfterDiskFull = false }
        processQueue()
        return targets.isEmpty ? .unchanged : .applied(targets.count)
    }

    /// The actor never yields between persistence and applying the same change
    /// to its queue. Running itself is transient; its stored state is waiting.
    private func commitQueueStates(_ targets: [Int], state: Int) -> Bool {
        do {
            try database.updateRegisteredDownloadStates(gids: targets.map { downloadQueue[$0].gallery.gid }, state: state)
        } catch {
            return false
        }
        for index in targets { downloadQueue[index].state = state }
        return true
    }

    /// 强制尝试处理队列 (外部调用)
    public func kickQueue() {
        processQueue()
    }

    public enum DeletionOutcome: Equatable, Sendable {
        case deleted(Int)
        case filesRemain(recordsDeleted: Int, incompleteGalleries: Int)
        case stale
        case failed
    }

    @discardableResult
    public func deleteDownload(gid: Int64, deleteFiles: Bool = false) async -> DeletionOutcome {
        guard let task = downloadQueue.first(where: { $0.gallery.gid == gid }) else { return .stale }
        return await commitDeletion([task], withFiles: deleteFiles, root: finishedDeletionRoot)
    }

    /// Delete only the same completed tasks shown for confirmation.
    @discardableResult
    public func deleteFinishedDownloads(matching identities: [Int64: UUID], in confirmedRoot: URL) async -> DeletionOutcome {
        await deleteConfirmedDownloads(matching: identities, in: confirmedRoot, withFiles: true, onlyFinished: true)
    }

    /// A filter change or replacement with the same GID must not add a task
    /// to an already-confirmed deletion.
    @discardableResult
    public func deleteConfirmedDownloads(matching identities: [Int64: UUID], in confirmedRoot: URL,
                                         withFiles: Bool) async -> DeletionOutcome {
        await deleteConfirmedDownloads(matching: identities, in: confirmedRoot, withFiles: withFiles, onlyFinished: false)
    }

    private func deleteConfirmedDownloads(matching identities: [Int64: UUID], in confirmedRoot: URL,
                                          withFiles: Bool, onlyFinished: Bool) async -> DeletionOutcome {
        let currentRoot = finishedDeletionRoot
        guard confirmedRoot.isFileURL, confirmedRoot.path == currentRoot.path else { return .stale }
        let targets = downloadQueue.filter { task in
            let gid = task.gallery.gid
            return identities[gid] == task.recordIdentity
                && (!onlyFinished || getTaskState(gid: gid) == Self.stateFinish)
        }
        return await commitDeletion(targets, withFiles: withFiles, root: currentRoot)
    }

    private func commitDeletion(_ targets: [DownloadTask], withFiles: Bool, root: URL) async -> DeletionOutcome {
        guard !targets.isEmpty else { return .stale }
        // Do not erase real files when the persistent database could not open.
        guard !withFiles || !database.isDegraded || directoryOverride != nil else { return .failed }
        let gids = targets.map { $0.gallery.gid }.sorted()
        do {
            try database.deleteRegisteredDownloads(gids: gids)
        } catch {
            return .failed
        }

        let removed = Set(gids)
        let identities = Set(targets.map(\.recordIdentity))
        batchWaitingOrder.removeAll { identities.contains($0) }
        if let activeAttempt, removed.contains(activeAttempt.gid) { retireActiveAttempt() }
        downloadQueue.removeAll { removed.contains($0.gallery.gid) }
        registeredDownloadsDidChange()

        var cleanupAttempted = false
        var incomplete = 0
        var deferred: FileDeletion?
        if withFiles {
            for task in targets {
                let gid = task.gallery.gid
                let folder = root.appendingPathComponent(Self.galleryDirectoryName(gid: gid, title: task.gallery.bestTitle))
                let deletion = FileDeletion(gid: gid, pages: task.gallery.pages, directory: folder)
                if runner?.attempt.gid == gid {
                    deferred = deletion
                } else {
                    if !removeFiles(deletion) { incomplete += 1 }
                    cleanupAttempted = true
                }
            }
        }
        // A failed removal may itself have removed some directory entries.
        if cleanupAttempted { invalidateStorageSnapshot() }
        _ = closeNotificationBatchIfIdle()
        processQueue()
        if let deferred {
            // The retired transfer still owns outstanding writes. Do not
            // report a completed removal until the drain actually finishes.
            let removed = await withCheckedContinuation { receipt in
                pendingFileDeletions[deferred, default: []].append(receipt)
            }
            if !removed { incomplete += 1 }
        }
        return incomplete == 0 ? .deleted(gids.count)
            : .filesRemain(recordsDeleted: gids.count, incompleteGalleries: incomplete)
    }

    private func removeFiles(_ deletion: FileDeletion) -> Bool {
        if deletion.pages > 0 {
            // A caller supplying an isolated directory is not using the app's
            // shared read cache.
            if directoryOverride == nil { SpiderDen.clearCache(forGid: deletion.gid, pages: deletion.pages) }
        }
        // Deferred cleanup must not pick up a later Settings change.
        do {
            try removeGalleryDirectory(deletion.directory)
            return true
        } catch {
            // Do not confuse permission errors with absence (fileExists also
            // returns false for inaccessible paths). Verify the folder itself,
            // because a missing child can also make removeItem throw.
            do {
                _ = try FileManager.default.attributesOfItem(atPath: deletion.directory.path)
                return false
            } catch let probe as CocoaError {
                return probe.code == .fileNoSuchFile || probe.code == .fileReadNoSuchFile
            } catch {
                return false
            }
        }
    }

    public func getAllTasks() -> [DownloadTask] {
        downloadQueue
    }

    /// EhDB.moveDownloadInfo: the rows of `arrangement` take the times they already hold
    /// in their new order. The queue (download order) does not move.
    public func reorderDownloads(_ arrangement: [Int64]) throws {
        let current = Dictionary(downloadQueue.map { ($0.gallery.gid, $0.createdAt) },
                                 uniquingKeysWith: { first, _ in first })
        let times = DownloadTimeOrder.times(for: arrangement, current: current)
        guard times.contains(where: { current[$0.key] != $0.value }) else { return }
        try database.updateDownloadDates(times)
        for index in downloadQueue.indices {
            if let time = times[downloadQueue[index].gallery.gid] { downloadQueue[index].createdAt = time }
        }
    }

    /// 获取任务状态
    public func getTaskState(gid: Int64) -> Int {
        return downloadQueue.first(where: { $0.gallery.gid == gid })?.state ?? Self.stateInvalid
    }

    /// Serialize the storage transaction and queue update with other download actions.
    public func renameLabel(id: Int64, from oldName: String, to newName: String) throws {
        try database.renameDownloadLabel(id: id, from: oldName, to: newName)
        guard oldName != newName else { return }
        for index in downloadQueue.indices where downloadQueue[index].label == oldName {
            downloadQueue[index].label = newName
        }
    }

    public func deleteLabel(id: Int64, expectedName: String) throws {
        try database.deleteDownloadLabel(id: id, expectedName: expectedName)
        for index in downloadQueue.indices where downloadQueue[index].label == expectedName {
            downloadQueue[index].label = nil
        }
    }

    public enum GroupMoveOutcome: Equatable, Sendable {
        case moved(Int)
        case staleSelection
        case missingDestination
        case failed
    }

    /// Resolve an open chooser against the exact selected queue records.
    /// A GID reused by another download does not inherit the selection.
    public func moveDownloads(matching selection: [Int64: UUID], toGroupID id: Int64?) -> GroupMoveOutcome {
        let destination = id.map(EhDatabase.DownloadGroupAssignment.registered) ?? .ungrouped
        return commitGroupMove(matching: selection, to: destination)
    }

    @_spi(OfflineFixtures)
    public func seedLegacyDownloadGroup(gid: Int64, label: String?) {
        guard let task = downloadQueue.first(where: { $0.gallery.gid == gid }) else { return }
        _ = commitGroupMove(matching: [gid: task.recordIdentity], to: .legacy(label))
    }

    private func commitGroupMove(matching selection: [Int64: UUID],
                                 to destination: EhDatabase.DownloadGroupAssignment) -> GroupMoveOutcome {
        guard !selection.isEmpty else { return .staleSelection }
        let indices = downloadQueue.indices.filter { index in
            let task = downloadQueue[index]
            return selection[task.gallery.gid] == task.recordIdentity
        }
        guard indices.count == selection.count else { return .staleSelection }
        let label: String?
        do {
            label = try database.assignDownloads(gids: selection.keys.sorted(), to: destination)
        } catch EhDatabase.DownloadGroupAssignmentError.missingDestination {
            return .missingDestination
        } catch EhDatabase.DownloadGroupAssignmentError.missingDownload {
            return .staleSelection
        } catch {
            return .failed
        }
        for index in indices { downloadQueue[index].label = label }
        return .moved(indices.count)
    }

    /// 更新下载进度 (由 SpiderInfoUpdater 调用，同步到队列以便 UI 读取)
    public func updateDownloadedPages(gid: Int64, count: Int) {
        if let index = downloadQueue.firstIndex(where: { $0.gallery.gid == gid }) {
            downloadQueue[index].downloadedPages = count
        }
    }

    /// 更新下载速度 (由 SpiderInfoUpdater 调用，同步到队列以便 UI 读取)
    public func updateDownloadSpeed(gid: Int64, speed: Int64) {
        if let index = downloadQueue.firstIndex(where: { $0.gallery.gid == gid }) {
            downloadQueue[index].speed = speed
        }
    }

    /// 设置下载监听器
    func setListener(_ listener: DownloadListener?) {
        self.listener = listener
    }

    // MARK: - 后台任务支持

    /// 暂停当前活跃下载 (用于后台任务过期时, 保留 stateWait 以便恢复)
    public func pauseActiveIfNeeded() async {
        guard let attempt = activeAttempt else { return }
        await pauseForExpiration(of: attempt)
    }

    private func pauseForExpiration(of attempt: Attempt) async {
        guard activeAttempt == attempt else { return }
        retireActiveAttempt()
        startQueueAfterDrain = false
        recoverForegroundAfterDrain = false
        if let index = downloadQueue.firstIndex(where: { $0.gallery.gid == attempt.gid }) {
            if !batchWaitingOrder.isEmpty {
                batchWaitingOrder.insert(downloadQueue[index].recordIdentity, at: 0)
            }
            downloadQueue[index].state = Self.stateWait
            downloadQueue[index].spider = nil
            downloadQueue[index].speed = 0
        }
        // If activation raced ahead of the expiration callback, its first
        // kick saw an active attempt. Recheck after restoring the waiting state.
        await recoverForegroundQueue()
    }

    /// Start queued work only if the iOS application is still active.
    public func recoverForegroundQueue() async {
        guard await isApplicationActive() else { return }
        processQueue(foregroundOnly: true)
    }

    /// Kick the queue without waiting for its terminal state.
    public func resumeAllWaiting() {
        processQueue()
    }

    /// Run the existing queue for one OS background execution grant. The
    /// caller's cancellation is expiration, not a user pause: keep eligible
    /// waiting work and already persisted files for foreground recovery.
    public func runPendingBackgroundDownloads() async -> Bool {
        guard !Task.isCancelled, backgroundRun == nil else { return false }
        let (drains, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        backgroundRun = BackgroundRun(didDrain: signal)
        defer {
            backgroundRun = nil
            signal.finish()
        }
        var iterator = drains.makeAsyncIterator()
        while !Task.isCancelled {
            if runner == nil {
                if suspendedAfterDiskFull { return false }
                processQueue()
                // No runner means no eligible waiting work; paused records
                // stay paused. A settled transfer's cleanup has drained.
                if runner == nil { return backgroundRun?.transferFailed == false }
            }
            guard await iterator.next() != nil else { break }
        }

        // Capture the attempt before checking foreground state. A user
        // action during that actor hop can retire or replace it.
        let expiringAttempt = activeAttempt
        let drainingAttempt = runner?.attempt
        let isForeground = await isApplicationActive()
        // Settlement may already have cleared activeAttempt, yet its
        // listener and cleanup can still be holding the transfer slot.
        // That slot cannot start more background work after expiration.
        if runner?.attempt == drainingAttempt { startQueueAfterDrain = false }
        if isForeground {
            processQueue(foregroundOnly: true)
        } else if let expiringAttempt {
            await pauseForExpiration(of: expiringAttempt)
        }
        return false
    }

    // MARK: - 队列处理

    private func retireActiveAttempt() {
        activeAttempt = nil
        // This task owns SpiderQueen's batch TaskGroup. cancelAll() only
        // covers independently requested pages, not those children.
        runner?.task.cancel()
    }

    private static func isRunnable(_ task: DownloadTask) -> Bool {
        (task.state == Self.stateWait || task.state == Self.stateDownload)
            && !OfflineGallery.isImported(gid: task.gallery.gid, token: task.gallery.token)
    }

    /// An idle boundary belongs to the queue, not to a deferred notification callback.
    /// A later attempt carries a new batch ID even if the old runner is still draining.
    private func closeNotificationBatchIfIdle() -> Bool {
        guard !downloadQueue.contains(where: Self.isRunnable) else { return false }
        notificationBatchID = nil
        return true
    }

    private func orderedWaitingIndices() -> [Int] {
        let indices = downloadQueue.indices.filter {
            downloadQueue[$0].state == Self.stateWait && Self.isRunnable(downloadQueue[$0])
        }
        guard !batchWaitingOrder.isEmpty else { return indices }
        let indexForIdentity = Dictionary(uniqueKeysWithValues: indices.map { (downloadQueue[$0].recordIdentity, $0) })
        let scheduled = batchWaitingOrder.compactMap { indexForIdentity[$0] }
        let prioritized = Set(scheduled)
        return scheduled + indices.filter { !prioritized.contains($0) }
    }

    private func processQueue(foregroundOnly: Bool = false) {
        guard !suspendedAfterDiskFull, activeAttempt == nil else { return }
        let next = if batchWaitingOrder.isEmpty {
            downloadQueue.firstIndex { $0.state == Self.stateWait && Self.isRunnable($0) }
        } else {
            orderedWaitingIndices().first
        }
        guard let index = next else { batchWaitingOrder.removeAll(); return }
        guard runner == nil else {
            if foregroundOnly {
                recoverForegroundAfterDrain = true
            } else {
                startQueueAfterDrain = true
            }
            return
        }

        let identity = downloadQueue[index].recordIdentity
        batchWaitingOrder.removeAll { $0 == identity }
        let batchID = notificationBatchID ?? UUID()
        notificationBatchID = batchID
        let attempt = Attempt(gid: downloadQueue[index].gallery.gid, batchID: batchID)
        downloadQueue[index].state = Self.stateDownload
        activeAttempt = attempt
        let task = Task {
            let bgToken = await beginBackgroundTask(for: attempt)
            await executeDownload(attempt)
            await endBackgroundTask(bgToken)
            await finishRunner(attempt)
        }
        runner = (attempt, task)
    }

    // MARK: - 后台任务句柄 (iOS: 申请后台执行时间; 其他平台 no-op)

    private func beginBackgroundTask(for attempt: Attempt) async -> Int {
        #if canImport(UIKit)
        // A run started under BGProcessingTask already has an OS grant.
        guard activeAttempt == attempt, backgroundRun == nil, !Task.isCancelled else {
            return UIBackgroundTaskIdentifier.invalid.rawValue
        }
        let identifier: UIBackgroundTaskIdentifier = await MainActor.run {
            guard !Task.isCancelled else { return .invalid }
            return UIApplication.shared.beginBackgroundTask(withName: "EhGalleryDownload") {
                Task { await self.pauseForExpiration(of: attempt) }
            }
        }
        return identifier.rawValue
        #else
        return 0
        #endif
    }

    private func endBackgroundTask(_ token: Int) async {
        #if canImport(UIKit)
        guard token != UIBackgroundTaskIdentifier.invalid.rawValue else { return }
        await MainActor.run {
            UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: token))
        }
        #endif
    }

    private func finishRunner(_ attempt: Attempt) async {
        guard runner?.attempt == attempt else { return }
        let shouldContinue = activeAttempt == attempt || startQueueAfterDrain
        let shouldRecoverForeground = recoverForegroundAfterDrain
        if activeAttempt == attempt { activeAttempt = nil }
        runner = nil
        startQueueAfterDrain = false
        recoverForegroundAfterDrain = false
        let deferred = pendingFileDeletions
        pendingFileDeletions.removeAll()
        for (deletion, receipts) in deferred {
            let removed = removeFiles(deletion)
            for receipt in receipts { receipt.resume(returning: removed) }
        }
        // This is also the last possible write from a completed or paused
        // transfer. Do not trigger recursive scans on each loaded page.
        invalidateStorageSnapshot()
        if let backgroundRun {
            // Only the unexpired grant may start the next background transfer.
            // Cancellation, not a stale start-after-drain flag, wins expiry.
            backgroundRun.didDrain.yield(())
        } else if shouldContinue {
            processQueue()
        } else if shouldRecoverForeground {
            await recoverForegroundQueue()
        }
    }

    private func executeDownload(_ attempt: Attempt) async {
        let gid = attempt.gid
        guard activeAttempt == attempt,
              let index = downloadQueue.firstIndex(where: { $0.gallery.gid == gid }) else { return }

        var gallery = downloadQueue[index].gallery
        let quality = downloadQueue[index].quality
        if gallery.pages <= 0 {
            // An imported record knows no page count. Look it up before any page is credited.
            let pages = (try? await resolvePageCount?(gallery)) ?? 0
            guard activeAttempt == attempt,
                  let current = downloadQueue.firstIndex(where: { $0.gallery.gid == gid }) else { return }
            guard pages > 0 else {
                await settleDownload(attempt, title: gallery.bestTitle, downloaded: 0, completed: false)
                return
            }
            gallery.pages = pages
            var task = downloadQueue[current]
            task.gallery = gallery
            do { try database.updateDownload(DownloadTaskPersistence.record(for: task)) } catch {
                await settleDownload(attempt, title: gallery.bestTitle, downloaded: 0, completed: false)
                return
            }
            downloadQueue[current].gallery = gallery
        }
        let dir = galleryDirectory(gid: gallery.gid, title: gallery.bestTitle)
        // Legacy transfers retain their historical path (notably for very
        // long titles). New quality tasks use one path for verification and IO.
        let transferDirectory = quality == nil && directoryOverride == nil
            ? SpiderDen.getGalleryDownloadDir(galleryInfo: gallery) : dir
        await listener?.onDownloadStart(gid: gallery.gid, title: gallery.bestTitle)
        guard activeAttempt == attempt else { return }

        // Recheck after any deferred deletion, and before the spider can
        // credit old files. A failed guard never touches numbered pages.
        guard (try? DownloadFolderQuality.prepare(transferDirectory, quality: quality)) == true else {
            await settleDownload(attempt, title: gallery.bestTitle, downloaded: 0, completed: false)
            return
        }

        // 尝试从 .ehviewer 文件读取已有的 SpiderInfo
        var spiderInfo: SpiderInfo
        if let existing = SpiderInfoFile.read(from: dir) {
            spiderInfo = existing
        } else {
            spiderInfo = SpiderInfo(
                startPage: 0,
                gid: gallery.gid,
                token: gallery.token,
                pages: gallery.pages
            )
            // 保存初始 .ehviewer 文件
            try? SpiderInfoFile.write(spiderInfo, to: dir)
        }

        // 创建 SpiderQueen
        let transfer = makeTransfer?(gallery, spiderInfo, quality)
            ?? SpiderQueen(galleryInfo: gallery, spiderInfo: spiderInfo, mode: .download,
                           downloadQuality: quality, downloadDirectory: transferDirectory)

        // 统计已有的下载页数作为初始值
        let initialDownloaded = SpiderInfoFile.getDownloadedPages(in: dir, totalPages: gallery.pages)

        // No suspension since we revalidated ownership after the callback.
        guard let setupIndex = downloadQueue.firstIndex(where: { $0.gallery.gid == gid }) else { return }
        downloadQueue[setupIndex].spider = transfer as? SpiderQueen
        downloadQueue[setupIndex].downloadedPages = initialDownloaded.count

        let updater = SpiderInfoUpdater(
            directory: dir,
            attempt: attempt,
            title: gallery.bestTitle,
            total: gallery.pages,
            manager: self,
            initialDownloaded: initialDownloaded
        )
        await transfer.setDelegate(updater)
        guard activeAttempt == attempt else { return }

        await transfer.startDownload()
        guard activeAttempt == attempt else { return }

        let finalInfo = await transfer.getSpiderInfo()
        var finishedCount = 0
        for i in 0..<gallery.pages {
            guard activeAttempt == attempt else { return }
            if await transfer.getPageState(i) == SpiderQueen.stateFinish {
                finishedCount += 1
            }
        }

        guard activeAttempt == attempt else { return }
        try? SpiderInfoFile.write(finalInfo, to: dir)
        await settleDownload(attempt, title: gallery.bestTitle, downloaded: finishedCount,
                             completed: finishedCount == gallery.pages)
    }

    /// The completion event observes the same committed state as the download
    /// list. If storage rejects it, keep the existing files, stop this attempt
    /// and expose a retry instead of publishing a successful completion.
    private func settleDownload(_ attempt: Attempt, title: String, downloaded: Int, completed: Bool) async {
        guard activeAttempt == attempt,
              let index = downloadQueue.firstIndex(where: { $0.gallery.gid == attempt.gid }) else { return }
        let committed = commitQueueStates([index], state: completed ? Self.stateFinish : Self.stateFailed)
        if !committed {
            // The persisted state is still waiting; use a retryable failure
            // in this session so processQueue does not spin on the same task.
            downloadQueue[index].state = Self.stateFailed
        }
        downloadQueue[index].downloadedPages = downloaded
        downloadQueue[index].speed = 0
        downloadQueue[index].spider = nil
        // Close ownership before invoking a reentrant listener. The runner
        // still owns its drain slot but late expiration cannot undo settlement.
        activeAttempt = nil
        startQueueAfterDrain = true
        let batchFinished = closeNotificationBatchIfIdle()
        if !committed || !completed { backgroundRun?.transferFailed = true }
        await listener?.onDownloadFinish(gid: attempt.gid, title: title,
                                         success: committed && completed, batchID: attempt.batchID,
                                         isBatchFinished: batchFinished)
    }

    fileprivate func reportPageProgress(
        for attempt: Attempt, title: String, downloaded: Int, total: Int,
        speed: Int64, notify: Bool
    ) async {
        guard activeAttempt == attempt else { return }
        updateDownloadedPages(gid: attempt.gid, count: downloaded)
        updateDownloadSpeed(gid: attempt.gid, speed: speed)
        if notify {
            await listener?.onDownloadProgress(gid: attempt.gid, title: title,
                                               downloaded: downloaded, total: total, speed: speed)
        }
    }

    fileprivate func reportImageLimit(for attempt: Attempt) async {
        guard activeAttempt == attempt else { return }
        await listener?.on509Error()
    }

    fileprivate func reportDiskFull(for attempt: Attempt) async {
        guard activeAttempt == attempt else { return }
        backgroundRun?.transferFailed = true
        if pauseAllDownloads() == .failed {
            // A full disk can also reject SQLite writes. Stop I/O anyway,
            // leave persisted waiting states intact and require explicit retry.
            suspendedAfterDiskFull = true
            await pauseForExpiration(of: attempt)
        }
        await listener?.onDiskFull()
    }

    // MARK: - 文件管理

    // MARK: - 路径统一 (Fix D-1, A-3: 全局唯一的目录命名算法)

    /// 文件名清理 (移除非法字符) — 公开静态方法，保证所有组件使用同一逻辑
    public nonisolated static func sanitizeFilename(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let sanitized = name.components(separatedBy: illegal).joined(separator: "_")
        let trimmed = sanitized.prefix(128)
        return String(trimmed).trimmingCharacters(in: .whitespaces)
    }

    /// 画廊目录名 — 唯一真相源 (所有路径引用必须通过此方法)
    /// 格式: `{gid}-{sanitizeFilename(title).prefix(128)}`
    public nonisolated static func galleryDirectoryName(gid: Int64, title: String) -> String {
        let sanitized = sanitizeFilename(title)
        return "\(gid)-\(sanitized)"
    }

    /// 画廊下载目录 (对应 Android: gid-sanitized_title)
    public nonisolated func galleryDirectory(gid: Int64, title: String) -> URL {
        let dirName = Self.galleryDirectoryName(gid: gid, title: title)
        return downloadDirectory.appendingPathComponent(dirName)
    }

    /// 图片文件名 (对应 Android: String.format("%08d%s", index+1, ext))
    public nonisolated func imageFilename(index: Int, ext: String = ".jpg") -> String {
        String(format: "%08d%@", index + 1, ext)
    }

    // MARK: - 下载状态真实检查 (Fix D-2, B-1)

    private func readableDirectory(for task: DownloadTask) -> URL? {
        let dir = galleryDirectory(gid: task.gallery.gid, title: task.gallery.bestTitle)
        // A replacement may be queued behind deletion, while mismatched
        // files still occupy the path. Do not expose them as its download.
        if let quality = task.quality, DownloadFolderQuality.recorded(in: dir) != quality { return nil }
        return dir
    }

    /// 检查画廊是否已完整下载 — 验证数据库状态 AND 磁盘上每一页都存在
    /// (仅目录存在不足以判定完成: 下载中断后目录同样存在, 会被误判为"已下载")
    public func isGalleryFullyDownloaded(gid: Int64) -> Bool {
        guard let task = downloadQueue.first(where: { $0.gallery.gid == gid }),
              task.state == Self.stateFinish, let dir = readableDirectory(for: task),
              FileManager.default.fileExists(atPath: dir.path) else { return false }
        let pages = task.gallery.pages
        guard pages > 0 else { return false }
        return SpiderInfoFile.getDownloadedPages(in: dir, totalPages: pages).count >= pages
    }

    /// 已下载的页数 (磁盘真实文件数, 与下载状态无关)
    public func getDownloadedPageCount(gid: Int64) -> Int {
        guard let task = downloadQueue.first(where: { $0.gallery.gid == gid }),
              task.gallery.pages > 0,
              let dir = readableDirectory(for: task) else { return 0 }
        return SpiderInfoFile.getDownloadedPages(in: dir, totalPages: task.gallery.pages).count
    }

    // MARK: - 阅读时同步下载 (对齐 Android 上游 sync_download_while_reading)

    /// 阅读时把看过的图片顺手存进下载目录
    ///
    /// 对应 Android SpiderDen.shouldSyncDownloadWhileReading(): 阅读模式 + 设置开启时，
    /// 写图片的管道从"只写缓存"变成"也写下载目录"。
    /// Apple 端阅读器没走 SpiderDen（自己下图），所以由阅读器下载成功后回调到这里。
    ///
    /// - Returns: 真正写入磁盘了才返回 true (已存在同页 / 磁盘空间不足 → false)
    @discardableResult
    public func saveWhileReading(
        gallery: GalleryInfo, pageIndex: Int, data: Data, extension ext: String
    ) -> Bool {
        guard !OfflineGallery.isImported(gid: gallery.gid, token: gallery.token),
              !Task.isCancelled, pageIndex >= 0, !data.isEmpty,
              !hasPendingFileDeletion(gid: gallery.gid),
              runner?.attempt.gid != gallery.gid else { return false }
        let existingIndex = downloadQueue.firstIndex { $0.gallery.gid == gallery.gid }
        // Reader cache bytes have no download-quality provenance. Keep the
        // registered directory when richer detail later changes the title.
        let registered: GalleryInfo
        if let existingIndex {
            let task = downloadQueue[existingIndex]
            // A queued task owns its state and the runner owns its files,
            // including during cancellation drain. The reader keeps its own cache.
            guard !task.canPause, task.quality == nil,
                  task.gallery.token == gallery.token else { return false }
            registered = task.gallery
        } else {
            registered = gallery
        }
        guard registered.pages <= 0 || pageIndex < registered.pages else { return false }
        let dir = galleryDirectory(gid: registered.gid, title: registered.bestTitle)
        // The record may have been deleted while keeping this folder.
        guard !DownloadFolderQuality.containsMarker(in: dir) else { return false }
        if SpiderInfoFile.getLocalImageURL(in: dir, pageIndex: pageIndex) != nil {
            if let existingIndex { reconcileReadingSyncProgress(at: existingIndex, directory: dir) }
            return false
        }

        guard SpiderDen.hasSufficientDiskSpace(bytes: Int64(data.count) + 10 * 1024 * 1024) else {
            return false
        }

        let index: Int
        if let existingIndex {
            index = existingIndex
        } else {
            // A directory left by removal or an older write failure is not
            // permission to silently re-register the gallery.
            guard !FileManager.default.fileExists(atPath: dir.path) else { return false }
            let task = DownloadTask(gallery: registered, label: nil, state: Self.stateNone)
            do {
                try database.insertDownload(DownloadTaskPersistence.record(for: task))
            } catch {
                // The reader's encoded cache is separate and remains intact.
                return false
            }
            index = downloadQueue.count
            insertRegisteredTask(task)
        }

        do {
            if SpiderInfoFile.readHeader(from: dir) == nil {
                try SpiderInfoFile.write(.init(startPage: 0, gid: registered.gid, token: registered.token,
                                               pages: registered.pages), to: dir)
            }
            let filename = imageFilename(index: pageIndex, ext: ext)
            try data.write(to: dir.appendingPathComponent(filename), options: .atomic)
        } catch {
            print("[DownloadManager] 阅读时同步下载失败 p\(pageIndex): \(error)")
            return false
        }

        reconcileReadingSyncProgress(at: index, directory: dir)
        return true
    }

    /// Reader reopen is a reconciliation point even when the decoded page is
    /// served entirely from local storage and never enters saveWhileReading.
    public func readerLocalGalleryDirectory(gid: Int64, token: String) -> URL? {
        guard let index = downloadQueue.firstIndex(where: { $0.gallery.gid == gid && $0.gallery.token == token }),
              let dir = localGalleryDirectory(gid: gid) else { return nil }
        let task = downloadQueue[index]
        if !Task.isCancelled, runner?.attempt.gid != gid, !hasPendingFileDeletion(gid: gid),
           task.canResume, task.quality == nil, task.downloadedPages == task.gallery.pages,
           !DownloadFolderQuality.containsMarker(in: dir) {
            reconcileReadingSyncProgress(at: index, directory: dir)
        }
        return dir
    }

    private func reconcileReadingSyncProgress(at index: Int, directory: URL) {
        let total = downloadQueue[index].gallery.pages
        guard total > 0, downloadQueue[index].state != Self.stateFinish else { return }
        let saved = SpiderInfoFile.getDownloadedPages(in: directory, totalPages: total).count
        downloadQueue[index].downloadedPages = saved
        let completed = saved == total && commitQueueStates([index], state: Self.stateFinish)
        if completed { invalidateStorageSnapshot() }
    }

    /// 获取已下载画廊的目录路径 (由 ReaderViewModel 调用，替代硬编码路径)
    public func getDownloadedGalleryDirectory(gid: Int64) -> URL? {
        guard let task = downloadQueue.first(where: { $0.gallery.gid == gid }) else { return nil }
        return readableDirectory(for: task)
    }

    /// 本地画廊目录 — 只要有下载记录且目录里至少有一张图就返回
    /// (对齐 Android SpiderDen: 逐页判断本地是否存在，而不是整本"全有或全无")
    /// 这样部分下载 / 下载中断的画廊也能优先读本地，缺失的页再回退网络
    public func localGalleryDirectory(gid: Int64) -> URL? {
        guard let task = downloadQueue.first(where: { $0.gallery.gid == gid }) else { return nil }
        guard let dir = readableDirectory(for: task),
              FileManager.default.fileExists(atPath: dir.path) else { return nil }
        let pages = task.gallery.pages
        guard pages > 0,
              !SpiderInfoFile.getDownloadedPages(in: dir, totalPages: pages).isEmpty else { return nil }
        return dir
    }
}

// MARK: - DownloadTask

public struct DownloadTask: Sendable {
    /// In-memory identity for confirmations; a replacement with the same GID
    /// must not inherit an open confirmation. No persisted schema change.
    public let recordIdentity = UUID()
    public internal(set) var gallery: GalleryInfo
    /// DownloadInfo.time: the default list order, rewritten by a cover drag.
    public internal(set) var createdAt: Date
    public let quality: DownloadQuality?
    public var label: String?
    public var state: Int
    public var downloadedPages: Int
    /// 下载速度 (字节/秒)
    public var speed: Int64
    public var spider: SpiderQueen?

    /// Whether the currently queued or active transfer accepts Pause.
    public var canPause: Bool {
        (state == DownloadManager.stateWait || state == DownloadManager.stateDownload)
            && !OfflineGallery.isImported(gid: gallery.gid, token: gallery.token)
    }

    /// Whether a paused or failed online transfer accepts Resume.
    public var canResume: Bool {
        (state == DownloadManager.stateNone || state == DownloadManager.stateFailed)
            && !OfflineGallery.isImported(gid: gallery.gid, token: gallery.token)
    }

    public init(gallery: GalleryInfo, label: String? = nil, state: Int = DownloadManager.stateWait,
                createdAt: Date = .init(), quality: DownloadQuality? = nil) {
        self.gallery = gallery
        self.createdAt = createdAt
        self.quality = quality
        self.label = label
        self.state = state
        self.downloadedPages = 0
        self.speed = 0
    }
}

// MARK: - SpiderInfo 扩展 (简化构造)

extension SpiderInfo {
    init(startPage: Int, gid: Int64, token: String, pages: Int) {
        self.init()
        self.startPage = startPage
        self.gid = gid
        self.token = token
        self.pages = pages
    }
}

/// Download-only surface: tests can hold a transfer at a known suspension
/// point without networking, while production keeps the existing SpiderQueen.
protocol DownloadTransfer: Sendable {
    func setDelegate(_ delegate: SpiderDelegate?) async
    func startDownload() async
    func getSpiderInfo() async -> SpiderInfo
    func getPageState(_ index: Int) async -> Int
}

extension SpiderQueen: DownloadTransfer {}

// MARK: - SpiderInfoUpdater (用于下载时更新 .ehviewer 文件)

actor SpiderInfoUpdater: SpiderDelegate {
    private let directory: URL
    private let attempt: DownloadManager.Attempt
    private let title: String
    private let totalPages: Int
    private weak var manager: DownloadManager?

    private var completedPages: Set<Int>
    private var totalBytesDownloaded: Int64 = 0
    private var startTime: Date = Date()
    private var lastNotifyTime: Date = .distantPast
    private let notifyInterval: TimeInterval = 1.0 // 每秒最多通知一次

    fileprivate init(
        directory: URL, attempt: DownloadManager.Attempt, title: String,
        total: Int, manager: DownloadManager, initialDownloaded: Set<Int>
    ) {
        self.directory = directory
        self.attempt = attempt
        self.title = title
        self.totalPages = total
        self.manager = manager
        self.completedPages = initialDownloaded
        self.startTime = Date()
    }

    /// 获取指定页面的实际文件大小
    private func getPageFileSize(index: Int) -> Int64 {
        let prefix = String(format: "%08d", index + 1)
        for ext in [".jpg", ".png", ".gif", ".webp"] {
            let fileURL = directory.appendingPathComponent("\(prefix)\(ext)")
            if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let size = attrs[.size] as? UInt64 {
                return Int64(size)
            }
        }
        return 0
    }

    func onPageLoaded(index: Int, imageUrl: String) async {
        // Existing files are included in the initial snapshot. SpiderQueen
        // also reports cache hits as loaded, so count each page only once.
        guard (0..<totalPages).contains(index), completedPages.insert(index).inserted else { return }

        // 累计实际下载字节数
        let pageSize = getPageFileSize(index: index)
        totalBytesDownloaded += pageSize

        let now = Date()
        let elapsed = now.timeIntervalSince(startTime)
        let speed = elapsed > 0 ? Int64(Double(totalBytesDownloaded) / elapsed) : 0
        let notify = now.timeIntervalSince(lastNotifyTime) >= notifyInterval
        if notify { lastNotifyTime = now }
        await manager?.reportPageProgress(for: attempt, title: title,
                                          downloaded: completedPages.count, total: totalPages,
                                          speed: speed, notify: notify)
    }

    func onPageFailed(index: Int, error: Error) async {
        print("[SpiderInfoUpdater] Page \(index) failed: \(error)")
    }

    func onImageLimitReached() async {
        print("[SpiderInfoUpdater] Image limit (509) reached")
        await manager?.reportImageLimit(for: attempt)
    }

    func onDiskFull() async {
        print("[SpiderInfoUpdater] ⚠️ 磁盘空间不足，暂停所有下载")
        await manager?.reportDiskFull(for: attempt)
    }

    // Queue progress comes from distinct onPageLoaded indexes; an
    // aggregate callback cannot identify duplicates or already-saved pages.
    func onDownloadProgress(downloaded: Int, total: Int) async {}
}

// MARK: - DownloadListener (下载事件监听器)

public protocol DownloadListener: AnyObject, Sendable {
    /// 下载开始
    func onDownloadStart(gid: Int64, title: String) async

    /// 下载进度更新
    func onDownloadProgress(gid: Int64, title: String, downloaded: Int, total: Int, speed: Int64) async

    /// 下载完成
    func onDownloadFinish(gid: Int64, title: String, success: Bool, batchID: UUID, isBatchFinished: Bool) async

    /// 509错误
    func on509Error() async

    /// 磁盘空间不足
    func onDiskFull() async
}
