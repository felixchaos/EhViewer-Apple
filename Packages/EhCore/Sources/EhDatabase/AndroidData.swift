import Foundation
import GRDB

/// The file of Android's 导出数据 / 导入数据 (EhDB.exportDB / EhDB.importDB): a standalone
/// SQLite database in the greenDAO schema of `com.hippo.ehviewer.dao` (DaoMaster.createAllTables),
/// with `user_version` = DaoMaster.SCHEMA_VERSION. Table and column names, types and the
/// version are Android's, so a file written here is one Android's 导入数据 accepts, and an
/// Android export reads here.
///
/// The rows are held as the Apple library's records; `EhDatabase.mergeAndroidData` applies
/// importDB's merge rules and `EhDatabase.androidData` collects what exportDB copies.
public struct AndroidData: Sendable {
    /// DaoMaster.SCHEMA_VERSION.
    public static let schemaVersion = 8

    public var downloadLabels: [DownloadLabelRecord]
    public var downloads: [DownloadRecord]
    public var downloadDirnames: [DownloadDirnameRecord]
    public var history: [HistoryRecord]
    public var quickSearches: [QuickSearchRecord]
    public var localFavorites: [LocalFavoriteRecord]
    /// exportDB copies BOOKMARKS; importDB does not read them back (`// TODO`).
    public var bookmarks: [BookmarkRecord]
    public var filters: [FilterRecord]
    /// importDB reads Black_List and Gallery_Tags; exportDB copies neither, so its files
    /// carry these two tables empty.
    public var blackList: [BlackListRecord]
    public var galleryTags: [GalleryTagsRecord]

    public init(downloadLabels: [DownloadLabelRecord] = [], downloads: [DownloadRecord] = [],
                downloadDirnames: [DownloadDirnameRecord] = [], history: [HistoryRecord] = [],
                quickSearches: [QuickSearchRecord] = [], localFavorites: [LocalFavoriteRecord] = [],
                bookmarks: [BookmarkRecord] = [], filters: [FilterRecord] = [],
                blackList: [BlackListRecord] = [], galleryTags: [GalleryTagsRecord] = []) {
        self.downloadLabels = downloadLabels
        self.downloads = downloads
        self.downloadDirnames = downloadDirnames
        self.history = history
        self.quickSearches = quickSearches
        self.localFavorites = localFavorites
        self.bookmarks = bookmarks
        self.filters = filters
        self.blackList = blackList
        self.galleryTags = galleryTags
    }

    /// importDB's only failure: R.string.cant_read_the_file.
    public enum ReadError: Error, Sendable {
        case cantReadTheFile
    }

    // MARK: - Schema

    /// The `createTable` statements of each generated `*Dao`, in DaoMaster.createAllTables' order.
    public static let createStatements = [
        """
        CREATE TABLE "Gallery_Tags" ("GID" INTEGER PRIMARY KEY NOT NULL ,"ROWS" TEXT,"ARTIST" TEXT,\
        "COSPLAYER" TEXT,"CHARACTER" TEXT,"FEMALE" TEXT,"GROUP" TEXT,"LANGUAGE" TEXT,"MALE" TEXT,\
        "MISC" TEXT,"MIXED" TEXT,"OTHER" TEXT,"PARODY" TEXT,"RECLASS" TEXT,"CREATE_TIME" INTEGER,\
        "UPDATE_TIME" INTEGER,"LOCATION" TEXT);
        """,
        """
        CREATE TABLE "DOWNLOADS" ("GID" INTEGER PRIMARY KEY NOT NULL ,"TOKEN" TEXT,"TITLE" TEXT,\
        "TITLE_JPN" TEXT,"THUMB" TEXT,"CATEGORY" INTEGER NOT NULL ,"POSTED" TEXT,"UPLOADER" TEXT,\
        "RATING" REAL NOT NULL ,"SIMPLE_LANGUAGE" TEXT,"STATE" INTEGER NOT NULL ,\
        "LEGACY" INTEGER NOT NULL ,"TIME" INTEGER NOT NULL ,"LABEL" TEXT,"ARCHIVE_URI" TEXT);
        """,
        """
        CREATE TABLE "DOWNLOAD_LABELS" ("_id" INTEGER PRIMARY KEY ,"LABEL" TEXT,"TIME" INTEGER NOT NULL );
        """,
        """
        CREATE TABLE "DOWNLOAD_DIRNAME" ("GID" INTEGER PRIMARY KEY NOT NULL ,"DIRNAME" TEXT);
        """,
        """
        CREATE TABLE "HISTORY" ("GID" INTEGER PRIMARY KEY NOT NULL ,"TOKEN" TEXT,"TITLE" TEXT,\
        "TITLE_JPN" TEXT,"THUMB" TEXT,"CATEGORY" INTEGER NOT NULL ,"POSTED" TEXT,"UPLOADER" TEXT,\
        "RATING" REAL NOT NULL ,"SIMPLE_LANGUAGE" TEXT,"MODE" INTEGER NOT NULL ,"TIME" INTEGER NOT NULL );
        """,
        """
        CREATE TABLE "QUICK_SEARCH" ("_id" INTEGER PRIMARY KEY ,"NAME" TEXT,"MODE" INTEGER NOT NULL ,\
        "CATEGORY" INTEGER NOT NULL ,"KEYWORD" TEXT,"ADVANCE_SEARCH" INTEGER NOT NULL ,\
        "MIN_RATING" INTEGER NOT NULL ,"PAGE_FROM" INTEGER NOT NULL ,"PAGE_TO" INTEGER NOT NULL ,\
        "TIME" INTEGER NOT NULL );
        """,
        """
        CREATE TABLE "Black_List" ("_id" INTEGER PRIMARY KEY AUTOINCREMENT ,"BADGAYNAME" TEXT,\
        "REASON" TEXT,"ANGRYWITH" TEXT,"ADD_TIME" TEXT,"MODE" INTEGER);
        """,
        """
        CREATE INDEX IDX_Black_List_BADGAYNAME ON Black_List ("BADGAYNAME");
        """,
        """
        CREATE TABLE "LOCAL_FAVORITES" ("GID" INTEGER PRIMARY KEY NOT NULL ,"TOKEN" TEXT,"TITLE" TEXT,\
        "TITLE_JPN" TEXT,"THUMB" TEXT,"CATEGORY" INTEGER NOT NULL ,"POSTED" TEXT,"UPLOADER" TEXT,\
        "RATING" REAL NOT NULL ,"SIMPLE_LANGUAGE" TEXT,"TIME" INTEGER NOT NULL );
        """,
        """
        CREATE TABLE "BOOKMARKS" ("GID" INTEGER PRIMARY KEY NOT NULL ,"TOKEN" TEXT,"TITLE" TEXT,\
        "TITLE_JPN" TEXT,"THUMB" TEXT,"CATEGORY" INTEGER NOT NULL ,"POSTED" TEXT,"UPLOADER" TEXT,\
        "RATING" REAL NOT NULL ,"SIMPLE_LANGUAGE" TEXT,"PAGE" INTEGER NOT NULL ,"TIME" INTEGER NOT NULL );
        """,
        """
        CREATE TABLE "FILTER" ("_id" INTEGER PRIMARY KEY ,"MODE" INTEGER NOT NULL ,"TEXT" TEXT,"ENABLE" INTEGER);
        """,
    ]

    /// EhDB.upgradeDB, which importDB runs on an older file before reading it.
    static func upgrade(_ db: Database, from oldVersion: Int) throws {
        guard (2...7).contains(oldVersion) else { return }  // The switch has no other case.
        if oldVersion <= 2 {  // 2 to 3, add ENABLE column to table FILTER
            try db.execute(sql: """
                CREATE TABLE "FILTER2" ("_id" INTEGER PRIMARY KEY ,"MODE" INTEGER NOT NULL ,"TEXT" TEXT,"ENABLE" INTEGER);
                INSERT INTO "FILTER2" (_id, MODE, TEXT, ENABLE)SELECT _id, MODE, TEXT, 1 FROM [FILTER];
                DROP TABLE [FILTER];
                ALTER TABLE FILTER2 RENAME TO [FILTER];
                """)
        }
        if oldVersion <= 3 {  // 3 to 4, add PAGE_FROM and PAGE_TO column to QUICK_SEARCH
            try db.execute(sql: """
                CREATE TABLE "QUICK_SEARCH2" ("_id" INTEGER PRIMARY KEY ,"NAME" TEXT,"MODE" INTEGER NOT NULL ,\
                "CATEGORY" INTEGER NOT NULL ,"KEYWORD" TEXT,"ADVANCE_SEARCH" INTEGER NOT NULL ,\
                "MIN_RATING" INTEGER NOT NULL ,"PAGE_FROM" INTEGER NOT NULL ,"PAGE_TO" INTEGER NOT NULL ,\
                "TIME" INTEGER NOT NULL );
                INSERT INTO "QUICK_SEARCH2" (_id, NAME, MODE, CATEGORY, KEYWORD, ADVANCE_SEARCH, MIN_RATING, PAGE_FROM, PAGE_TO, TIME)\
                SELECT _id, NAME, MODE, CATEGORY, KEYWORD, ADVANCE_SEARCH, MIN_RATING, -1, -1, TIME FROM QUICK_SEARCH;
                DROP TABLE QUICK_SEARCH;
                ALTER TABLE QUICK_SEARCH2 RENAME TO QUICK_SEARCH;
                """)
        }
        if oldVersion <= 4 {
            try db.execute(sql: """
                DROP TABLE IF EXISTS "Black_List";
                CREATE TABLE "Black_List" ("_id" INTEGER PRIMARY KEY AUTOINCREMENT ,"BADGAYNAME" TEXT,\
                "REASON" TEXT,"ANGRYWITH" TEXT,"ADD_TIME" TEXT,"MODE" INTEGER);
                """)
        }
        if oldVersion <= 5 {
            try db.execute(sql: """
                DROP TABLE IF EXISTS "Gallery_Tags";
                CREATE TABLE "Gallery_Tags" ("GID" INTEGER PRIMARY KEY NOT NULL ,"ROWS" TEXT,"ARTIST" TEXT,\
                "COSPLAYER" TEXT,"CHARACTER" TEXT,"FEMALE" TEXT,"GROUP" TEXT,"LANGUAGE" TEXT,"MALE" TEXT,\
                "MISC" TEXT,"MIXED" TEXT,"OTHER" TEXT,"PARODY" TEXT,"RECLASS" TEXT,"CREATE_TIME" INTEGER,\
                "UPDATE_TIME" INTEGER);
                """)
        }
        // 6 to 7 and 7 to 8 ignore a column that already exists.
        if oldVersion <= 6 { try? db.execute(sql: #"ALTER TABLE "DOWNLOADS" ADD COLUMN "ARCHIVE_URI" TEXT"#) }
        try? db.execute(sql: #"ALTER TABLE "Gallery_Tags" ADD COLUMN "LOCATION" TEXT"#)
    }

    // MARK: - Reading (importDB)

    /// Reads an export as importDB does: a newer `user_version` cannot be read, an older one is
    /// upgraded first (on a private copy; the chosen file is never modified). Any other failure,
    /// such as a missing table, is also 无法读取文件. The caller holds any security scope.
    public init(contentsOf url: URL) throws {
        let fileManager = FileManager.default
        let staging = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }
        do {
            let copy = staging.appendingPathComponent("import.db")
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
            var coordinationError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges,
                                           error: &coordinationError) { source in
                do { try fileManager.copyItem(at: source, to: copy) } catch { copyError = error }
            }
            if let error = coordinationError ?? copyError { throw error }

            var configuration = Configuration()
            configuration.prepareDatabase { db in try db.execute(sql: "PRAGMA trusted_schema = OFF") }
            let queue = try DatabaseQueue(path: copy.path, configuration: configuration)
            defer { try? queue.close() }
            self = try queue.writeWithoutTransaction { db in
                let oldVersion = try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
                if oldVersion > Self.schemaVersion { throw ReadError.cantReadTheFile }
                if oldVersion < Self.schemaVersion {
                    try db.inTransaction {
                        try Self.upgrade(db, from: oldVersion)
                        try db.execute(sql: "PRAGMA user_version = \(Self.schemaVersion)")
                        return .commit
                    }
                }
                return try Self.read(db)
            }
        } catch {
            throw ReadError.cantReadTheFile
        }
    }

    /// greenDAO's readEntity: a NULL in a primitive (`long`, `int`, `float`) column reads as 0;
    /// boxed columns (`Long`, `Integer`, `Boolean`, `String`) stay null. The casts make each
    /// value the declared type whatever the file stored.
    private enum Kind { case int, optionalInt, real, text }

    private static func select(_ table: String, _ columns: [(String, Kind)]) -> String {
        let projection = columns.map { name, kind in
            let column = "\"\(name)\""
            switch kind {
            case .int: return "COALESCE(CAST(\(column) AS INTEGER), 0)"
            case .optionalInt: return "CAST(\(column) AS INTEGER)"
            case .real: return "COALESCE(CAST(\(column) AS REAL), 0)"
            case .text: return "CAST(\(column) AS TEXT)"
            }
        }
        return "SELECT \(projection.joined(separator: ", ")) FROM \"\(table)\""
    }

    private static func date(_ milliseconds: Int64) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private static let galleryColumns: [(String, Kind)] = [
        ("GID", .int), ("TOKEN", .text), ("TITLE", .text), ("TITLE_JPN", .text), ("THUMB", .text),
        ("CATEGORY", .int), ("POSTED", .text), ("UPLOADER", .text), ("RATING", .real),
        ("SIMPLE_LANGUAGE", .text),
    ]

    /// The GalleryInfo columns 0–9 shared by DOWNLOADS, HISTORY, LOCAL_FAVORITES and BOOKMARKS.
    private struct GalleryColumns {
        let gid: Int64, token: String, title: String?, titleJpn: String?, thumb: String?
        let category: Int, posted: String?, uploader: String?, rating: Float, simpleLanguage: String?

        init(_ row: Row) {
            gid = row[0]; token = (row[1] as String?) ?? ""; title = row[2]; titleJpn = row[3]; thumb = row[4]
            category = row[5]; posted = row[6]; uploader = row[7]
            rating = Float(row[8] as Double); simpleLanguage = row[9]
        }
    }

    private static func read(_ db: Database) throws -> AndroidData {
        var data = AndroidData()
        data.downloadLabels = try Row.fetchAll(db, sql: select("DOWNLOAD_LABELS", [
            ("_id", .optionalInt), ("LABEL", .text), ("TIME", .int),
        ])).compactMap { row in
            // A label is a name; the Apple table has no unnamed label.
            guard let label = row[1] as String? else { return nil }
            var record = DownloadLabelRecord(label: label, date: date(row[2]))
            record.id = row[0]
            return record
        }
        data.downloads = try Row.fetchAll(db, sql: select("DOWNLOADS", galleryColumns + [
            ("STATE", .int), ("LEGACY", .int), ("TIME", .int), ("LABEL", .text),
        ])).map { row in
            let info = GalleryColumns(row)
            let titleJpn = info.titleJpn.flatMap { $0.isEmpty ? nil : $0 }
            // The Apple record's title is the canonical (folder) title, GalleryInfo.bestTitle.
            var record = DownloadRecord(
                gid: info.gid, token: info.token, title: titleJpn ?? info.title ?? "Untitled",
                titleJpn: titleJpn, thumb: info.thumb, category: info.category, posted: info.posted,
                uploader: info.uploader, rating: info.rating, simpleLanguage: info.simpleLanguage,
                state: row[10], label: row[13], date: date(row[12]))
            record.originalTitle = info.title
            record.legacy = row[11]
            return record
        }
        data.downloadDirnames = try Row.fetchAll(db, sql: select("DOWNLOAD_DIRNAME", [
            ("GID", .int), ("DIRNAME", .text),
        ])).compactMap { row in
            guard let dirname = row[1] as String? else { return nil }
            return DownloadDirnameRecord(gid: row[0], dirname: dirname)
        }
        data.history = try Row.fetchAll(db, sql: select("HISTORY", galleryColumns + [
            ("MODE", .int), ("TIME", .int),
        ])).map { row in
            let info = GalleryColumns(row)
            return HistoryRecord(gid: info.gid, token: info.token, title: info.title ?? "",
                                 titleJpn: info.titleJpn, thumb: info.thumb, category: info.category,
                                 posted: info.posted, uploader: info.uploader, rating: info.rating,
                                 simpleLanguage: info.simpleLanguage, mode: row[10], date: date(row[11]))
        }
        data.quickSearches = try Row.fetchAll(db, sql: select("QUICK_SEARCH", [
            ("_id", .optionalInt), ("NAME", .text), ("MODE", .int), ("CATEGORY", .int), ("KEYWORD", .text),
            ("ADVANCE_SEARCH", .int), ("MIN_RATING", .int), ("PAGE_FROM", .int), ("PAGE_TO", .int),
            ("TIME", .int),
        ])).map { row in
            var record = QuickSearchRecord(name: row[1], mode: row[2], category: row[3], keyword: row[4],
                                           date: date(row[9]))
            record.id = row[0]
            record.advanceSearch = row[5]
            record.minRating = row[6]
            record.pageFrom = row[7]
            record.pageTo = row[8]
            // An Android quick search is a ListUrlBuilder snapshot. Browse replays the
            // normal and subscription lists as such; other modes replay their keyword.
            if record.mode == 0 || record.mode == 5 {
                record.browseSnapshotVersion = QuickSearchRecord.browseSnapshotStorageVersion
            }
            return record
        }
        data.localFavorites = try Row.fetchAll(db, sql: select("LOCAL_FAVORITES", galleryColumns + [
            ("TIME", .int),
        ])).map { row in
            let info = GalleryColumns(row)
            var record = LocalFavoriteRecord(gid: info.gid, token: info.token, title: info.title ?? "",
                                             category: info.category, date: date(row[10]))
            record.titleJpn = info.titleJpn
            record.thumb = info.thumb
            record.posted = info.posted
            record.uploader = info.uploader
            record.rating = info.rating
            record.simpleLanguage = info.simpleLanguage
            return record
        }
        data.bookmarks = try Row.fetchAll(db, sql: select("BOOKMARKS", galleryColumns + [
            ("PAGE", .int), ("TIME", .int),
        ])).map { row in
            let info = GalleryColumns(row)
            var record = BookmarkRecord(gid: info.gid, token: info.token, title: info.title ?? "",
                                        page: row[10], category: info.category, date: date(row[11]))
            record.titleJpn = info.titleJpn
            record.thumb = info.thumb
            record.posted = info.posted
            record.uploader = info.uploader
            record.rating = info.rating
            record.simpleLanguage = info.simpleLanguage
            return record
        }
        data.filters = try Row.fetchAll(db, sql: select("FILTER", [
            ("_id", .optionalInt), ("MODE", .int), ("TEXT", .text), ("ENABLE", .optionalInt),
        ])).map { row in
            // A null ENABLE predates the column, which upgradeDB fills with 1.
            var record = FilterRecord(mode: row[1], text: row[2], enable: (row[3] as Int64?).map { $0 != 0 } ?? true)
            record.id = row[0]
            return record
        }
        data.blackList = try Row.fetchAll(db, sql: select("Black_List", [
            ("_id", .optionalInt), ("BADGAYNAME", .text), ("REASON", .text), ("ANGRYWITH", .text),
            ("ADD_TIME", .text), ("MODE", .optionalInt),
        ])).compactMap { row in
            // EhDB.insertBlackList skips a row without a name.
            guard let name = row[1] as String? else { return nil }
            var record = BlackListRecord(badgayname: name, reason: row[2], angrywith: row[3],
                                         addTime: row[4], mode: row[5])
            record.id = row[0]
            return record
        }
        data.galleryTags = try Row.fetchAll(db, sql: select("Gallery_Tags", [
            ("GID", .int), ("ROWS", .text), ("ARTIST", .text), ("COSPLAYER", .text), ("CHARACTER", .text),
            ("FEMALE", .text), ("GROUP", .text), ("LANGUAGE", .text), ("MALE", .text), ("MISC", .text),
            ("MIXED", .text), ("OTHER", .text), ("PARODY", .text), ("RECLASS", .text),
            ("CREATE_TIME", .optionalInt), ("UPDATE_TIME", .optionalInt),
        ])).map { row in
            var record = GalleryTagsRecord(gid: row[0])
            record.rows = row[1]; record.artist = row[2]; record.cosplayer = row[3]
            record.character = row[4]; record.female = row[5]; record.group = row[6]
            record.language = row[7]; record.male = row[8]; record.misc = row[9]
            record.mixed = row[10]; record.other = row[11]; record.parody = row[12]
            record.reclass = row[13]
            record.createTime = (row[14] as Int64?).map(date)
            record.updateTime = (row[15] as Int64?).map(date)
            return record
        }
        return data
    }

    // MARK: - Writing (exportDB)

    /// Writes a new export at `url` (replacing a file there): DaoMaster.createAllTables,
    /// `user_version` = SCHEMA_VERSION, then every row, in one rollback-journal database file.
    public func write(to url: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
        let queue = try DatabaseQueue(path: url.path)
        do {
            try queue.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA user_version = \(Self.schemaVersion)")
                try db.inTransaction {
                    for statement in Self.createStatements { try db.execute(sql: statement) }
                    try insertRows(db)
                    return .commit
                }
            }
            try queue.close()
        } catch {
            try? queue.close()
            try? fileManager.removeItem(at: url)
            throw error
        }
    }

    private func insertRows(_ db: Database) throws {
        func gallery(gid: Int64, token: String, title: String?, titleJpn: String?, thumb: String?,
                     category: Int, posted: String?, uploader: String?, rating: Float,
                     simpleLanguage: String?) -> [(any DatabaseValueConvertible)?] {
            [gid, token, title, titleJpn, thumb, category, posted, uploader, Double(rating), simpleLanguage]
        }
        func insert(_ table: String, _ columns: [String], _ values: [(any DatabaseValueConvertible)?]) throws {
            let names = columns.map { "\"\($0)\"" }.joined(separator: ",")
            let marks = Array(repeating: "?", count: columns.count).joined(separator: ",")
            try db.execute(sql: "INSERT INTO \"\(table)\" (\(names)) VALUES (\(marks))",
                           arguments: StatementArguments(values))
        }
        let galleryNames = ["GID", "TOKEN", "TITLE", "TITLE_JPN", "THUMB", "CATEGORY", "POSTED",
                            "UPLOADER", "RATING", "SIMPLE_LANGUAGE"]
        let ms = Self.milliseconds

        for record in downloads {
            try insert("DOWNLOADS", galleryNames + ["STATE", "LEGACY", "TIME", "LABEL", "ARCHIVE_URI"],
                       gallery(gid: record.gid, token: record.token, title: record.regularTitle,
                               titleJpn: record.titleJpn, thumb: record.thumb, category: record.category,
                               posted: record.posted, uploader: record.uploader, rating: record.rating,
                               simpleLanguage: record.simpleLanguage)
                       + [record.state, record.legacy, ms(record.date), record.label, nil])
        }
        for record in downloadLabels {
            try insert("DOWNLOAD_LABELS", ["_id", "LABEL", "TIME"], [record.id, record.label, ms(record.date)])
        }
        for record in downloadDirnames {
            try insert("DOWNLOAD_DIRNAME", ["GID", "DIRNAME"], [record.gid, record.dirname])
        }
        for record in history {
            try insert("HISTORY", galleryNames + ["MODE", "TIME"],
                       gallery(gid: record.gid, token: record.token, title: record.title,
                               titleJpn: record.titleJpn, thumb: record.thumb, category: record.category,
                               posted: record.posted, uploader: record.uploader, rating: record.rating,
                               simpleLanguage: record.simpleLanguage) + [record.mode, ms(record.date)])
        }
        for record in quickSearches {
            try insert("QUICK_SEARCH", ["_id", "NAME", "MODE", "CATEGORY", "KEYWORD", "ADVANCE_SEARCH",
                                        "MIN_RATING", "PAGE_FROM", "PAGE_TO", "TIME"],
                       [record.id, record.name, record.mode, record.category, record.keyword,
                        record.advanceSearch, record.minRating, record.pageFrom, record.pageTo, ms(record.date)])
        }
        for record in localFavorites {
            try insert("LOCAL_FAVORITES", galleryNames + ["TIME"],
                       gallery(gid: record.gid, token: record.token, title: record.title,
                               titleJpn: record.titleJpn, thumb: record.thumb, category: record.category,
                               posted: record.posted, uploader: record.uploader, rating: record.rating,
                               simpleLanguage: record.simpleLanguage) + [ms(record.date)])
        }
        for record in bookmarks {
            try insert("BOOKMARKS", galleryNames + ["PAGE", "TIME"],
                       gallery(gid: record.gid, token: record.token, title: record.title,
                               titleJpn: record.titleJpn, thumb: record.thumb, category: record.category,
                               posted: record.posted, uploader: record.uploader, rating: record.rating,
                               simpleLanguage: record.simpleLanguage) + [record.page, ms(record.date)])
        }
        for record in filters {
            try insert("FILTER", ["_id", "MODE", "TEXT", "ENABLE"],
                       [record.id, record.mode, record.text, record.enable ? 1 : 0])
        }
        for record in blackList {
            try insert("Black_List", ["_id", "BADGAYNAME", "REASON", "ANGRYWITH", "ADD_TIME", "MODE"],
                       [record.id, record.badgayname, record.reason, record.angrywith, record.addTime, record.mode])
        }
        for record in galleryTags {
            try insert("Gallery_Tags", ["GID", "ROWS", "ARTIST", "COSPLAYER", "CHARACTER", "FEMALE", "GROUP",
                                        "LANGUAGE", "MALE", "MISC", "MIXED", "OTHER", "PARODY", "RECLASS",
                                        "CREATE_TIME", "UPDATE_TIME"],
                       [record.gid, record.rows, record.artist, record.cosplayer, record.character,
                        record.female, record.group, record.language, record.male, record.misc,
                        record.mixed, record.other, record.parody, record.reclass,
                        record.createTime.map(ms), record.updateTime.map(ms)])
        }
    }
}

extension DownloadRecord {
    /// The regular (non-Japanese) title, when known. `title` is the canonical folder title,
    /// which is the Japanese one when there is one (GalleryInfo.bestTitle); if the old regular
    /// slot merely repeats the Japanese title, the regular title was not known.
    public var regularTitle: String? {
        guard let titleJpn else { return title }
        return originalTitle ?? (title == titleJpn ? nil : title)
    }
}
