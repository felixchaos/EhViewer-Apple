import Foundation
import GRDB
import EhModels

// MARK: - 数据库管理器 (对应 Android EhDB.java + GreenDAO)
// 使用 GRDB.swift 替代 Android GreenDAO

public struct LibraryObservation<Rows: Sendable>: AsyncSequence, Sendable {
    fileprivate let source: AsyncValueObservation<Rows>

    public struct AsyncIterator: AsyncIteratorProtocol {
        fileprivate var source: AsyncValueObservation<Rows>.Iterator

        public mutating func next() async throws -> Rows? {
            try await source.next()
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(source: source.makeAsyncIterator())
    }
}

public final class EhDatabase: Sendable {
    public static let shared: EhDatabase = {
        do {
            return try EhDatabase()
        } catch {
            print("[EhDatabase] 初始化失败: \(error)")
            let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            let dbPath = docsDir.appendingPathComponent("eh.sqlite").path

            // 只有真的是文件损坏才允许重建。
            //
            // 这个 catch 会接住 init 里的任何 throw，其中包括
            // migrator.migrate()。也就是说：将来某次迁移写错一行 SQL，
            // 这里会把它当成「数据库坏了」，删掉用户全部的下载、历史、
            // 收藏、过滤器记录重建一个空库——一个能靠改代码修好的
            // bug，代价变成了不可逆的数据丢失。
            guard EhDatabase.isCorruptionError(error) else {
                print("[EhDatabase] ⚠️ 不是文件损坏（很可能是迁移或代码问题），"
                      + "不动用户数据，本次运行降级为内存数据库")
                if let memory = try? EhDatabase(inMemory: true) { return memory }
                fatalError("[EhDatabase] 内存数据库初始化失败，这是代码 bug: \(error)")
            }

            // 备份损坏的数据库（保留最近一次，用户可自行恢复）
            let backupPath = docsDir.appendingPathComponent("eh.sqlite.corrupted_backup").path
            try? FileManager.default.removeItem(atPath: backupPath) // 清理旧备份
            let backedUp: Bool
            do {
                try FileManager.default.copyItem(atPath: dbPath, toPath: backupPath)
                backedUp = true
            } catch {
                // 备份失败（磁盘满、权限）此前是 try? 吞掉的，然后照删不误。
                // 备份没成就不能删——留着损坏的文件至少还有抢救的余地。
                print("[EhDatabase] ⚠️ 备份失败: \(error)，不删除原库，降级为内存数据库")
                backedUp = false
            }
            guard backedUp else {
                if let memory = try? EhDatabase(inMemory: true) { return memory }
                fatalError("[EhDatabase] 内存数据库初始化失败，这是代码 bug: \(error)")
            }
            // 同时备份 WAL 和 SHM 文件
            try? FileManager.default.copyItem(atPath: dbPath + "-wal", toPath: backupPath + "-wal")
            try? FileManager.default.copyItem(atPath: dbPath + "-shm", toPath: backupPath + "-shm")
            print("[EhDatabase] 已备份损坏数据库至 eh.sqlite.corrupted_backup")

            // 删除原数据库及附属文件
            try? FileManager.default.removeItem(atPath: dbPath)
            try? FileManager.default.removeItem(atPath: dbPath + "-wal")
            try? FileManager.default.removeItem(atPath: dbPath + "-shm")

            do {
                return try EhDatabase()
            } catch {
                // 二次失败也不 fatalError（可能磁盘满），返回内存数据库作为降级模式
                print("[EhDatabase] ⚠️ 重建仍失败: \(error)，使用内存数据库降级运行")
                do {
                    return try EhDatabase(inMemory: true)
                } catch {
                    // 内存数据库也失败的唯一可能是 migrate 代码本身有 bug
                    fatalError("[EhDatabase] 内存数据库初始化失败，这是代码 bug: \(error)")
                }
            }
        }
    }()

    /// 这个错误是不是「文件真的坏了」。
    ///
    /// 只认 SQLite 明确表示文件不可读的那几个码。迁移写错、约束冲突、
    /// 磁盘满都不算——那些不该以删库收场。
    private static func isCorruptionError(_ error: Error) -> Bool {
        guard let dbError = error as? DatabaseError else { return false }
        switch dbError.resultCode.primaryResultCode {
        case .SQLITE_CORRUPT, .SQLITE_NOTADB:
            return true
        default:
            return false
        }
    }

    /// 标记是否处于降级模式（内存数据库，重启后数据丢失）
    public let isDegraded: Bool

    private let dbQueue: DatabaseQueue

    init(inMemory: Bool = false, storageURL: URL? = nil) throws {
        self.isDegraded = inMemory

        var config = Configuration()

        // 启用 WAL 模式: 更好的写入性能 + 崩溃恢复能力
        if !inMemory {
            config.prepareDatabase { db in
                try db.execute(sql: "PRAGMA journal_mode=WAL")
            }
        }

        #if DEBUG
        config.prepareDatabase { db in
            db.trace { print("SQL: \($0)") }
        }
        #endif

        if inMemory {
            dbQueue = try DatabaseQueue(configuration: config)
        } else {
            let dbURL = storageURL ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
                .first!.appendingPathComponent("eh.sqlite")
            dbQueue = try DatabaseQueue(path: dbURL.path, configuration: config)
        }
        try EhDatabaseSchema.makeMigrator().migrate(dbQueue)
    }

    // MARK: - 下载操作

    public func insertDownload(_ info: DownloadRecord) throws {
        try dbQueue.write { db in
            try info.insert(db)
        }
    }

    public func getAllDownloads() throws -> [DownloadRecord] {
        try dbQueue.read { db in
            try DownloadRecord.order(Column("date").desc).fetchAll(db)
        }
    }

    public func getDownload(gid: Int64) throws -> DownloadRecord? {
        try dbQueue.read { db in
            try DownloadRecord.fetchOne(db, key: gid)
        }
    }

    /// EhDB.moveDownloadInfo's updateInTx: the list order is the time field.
    public func updateDownloadDates(_ dates: [Int64: Date]) throws {
        try dbQueue.write { db in
            for (gid, date) in dates {
                try db.execute(sql: "UPDATE download SET date = ? WHERE gid = ?", arguments: [date, gid])
            }
        }
    }

    public func updateDownloadState(gid: Int64, state: Int) throws {
        try updateRegisteredDownloadStates(gids: [gid], state: state)
    }

    public enum DownloadStateWriteError: Error, Sendable {
        case recordMissing
    }

    public func updateRegisteredDownloadStates(gids: [Int64], state: Int) throws {
        try dbQueue.write { db in
            for gid in gids {
                try db.execute(sql: "UPDATE download SET state = ? WHERE gid = ?", arguments: [state, gid])
                guard db.changesCount == 1 else { throw DownloadStateWriteError.recordMissing }
            }
        }
    }

    public func deleteDownload(gid: Int64) throws {
        try dbQueue.write { db in
            _ = try DownloadRecord.deleteOne(db, key: gid)
        }
    }

    public enum DownloadDeletionError: Error, Sendable {
        case recordMissing
    }

    /// Remove only registered downloads, in one transaction. If any row
    /// cannot be deleted, the entire confirmed set must remain registered.
    public func deleteRegisteredDownloads(gids: [Int64]) throws {
        try dbQueue.write { db in
            for gid in gids {
                guard try DownloadRecord.deleteOne(db, key: gid) else {
                    throw DownloadDeletionError.recordMissing
                }
            }
        }
    }

    // MARK: - 导入数据 / 导出数据 (EhDB.importDB / EhDB.exportDB)

    public enum AndroidDataError: Error, Sendable {
        case unavailable
    }

    /// EhDB.importDB's merge, in its order, in one transaction:
    /// - download labels: a label whose name is not yet listed (DownloadManager.addDownloadLabel);
    /// - downloads: a gid not yet listed, queued or downloading states reset to none, and a
    ///   label not yet listed added (DownloadManager.addDownload). The image files are not in
    ///   the file, so these are records only;
    /// - download folder names: inserted or replaced (putDownloadDirname);
    /// - history: a gid not yet listed, then the newest `historyLimit` kept (putHistoryInfo);
    /// - quick searches: a name not yet listed before the import, as a new row, its time kept
    ///   unless 0 (insertQuickSearch);
    /// - local favourites: a gid not yet listed (putLocalFavorite);
    /// - filters: a mode and text not yet listed before the import, as a new row (addFilter);
    /// - the comment blacklist: every named row, as a new row. Android checks `contains`, but
    ///   BlackList has no `equals`, so nothing it reads is ever "listed" (insertBlackList);
    /// - gallery tags: a gid not yet listed, stamped now (insertGalleryTags). Android's
    ///   identity `contains` inserts an existing gid too, where the primary key makes greenDAO
    ///   throw and the whole import report 无法读取文件; the existing row is kept instead.
    /// Bookmarks are not read back, as importDB's `// TODO`.
    /// Returns the downloads it added, for the download queue.
    public func mergeAndroidData(_ data: AndroidData, historyLimit: Int) throws -> [DownloadRecord] {
        guard !isDegraded else { throw AndroidDataError.unavailable }
        return try dbQueue.write { db in
            func labelExists(_ label: String) throws -> Bool {
                try DownloadLabelRecord.filter(Column("label") == label).fetchCount(db) != 0
            }
            for var label in data.downloadLabels {
                guard try !labelExists(label.label) else { continue }
                label.id = nil
                try label.insert(db)
            }

            var added: [DownloadRecord] = []
            for var download in data.downloads {
                guard try !DownloadRecord.exists(db, key: download.gid) else { continue }
                if download.state == 1 || download.state == 2 { download.state = 0 }
                if let label = download.label, try !labelExists(label) {
                    var record = DownloadLabelRecord(label: label, date: Date())
                    try record.insert(db)
                }
                try download.insert(db)
                added.append(download)
            }

            for dirname in data.downloadDirnames { try dirname.save(db) }

            for record in data.history {
                guard try !HistoryRecord.exists(db, key: record.gid) else { continue }
                try record.insert(db)
            }
            try Self.trimHistory(in: db, maxCount: historyLimit)

            let existingNames = Set(try QuickSearchRecord.fetchAll(db).map(\.name))
            for var search in data.quickSearches where !existingNames.contains(search.name) {
                search.id = nil
                search.sortPosition = nil
                if search.date.timeIntervalSince1970 == 0 { search.date = Date() }
                try search.insert(db)
            }

            for record in data.localFavorites {
                guard try !LocalFavoriteRecord.exists(db, key: record.gid) else { continue }
                try record.insert(db)
            }

            let existingFilters = try FilterRecord.fetchAll(db)
            for var filter in data.filters
            where !existingFilters.contains(where: { $0.mode == filter.mode && $0.text == filter.text }) {
                filter.id = nil
                filter.date = Date()
                try filter.insert(db)
            }

            for var entry in data.blackList {
                entry.id = nil
                try entry.insert(db)
            }

            for var tags in data.galleryTags {
                guard try !GalleryTagsRecord.exists(db, key: tags.gid) else { continue }
                tags.createTime = Date()
                tags.updateTime = tags.createTime
                try tags.insert(db)
            }
            return added
        }
    }

    /// What EhDB.exportDB copies, read in one snapshot: downloads, download labels, download
    /// folder names, history, quick searches, local favourites, bookmarks and filters (not the
    /// comment blacklist or gallery tags, which it leaves empty).
    ///
    /// Android names a download's folder when it first creates it and keeps the name in
    /// DOWNLOAD_DIRNAME. Here the folder name is derived (`directoryName`), so a download
    /// without a stored name exports the derived one.
    ///
    /// Quick searches are written in their listed order with strictly increasing times,
    /// since Android orders them by TIME (moveQuickSearch swaps the times).
    public func androidData(directoryName: (DownloadRecord) -> String) throws -> AndroidData {
        try dbQueue.read { db in
            var data = AndroidData()
            data.downloads = try DownloadRecord.order(Column("date").desc).fetchAll(db)
            data.downloadLabels = try DownloadLabelRecord.order(Column("date").asc).fetchAll(db)
            var dirnames = try DownloadDirnameRecord.fetchAll(db)
            let named = Set(dirnames.map(\.gid))
            for download in data.downloads where !named.contains(download.gid) {
                dirnames.append(DownloadDirnameRecord(gid: download.gid, dirname: directoryName(download)))
            }
            data.downloadDirnames = dirnames
            data.history = try HistoryRecord.order(Column("date").desc).fetchAll(db)
            var previous: Int64?
            data.quickSearches = try Self.orderedQuickSearches.fetchAll(db).map { record in
                var record = record
                if let previous, AndroidData.milliseconds(record.date) <= previous {
                    record.date = Date(timeIntervalSince1970: Double(previous + 1) / 1000)
                }
                previous = AndroidData.milliseconds(record.date)
                if record.browseSnapshotVersion == nil {
                    // A legacy record's mode and page bounds are dormant: export a plain
                    // keyword search with ListUrlBuilder's unset bounds.
                    record.mode = 0
                    record.pageFrom = -1
                    record.pageTo = -1
                }
                return record
            }
            data.localFavorites = try LocalFavoriteRecord.order(Column("date").desc).fetchAll(db)
            data.bookmarks = try BookmarkRecord.order(Column("date").desc).fetchAll(db)
            data.filters = try FilterRecord.order(Column("id").asc).fetchAll(db)
            return data
        }
    }

    // MARK: - 历史记录操作

    public func insertHistory(_ record: HistoryRecord, retainingNewestAtMost maxCount: Int? = nil) throws {
        try dbQueue.write { db in
            try Self.saveHistory(record, in: db, maxCount: maxCount)
        }
    }

    /// Resolve local metadata, save the opened gallery and enforce the history
    /// limit in the same transaction. Imports and deletes cannot interleave
    /// between the metadata lookup and the write.
    public func recordOpenedGallery(
        gid: Int64, pages: Int, detail: HistoryRecord?, browseHint: HistoryRecord?,
        maxCount: Int, openedAt: Date = Date()
    ) throws -> HistoryRecord? {
        guard pages > 0 else { return nil }
        return try dbQueue.write { db in
            let source: HistoryRecord?
            if let detail, detail.gid == gid {
                source = detail
            } else if let history = try HistoryRecord.fetchOne(db, key: gid) {
                source = history
            } else if let download = try DownloadRecord.fetchOne(db, key: gid) {
                var record = HistoryRecord(
                    gid: gid, token: download.token, title: download.title,
                    titleJpn: download.titleJpn, thumb: download.thumb, category: download.category,
                    posted: download.posted, uploader: download.uploader, rating: download.rating,
                    simpleLanguage: download.simpleLanguage)
                record.simpleTags = download.simpleTags
                source = record
            } else if let favorite = try LocalFavoriteRecord.fetchOne(db, key: gid) {
                var record = HistoryRecord(
                    gid: gid, token: favorite.token, title: favorite.title,
                    titleJpn: favorite.titleJpn, thumb: favorite.thumb, category: favorite.category,
                    posted: favorite.posted, uploader: favorite.uploader, rating: favorite.rating,
                    simpleLanguage: favorite.simpleLanguage)
                record.simpleTags = favorite.simpleTags
                source = record
            } else {
                source = browseHint.flatMap { $0.gid == gid ? $0 : nil }
            }
            guard var record = source else { return nil }
            record.date = openedAt
            record.pages = pages
            try Self.saveHistory(record, in: db, maxCount: maxCount)
            return try HistoryRecord.exists(db, key: gid) ? record : nil
        }
    }

    private static func saveHistory(_ record: HistoryRecord, in db: Database, maxCount: Int?) throws {
        try record.save(db)
        if let maxCount { try trimHistory(in: db, maxCount: maxCount) }
    }

    private static func historyRequest(limit: Int) -> QueryInterfaceRequest<HistoryRecord> {
        HistoryRecord.order(Column("date").desc).limit(limit)
    }

    public func getAllHistory(limit: Int = 100) throws -> [HistoryRecord] {
        try dbQueue.read { db in
            try Self.historyRequest(limit: limit).fetchAll(db)
        }
    }

    /// Emits complete committed snapshots, including the initial value. Views
    /// can cancel when covered and resume without replaying intermediate writes.
    public func observeHistory(limit: Int) -> LibraryObservation<[HistoryRecord]> {
        LibraryObservation(source: ValueObservation.tracking { db in
            try Self.historyRequest(limit: limit).fetchAll(db)
        }.values(in: dbQueue, bufferingPolicy: .bufferingNewest(1)))
    }

    /// 按 gid 取单条历史。续读同一本时用它保住原有的标题/封面/评分——
    /// 阅读器没有详情缓存时（从下载或收藏直接打开）只知道 gid 和 token。
    public func getHistory(gid: Int64) throws -> HistoryRecord? {
        try dbQueue.read { db in
            try HistoryRecord.fetchOne(db, key: gid)
        }
    }

    public func deleteHistory(gid: Int64) throws {
        try deleteHistory(gids: [gid])
    }

    public func deleteHistory(gids: Set<Int64>) throws {
        guard !gids.isEmpty else { return }
        try dbQueue.write { db in
            for gid in gids {
                _ = try HistoryRecord.deleteOne(db, key: gid)
            }
        }
    }

    public func clearHistory() throws {
        try dbQueue.write { db in
            _ = try HistoryRecord.deleteAll(db)
        }
    }

    /// 限制历史记录数量 (对齐 Android Settings.getHistoryInfoSize() / EhDB.trimHistory)
    public func trimHistory(maxCount: Int) throws {
        try dbQueue.write { db in try Self.trimHistory(in: db, maxCount: maxCount) }
    }

    private static func trimHistory(in db: Database, maxCount: Int) throws {
        let excess = try HistoryRecord.fetchCount(db) - max(0, maxCount)
        guard excess > 0 else { return }
        let oldest = try HistoryRecord.order(Column("date").asc).limit(excess).fetchAll(db)
        for record in oldest {
            _ = try HistoryRecord.deleteOne(db, key: record.gid)
        }
    }

    // MARK: - 本地收藏操作

    public func insertLocalFavorite(_ record: LocalFavoriteRecord) throws {
        try dbQueue.write { db in
            try record.save(db)
        }
    }

    private static func localFavoritesRequest(query: String) -> QueryInterfaceRequest<LocalFavoriteRecord> {
        let records = LocalFavoriteRecord.order(Column("date").desc)
        guard !query.isEmpty else { return records }
        return records.filter(Column("title").like("%\(query)%") || Column("titleJpn").like("%\(query)%"))
    }

    public func getAllLocalFavorites() throws -> [LocalFavoriteRecord] {
        try dbQueue.read { try Self.localFavoritesRequest(query: "").fetchAll($0) }
    }

    public func observeLocalFavorites(query: String = "") -> LibraryObservation<[LocalFavoriteRecord]> {
        LibraryObservation(source: ValueObservation.tracking { db in
            try Self.localFavoritesRequest(query: query).fetchAll(db)
        }.values(in: dbQueue, bufferingPolicy: .bufferingNewest(1)))
    }

    public func observeLocalFavoriteIDs() -> LibraryObservation<Set<Int64>> {
        LibraryObservation(source: ValueObservation.tracking { db in
            Set(try Int64.fetchAll(db, sql: "SELECT gid FROM localFavorite"))
        }.values(in: dbQueue, bufferingPolicy: .bufferingNewest(1)))
    }

    public func deleteLocalFavorite(gid: Int64) throws {
        try dbQueue.write { db in
            _ = try LocalFavoriteRecord.deleteOne(db, key: gid)
        }
    }

    // MARK: - 快速搜索操作

    private static var orderedQuickSearches: QueryInterfaceRequest<QuickSearchRecord> {
        // Explicitly placed searches first. Legacy and newly saved searches
        // retain insertion order without rewriting their creation timestamps.
        QuickSearchRecord.order(Column("sortPosition") == nil, Column("sortPosition").asc,
                                Column("date").asc, Column("id").asc)
    }

    public func getAllQuickSearches() throws -> [QuickSearchRecord] {
        try dbQueue.read { db in
            try Self.orderedQuickSearches.fetchAll(db)
        }
    }

    public enum QuickSearchOrderError: Error, Sendable {
        case staleOrder
    }

    public enum QuickSearchMutation: Sendable {
        case insert(QuickSearchRecord)
        case delete([Int64])
        case reorder(expected: [Int64], desired: [Int64])
    }

    public enum QuickSearchStorageError: Error, Sendable {
        case unavailable
    }

    /// Publish only what this write committed, using the established ordering.
    /// Returning the snapshot inside the transaction prevents a successful
    /// write followed by a failed read from leaving a mounted list out of date.
    public func mutateQuickSearches(_ mutation: QuickSearchMutation) throws -> [QuickSearchRecord] {
        guard !isDegraded else { throw QuickSearchStorageError.unavailable }
        return try dbQueue.write { db in
            switch mutation {
            case let .insert(record):
                try record.insert(db)
            case let .delete(ids):
                for id in Set(ids) { _ = try QuickSearchRecord.deleteOne(db, key: id) }
            case let .reorder(expectedIDs, desiredIDs):
                let storedIDs = try Self.orderedQuickSearches.fetchAll(db).compactMap(\.id)
                guard expectedIDs == storedIDs, desiredIDs.count == storedIDs.count,
                      Set(desiredIDs) == Set(storedIDs) else { throw QuickSearchOrderError.staleOrder }
                if storedIDs != desiredIDs {
                    for (position, id) in desiredIDs.enumerated() {
                        try db.execute(sql: "UPDATE quickSearch SET sortPosition = ? WHERE id = ?",
                                       arguments: [position, id])
                    }
                }
            }
            return try Self.orderedQuickSearches.fetchAll(db)
        }
    }

    public func reorderQuickSearches(from expectedIDs: [Int64], to desiredIDs: [Int64]) throws {
        _ = try mutateQuickSearches(.reorder(expected: expectedIDs, desired: desiredIDs))
    }

    public func insertQuickSearch(_ record: QuickSearchRecord) throws {
        _ = try mutateQuickSearches(.insert(record))
    }

    public func deleteQuickSearch(id: Int64) throws {
        try deleteQuickSearches(ids: [id])
    }

    public func deleteQuickSearches(ids: [Int64]) throws {
        _ = try mutateQuickSearches(.delete(ids))
    }

    // MARK: - 下载标签操作

    public func getAllDownloadLabels() throws -> [DownloadLabelRecord] {
        try dbQueue.read { db in
            try DownloadLabelRecord.order(Column("date").asc).fetchAll(db)
        }
    }

    public func downloadLabelName(id: Int64) throws -> String? {
        try dbQueue.read { db in
            try DownloadLabelRecord.fetchOne(db, key: id)?.label
        }
    }

    public func containsDownloadLabel(_ name: String) throws -> Bool {
        try dbQueue.read { db in
            try DownloadLabelRecord.filter(Column("label") == name).fetchCount(db) != 0
        }
    }

    public func insertDownloadLabel(_ label: String) throws {
        try dbQueue.write { db in
            guard try DownloadLabelRecord.filter(Column("label") == label).fetchCount(db) == 0 else {
                throw DownloadLabelMutationError.duplicateName
            }
            var record = DownloadLabelRecord(label: label, date: Date())
            try record.insert(db)
        }
    }

    // MARK: - 过滤器操作

    public enum GalleryFilterMutation: Sendable {
        case add(mode: Int, text: String)
        case toggleTag(String)
        case setEnabled(id: Int64, Bool)
        case delete(ids: [Int64])
    }

    public enum GalleryFilterMutationError: Error, Sendable {
        case unavailable, emptyText, missingRule
    }

    /// Mutate rules and read the snapshot on the same durable transaction.
    public func mutateGalleryFilters(_ mutation: GalleryFilterMutation) throws -> [FilterRecord] {
        guard !isDegraded else { throw GalleryFilterMutationError.unavailable }
        return try dbQueue.write { db in
            switch mutation {
            case .add(let mode, let text):
                try Self.applyFilterAddition(mode: mode, text: text, toggle: false, in: db)
            case .toggleTag(let text):
                try Self.applyFilterAddition(mode: 2, text: text, toggle: true, in: db)
            case .setEnabled(let id, let enabled):
                guard var rule = try FilterRecord.fetchOne(db, key: id) else {
                    throw GalleryFilterMutationError.missingRule
                }
                rule.enable = enabled
                try rule.update(db)
            case .delete(let ids):
                for id in ids { _ = try FilterRecord.deleteOne(db, key: id) }
            }
            return try FilterRecord.order(Column("id").asc).fetchAll(db)
        }
    }

    private static func applyFilterAddition(mode: Int, text: String, toggle: Bool, in db: Database) throws {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { throw GalleryFilterMutationError.emptyText }
        let normalized = text.lowercased()
        let matching = try FilterRecord.filter(Column("mode") == mode).order(Column("id").asc).fetchAll(db)
            .filter { $0.text?.trimmingCharacters(in: .whitespaces).lowercased() == normalized }
        if toggle, matching.contains(where: \.enable) {
            for id in matching.compactMap(\.id) { _ = try FilterRecord.deleteOne(db, key: id) }
        } else if !matching.contains(where: \.enable) {
            if var rule = matching.first {
                rule.enable = true
                try rule.update(db)
            } else {
                try FilterRecord(mode: mode, text: text).insert(db)
            }
        }
    }

    public func getAllFilters() throws -> [FilterRecord] {
        try dbQueue.read { db in
            try FilterRecord.order(Column("id").asc).fetchAll(db)
        }
    }

    public func insertFilter(_ record: FilterRecord) throws {
        try dbQueue.write { db in
            try record.insert(db)
        }
    }

    /// 原地更新一条过滤规则。
    /// 此前切换启用状态是「删掉再插入」，id 会变、顺序会跳，
    /// 列表看起来像是自己重排了。
    public func updateFilter(_ record: FilterRecord) throws {
        try dbQueue.write { db in
            try record.update(db)
        }
    }

    public func deleteFilter(id: Int64) throws {
        try dbQueue.write { db in
            _ = try FilterRecord.deleteOne(db, key: id)
        }
    }

    public func triggerFilter(id: Int64) throws {
        try dbQueue.write { db in
            if var record = try FilterRecord.fetchOne(db, key: id) {
                record.enable.toggle()
                try record.update(db)
            }
        }
    }

    // MARK: - 下载标签操作 (补全)

    public func updateDownloadLabel(_ record: DownloadLabelRecord) throws {
        try dbQueue.write { db in
            try record.update(db)
        }
    }

    public enum DownloadLabelMutationError: Error, Sendable {
        case missingOrChanged
        case duplicateName
    }

    /// A label and its download references change together or not at all.
    public func renameDownloadLabel(id: Int64, from oldName: String, to newName: String) throws {
        try dbQueue.write { db in
            guard var record = try DownloadLabelRecord.fetchOne(db, key: id),
                  record.label == oldName else { throw DownloadLabelMutationError.missingOrChanged }
            guard newName != oldName else { return }
            if try DownloadLabelRecord.filter(Column("label") == newName).fetchOne(db) != nil {
                throw DownloadLabelMutationError.duplicateName
            }
            record.label = newName
            try record.update(db)
            try db.execute(sql: "UPDATE download SET label = ? WHERE label = ?", arguments: [newName, oldName])
        }
    }

    /// 按给定顺序重排下载标签。
    ///
    /// 表里没有 position 列，getAllDownloadLabels 是按 date 升序取的，
    /// 所以这里把 date 依次改写成递增的时间戳来表达顺序——比加一列再迁移
    /// 一次数据库便宜，排序语义也不变。
    public func reorderDownloadLabels(_ records: [DownloadLabelRecord]) throws {
        try dbQueue.write { db in
            let base = Date(timeIntervalSince1970: 0)
            for (index, record) in records.enumerated() {
                guard let id = record.id else { continue }
                try db.execute(sql: "UPDATE downloadLabel SET date = ? WHERE id = ?",
                               arguments: [base.addingTimeInterval(TimeInterval(index)), id])
            }
        }
    }

    public enum DownloadGroupAssignment: Sendable {
        case ungrouped
        case registered(Int64)
        // Migration and offline fixtures can contain historical label names
        // without a catalog row; interactive moves use registered identities.
        case legacy(String?)
    }

    public enum DownloadGroupAssignmentError: Error, Sendable {
        case missingDestination
        case missingDownload
    }

    /// Write only group membership. Either every selected row changes, or none do.
    public func assignDownloads(gids: [Int64], to destination: DownloadGroupAssignment) throws -> String? {
        try dbQueue.write { db in
            let label: String?
            switch destination {
            case .ungrouped: label = nil
            case .registered(let id):
                guard let record = try DownloadLabelRecord.fetchOne(db, key: id) else {
                    throw DownloadGroupAssignmentError.missingDestination
                }
                label = record.label
            case .legacy(let name): label = name
            }
            for gid in gids {
                try db.execute(sql: "UPDATE download SET label = ? WHERE gid = ?", arguments: [label, gid])
                guard db.changesCount == 1 else { throw DownloadGroupAssignmentError.missingDownload }
            }
            return label
        }
    }

    /// Removing a label only removes the group, never its downloads.
    public func deleteDownloadLabel(id: Int64, expectedName: String) throws {
        try dbQueue.write { db in
            guard let record = try DownloadLabelRecord.fetchOne(db, key: id),
                  record.label == expectedName else { throw DownloadLabelMutationError.missingOrChanged }
            try db.execute(sql: "UPDATE download SET label = NULL WHERE label = ?", arguments: [expectedName])
            _ = try DownloadLabelRecord.deleteOne(db, key: id)
        }
    }

    // MARK: - 快速搜索操作 (补全)

    public func updateQuickSearch(_ record: QuickSearchRecord) throws {
        try dbQueue.write { db in
            try record.update(db)
        }
    }

    public func insertQuickSearchList(_ records: [QuickSearchRecord]) throws {
        try dbQueue.write { db in
            for var record in records {
                try record.insert(db)
            }
        }
    }

    // MARK: - 下载操作 (补全)

    public func deleteAllDownloads() throws {
        try dbQueue.write { db in
            _ = try DownloadRecord.deleteAll(db)
        }
    }

    public func updateDownload(_ record: DownloadRecord) throws {
        try dbQueue.write { db in
            try record.update(db)
        }
    }

    // MARK: - 本地收藏操作 (补全)

    public func containsLocalFavorite(gid: Int64) throws -> Bool {
        try dbQueue.read { db in
            try LocalFavoriteRecord.fetchOne(db, key: gid) != nil
        }
    }

    public func searchLocalFavorites(query: String) throws -> [LocalFavoriteRecord] {
        try dbQueue.read { try Self.localFavoritesRequest(query: query).fetchAll($0) }
    }

    public func getLocalFavorite(gid: Int64) throws -> LocalFavoriteRecord? {
        try dbQueue.read { db in
            try LocalFavoriteRecord.fetchOne(db, key: gid)
        }
    }

    // MARK: - 历史记录操作 (补全)

    public func countHistory() throws -> Int {
        try dbQueue.read { db in
            try HistoryRecord.fetchCount(db)
        }
    }

    public func searchHistory(query: String) throws -> [HistoryRecord] {
        try dbQueue.read { db in
            try HistoryRecord
                .filter(Column("title").like("%\(query)%") || Column("titleJpn").like("%\(query)%"))
                .order(Column("date").desc)
                .fetchAll(db)
        }
    }

    // MARK: - 黑名单操作

    public func getAllBlackList() throws -> [BlackListRecord] {
        try dbQueue.read { db in
            try BlackListRecord.fetchAll(db)
        }
    }

    public func inBlackList(name: String) throws -> Bool {
        try dbQueue.read { db in
            try BlackListRecord.filter(Column("badgayname") == name).fetchCount(db) > 0
        }
    }

    public func insertBlackList(_ record: BlackListRecord) throws {
        try dbQueue.write { db in
            try record.insert(db)
        }
    }

    public func deleteBlackList(id: Int64) throws {
        try dbQueue.write { db in
            _ = try BlackListRecord.deleteOne(db, key: id)
        }
    }

    // MARK: - 阅读书签操作

    public func getAllBookmarks() throws -> [BookmarkRecord] {
        try dbQueue.read { db in
            try BookmarkRecord.order(Column("date").desc).fetchAll(db)
        }
    }

    public func getBookmark(gid: Int64) throws -> BookmarkRecord? {
        try dbQueue.read { db in
            try BookmarkRecord.fetchOne(db, key: gid)
        }
    }

    public func insertBookmark(_ record: BookmarkRecord) throws {
        try dbQueue.write { db in
            try record.save(db)
        }
    }

    public func deleteBookmark(gid: Int64) throws {
        try dbQueue.write { db in
            _ = try BookmarkRecord.deleteOne(db, key: gid)
        }
    }

    // MARK: - 下载目录名映射操作

    public func getDownloadDirname(gid: Int64) throws -> String? {
        try dbQueue.read { db in
            try DownloadDirnameRecord.fetchOne(db, key: gid)?.dirname
        }
    }

    public func putDownloadDirname(gid: Int64, dirname: String) throws {
        try dbQueue.write { db in
            let record = DownloadDirnameRecord(gid: gid, dirname: dirname)
            try record.save(db)
        }
    }

    public func removeDownloadDirname(gid: Int64) throws {
        try dbQueue.write { db in
            _ = try DownloadDirnameRecord.deleteOne(db, key: gid)
        }
    }

    public func clearDownloadDirnames() throws {
        try dbQueue.write { db in
            _ = try DownloadDirnameRecord.deleteAll(db)
        }
    }

    // MARK: - 画廊标签缓存操作

    public func getGalleryTags(gid: Int64) throws -> GalleryTagsRecord? {
        try dbQueue.read { db in
            try GalleryTagsRecord.fetchOne(db, key: gid)
        }
    }

    /// 把详情页解析出的标签组存进 galleryTags 表
    ///
    /// 这张表和 Android 的 GalleryTagsDao 对应，是"下载列表按标签搜索"的数据来源。
    /// 以前建了表却没人写，所以搜索只能匹配标题。
    public func saveGalleryTags(gid: Int64, groups: [GalleryTagGroup]) throws {
        var record = GalleryTagsRecord(gid: gid)
        record.createTime = Date()
        record.updateTime = Date()

        for group in groups {
            // 每个命名空间的标签用逗号拼一行，和 Android 的存法一致
            let joined = group.tags.joined(separator: ",")
            switch group.groupName.lowercased() {
            case "artist":     record.artist = joined
            case "cosplayer":  record.cosplayer = joined
            case "character":  record.character = joined
            case "female":     record.female = joined
            case "group":      record.group = joined
            case "language":   record.language = joined
            case "male":       record.male = joined
            case "misc":       record.misc = joined
            case "mixed":      record.mixed = joined
            case "other":      record.other = joined
            case "parody":     record.parody = joined
            case "reclass":    record.reclass = joined
            default:           break
            }
        }
        record.rows = groups.map { "\($0.groupName):\($0.tags.joined(separator: ","))" }
            .joined(separator: ";")

        try insertGalleryTags(record)
    }

    /// 某本画廊的全部标签 (扁平化，含 `命名空间:标签` 和裸标签两种形式)
    /// 供下载列表按标签搜索使用
    public func searchableTags(gid: Int64) -> [String] {
        guard let record = try? getGalleryTags(gid: gid) else { return [] }
        var result: [String] = []
        let namespaced: [(String, String?)] = [
            ("artist", record.artist), ("cosplayer", record.cosplayer),
            ("character", record.character), ("female", record.female),
            ("group", record.group), ("language", record.language),
            ("male", record.male), ("misc", record.misc),
            ("mixed", record.mixed), ("other", record.other),
            ("parody", record.parody), ("reclass", record.reclass),
        ]
        for (namespace, value) in namespaced {
            guard let value, !value.isEmpty else { continue }
            for tag in value.split(separator: ",") {
                let t = tag.trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty else { continue }
                result.append(t)
                result.append("\(namespace):\(t)")
            }
        }
        return result
    }

    public func insertGalleryTags(_ record: GalleryTagsRecord) throws {
        try dbQueue.write { db in
            try record.save(db)
        }
    }

    public func deleteGalleryTags(gid: Int64) throws {
        try dbQueue.write { db in
            _ = try GalleryTagsRecord.deleteOne(db, key: gid)
        }
    }

    // MARK: - 数据库维护 (V-05 修复: 定期 VACUUM)

    /// 执行数据库维护 (integrity_check + VACUUM + WAL checkpoint)
    /// 调用时机: 每 7 天一次, 由 App 启动时检查
    public func performMaintenanceIfNeeded() {
        guard !isDegraded else { return } // 内存数据库无需维护

        let key = "eh_lastDatabaseMaintenance"
        let lastDate = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        let interval: TimeInterval = 7 * 24 * 3600 // 7 天
        guard Date().timeIntervalSince(lastDate) > interval else { return }

        do {
            // 先执行完整性检查，防止在损坏的数据库上 VACUUM 扩大损坏
            let integrityOk: Bool = try dbQueue.read { db in
                // quick_check 比 integrity_check 快，足以检测大多数损坏
                let result = try String.fetchOne(db, sql: "PRAGMA quick_check")
                return result == "ok"
            }

            guard integrityOk else {
                print("[EhDatabase] ⚠️ quick_check 失败，数据库可能损坏，跳过 VACUUM")
                return
            }

            // VACUUM 必须在事务外执行
            try dbQueue.writeWithoutTransaction { db in
                // 先 checkpoint WAL 文件, 减少 VACUUM 耗时
                try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
                // VACUUM: 重建数据库文件, 回收碎片空间
                try db.execute(sql: "VACUUM")
            }
            UserDefaults.standard.set(Date(), forKey: key)
            print("[EhDatabase] ✅ Maintenance completed: VACUUM + WAL checkpoint")
        } catch {
            print("[EhDatabase] ⚠️ Maintenance failed: \(error)")
        }
    }
}

// MARK: - GRDB 记录类型

public struct DownloadRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "download"

    public var gid: Int64
    public var token: String
    public var title: String
    /// The regular title, when separately known. The legacy title remains
    /// the canonical identifier used to locate already-downloaded files.
    public var originalTitle: String?
    public var titleJpn: String?
    public var thumb: String?
    public var category: Int
    public var posted: String?
    public var uploader: String?
    public var rating: Float
    public var simpleLanguage: String?
    public var pages: Int
    /// 列表接口返回的简易标签，供列表行显示 chip
    public var simpleTags: [String]?
    public var state: Int
    public var legacy: Int
    public var date: Date
    public var label: String?
    public var quality: String?

    public init(gid: Int64, token: String, title: String, titleJpn: String? = nil,
                thumb: String? = nil, category: Int = 0, posted: String? = nil,
                uploader: String? = nil, rating: Float = 0, simpleLanguage: String? = nil,
                pages: Int = 0, state: Int = 0, label: String? = nil, date: Date = .init()) {
        self.gid = gid; self.token = token; self.title = title
        self.titleJpn = titleJpn; self.thumb = thumb
        self.category = category; self.posted = posted
        self.uploader = uploader; self.rating = rating
        self.simpleLanguage = simpleLanguage; self.pages = pages
        self.state = state; self.legacy = 0; self.date = date
        self.label = label
    }
}

public struct HistoryRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "history"

    public var gid: Int64
    public var token: String
    public var title: String
    public var titleJpn: String?
    public var thumb: String?
    public var category: Int
    public var posted: String?
    public var uploader: String?
    public var rating: Float
    public var simpleLanguage: String?
    public var pages: Int
    /// 列表接口返回的简易标签，供列表行显示 chip
    public var simpleTags: [String]?
    public var mode: Int
    public var date: Date

    public init(gid: Int64, token: String, title: String, titleJpn: String? = nil,
                thumb: String? = nil, category: Int = 0, posted: String? = nil,
                uploader: String? = nil, rating: Float = 0, simpleLanguage: String? = nil,
                pages: Int = 0, mode: Int = 0, date: Date = .init()) {
        self.gid = gid; self.token = token; self.title = title
        self.titleJpn = titleJpn; self.thumb = thumb
        self.category = category; self.posted = posted
        self.uploader = uploader; self.rating = rating
        self.simpleLanguage = simpleLanguage; self.pages = pages
        self.mode = mode; self.date = date
    }
}

public struct LocalFavoriteRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "localFavorite"

    public var gid: Int64
    public var token: String
    public var title: String
    public var titleJpn: String?
    public var thumb: String?
    public var category: Int
    public var posted: String?
    public var uploader: String?
    public var rating: Float
    public var simpleLanguage: String?
    public var pages: Int
    /// 列表接口返回的简易标签，供列表行显示 chip
    public var simpleTags: [String]?
    public var date: Date

    public init(gid: Int64, token: String, title: String, category: Int = 0,
                pages: Int = 0, date: Date = .init()) {
        self.gid = gid; self.token = token; self.title = title
        self.category = category; self.pages = pages; self.date = date; self.rating = 0
    }
}

public struct QuickSearchRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Identifiable, Equatable {
    public static let databaseTableName = "quickSearch"

    public var id: Int64?
    public var name: String?
    public var mode: Int
    public var category: Int
    public var keyword: String?
    public var advanceSearch: Int
    public var minRating: Int
    public var pageFrom: Int
    public var pageTo: Int
    /// nil identifies legacy records, whose dormant mode and bounds stay ignored.
    public var browseSnapshotVersion: Int?
    public var date: Date
    public var sortPosition: Int?

    /// The `browseSnapshotVersion` of a Browse list snapshot (mode, category, advanced
    /// options and page bounds replayed as saved).
    public static let browseSnapshotStorageVersion = 1

    public init(name: String? = nil, mode: Int = 0, category: Int = 0, keyword: String? = nil,
                date: Date = .init()) {
        self.name = name; self.mode = mode; self.category = category; self.keyword = keyword
        self.advanceSearch = 0; self.minRating = 0; self.pageFrom = 0; self.pageTo = 0; self.date = date
        self.browseSnapshotVersion = nil
    }
}

public struct DownloadLabelRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "downloadLabel"

    public var id: Int64?
    public var label: String
    public var date: Date

    public init(label: String, date: Date = .init()) {
        self.label = label; self.date = date
    }
}

public struct FilterRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "filter"

    public var id: Int64?
    public var mode: Int
    public var text: String?
    public var enable: Bool
    public var date: Date

    public init(mode: Int, text: String? = nil, enable: Bool = true, date: Date = .init()) {
        self.mode = mode; self.text = text; self.enable = enable; self.date = date
    }
}

// MARK: - 黑名单记录

public struct BlackListRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "blackList"

    public var id: Int64?
    public var badgayname: String
    public var reason: String?
    public var angrywith: String?
    public var addTime: String?
    public var mode: Int?

    public init(badgayname: String, reason: String? = nil, angrywith: String? = nil,
                addTime: String? = nil, mode: Int? = nil) {
        self.badgayname = badgayname; self.reason = reason
        self.angrywith = angrywith; self.addTime = addTime; self.mode = mode
    }
}

// MARK: - 阅读书签记录

public struct BookmarkRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "bookmark"

    public var gid: Int64
    public var token: String
    public var title: String
    public var titleJpn: String?
    public var thumb: String?
    public var category: Int
    public var posted: String?
    public var uploader: String?
    public var rating: Float
    public var simpleLanguage: String?
    public var pages: Int
    public var page: Int
    public var date: Date

    public init(gid: Int64, token: String, title: String, page: Int = 0,
                category: Int = 0, pages: Int = 0, date: Date = .init()) {
        self.gid = gid; self.token = token; self.title = title
        self.category = category; self.pages = pages; self.page = page
        self.date = date; self.rating = 0
    }
}

// MARK: - 下载目录名记录

public struct DownloadDirnameRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "downloadDirname"

    public var gid: Int64
    public var dirname: String

    public init(gid: Int64, dirname: String) {
        self.gid = gid; self.dirname = dirname
    }
}

// MARK: - 画廊标签缓存记录

public struct GalleryTagsRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "galleryTags"

    public var gid: Int64
    public var rows: String?
    public var artist: String?
    public var cosplayer: String?
    public var character: String?
    public var female: String?
    public var group: String?
    public var language: String?
    public var male: String?
    public var misc: String?
    public var mixed: String?
    public var other: String?
    public var parody: String?
    public var reclass: String?
    public var createTime: Date?
    public var updateTime: Date?

    public init(gid: Int64) {
        self.gid = gid
    }
}
