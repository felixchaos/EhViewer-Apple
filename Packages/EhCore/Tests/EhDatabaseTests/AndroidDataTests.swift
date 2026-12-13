import Foundation
import GRDB
import Testing
@testable import EhDatabase

/// 导出数据 / 导入数据: Android's EhDB.exportDB file and EhDB.importDB's merge.
@Suite struct AndroidDataTests {
    private let t0: Int64 = 1_700_000_000_123

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func date(_ milliseconds: Int64) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    /// Dates round-trip through SQLite text, so compare them in Android's milliseconds.
    private func ms(_ date: Date) -> Int64 { AndroidData.milliseconds(date) }

    /// The greenDAO statements as written in the Android sources (DaoMaster.createAllTables),
    /// independent of the importer's own copy.
    private static let androidSchema = """
        CREATE TABLE "Gallery_Tags" ("GID" INTEGER PRIMARY KEY NOT NULL ,"ROWS" TEXT,"ARTIST" TEXT,"COSPLAYER" TEXT,"CHARACTER" TEXT,"FEMALE" TEXT,"GROUP" TEXT,"LANGUAGE" TEXT,"MALE" TEXT,"MISC" TEXT,"MIXED" TEXT,"OTHER" TEXT,"PARODY" TEXT,"RECLASS" TEXT,"CREATE_TIME" INTEGER,"UPDATE_TIME" INTEGER,"LOCATION" TEXT);
        CREATE TABLE "DOWNLOADS" ("GID" INTEGER PRIMARY KEY NOT NULL ,"TOKEN" TEXT,"TITLE" TEXT,"TITLE_JPN" TEXT,"THUMB" TEXT,"CATEGORY" INTEGER NOT NULL ,"POSTED" TEXT,"UPLOADER" TEXT,"RATING" REAL NOT NULL ,"SIMPLE_LANGUAGE" TEXT,"STATE" INTEGER NOT NULL ,"LEGACY" INTEGER NOT NULL ,"TIME" INTEGER NOT NULL ,"LABEL" TEXT,"ARCHIVE_URI" TEXT);
        CREATE TABLE "DOWNLOAD_LABELS" ("_id" INTEGER PRIMARY KEY ,"LABEL" TEXT,"TIME" INTEGER NOT NULL );
        CREATE TABLE "DOWNLOAD_DIRNAME" ("GID" INTEGER PRIMARY KEY NOT NULL ,"DIRNAME" TEXT);
        CREATE TABLE "HISTORY" ("GID" INTEGER PRIMARY KEY NOT NULL ,"TOKEN" TEXT,"TITLE" TEXT,"TITLE_JPN" TEXT,"THUMB" TEXT,"CATEGORY" INTEGER NOT NULL ,"POSTED" TEXT,"UPLOADER" TEXT,"RATING" REAL NOT NULL ,"SIMPLE_LANGUAGE" TEXT,"MODE" INTEGER NOT NULL ,"TIME" INTEGER NOT NULL );
        CREATE TABLE "QUICK_SEARCH" ("_id" INTEGER PRIMARY KEY ,"NAME" TEXT,"MODE" INTEGER NOT NULL ,"CATEGORY" INTEGER NOT NULL ,"KEYWORD" TEXT,"ADVANCE_SEARCH" INTEGER NOT NULL ,"MIN_RATING" INTEGER NOT NULL ,"PAGE_FROM" INTEGER NOT NULL ,"PAGE_TO" INTEGER NOT NULL ,"TIME" INTEGER NOT NULL );
        CREATE TABLE "Black_List" ("_id" INTEGER PRIMARY KEY AUTOINCREMENT ,"BADGAYNAME" TEXT,"REASON" TEXT,"ANGRYWITH" TEXT,"ADD_TIME" TEXT,"MODE" INTEGER);
        CREATE INDEX IDX_Black_List_BADGAYNAME ON Black_List ("BADGAYNAME");
        CREATE TABLE "LOCAL_FAVORITES" ("GID" INTEGER PRIMARY KEY NOT NULL ,"TOKEN" TEXT,"TITLE" TEXT,"TITLE_JPN" TEXT,"THUMB" TEXT,"CATEGORY" INTEGER NOT NULL ,"POSTED" TEXT,"UPLOADER" TEXT,"RATING" REAL NOT NULL ,"SIMPLE_LANGUAGE" TEXT,"TIME" INTEGER NOT NULL );
        CREATE TABLE "BOOKMARKS" ("GID" INTEGER PRIMARY KEY NOT NULL ,"TOKEN" TEXT,"TITLE" TEXT,"TITLE_JPN" TEXT,"THUMB" TEXT,"CATEGORY" INTEGER NOT NULL ,"POSTED" TEXT,"UPLOADER" TEXT,"RATING" REAL NOT NULL ,"SIMPLE_LANGUAGE" TEXT,"PAGE" INTEGER NOT NULL ,"TIME" INTEGER NOT NULL );
        CREATE TABLE "FILTER" ("_id" INTEGER PRIMARY KEY ,"MODE" INTEGER NOT NULL ,"TEXT" TEXT,"ENABLE" INTEGER);
        """

    /// An Android export with representative rows in every table.
    private func makeAndroidExport(at url: URL) throws {
        let queue = try DatabaseQueue(path: url.path)
        try queue.write { db in
            try db.execute(sql: Self.androidSchema)
            try db.execute(sql: "PRAGMA user_version = 8")
            try db.execute(sql: """
                INSERT INTO DOWNLOAD_LABELS VALUES (1, 'Existing', 10), (2, 'Comics', 20);
                INSERT INTO DOWNLOADS VALUES
                  (101, 'tok101', 'Regular title', '日本語タイトル', 'https://ehgt.org/a.jpg', 2, '2024-01-02 03:04', 'uploaderA', 4.5, 'Chinese', 1, 0, \(t0), 'Comics', 'content://x'),
                  (102, 'tok102', 'Downloading one', NULL, NULL, 4, NULL, NULL, 3.0, NULL, 2, 0, \(t0 + 1), 'Unlisted', NULL),
                  (103, 'tok103', 'Finished one', NULL, NULL, 8, NULL, NULL, 2.0, NULL, 3, 2, \(t0 + 2), NULL, NULL),
                  (104, 'tok104', 'Already here', NULL, NULL, 8, NULL, NULL, 2.0, NULL, 4, 0, \(t0 + 3), NULL, NULL);
                INSERT INTO DOWNLOAD_DIRNAME VALUES (101, '101-日本語タイトル'), (104, '104-android folder');
                INSERT INTO HISTORY VALUES
                  (201, 'tok201', 'Read', 'リード', NULL, 16, '2023-05-06', 'up', 3.5, 'English', 1, \(t0)),
                  (202, 'tok202', 'Already read', NULL, NULL, 16, NULL, NULL, 0, NULL, 0, \(t0 + 5));
                INSERT INTO QUICK_SEARCH VALUES
                  (1, 'Artists', 0, 1023, 'artist:someone', 7, 3, 2, 30, \(t0)),
                  (2, 'Existing search', 0, 1023, 'other', 0, 0, -1, -1, \(t0 + 1)),
                  (3, 'Tag search', 2, 0, 'female:glasses', 0, 0, -1, -1, 0);
                INSERT INTO LOCAL_FAVORITES VALUES
                  (301, 'tok301', 'Favourite', 'お気に入り', 'https://ehgt.org/f.jpg', 32, '2022-02-02', 'fav up', 4.0, 'Japanese', \(t0 + 7)),
                  (302, 'tok302', 'Already favourite', NULL, NULL, 32, NULL, NULL, 0, NULL, \(t0 + 8));
                INSERT INTO BOOKMARKS VALUES (401, 'tok401', 'Bookmarked', NULL, NULL, 64, NULL, NULL, 1.0, NULL, 12, \(t0));
                INSERT INTO FILTER VALUES (1, 0, 'blocked title', 1), (2, 2, 'already:blocked', 1), (3, 1, 'disabled uploader', 0);
                INSERT INTO Black_List (BADGAYNAME, REASON, ANGRYWITH, ADD_TIME, MODE) VALUES
                  ('Commenter', 'spam', 'a comment', '2024-01-01', 1), (NULL, 'nameless', NULL, NULL, 0);
                INSERT INTO Gallery_Tags VALUES
                  (501, 'artist:x;female:y', 'x', NULL, NULL, 'y', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 1, 2, 'loc'),
                  (502, 'misc:z', NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'z', NULL, NULL, NULL, NULL, 1, 2, NULL);
                """)
        }
        try queue.close()
    }

    // MARK: (a) Android export into the library

    @Test func importsEveryKindOfRowWithAndroidsMergeRules() throws {
        try withFolder { root in
            let file = root.appendingPathComponent("android.db")
            try makeAndroidExport(at: file)
            let library = try EhDatabase(storageURL: root.appendingPathComponent("library.sqlite"))
            // Rows the library already lists, which importDB keeps.
            try library.insertDownloadLabel("Existing")
            try library.insertDownload(DownloadRecord(gid: 104, token: "mine", title: "My download", state: 3))
            try library.insertHistory(HistoryRecord(gid: 202, token: "mine", title: "My history", date: date(t0 - 1000)))
            try library.insertQuickSearch(QuickSearchRecord(name: "Existing search", keyword: "mine"))
            try library.insertLocalFavorite(LocalFavoriteRecord(gid: 302, token: "mine", title: "My favourite"))
            try library.insertFilter(FilterRecord(mode: 2, text: "already:blocked"))
            var mineTags = GalleryTagsRecord(gid: 502)
            mineTags.misc = "mine"
            try library.insertGalleryTags(mineTags)
            try library.putDownloadDirname(gid: 104, dirname: "104-old")

            let data = try AndroidData(contentsOf: file)
            let added = try library.mergeAndroidData(data, historyLimit: 100)

            // Download labels: new names only, Android's time kept; a download's unlisted label added.
            let labels = try library.getAllDownloadLabels()
            #expect(labels.map(\.label).sorted() == ["Comics", "Existing", "Unlisted"])
            #expect(labels.first { $0.label == "Comics" }.map { ms($0.date) } == 20)

            // Downloads: new gids only, WAIT and DOWNLOAD reset to NONE, every field carried.
            #expect(added.map(\.gid) == [101, 102, 103])
            let d101 = try #require(try library.getDownload(gid: 101))
            #expect(d101.token == "tok101")
            #expect(d101.title == "日本語タイトル")  // the canonical (folder) title
            #expect(d101.originalTitle == "Regular title")
            #expect(d101.regularTitle == "Regular title")
            #expect(d101.titleJpn == "日本語タイトル")
            #expect(d101.thumb == "https://ehgt.org/a.jpg")
            #expect(d101.category == 2)
            #expect(d101.posted == "2024-01-02 03:04")
            #expect(d101.uploader == "uploaderA")
            #expect(d101.rating == 4.5)
            #expect(d101.simpleLanguage == "Chinese")
            #expect(d101.state == 0)
            #expect(d101.label == "Comics")
            #expect(ms(d101.date) == t0)
            #expect(d101.pages == 0)
            #expect(try library.getDownload(gid: 102)?.state == 0)
            #expect(try library.getDownload(gid: 103)?.state == 3)
            #expect(try library.getDownload(gid: 103)?.legacy == 2)
            #expect(try library.getDownload(gid: 104)?.title == "My download")

            // Download folder names: inserted or replaced.
            #expect(try library.getDownloadDirname(gid: 101) == "101-日本語タイトル")
            #expect(try library.getDownloadDirname(gid: 104) == "104-android folder")

            // History: new gids only.
            let h201 = try #require(try library.getHistory(gid: 201))
            #expect(h201.title == "Read")
            #expect(h201.titleJpn == "リード")
            #expect(h201.category == 16)
            #expect(h201.posted == "2023-05-06")
            #expect(h201.uploader == "up")
            #expect(h201.rating == 3.5)
            #expect(h201.simpleLanguage == "English")
            #expect(h201.mode == 1)
            #expect(ms(h201.date) == t0)
            #expect(try library.getHistory(gid: 202)?.title == "My history")

            // Quick searches: names not yet listed, as new rows; time 0 becomes now.
            let searches = try library.getAllQuickSearches()
            #expect(searches.map(\.name) == ["Artists", "Existing search", "Tag search"])
            let artists = try #require(searches.first { $0.name == "Artists" })
            #expect(artists.mode == 0)
            #expect(artists.category == 1023)
            #expect(artists.keyword == "artist:someone")
            #expect(artists.advanceSearch == 7)
            #expect(artists.minRating == 3)
            #expect(artists.pageFrom == 2)
            #expect(artists.pageTo == 30)
            #expect(ms(artists.date) == t0)
            #expect(artists.browseSnapshotVersion == QuickSearchRecord.browseSnapshotStorageVersion)
            let tag = try #require(searches.first { $0.name == "Tag search" })
            #expect(tag.mode == 2)
            #expect(tag.browseSnapshotVersion == nil)
            #expect(Date().timeIntervalSince(tag.date) < 60)
            #expect(searches.first { $0.name == "Existing search" }?.keyword == "mine")

            // Local favourites: new gids only, every field carried.
            let f301 = try #require(try library.getLocalFavorite(gid: 301))
            #expect(f301.token == "tok301")
            #expect(f301.title == "Favourite")
            #expect(f301.titleJpn == "お気に入り")
            #expect(f301.thumb == "https://ehgt.org/f.jpg")
            #expect(f301.category == 32)
            #expect(f301.posted == "2022-02-02")
            #expect(f301.uploader == "fav up")
            #expect(f301.rating == 4.0)
            #expect(f301.simpleLanguage == "Japanese")
            #expect(ms(f301.date) == t0 + 7)
            #expect(try library.getLocalFavorite(gid: 302)?.title == "My favourite")

            // Bookmarks: not read back (importDB's TODO).
            #expect(try library.getAllBookmarks().isEmpty)

            // Filters: a mode and text not yet listed.
            let filters = try library.getAllFilters()
            #expect(filters.map(\.text) == ["already:blocked", "blocked title", "disabled uploader"])
            #expect(filters.first { $0.text == "blocked title" }?.mode == 0)
            #expect(filters.first { $0.text == "disabled uploader" }?.mode == 1)
            #expect(filters.first { $0.text == "disabled uploader" }?.enable == false)

            // Comment blacklist: every named row.
            let blocked = try library.getAllBlackList()
            #expect(blocked.count == 1)
            #expect(blocked.first?.badgayname == "Commenter")
            #expect(blocked.first?.reason == "spam")
            #expect(blocked.first?.angrywith == "a comment")
            #expect(blocked.first?.addTime == "2024-01-01")
            #expect(blocked.first?.mode == 1)

            // Gallery tags: new gids, stamped now; an existing gid keeps its row.
            let tags = try #require(try library.getGalleryTags(gid: 501))
            #expect(tags.rows == "artist:x;female:y")
            #expect(tags.artist == "x")
            #expect(tags.female == "y")
            #expect(Date().timeIntervalSince(try #require(tags.createTime)) < 60)
            #expect(try library.getGalleryTags(gid: 502)?.misc == "mine")

            // A second import of the same file adds no download, history, favourite,
            // search, filter or label; Android's blacklist rule adds the named row again.
            #expect(try library.mergeAndroidData(data, historyLimit: 100).isEmpty)
            #expect(try library.getAllQuickSearches().count == 3)
            #expect(try library.getAllFilters().count == 3)
            #expect(try library.getAllDownloadLabels().count == 3)
            #expect(try library.getAllBlackList().count == 2)
        }
    }

    @Test func historyKeepsOnlyTheNewestAfterImport() throws {
        try withFolder { root in
            let library = try EhDatabase(storageURL: root.appendingPathComponent("library.sqlite"))
            try library.insertHistory(HistoryRecord(gid: 1, token: "a", title: "Oldest", date: date(1_000)))
            try library.insertHistory(HistoryRecord(gid: 2, token: "a", title: "Newest", date: date(t0 + 10)))
            let incoming = (10..<12).map {
                HistoryRecord(gid: Int64($0), token: "b", title: "Imported \($0)", date: date(t0 + Int64($0) - 10))
            }
            _ = try library.mergeAndroidData(AndroidData(history: incoming), historyLimit: 2)
            #expect(try library.getAllHistory(limit: 10).map(\.gid) == [2, 11])
        }
    }

    @Test func upgradesAnOlderExportAndRejectsANewerOne() throws {
        try withFolder { root in
            // A schema-2 export: FILTER without ENABLE, QUICK_SEARCH without the page bounds.
            let old = root.appendingPathComponent("v2.db")
            let queue = try DatabaseQueue(path: old.path)
            try queue.write { db in
                try db.execute(sql: Self.androidSchema)
                try db.execute(sql: """
                    DROP TABLE FILTER; CREATE TABLE "FILTER" ("_id" INTEGER PRIMARY KEY ,"MODE" INTEGER NOT NULL ,"TEXT" TEXT);
                    DROP TABLE QUICK_SEARCH;
                    CREATE TABLE "QUICK_SEARCH" ("_id" INTEGER PRIMARY KEY ,"NAME" TEXT,"MODE" INTEGER NOT NULL ,"CATEGORY" INTEGER NOT NULL ,"KEYWORD" TEXT,"ADVANCE_SEARCH" INTEGER NOT NULL ,"MIN_RATING" INTEGER NOT NULL ,"TIME" INTEGER NOT NULL );
                    INSERT INTO FILTER VALUES (1, 0, 'old filter');
                    INSERT INTO QUICK_SEARCH VALUES (1, 'old search', 0, 0, 'k', 0, 0, \(t0));
                    PRAGMA user_version = 2;
                    """)
            }
            try queue.close()
            let original = try Data(contentsOf: old)
            let data = try AndroidData(contentsOf: old)
            #expect(data.filters.map(\.text) == ["old filter"])
            #expect(data.filters.first?.enable == true)
            #expect(data.quickSearches.first?.pageFrom == -1)
            #expect(data.quickSearches.first?.pageTo == -1)
            #expect(try Data(contentsOf: old) == original, "The chosen file is never modified.")

            let newer = root.appendingPathComponent("v9.db")
            try makeAndroidExport(at: newer)
            let writer = try DatabaseQueue(path: newer.path)
            try writer.writeWithoutTransaction { try $0.execute(sql: "PRAGMA user_version = 9") }
            try writer.close()
            #expect(throws: AndroidData.ReadError.self) { try AndroidData(contentsOf: newer) }

            let notADatabase = root.appendingPathComponent("notes.db")
            try Data("not sqlite".utf8).write(to: notADatabase)
            #expect(throws: AndroidData.ReadError.self) { try AndroidData(contentsOf: notADatabase) }

            let missingTables = root.appendingPathComponent("partial.db")
            let partial = try DatabaseQueue(path: missingTables.path)
            try partial.write { try $0.execute(sql: "CREATE TABLE LOCAL_FAVORITES (GID INTEGER PRIMARY KEY); PRAGMA user_version = 8") }
            try partial.close()
            #expect(throws: AndroidData.ReadError.self) { try AndroidData(contentsOf: missingTables) }
        }
    }

    // MARK: (b) The library as Android's export

    private func populate(_ library: EhDatabase) throws {
        try library.insertDownloadLabel("Comics")
        var download = DownloadRecord(gid: 101, token: "tok101", title: "日本語タイトル", titleJpn: "日本語タイトル",
                                      thumb: "https://ehgt.org/a.jpg", category: 2, posted: "2024-01-02",
                                      uploader: "up", rating: 4.5, simpleLanguage: "Chinese", pages: 20,
                                      state: 3, label: "Comics", date: date(t0))
        download.originalTitle = "Regular title"
        download.legacy = 1
        try library.insertDownload(download)
        try library.insertDownload(DownloadRecord(gid: 102, token: "tok102", title: "Plain", state: 0, date: date(t0 + 1)))
        try library.putDownloadDirname(gid: 101, dirname: "101-stored")
        try library.insertHistory(HistoryRecord(gid: 201, token: "tok201", title: "Read", titleJpn: "リード",
                                                category: 16, posted: "p", uploader: "u", rating: 3.5,
                                                simpleLanguage: "English", mode: 1, date: date(t0 + 2)))
        var snapshot = QuickSearchRecord(name: "Snapshot", mode: 5, category: 4, keyword: "k", date: date(t0 + 50))
        snapshot.browseSnapshotVersion = QuickSearchRecord.browseSnapshotStorageVersion
        snapshot.advanceSearch = 3
        snapshot.minRating = 2
        snapshot.pageFrom = 5
        snapshot.pageTo = 9
        try library.insertQuickSearch(snapshot)
        try library.insertQuickSearch(QuickSearchRecord(name: "Legacy", category: 8, keyword: "legacy", date: date(t0)))
        // Moved below the newer one: the export carries that order in TIME, as Android orders by it.
        let listed = try library.getAllQuickSearches().compactMap(\.id)
        try library.reorderQuickSearches(from: listed, to: listed.reversed())
        #expect(try library.getAllQuickSearches().map(\.name) == ["Snapshot", "Legacy"])
        var favorite = LocalFavoriteRecord(gid: 301, token: "tok301", title: "Favourite", category: 32, date: date(t0 + 3))
        favorite.titleJpn = "お気に入り"
        favorite.rating = 4
        try library.insertLocalFavorite(favorite)
        try library.insertBookmark(BookmarkRecord(gid: 401, token: "tok401", title: "Bookmarked", page: 12,
                                                  category: 64, date: date(t0 + 4)))
        try library.insertFilter(FilterRecord(mode: 1, text: "uploader", enable: false))
        try library.insertBlackList(BlackListRecord(badgayname: "Commenter"))
        try library.saveGalleryTags(gid: 501, groups: [])
    }

    @Test func exportsTheLibraryInAndroidsSchemaAndVersion() throws {
        try withFolder { root in
            let library = try EhDatabase(storageURL: root.appendingPathComponent("library.sqlite"))
            try populate(library)
            let file = root.appendingPathComponent("export.db")
            try library.androidData { "\($0.gid)-derived" }.write(to: file)

            let queue = try DatabaseQueue(path: file.path)
            defer { try? queue.close() }
            try queue.read { db in
                #expect(try Int.fetchOne(db, sql: "PRAGMA user_version") == 8)
                let tables = Set(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'"))
                #expect(tables == ["Gallery_Tags", "DOWNLOADS", "DOWNLOAD_LABELS", "DOWNLOAD_DIRNAME", "HISTORY",
                                   "QUICK_SEARCH", "Black_List", "LOCAL_FAVORITES", "BOOKMARKS", "FILTER"])
                // Each table's columns and declared types are greenDAO's.
                let reference = try DatabaseQueue()
                try reference.write { try $0.execute(sql: Self.androidSchema) }
                for table in tables {
                    let sql = "SELECT name, type, \"notnull\", pk FROM pragma_table_info(?) ORDER BY cid"
                    let exported = try Row.fetchAll(db, sql: sql, arguments: [table]).map { "\($0)" }
                    let expected = try reference.read { try Row.fetchAll($0, sql: sql, arguments: [table]).map { "\($0)" } }
                    #expect(exported == expected, "\(table)")
                }

                let downloads = try Row.fetchAll(db, sql: "SELECT * FROM DOWNLOADS ORDER BY GID")
                #expect(downloads.count == 2)
                let d = downloads[0]
                #expect(d["GID"] as Int64 == 101)
                #expect(d["TOKEN"] as String == "tok101")
                #expect(d["TITLE"] as String == "Regular title")
                #expect(d["TITLE_JPN"] as String == "日本語タイトル")
                #expect(d["THUMB"] as String == "https://ehgt.org/a.jpg")
                #expect(d["CATEGORY"] as Int == 2)
                #expect(d["POSTED"] as String == "2024-01-02")
                #expect(d["UPLOADER"] as String == "up")
                #expect(d["RATING"] as Double == 4.5)
                #expect(d["SIMPLE_LANGUAGE"] as String == "Chinese")
                #expect(d["STATE"] as Int == 3)
                #expect(d["LEGACY"] as Int == 1)
                #expect(d["TIME"] as Int64 == t0)
                #expect(d["LABEL"] as String == "Comics")
                #expect((d["ARCHIVE_URI"] as String?) == nil)
                #expect(downloads[1]["TITLE"] as String == "Plain")
                #expect((downloads[1]["TITLE_JPN"] as String?) == nil)

                #expect(try Row.fetchAll(db, sql: "SELECT LABEL FROM DOWNLOAD_LABELS").map { $0[0] as String } == ["Comics"])
                let dirnames = try Row.fetchAll(db, sql: "SELECT GID, DIRNAME FROM DOWNLOAD_DIRNAME ORDER BY GID")
                #expect(dirnames.map { "\($0[0] as Int64):\($0[1] as String)" } == ["101:101-stored", "102:102-derived"])

                let h = try #require(try Row.fetchOne(db, sql: "SELECT * FROM HISTORY"))
                #expect(h["GID"] as Int64 == 201)
                #expect(h["TITLE_JPN"] as String == "リード")
                #expect(h["MODE"] as Int == 1)
                #expect(h["TIME"] as Int64 == t0 + 2)

                let searches = try Row.fetchAll(db, sql: "SELECT * FROM QUICK_SEARCH ORDER BY TIME")
                #expect(searches.map { $0["NAME"] as String } == ["Snapshot", "Legacy"])
                #expect(searches[0]["MODE"] as Int == 5)
                #expect(searches[0]["CATEGORY"] as Int == 4)
                #expect(searches[0]["ADVANCE_SEARCH"] as Int == 3)
                #expect(searches[0]["MIN_RATING"] as Int == 2)
                #expect(searches[0]["PAGE_FROM"] as Int == 5)
                #expect(searches[0]["PAGE_TO"] as Int == 9)
                #expect(searches[0]["TIME"] as Int64 == t0 + 50)
                #expect(searches[1]["TIME"] as Int64 == t0 + 51)
                #expect(searches[1]["MODE"] as Int == 0)
                #expect(searches[1]["KEYWORD"] as String == "legacy")
                #expect(searches[1]["PAGE_FROM"] as Int == -1)

                let f = try #require(try Row.fetchOne(db, sql: "SELECT * FROM LOCAL_FAVORITES"))
                #expect(f["GID"] as Int64 == 301)
                #expect(f["TITLE_JPN"] as String == "お気に入り")
                #expect(f["RATING"] as Double == 4)
                #expect(f["TIME"] as Int64 == t0 + 3)

                let b = try #require(try Row.fetchOne(db, sql: "SELECT * FROM BOOKMARKS"))
                #expect(b["GID"] as Int64 == 401)
                #expect(b["PAGE"] as Int == 12)

                let filter = try #require(try Row.fetchOne(db, sql: "SELECT * FROM FILTER"))
                #expect(filter["MODE"] as Int == 1)
                #expect(filter["TEXT"] as String == "uploader")
                #expect(filter["ENABLE"] as Int == 0)

                // exportDB copies neither the blacklist nor gallery tags.
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM Black_List") == 0)
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM Gallery_Tags") == 0)
            }
            // A standalone file: no WAL beside it.
            #expect(!FileManager.default.fileExists(atPath: file.path + "-wal"))
        }
    }

    // MARK: (c) Export, then import into an empty library

    @Test func exportThenImportRoundTrips() throws {
        try withFolder { root in
            let source = try EhDatabase(storageURL: root.appendingPathComponent("source.sqlite"))
            try populate(source)
            let file = root.appendingPathComponent("export.db")
            try source.androidData { "\($0.gid)-derived" }.write(to: file)

            let target = try EhDatabase(storageURL: root.appendingPathComponent("target.sqlite"))
            let data = try AndroidData(contentsOf: file)
            #expect(data.bookmarks.map(\.gid) == [401])
            let added = try target.mergeAndroidData(data, historyLimit: 100)
            #expect(added.map(\.gid).sorted() == [101, 102])

            let d = try #require(try target.getDownload(gid: 101))
            #expect(d.title == "日本語タイトル")
            #expect(d.regularTitle == "Regular title")
            #expect(d.titleJpn == "日本語タイトル")
            #expect(d.category == 2)
            #expect(d.rating == 4.5)
            #expect(d.state == 3)
            #expect(d.legacy == 1)
            #expect(d.label == "Comics")
            #expect(ms(d.date) == t0)
            #expect(try target.getDownload(gid: 102)?.title == "Plain")
            #expect(try target.getAllDownloadLabels().map(\.label) == ["Comics"])
            #expect(try target.getDownloadDirname(gid: 101) == "101-stored")
            #expect(try target.getDownloadDirname(gid: 102) == "102-derived")

            let h = try #require(try target.getHistory(gid: 201))
            #expect(h.titleJpn == "リード")
            #expect(h.mode == 1)
            #expect(ms(h.date) == t0 + 2)

            let searches = try target.getAllQuickSearches()
            #expect(searches.map(\.name) == ["Snapshot", "Legacy"])
            #expect(searches[0].mode == 5)
            #expect(searches[0].pageFrom == 5)
            #expect(searches[0].pageTo == 9)
            #expect(searches[0].browseSnapshotVersion == QuickSearchRecord.browseSnapshotStorageVersion)
            #expect(searches[1].keyword == "legacy")
            #expect(searches[1].category == 8)

            let f = try #require(try target.getLocalFavorite(gid: 301))
            #expect(f.titleJpn == "お気に入り")
            #expect(ms(f.date) == t0 + 3)
            let filter = try #require(try target.getAllFilters().first)
            #expect(filter.mode == 1)
            #expect(filter.text == "uploader")
            #expect(filter.enable == false)
            // Not in Android's export / not read back by its import.
            #expect(try target.getAllBookmarks().isEmpty)
            #expect(try target.getAllBlackList().isEmpty)
            #expect(try target.getGalleryTags(gid: 501) == nil)
        }
    }
}
