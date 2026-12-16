import Foundation
import SQLite3
import Testing
import EhModels
import EhSpider
@testable import EhDatabase
@testable import EhDownload

@Suite(.timeLimit(.minutes(1))) struct DownloadAttemptTests {
    @Test func queueFallsBackWhenRememberedLabelWasDeletedButKeepsValidGroup() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try EhDatabase(inMemory: true)
        try db.insertDownloadLabel("Keep")
        let orphan = fixture(951), stale = fixture(952), valid = fixture(953)
        try db.insertDownload(DownloadTaskPersistence.record(for: .init(
            gallery: orphan, label: "Legacy", state: DownloadManager.stateFinish
        )))
        let transfer = HeldTransfer(gid: stale.gid)
        let factory = TransferSequence([transfer])
        let manager = DownloadManager(database: db, directory: root, makeTransfer: { _, _, _ in factory.take() })
        let listener = RecordingListener()
        await manager.setListener(listener)
        #expect(await manager.startDownload(gallery: stale, label: "Gone", requiresExistingLabel: true) == .enqueued)
        await transfer.waitUntilStarted()
        #expect(await manager.startDownload(gallery: valid, label: "Keep", requiresExistingLabel: true) == .enqueued)
        #expect(try db.getDownload(gid: stale.gid)?.label == nil)
        #expect(try db.getDownload(gid: valid.gid)?.label == "Keep")
        #expect(try db.getDownload(gid: orphan.gid)?.label == "Legacy")
        #expect(try db.getAllDownloadLabels().map(\.label) == ["Keep"])
        await manager.pauseDownload(gid: valid.gid)
        await transfer.allowReturn()
        await listener.waitUntilFinished(count: 1)
    }

    @Test func explicitPlacementKeepsExistingTasksAndResolvesCurrentGroupIdentity() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try EhDatabase(inMemory: true)
        try db.insertDownloadLabel("Original")
        try db.insertDownloadLabel("Selected")
        let ids = try db.getAllDownloadLabels()
        let original = try #require(ids.first { $0.label == "Original" }?.id)
        let selected = try #require(ids.first { $0.label == "Selected" }?.id)
        let existing = fixture(954), renamed = fixture(955), deleted = fixture(956), ungrouped = fixture(957)
        try db.insertDownload(DownloadTaskPersistence.record(for: .init(
            gallery: existing, label: "Original", state: DownloadManager.stateFinish, quality: .original
        )))
        let transfer = HeldTransfer(gid: renamed.gid)
        let factory = TransferSequence([transfer])
        let owner = DownloadManager(database: db, directory: root, makeTransfer: { _, _, _ in factory.take() })
        let listener = RecordingListener()
        await owner.setListener(listener)

        #expect(await !owner.hasNewGallery(in: [existing]))
        #expect(await owner.hasNewGallery(in: [existing, renamed]))
        #expect(await owner.startDownload(gallery: existing, placement: .group(selected), quality: .auto) == .alreadyFinished)
        #expect(await owner.startDownload(gallery: renamed, placement: .existingOnly) == .unavailable)
        #expect(try db.getDownload(gid: renamed.gid) == nil)

        try await owner.renameLabel(id: selected, from: "Selected", to: "Renamed")
        #expect(await owner.startDownload(gallery: renamed, placement: .group(selected)) == .enqueued)
        await transfer.waitUntilStarted()
        #expect(try db.getDownload(gid: renamed.gid)?.label == "Renamed")
        try await owner.deleteLabel(id: selected, expectedName: "Renamed")
        try db.insertDownloadLabel("Renamed")
        #expect(await owner.startDownload(gallery: deleted, placement: .group(selected)) == .enqueued)
        #expect(await owner.startDownload(gallery: ungrouped, placement: .ungrouped) == .enqueued)
        #expect(try db.getDownload(gid: deleted.gid)?.label == nil)
        #expect(try db.getDownload(gid: ungrouped.gid)?.label == nil)
        #expect(try db.getDownload(gid: existing.gid)?.label == "Original")
        #expect(try db.downloadLabelName(id: original) == "Original")
        #expect(await owner.getAllTasks().first { $0.gallery.gid == existing.gid }?.quality == .original)

        await owner.pauseDownload(gid: deleted.gid)
        await owner.pauseDownload(gid: ungrouped.gid)
        await transfer.allowReturn()
        await listener.waitUntilFinished(count: 1)
    }

    enum BetweenTransfers: CaseIterable, Sendable {
        case pause, remove, continueBatch
    }

    @Test(arguments: BetweenTransfers.allCases)
    func notificationBatchOwnershipTracksQueueIdle(_ decision: BetweenTransfers) async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let a = fixture(71), b = fixture(72), c = fixture(73)
        let first = HeldTransfer(gid: a.gid)
        let second = HeldTransfer(gid: b.gid)
        let third = HeldTransfer(gid: c.gid)
        let factory = TransferSequence([first, second, third])
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in factory.take() })
        let listener = RecordingListener()
        await manager.setListener(listener)

        #expect(await manager.startDownload(gallery: a) == .enqueued)
        await first.waitUntilStarted()
        #expect(await manager.startDownload(gallery: b) == .enqueued)
        await first.allowReturn()
        await second.waitUntilStarted()
        let firstNotice = try #require(await listener.completions.first)
        #expect(firstNotice.gid == a.gid && !firstNotice.isFinal)

        switch decision {
        case .pause:
            await manager.pauseDownload(gid: b.gid)
            #expect(await manager.getTaskState(gid: b.gid) == DownloadManager.stateNone)
        case .remove:
            await manager.deleteDownload(gid: b.gid)
            #expect(try store.getDownload(gid: b.gid) == nil)
        case .continueBatch:
            break
        }
        // Queue C while the B runner is still held. A retired runner can drain
        // after C is enqueued but must not carry A into C's batch.
        #expect(await manager.startDownload(gallery: c) == .enqueued)
        await second.allowReturn()
        await third.waitUntilStarted()
        await third.allowReturn()
        let continuous = decision == .continueBatch
        await listener.waitUntilFinished(count: continuous ? 3 : 2)

        let notices = await listener.completions
        #expect(notices.map(\.gid) == (continuous ? [a.gid, b.gid, c.gid] : [a.gid, c.gid]))
        #expect(notices.last?.isFinal == true)
        #expect((notices.last?.batchID == firstNotice.batchID) == continuous)
        if continuous { #expect(notices.dropLast().allSatisfy { !$0.isFinal && $0.batchID == firstNotice.batchID }) }
    }

    @Test(arguments: [true, false], [true, false])
    func batchResumeHonorsOrderWithoutInterruptingActiveOrReorderingDisplay(_ ascending: Bool, _ selection: Bool) async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let a = fixture(101), b = fixture(102), outside = fixture(103)
        let completed = fixture(104), active = fixture(105), waiting = fixture(106)
        for (gallery, state, timestamp) in [
            (a, DownloadManager.stateNone, 10), (b, DownloadManager.stateFailed, 20),
            (outside, DownloadManager.stateNone, 30), (completed, DownloadManager.stateFinish, 40)
        ] {
            try store.insertDownload(DownloadTaskPersistence.record(for: .init(gallery: gallery, state: state),
                                                                    date: Date(timeIntervalSince1970: Double(timestamp))))
        }
        let gate = HeldTransfer(gid: active.gid)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { gallery, _, _ in
            if gallery.gid == active.gid { return gate }
            let transfer = HeldTransfer(gid: gallery.gid)
            Task { await transfer.allowReturn() }
            return transfer
        })
        let listener = RecordingListener()
        await manager.setListener(listener)
        #expect(await manager.startDownload(gallery: active) == .enqueued)
        await gate.waitUntilStarted()
        #expect(await manager.startDownload(gallery: waiting) == .enqueued)
        let displayed = await manager.getAllTasks().map(\.gallery.gid)

        let requested = selection ? [a.gid, completed.gid, b.gid, a.gid] : nil
        await manager.resumeBatch(gids: requested, ascending: ascending)
        #expect(await manager.getTaskState(gid: active.gid) == DownloadManager.stateDownload)
        #expect(await manager.getTaskState(gid: waiting.gid) == DownloadManager.stateWait)
        #expect(await manager.getTaskState(gid: completed.gid) == DownloadManager.stateFinish)
        #expect(await manager.getTaskState(gid: outside.gid) == (selection ? DownloadManager.stateNone : DownloadManager.stateWait))
        let forward = selection ? [a.gid, b.gid] : [outside.gid, b.gid, a.gid]
        let newTasks = ascending ? forward : Array(forward.reversed())

        await gate.allowReturn()
        await listener.waitUntilFinished(count: 2 + newTasks.count)
        let completions = await listener.completions.map(\.gid)
        let expected = !selection && !ascending
            ? [active.gid] + newTasks + [waiting.gid] : [active.gid, waiting.gid] + newTasks
        #expect(completions == expected)
        #expect(await manager.getAllTasks().map(\.gallery.gid) == displayed)
    }

    @Test func batchCommandsPreserveIneligibleStatesAndCompletedFiles() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("downloads.sqlite")
        let store = try EhDatabase(storageURL: databaseURL)
        let complete = fixture(41)
        let active = fixture(42)
        let waiting = fixture(43)
        let failed = fixture(44)
        let completeDirectory = root.appendingPathComponent(DownloadManager.galleryDirectoryName(
            gid: complete.gid, title: complete.bestTitle
        ))
        try FileManager.default.createDirectory(at: completeDirectory, withIntermediateDirectories: true)
        let imageURL = completeDirectory.appendingPathComponent("00000001.jpg")
        let original = Data([0xFF, 0xD8, 0xFF, 0xD9])
        try original.write(to: imageURL)
        for (gallery, state) in [(complete, DownloadManager.stateFinish), (failed, DownloadManager.stateFailed)] {
            let task = DownloadTask(gallery: gallery, label: "Test group", state: state)
            try store.insertDownload(DownloadTaskPersistence.record(for: task))
        }
        let transfer = HeldTransfer(gid: active.gid)
        let listener = RecordingListener()
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in transfer })
        await manager.setListener(listener)
        await manager.startDownload(gallery: active, label: "Active group")
        await transfer.waitUntilStarted()
        await manager.startDownload(gallery: waiting, label: "Waiting group")

        await manager.pauseDownload(gid: complete.gid)
        #expect(await manager.getTaskState(gid: complete.gid) == DownloadManager.stateFinish)
        await manager.resumeDownload(gid: complete.gid)
        await manager.pauseDownload(gid: failed.gid)
        await manager.resumeDownload(gid: active.gid)
        await manager.resumeDownload(gid: waiting.gid)

        let byID = await Dictionary(uniqueKeysWithValues: manager.getAllTasks().map { ($0.gallery.gid, $0) })
        #expect(byID[complete.gid]?.state == DownloadManager.stateFinish)
        #expect(byID[complete.gid]?.label == "Test group")
        #expect(byID[complete.gid]?.downloadedPages == 1)
        #expect(byID[failed.gid]?.state == DownloadManager.stateFailed)
        #expect(byID[waiting.gid]?.state == DownloadManager.stateWait)
        #expect(byID[active.gid]?.state == DownloadManager.stateDownload)
        #expect(await manager.getTaskState(gid: active.gid) == DownloadManager.stateDownload)
        #expect(try Data(contentsOf: imageURL) == original)
        #expect(try store.getDownload(gid: complete.gid)?.state == DownloadManager.stateFinish)
        #expect(try store.getDownload(gid: failed.gid)?.state == DownloadManager.stateFailed)

        await manager.pauseDownload(gid: waiting.gid)
        #expect(await manager.getTaskState(gid: waiting.gid) == DownloadManager.stateNone)
        #expect(try store.getDownload(gid: waiting.gid)?.label == "Waiting group")
        let restored = DownloadManager(database: try EhDatabase(storageURL: databaseURL), directory: root)
        #expect(await restored.getTaskState(gid: complete.gid) == DownloadManager.stateFinish)
        #expect(await restored.localGalleryDirectory(gid: complete.gid) != nil)
        #expect(await restored.getTaskState(gid: waiting.gid) == DownloadManager.stateNone)
        #expect(await restored.getTaskState(gid: failed.gid) == DownloadManager.stateFailed)

        // Keep even a broken candidate from starting a second transfer.
        await manager.pauseAllDownloads()
        await transfer.allowReturn()
    }

    @Test func startReportsCommittedStateWithoutDuplicatingOrChangingExistingTasks() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let active = fixture(51)
        let waiting = fixture(52)
        let paused = fixture(53)
        let failed = fixture(54)
        let finished = fixture(55)
        let imported = GalleryInfo(gid: -56, token: OfflineGallery.token, title: "Offline", pages: 1)
        let folder = root.appendingPathComponent(DownloadManager.galleryDirectoryName(
            gid: finished.gid, title: finished.bestTitle
        ))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = folder.appendingPathComponent("00000001.jpg")
        let bytes = Data([0xFF, 0xD8, 0xFF, 0xD9])
        try bytes.write(to: image)
        for (gallery, state) in [(paused, DownloadManager.stateNone), (failed, DownloadManager.stateFailed),
                                 (finished, DownloadManager.stateFinish), (imported, DownloadManager.stateFinish)] {
            try store.insertDownload(DownloadTaskPersistence.record(
                for: .init(gallery: gallery, label: "Original group", state: state)
            ))
        }
        let transfer = HeldTransfer(gid: active.gid)
        let factory = TransferSequence([transfer])
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in factory.take() })

        async let first = manager.startDownload(gallery: active, label: "First label")
        async let second = manager.startDownload(gallery: active, label: "First label")
        let requests = await [first, second]
        #expect(requests.filter { $0 == .enqueued }.count == 1)
        #expect(requests.filter { $0 == .alreadyDownloading }.count == 1)
        await transfer.waitUntilStarted()
        #expect(await manager.startDownload(gallery: active, label: "Ignored") == .alreadyDownloading)
        #expect(await manager.startDownload(gallery: waiting) == .enqueued)
        #expect(await manager.startDownload(gallery: waiting) == .alreadyWaiting)
        #expect(await manager.startDownload(gallery: paused, label: "Ignored") == .resumed)
        #expect(await manager.startDownload(gallery: failed, label: "Ignored") == .resumed)
        #expect(await manager.startDownload(gallery: paused) == .alreadyWaiting)
        #expect(await manager.startDownload(gallery: finished, label: "Ignored") == .alreadyFinished)
        #expect(await manager.startDownload(gallery: imported) == .offlineImport)
        let mismatched = GalleryInfo(gid: imported.gid, token: "other", title: "Other", pages: 1)
        #expect(await manager.startDownload(gallery: mismatched) == .offlineImport)
        #expect(await manager.getAllTasks().count == 6)
        #expect(try store.getDownload(gid: active.gid)?.label == "First label")
        for gallery in [paused, failed] {
            #expect(try store.getDownload(gid: gallery.gid)?.label == "Original group")
            #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateWait)
        }
        #expect(try store.getDownload(gid: finished.gid)?.state == DownloadManager.stateFinish)
        #expect(try store.getDownload(gid: imported.gid)?.state == DownloadManager.stateFinish)
        #expect(try Data(contentsOf: image) == bytes)
        await manager.pauseAllDownloads()
        await transfer.allowReturn()
    }

    @Test func rejectedDatabaseWritesDoNotReportEnqueueOrResume() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("downloads.sqlite")
        let store = try EhDatabase(storageURL: databaseURL)
        let paused = fixture(53)
        let new = fixture(54)
        try store.insertDownload(DownloadTaskPersistence.record(
            for: .init(gallery: paused, label: "Original group", state: DownloadManager.stateNone)
        ))
        var connection: OpaquePointer?
        try #require(sqlite3_open(databaseURL.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        try #require(sqlite3_exec(connection, """
            CREATE TRIGGER refuse_new BEFORE INSERT ON download
            BEGIN SELECT RAISE(ABORT, 'Synthetic registration failure'); END;
            CREATE TRIGGER refuse_resume BEFORE UPDATE OF state ON download
            BEGIN SELECT RAISE(ABORT, 'Synthetic state write failure'); END;
            """, nil, nil, nil) == SQLITE_OK)
        let transfer = HeldTransfer(gid: new.gid)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in transfer })

        #expect(await manager.startDownload(gallery: new) == .unavailable)
        #expect(await manager.startDownload(gallery: paused) == .unavailable)
        #expect(await manager.getAllTasks().map(\.gallery.gid) == [paused.gid])
        #expect(await manager.getTaskState(gid: paused.gid) == DownloadManager.stateNone)
        #expect(try store.getDownload(gid: new.gid) == nil)
        #expect(try store.getDownload(gid: paused.gid)?.state == DownloadManager.stateNone)
        #expect(await !transfer.hasStarted)
        // Drain even if a regressed candidate incorrectly starts the transfer.
        await manager.pauseAllDownloads()
        await transfer.allowReturn()
    }

    @Test func batchPauseAndResumeCommitAllRegisteredStatesOrNone() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("queue-commands.sqlite")
        let store = try EhDatabase(storageURL: databaseURL)
        let a = fixture(551), b = fixture(552)
        let transfer = HeldTransfer(gid: a.gid)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in transfer })
        #expect(await manager.startDownload(gallery: a) == .enqueued)
        await transfer.waitUntilStarted()
        #expect(await manager.startDownload(gallery: b) == .enqueued)

        var connection: OpaquePointer?
        try #require(sqlite3_open(databaseURL.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        try #require(sqlite3_exec(connection, """
            CREATE TRIGGER refuse_second_pause BEFORE UPDATE OF state ON download
            WHEN OLD.gid = \(b.gid) AND NEW.state = \(DownloadManager.stateNone)
            BEGIN SELECT RAISE(ABORT, 'Synthetic second pause failure'); END;
            """, nil, nil, nil) == SQLITE_OK)
        #expect(await manager.pauseBatch(gids: [a.gid, b.gid]) == .failed)
        #expect(await manager.pauseAllDownloads() == .failed)
        #expect(await manager.getTaskState(gid: a.gid) == DownloadManager.stateDownload)
        #expect(await manager.getTaskState(gid: b.gid) == DownloadManager.stateWait)
        for gallery in [a, b] {
            #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateWait)
        }

        try #require(sqlite3_exec(connection, "DROP TRIGGER refuse_second_pause", nil, nil, nil) == SQLITE_OK)
        #expect(await manager.pauseBatch(gids: [a.gid, b.gid]) == .applied(2))
        try #require(sqlite3_exec(connection, """
            CREATE TRIGGER refuse_second_resume BEFORE UPDATE OF state ON download
            WHEN OLD.gid = \(b.gid) AND NEW.state = \(DownloadManager.stateWait)
            BEGIN SELECT RAISE(ABORT, 'Synthetic second resume failure'); END;
            """, nil, nil, nil) == SQLITE_OK)

        #expect(await manager.resumeBatch(gids: [a.gid, b.gid], ascending: true) == .failed)
        for gallery in [a, b] {
            #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateNone)
            #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateNone)
        }
        try #require(sqlite3_exec(connection, "DROP TRIGGER refuse_second_resume", nil, nil, nil) == SQLITE_OK)
        #expect(await manager.resumeBatch(gids: [a.gid, b.gid], ascending: true) == .applied(2))
        for gallery in [a, b] {
            #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateWait)
        }
        #expect(await manager.pauseAllDownloads() == .applied(2))
        await transfer.allowReturn()
    }

    @Test func diskFullStopsTransferEvenWhenPauseCannotBePersisted() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("disk-full.sqlite")
        let store = try EhDatabase(storageURL: databaseURL)
        let gallery = fixture(553)
        let transfer = HeldTransfer(gid: gallery.gid)
        let listener = RecordingListener()
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in transfer })
        await manager.setListener(listener)
        #expect(await manager.startDownload(gallery: gallery) == .enqueued)
        await transfer.waitUntilStarted()

        var connection: OpaquePointer?
        try #require(sqlite3_open(databaseURL.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        try #require(sqlite3_exec(connection, """
            CREATE TRIGGER refuse_pause BEFORE UPDATE OF state ON download
            BEGIN SELECT RAISE(ABORT, 'Synthetic storage failure'); END;
            """, nil, nil, nil) == SQLITE_OK)
        await transfer.emitLateEvents()
        #expect(await listener.diskFullCount == 1)
        await manager.resumeAllWaiting()
        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateWait)
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateWait)
        try #require(sqlite3_exec(connection, "DROP TRIGGER refuse_pause", nil, nil, nil) == SQLITE_OK)
        #expect(await manager.pauseAllDownloads() == .applied(1))
        await transfer.allowReturn()
    }

    @Test(arguments: [false, true])
    func composedListenerReceivesFirstRecoveredTaskExactlyOnce(foreground: Bool) async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(557)
        try store.insertDownload(DownloadTaskPersistence.record(for: .init(gallery: gallery)))
        let transfer = HeldTransfer(gid: gallery.gid)
        let factory = TransferSequence([transfer])
        let listener = RecordingListener(beforeFinish: {
            #expect((try? store.getDownload(gid: gallery.gid)?.state) == DownloadManager.stateFinish)
        })
        let manager = DownloadManager(database: store, directory: root, listener: listener,
                                      isApplicationActive: { true }, makeTransfer: { _, _, _ in factory.take() })

        // Both lifecycle entries may arrive before the UI starts. Neither
        // waits for, asks for, or receives a notification-permission result.
        if foreground { await manager.recoverForegroundQueue() }
        else { await manager.resumeAllWaiting() }
        await transfer.waitUntilStarted()
        await manager.recoverForegroundQueue()
        await manager.resumeAllWaiting()
        await transfer.allowReturn()
        await listener.waitUntilFinished()
        #expect(await listener.started == [gallery.gid])
        #expect(await listener.finished == [gallery.gid])
        #expect(await listener.successes == [true])
    }

    @Test func rejectedCompletionPreservesPagesAndLetsTheNextDownloadFinish() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("completion.sqlite")
        let store = try EhDatabase(storageURL: databaseURL)
        let a = fixture(554), b = fixture(555)
        let first = HeldTransfer(gid: a.gid), next = HeldTransfer(gid: b.gid), retry = HeldTransfer(gid: a.gid)
        let factory = TransferSequence([first, next, retry])
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in factory.take() })
        // A reentrant callback must not reopen a terminal attempt as waiting.
        let listener = RecordingListener(beforeFinish: { await manager.pauseActiveIfNeeded() })
        await manager.setListener(listener)
        #expect(await manager.startDownload(gallery: a) == .enqueued)
        await first.waitUntilStarted()
        #expect(await manager.startDownload(gallery: b) == .enqueued)
        let page = manager.galleryDirectory(gid: a.gid, title: a.bestTitle).appendingPathComponent("00000001.png")
        let original = Data([17, 23])
        try FileManager.default.createDirectory(at: page.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: page)

        var connection: OpaquePointer?
        try #require(sqlite3_open(databaseURL.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        try #require(sqlite3_exec(connection, """
            CREATE TRIGGER refuse_first_completion BEFORE UPDATE OF state ON download
            WHEN OLD.gid = \(a.gid) AND NEW.state = \(DownloadManager.stateFinish)
            BEGIN SELECT RAISE(ABORT, 'Synthetic completion write failure'); END;
            """, nil, nil, nil) == SQLITE_OK)
        await first.allowReturn()
        await listener.waitUntilFinished()
        #expect(await listener.successes == [false])
        #expect(await manager.getTaskState(gid: a.gid) == DownloadManager.stateFailed)
        #expect(try store.getDownload(gid: a.gid)?.state == DownloadManager.stateWait)
        #expect(try Data(contentsOf: page) == original)
        let restored = DownloadManager(database: try EhDatabase(storageURL: databaseURL), directory: root)
        #expect(await restored.getTaskState(gid: a.gid) == DownloadManager.stateWait)
        #expect(await restored.getDownloadedPageCount(gid: a.gid) == 1)

        await next.allowReturn()
        await listener.waitUntilFinished(count: 2)
        #expect(await listener.finished == [a.gid, b.gid])
        #expect(await listener.successes == [false, true])
        #expect(try store.getDownload(gid: b.gid)?.state == DownloadManager.stateFinish)

        try #require(sqlite3_exec(connection, "DROP TRIGGER refuse_first_completion", nil, nil, nil) == SQLITE_OK)
        #expect(await manager.resumeDownload(gid: a.gid) == .applied(1))
        await retry.allowReturn()
        await listener.waitUntilFinished(count: 3)
        #expect(await listener.successes == [false, true, true])
        #expect(try store.getDownload(gid: a.gid)?.state == DownloadManager.stateFinish)
        #expect(try Data(contentsOf: page) == original)
    }

    @Test func readerSyncRetriesRegistrationAndReconcilesLocalReopenWithoutStartingTransfer() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("reader-sync.sqlite")
        let store = try EhDatabase(storageURL: databaseURL)
        var gallery = fixture(556)
        gallery.pages = 2
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in
            preconditionFailure("Reader sync must not start a whole-gallery download")
        })
        let dir = manager.galleryDirectory(gid: gallery.gid, title: gallery.bestTitle)
        let first = Data([7, 8]), last = Data([9, 10])
        let firstURL = dir.appendingPathComponent("00000001.png")
        let lastURL = dir.appendingPathComponent("00000002.png")
        var connection: OpaquePointer?
        try #require(sqlite3_open(databaseURL.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        try #require(sqlite3_exec(connection, """
            CREATE TRIGGER refuse_reader_insert BEFORE INSERT ON download
            BEGIN SELECT RAISE(ABORT, 'Synthetic registration failure'); END;
            """, nil, nil, nil) == SQLITE_OK)
        #expect(!(await manager.saveWhileReading(gallery: gallery, pageIndex: 0, data: first, extension: ".png")))
        #expect(await manager.getAllTasks().isEmpty)
        #expect(try store.getDownload(gid: gallery.gid) == nil)
        #expect(!FileManager.default.fileExists(atPath: dir.path))

        try #require(sqlite3_exec(connection, """
            DROP TRIGGER refuse_reader_insert;
            CREATE TRIGGER refuse_reader_completion BEFORE UPDATE OF state ON download
            WHEN NEW.state = \(DownloadManager.stateFinish)
            BEGIN SELECT RAISE(ABORT, 'Synthetic reader completion failure'); END;
            """, nil, nil, nil) == SQLITE_OK)
        #expect(await manager.saveWhileReading(gallery: gallery, pageIndex: 0, data: first, extension: ".png"))
        #expect(await manager.saveWhileReading(gallery: gallery, pageIndex: 1, data: last, extension: ".png"))
        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateNone)
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateNone)
        #expect(try Data(contentsOf: firstURL) == first)
        #expect(try Data(contentsOf: lastURL) == last)

        let reopened = DownloadManager(database: try EhDatabase(storageURL: databaseURL), directory: root)
        #expect(await reopened.readerLocalGalleryDirectory(gid: gallery.gid, token: "wrong") == nil)
        #expect(await reopened.readerLocalGalleryDirectory(gid: gallery.gid, token: gallery.token)?.path == dir.path)
        #expect(await reopened.getTaskState(gid: gallery.gid) == DownloadManager.stateNone)
        try #require(sqlite3_exec(connection, "DROP TRIGGER refuse_reader_completion", nil, nil, nil) == SQLITE_OK)
        let identity = await reopened.getAllTasks().first?.recordIdentity
        #expect(await reopened.readerLocalGalleryDirectory(gid: gallery.gid, token: gallery.token)?.path == dir.path)
        #expect(await reopened.getAllTasks().first?.recordIdentity == identity)
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateFinish)
        #expect(try Data(contentsOf: firstURL) == first)
        #expect(try Data(contentsOf: lastURL) == last)

        #expect(await reopened.deleteDownload(gid: gallery.gid, deleteFiles: false) == .deleted(1))
        #expect(await reopened.readerLocalGalleryDirectory(gid: gallery.gid, token: gallery.token) == nil)
        #expect(!(await reopened.saveWhileReading(gallery: gallery, pageIndex: 0, data: Data([66]), extension: ".png")))
        #expect(try Data(contentsOf: firstURL) == first)
        #expect(try store.getDownload(gid: gallery.gid) == nil)
    }

    @Test func rejectedDeletionKeepsEverySelectedRecordAndLocalPage() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("deletion.sqlite")
        let store = try EhDatabase(storageURL: databaseURL)
        let a = fixture(55), b = fixture(56)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in
            preconditionFailure("The offline deletion test must not start a transfer")
        })
        let bytes = Data([0x01, 0x02, 0x03])
        for gallery in [a, b] {
            try #require(await manager.saveWhileReading(gallery: gallery, pageIndex: 0, data: bytes, extension: ".png"))
        }
        let tasks = await manager.getAllTasks()
        let targets = Dictionary(uniqueKeysWithValues: tasks.map { ($0.gallery.gid, $0.recordIdentity) })
        let confirmedRoot = manager.finishedDeletionRoot
        let pageLocations = [a, b].map { gallery in
            root.appendingPathComponent(DownloadManager.galleryDirectoryName(gid: gallery.gid, title: gallery.bestTitle))
                .appendingPathComponent("00000001.png")
        }
        for path in pageLocations { try #require(Data(contentsOf: path) == bytes) }

        var connection: OpaquePointer?
        try #require(sqlite3_open(databaseURL.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        try #require(sqlite3_exec(connection, """
            CREATE TRIGGER refuse_second_delete BEFORE DELETE ON download WHEN OLD.gid = \(b.gid)
            BEGIN SELECT RAISE(ABORT, 'Synthetic deletion failure'); END;
            """, nil, nil, nil) == SQLITE_OK)

        #expect(await manager.deleteDownload(gid: b.gid, deleteFiles: true) == .failed)
        #expect(await manager.deleteConfirmedDownloads(matching: targets, in: confirmedRoot, withFiles: false) == .failed)
        #expect(await manager.deleteFinishedDownloads(matching: targets, in: confirmedRoot) == .failed)
        #expect(Set(try store.getAllDownloads().map(\.gid)) == [a.gid, b.gid])
        #expect(Dictionary(uniqueKeysWithValues: await manager.getAllTasks().map { ($0.gallery.gid, $0.recordIdentity) }) == targets)
        for path in pageLocations { #expect(try Data(contentsOf: path) == bytes) }

        try #require(sqlite3_exec(connection, "DROP TRIGGER refuse_second_delete", nil, nil, nil) == SQLITE_OK)
        #expect(await manager.deleteFinishedDownloads(matching: targets, in: confirmedRoot) == .deleted(2))
        #expect(try store.getAllDownloads().isEmpty)
        #expect(await manager.getAllTasks().isEmpty)
        for path in pageLocations { #expect(!FileManager.default.fileExists(atPath: path.path)) }
    }

    @Test func mixedDiskDeletionReportsIncompleteFilesAndKeepsRecoveryAvailable() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(storageURL: root.appendingPathComponent("deletion-test.sqlite"))
        let blocked = fixture(560), removed = fixture(561), missing = fixture(562)
        let manager = DownloadManager(database: store, directory: root)
        let bytes = Data([1, 2, 3])
        for gallery in [blocked, removed] {
            try #require(await manager.saveWhileReading(gallery: gallery, pageIndex: 0, data: bytes, extension: ".png"))
        }
        // Load the missing-folder record in the same manager without creating
        // a download file. Its absence is idempotent, not a failed deletion.
        try store.insertDownload(DownloadTaskPersistence.record(for: .init(gallery: missing, state: DownloadManager.stateFinish)))
        let reopened = DownloadManager(database: store, directory: root, removeGalleryDirectory: { directory in
            if directory.lastPathComponent.hasPrefix("\(blocked.gid)-") { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(at: directory)
        })
        let identities = Dictionary(uniqueKeysWithValues: await reopened.getAllTasks().map { ($0.gallery.gid, $0.recordIdentity) })
        try #require(identities.count == 3)
        #expect(await reopened.deleteConfirmedDownloads(matching: identities, in: reopened.finishedDeletionRoot, withFiles: true)
                == .filesRemain(recordsDeleted: 3, incompleteGalleries: 1))
        #expect(try store.getAllDownloads().isEmpty)
        let directory = reopened.galleryDirectory(gid: blocked.gid, title: blocked.bestTitle)
        #expect(try Data(contentsOf: directory.appendingPathComponent("00000001.png")) == bytes)
        #expect(!FileManager.default.fileExists(atPath: reopened.galleryDirectory(gid: removed.gid, title: removed.bestTitle).path))
        let info = try #require(SpiderInfoFile.read(from: directory))
        #expect(try await reopened.restoreRetainedDownload(info, from: directory))
        #expect(await reopened.registeredDownloadIDs() == [blocked.gid])
    }

    @Test func groupMoveRollsBackOnSecondWriteAndRejectsReplacedSelection() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("group-move.sqlite")
        let store = try EhDatabase(storageURL: databaseURL)
        try store.insertDownloadLabel("Target")
        let targetID = try #require(try store.getAllDownloadLabels().first?.id)
        let a = fixture(58), b = fixture(59)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in
            preconditionFailure("The group move test must never start a transfer")
        })
        let bytes = Data([0x01, 0x02])
        for gallery in [a, b] {
            try #require(await manager.saveWhileReading(gallery: gallery, pageIndex: 0, data: bytes, extension: ".png"))
        }
        let selection = Dictionary(uniqueKeysWithValues: await manager.getAllTasks().map { ($0.gallery.gid, $0.recordIdentity) })
        let initial = try #require(try store.getDownload(gid: a.gid))
        let pageURL = manager.galleryDirectory(gid: a.gid, title: a.bestTitle).appendingPathComponent("00000001.png")
        var connection: OpaquePointer?
        try #require(sqlite3_open(databaseURL.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        try #require(sqlite3_exec(connection, """
            CREATE TRIGGER refuse_second_move BEFORE UPDATE OF label ON download WHEN OLD.gid = \(b.gid)
            BEGIN SELECT RAISE(ABORT, 'Synthetic group assignment failure'); END;
            """, nil, nil, nil) == SQLITE_OK)
        #expect(await manager.moveDownloads(matching: selection, toGroupID: targetID) == .failed)
        #expect(try store.getAllDownloads().allSatisfy { $0.label == nil })
        #expect(await manager.getAllTasks().allSatisfy { $0.label == nil })
        #expect(try Data(contentsOf: pageURL) == bytes)
        try #require(sqlite3_exec(connection, "DROP TRIGGER refuse_second_move", nil, nil, nil) == SQLITE_OK)

        try await manager.renameLabel(id: targetID, from: "Target", to: "Renamed")
        #expect(await manager.moveDownloads(matching: selection, toGroupID: targetID) == .moved(2))
        let moved = try #require(try store.getDownload(gid: a.gid))
        #expect(moved.label == "Renamed" && moved.date == initial.date && moved.state == initial.state)
        #expect(try Data(contentsOf: pageURL) == bytes)
        try await manager.deleteLabel(id: targetID, expectedName: "Renamed")
        try store.insertDownloadLabel("Renamed")
        #expect(await manager.moveDownloads(matching: selection, toGroupID: targetID) == .missingDestination)

        let freshGroup = try #require(try store.getAllDownloadLabels().first?.id)
        #expect(await manager.deleteDownload(gid: b.gid, deleteFiles: true) == .deleted(1))
        try #require(await manager.saveWhileReading(gallery: b, pageIndex: 0, data: bytes, extension: ".png"))
        #expect(await manager.moveDownloads(matching: selection, toGroupID: freshGroup) == .staleSelection)
        #expect(try store.getAllDownloads().allSatisfy { $0.label == nil })
        #expect(await manager.getAllTasks().allSatisfy { $0.label == nil })
    }

    @Test func resumingFailedTaskKeepsItsGroupAndUsesTheQueue() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(47)
        let task = DownloadTask(gallery: gallery, label: "Original group", state: DownloadManager.stateFailed)
        try store.insertDownload(DownloadTaskPersistence.record(for: task))
        let transfer = HeldTransfer(gid: gallery.gid)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in transfer })
        let listener = RecordingListener()
        await manager.setListener(listener)
        await manager.resumeDownload(gid: gallery.gid)
        await transfer.waitUntilStarted()
        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateDownload)
        #expect(try store.getDownload(gid: gallery.gid)?.label == "Original group")
        await transfer.allowReturn()
        await listener.waitUntilFinished()
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateFinish)
    }

    @MainActor
    @Test(arguments: [ActivationOrder.foregroundAfterExpiration, .foregroundBeforeExpiration, .backgroundAgainBeforeDrain])
    func foregroundResumesExpiredAttemptAfterDrainButNotManualPause(order: ActivationOrder) async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = GalleryInfo(gid: 46, token: "neutral", title: "Partial fixture", pages: 2)
        let paused = fixture(47)
        let directory = root.appendingPathComponent(DownloadManager.galleryDirectoryName(
            gid: gallery.gid, title: gallery.bestTitle
        ))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let existingFile = directory.appendingPathComponent("00000001.jpg")
        let original = Data([0xFF, 0xD8, 0xFF, 0xD9])
        try original.write(to: existingFile)
        try store.insertDownload(DownloadTaskPersistence.record(
            for: .init(gallery: paused, label: "Manually paused", state: DownloadManager.stateNone)
        ))
        let old = HeldTransfer(gid: gallery.gid)
        let resumed = HeldTransfer(gid: gallery.gid)
        let factory = TransferSequence([old, resumed])
        let listener = RecordingListener()
        let activation = SimulatedActivation()
        let manager = DownloadManager(database: store, directory: root, isApplicationActive: {
            activation.isActive
        }, makeTransfer: { _, _, _ in factory.take() })
        await manager.setListener(listener)
        try store.insertDownload(DownloadTaskPersistence.record(
            for: .init(gallery: gallery, label: "Existing label", state: DownloadManager.stateNone)
        ))
        #expect(await manager.startDownload(gallery: gallery) == .resumed)
        await old.waitUntilStarted()

        if order != .foregroundAfterExpiration {
            activation.isActive = true
            await manager.recoverForegroundQueue() // No-op while the old attempt is active.
        }
        await manager.pauseActiveIfNeeded()

        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateWait)
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateWait)
        #expect(await !resumed.hasStarted)
        await old.emitLateEvents()
        #expect(await listener.progress == [])
        #expect(await listener.diskFullCount == 0)
        #expect(await listener.limitCount == 0)
        if order != .foregroundBeforeExpiration {
            activation.isActive = false
            await manager.recoverForegroundQueue() // Inactive must not request a restart.
            await old.allowReturn()
            try await Task.sleep(for: .milliseconds(50))
            #expect(await !resumed.hasStarted)
            activation.isActive = true
            await manager.recoverForegroundQueue()
        }
        await old.allowReturn()

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        while await !resumed.hasStarted && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(await resumed.hasStarted)
        #expect(await old.observedCancellation)
        #expect(await manager.getTaskState(gid: paused.gid) == DownloadManager.stateNone)
        #expect((await manager.getAllTasks()).first { $0.gallery.gid == gallery.gid }?.downloadedPages == 1)
        #expect(try Data(contentsOf: existingFile) == original)
        #expect(try store.getDownload(gid: gallery.gid)?.label == "Existing label")

        await resumed.allowReturn()
        await listener.waitUntilFinished()
        #expect(await listener.finished == [gallery.gid])
        #expect(try store.getDownload(gid: paused.gid)?.state == DownloadManager.stateNone)
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateFinish)
    }

    @Test func pausedAttemptCannotCompleteResumedSameGallery() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(42)
        let old = HeldTransfer(gid: gallery.gid)
        let resumed = HeldTransfer(gid: gallery.gid)
        let factory = TransferSequence([old, resumed])
        let listener = RecordingListener()
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in factory.take() })
        await manager.setListener(listener)

        await manager.startDownload(gallery: gallery)
        await old.waitUntilStarted()
        await manager.pauseDownload(gid: gallery.gid)
        await manager.resumeDownload(gid: gallery.gid)

        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateWait)
        #expect(await !resumed.hasStarted)
        await old.emitLateEvents()
        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateWait)
        #expect(await listener.progress == [])
        #expect(await listener.diskFullCount == 0)
        #expect(await listener.limitCount == 0)

        await old.allowReturn()
        await resumed.waitUntilStarted()
        #expect(await old.observedCancellation)
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateWait)
        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateDownload)
        #expect(await listener.finished == [])

        await resumed.allowReturn()
        await listener.waitUntilFinished()
        #expect(await !resumed.observedCancellation)
        #expect(await listener.finished == [gallery.gid])
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateFinish)
    }

    @Test(arguments: [false, true])
    func deferredDeletionReportsActualDiskOutcomeBeforeStartingQueuedSibling(_ blocksRemoval: Bool) async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(42)
        let sibling = fixture(43)
        let oldDirectory = root.appendingPathComponent(DownloadManager.galleryDirectoryName(
            gid: gallery.gid, title: gallery.bestTitle
        ))
        let old = HeldTransfer(gid: gallery.gid, lateWriteDirectory: oldDirectory)
        let next = HeldTransfer(gid: sibling.gid)
        let factory = TransferSequence([old, next])
        let listener = RecordingListener()
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in factory.take() },
                                      removeGalleryDirectory: { directory in
            if blocksRemoval { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(at: directory)
        })
        await manager.setListener(listener)

        await manager.startDownload(gallery: gallery)
        await old.waitUntilStarted()
        var changes = await manager.observeRegisteredDownloads().makeAsyncIterator()
        _ = await changes.next()
        let deletion = Task { await manager.deleteDownload(gid: gallery.gid, deleteFiles: true) }
        _ = await changes.next()
        await manager.startDownload(gallery: sibling)
        #expect(try store.getDownload(gid: gallery.gid) == nil)
        #expect(await !next.hasStarted)

        // The fake deliberately ignores cancellation once, as though an
        // already-issued write finished before the actor could retire it.
        await old.allowReturn()
        await next.waitUntilStarted()
        #expect(await old.observedCancellation)
        #expect(await old.didWriteLateFile)
        let expected: DownloadManager.DeletionOutcome = blocksRemoval
            ? .filesRemain(recordsDeleted: 1, incompleteGalleries: 1) : .deleted(1)
        #expect(await deletion.value == expected)
        #expect(FileManager.default.fileExists(atPath: oldDirectory.path) == blocksRemoval)
        #expect(await listener.finished == [])
        #expect(await listener.progress == [])
        #expect(await manager.getTaskState(gid: sibling.gid) == DownloadManager.stateDownload)

        await next.allowReturn()
        await listener.waitUntilFinished()
        #expect(await listener.finished == [sibling.gid])
        #expect(try store.getDownload(gid: sibling.gid)?.state == DownloadManager.stateFinish)
    }

    @Test func resumingNeverCountsTheSamePageTwice() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = GalleryInfo(gid: 45, token: "neutral", title: "Partial fixture", pages: 2)
        let dir = root.appendingPathComponent(DownloadManager.galleryDirectoryName(
            gid: gallery.gid, title: gallery.bestTitle
        ))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([1]).write(to: dir.appendingPathComponent("00000001.jpg"))
        let transfer = HeldTransfer(gid: gallery.gid)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in transfer })
        let listener = RecordingListener()
        await manager.setListener(listener)
        try store.insertDownload(DownloadTaskPersistence.record(
            for: .init(gallery: gallery, state: DownloadManager.stateNone)
        ))
        #expect(await manager.startDownload(gallery: gallery) == .resumed)
        await transfer.waitUntilStarted()
        #expect(await manager.getAllTasks().first?.downloadedPages == 1)
        await transfer.emitPageLoaded(0)
        #expect(await manager.getAllTasks().first?.downloadedPages == 1)
        await transfer.emitPageLoaded(1)
        await transfer.emitPageLoaded(1)
        #expect(await manager.getAllTasks().first?.downloadedPages == 2)
        await transfer.allowReturn()
        await listener.waitUntilFinished()
    }

    @Test(arguments: [1, 3])
    func addingOriginalAfterRecordOnlyDeletionMustNotCountRetainedSizedImage(pageCount: Int) async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(storageURL: root.appendingPathComponent("queue.sqlite"))
        var gallery = GalleryInfo(gid: 104, token: "neutral", title: "Retained download fixture", pages: pageCount)
        let oldState = pageCount == 1 ? DownloadManager.stateFinish : DownloadManager.stateNone
        let old = DownloadTask(gallery: gallery, state: oldState, quality: .x780)
        try store.insertDownload(DownloadTaskPersistence.record(for: old))
        let directory = root.appendingPathComponent(DownloadManager.galleryDirectoryName(
            gid: gallery.gid, title: gallery.bestTitle
        ))
        #expect(try DownloadFolderQuality.prepare(directory, quality: .x780))
        let oldImage = directory.appendingPathComponent("00000001.jpg")
        let oldBytes = Data([0xFF, 0xD8, 0x10, 0xFF, 0xD9])
        try oldBytes.write(to: oldImage)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in
            Issue.record("Conflicting retained pages must not reach the transfer.")
            return HeldTransfer(gid: 104)
        })

        await manager.deleteDownload(gid: gallery.gid, deleteFiles: false)
        #expect(await manager.startDownload(gallery: gallery, quality: .original) == .retainedFiles)
        let clean = fixture(105)
        let conflicts = await manager.retainedDownloadConflicts(galleries: [clean, gallery, gallery], quality: .original)
        #expect(conflicts.map(\.gid) == [gallery.gid])
        #expect(try store.getDownload(gid: clean.gid) == nil)
        gallery.pages = 0
        #expect(await manager.startDownload(gallery: gallery, quality: .original) == .retainedFiles)
        #expect(try Data(contentsOf: oldImage) == oldBytes)
        #expect(try store.getDownload(gid: gallery.gid) == nil)
        #expect(!(await manager.saveWhileReading(gallery: gallery, pageIndex: 1, data: oldBytes, extension: ".jpg")))

        let info = SpiderInfo(gid: gallery.gid, token: gallery.token, pages: pageCount)
        try SpiderInfoFile.write(info, to: directory)
        #expect(try await manager.restoreRetainedDownload(info, from: directory))
        #expect(await manager.getAllTasks().first?.quality == .x780)
        #expect(await manager.getAllTasks().first?.downloadedPages == 1)
        #expect(try store.getDownload(gid: gallery.gid)?.state == oldState)
    }

    @Test(arguments: [false, true])
    func newTaskReusesOnlyMatchingProvenPolicy(marked: Bool) async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(storageURL: root.appendingPathComponent("queue.sqlite"))
        let gallery = fixture(105)
        let dir = root.appendingPathComponent(DownloadManager.galleryDirectoryName(
            gid: gallery.gid, title: gallery.bestTitle
        ))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if marked { #expect(try DownloadFolderQuality.prepare(dir, quality: .x780)) }
        let page = dir.appendingPathComponent("00000001.jpg")
        let data = Data([0xFF, 0xD8, 0xFF, 0xD9])
        try data.write(to: page)
        let transfer = HeldTransfer(gid: gallery.gid)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, selected in
            #expect(selected == .x780)
            return transfer
        })
        if marked {
            try #require(await manager.startDownload(gallery: gallery, quality: .x780) == .enqueued)
            await transfer.waitUntilStarted()
            #expect(await manager.getAllTasks().first?.downloadedPages == 1)
            await manager.pauseDownload(gid: gallery.gid)
            await transfer.allowReturn()
        } else {
            #expect(await manager.startDownload(gallery: gallery, quality: .x780) == .retainedFiles)
            let info = SpiderInfo(gid: gallery.gid, token: gallery.token, pages: gallery.pages)
            try SpiderInfoFile.write(info, to: dir)
            #expect(try await manager.restoreRetainedDownload(info, from: dir))
            #expect(await manager.getAllTasks().first?.quality == nil)
            #expect(await manager.getAllTasks().first?.downloadedPages == 1)
        }
        #expect(try Data(contentsOf: page) == data)
    }

    @Test func replacementAfterConfirmedDiskDeletionUsesNewPolicyOnlyAfterDrain() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(106)
        let dir = root.appendingPathComponent(DownloadManager.galleryDirectoryName(
            gid: gallery.gid, title: gallery.bestTitle
        ))
        let old = HeldTransfer(gid: gallery.gid, lateWriteDirectory: dir)
        let new = HeldTransfer(gid: gallery.gid)
        let factory = TransferSequence([old, new])
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in factory.take() })
        try #require(await manager.startDownload(gallery: gallery, quality: .x780) == .enqueued)
        await old.waitUntilStarted()
        let page = dir.appendingPathComponent("00000001.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: page)
        var changes = await manager.observeRegisteredDownloads().makeAsyncIterator()
        _ = await changes.next()
        let deletion = Task { await manager.deleteDownload(gid: gallery.gid, deleteFiles: true) }
        _ = await changes.next()
        try #require(await manager.startDownload(gallery: gallery, quality: .original) == .enqueued)
        #expect(await !new.hasStarted)
        #expect(FileManager.default.fileExists(atPath: page.path))
        #expect(await manager.getDownloadedPageCount(gid: gallery.gid) == 0)
        #expect(await manager.localGalleryDirectory(gid: gallery.gid) == nil)
        let reopened = DownloadManager(database: store, directory: root)
        #expect(await reopened.getAllTasks().first?.downloadedPages == 0)
        #expect(await reopened.localGalleryDirectory(gid: gallery.gid) == nil)
        await old.allowReturn()
        #expect(await deletion.value == .deleted(1))
        await new.waitUntilStarted()
        #expect(await old.didWriteLateFile)
        #expect(await manager.getAllTasks().first?.downloadedPages == 0)
        #expect(DownloadFolderQuality.recorded(in: dir) == .original)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("00000001.jpg").path))
        await manager.pauseDownload(gid: gallery.gid)
        await new.allowReturn()
    }

    @Test(.timeLimit(.minutes(1)))
    func queueObservationsCoalesceToLatestStateAndDoNotDependOnRoute() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(108)
        let other = fixture(109)
        let held = HeldTransfer(gid: gallery.gid)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in held })
        var list = await manager.observeQueueChanges().makeAsyncIterator()
        var detail = await manager.observeQueueChanges().makeAsyncIterator()
        _ = await list.next()
        _ = await detail.next()
        #expect(await manager.getAllTasks().isEmpty)

        try #require(await manager.startDownload(gallery: gallery, quality: .original) == .enqueued)
        await held.waitUntilStarted()
        try #require(await manager.startDownload(gallery: other, quality: .original) == .enqueued)
        await manager.pauseAllDownloads()
        #expect(await list.next() != nil)
        #expect(await detail.next() != nil)
        let paused = await manager.getAllTasks()
        #expect(Set(paused.map { $0.gallery.gid }) == [gallery.gid, other.gid])
        #expect(paused.allSatisfy { $0.state == DownloadManager.stateNone })

        await manager.deleteDownload(gid: gallery.gid, deleteFiles: false)
        #expect(await list.next() != nil)
        #expect(await detail.next() != nil)
        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateInvalid)
        var reopened = await manager.observeQueueChanges().makeAsyncIterator()
        #expect(await reopened.next() != nil)
        #expect(await manager.getAllTasks().map { $0.gallery.gid } == [other.gid])
        await held.allowReturn()
    }

    @Test(.timeLimit(.minutes(1)))
    func registeredMembershipChangesOnlyOnCommittedAddsAndRemovals() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(116)
        let held = HeldTransfer(gid: gallery.gid)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in held })
        var changes = await manager.observeRegisteredDownloads().makeAsyncIterator()
        #expect(await changes.next() == 0)
        #expect(await manager.registeredDownloadIDs().isEmpty)

        try #require(await manager.startDownload(gallery: gallery, quality: .original) == .enqueued)
        await held.waitUntilStarted()
        #expect(await changes.next() == 1)
        #expect(await manager.registeredDownloadIDs() == [gallery.gid])

        // Pausing changes the queue presentation, not its registered membership.
        await manager.pauseAllDownloads()
        #expect(await manager.registeredDownloadIDs() == [gallery.gid])
        await manager.deleteDownload(gid: gallery.gid, deleteFiles: false)
        #expect(await changes.next() == 2)
        await held.allowReturn()
        #expect(await manager.registeredDownloadIDs().isEmpty)
        var reopened = await manager.observeRegisteredDownloads().makeAsyncIterator()
        #expect(await reopened.next() == 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func offlineStorageChangeFollowsRetiredRunnerDiskCleanup() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(107)
        let dir = root.appendingPathComponent(DownloadManager.galleryDirectoryName(
            gid: gallery.gid, title: gallery.bestTitle
        ))
        let old = HeldTransfer(gid: gallery.gid, lateWriteDirectory: dir)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in old })
        var observer = await manager.observeStorageChanges().makeAsyncIterator()
        let initial = await observer.next()
        try #require(await manager.startDownload(gallery: gallery, quality: .original) == .enqueued)
        await old.waitUntilStarted()
        let page = dir.appendingPathComponent("00000001.jpg")
        let bytes = Data([0xFF, 0xD8, 0xFF, 0xD9])
        try bytes.write(to: page)
        let downloads = await manager.getAllTasks()
        let task = try #require(downloads.first)
        var changes = await manager.observeRegisteredDownloads().makeAsyncIterator()
        _ = await changes.next()
        let deletion = Task {
            await manager.deleteConfirmedDownloads(matching: [gallery.gid: task.recordIdentity],
                                                   in: manager.finishedDeletionRoot, withFiles: true)
        }
        _ = await changes.next()
        #expect(await manager.getAllTasks().isEmpty)
        #expect(try Data(contentsOf: page).count == bytes.count)
        var interim = await manager.observeStorageChanges().makeAsyncIterator()
        #expect(await interim.next() == initial)

        await old.allowReturn()
        #expect(await deletion.value == .deleted(1))
        let afterCleanup = await observer.next()
        #expect(afterCleanup != nil && afterCleanup != initial)
        #expect(await interim.next() == afterCleanup)
        #expect(await old.didWriteLateFile)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func qualityIsSubmittedToTransferAndRetainedForExistingTasks() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("queue.sqlite")
        let store = try EhDatabase(storageURL: databaseURL)
        let gallery = fixture(123456)
        let firstTransfer = HeldTransfer(gid: gallery.gid)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, quality in
            #expect(quality == .x1280)
            return firstTransfer
        })
        #expect(await manager.startDownload(gallery: gallery, quality: .x1280) == .enqueued)
        await firstTransfer.waitUntilStarted()
        #expect(await manager.startDownload(gallery: gallery, quality: .x780) == .alreadyDownloading)
        #expect(!(await manager.saveWhileReading(gallery: gallery, pageIndex: 0, data: Data([1]), extension: ".jpg")))
        await manager.pauseAllDownloads()
        await firstTransfer.allowReturn()

        let secondTransfer = HeldTransfer(gid: gallery.gid)
        let restored = DownloadManager(database: try EhDatabase(storageURL: databaseURL), directory: root,
                                       makeTransfer: { _, _, quality in
            #expect(quality == .x1280)
            return secondTransfer
        })
        #expect(await restored.getAllTasks().first?.quality == .x1280)
        #expect(await restored.startDownload(gallery: gallery, quality: .original) == .resumed)
        await secondTransfer.waitUntilStarted()
        #expect(try store.getDownload(gid: gallery.gid)?.quality == "1280")
        await restored.pauseAllDownloads()
        await secondTransfer.allowReturn()
    }

    @Test func readerSyncCannotFinishAQueuedActiveOrDrainingDownload() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = GalleryInfo(gid: 81, token: "neutral", title: "First fixture", pages: 2)
        let queued = GalleryInfo(gid: 82, token: "neutral", title: "Second fixture", pages: 2)
        let activeTransfer = HeldTransfer(gid: gallery.gid)
        let queuedTransfer = HeldTransfer(gid: queued.gid)
        let factory = TransferSequence([activeTransfer, queuedTransfer])
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, quality in
            #expect(quality == nil, "Reader-created or older tasks have no explicit quality.")
            return factory.take()
        })
        let first = Data([0xFF, 0xD8, 1, 0xFF, 0xD9])
        let last = Data([0xFF, 0xD8, 2, 0xFF, 0xD9])
        for item in [gallery, queued] {
            #expect(await manager.saveWhileReading(gallery: item, pageIndex: 0, data: first, extension: ".jpg"))
        }
        let directory = try #require(await manager.getDownloadedGalleryDirectory(gid: gallery.gid))
        let lastURL = directory.appendingPathComponent("00000002.jpg")
        await manager.resumeDownload(gid: gallery.gid)
        await activeTransfer.waitUntilStarted()
        await manager.resumeDownload(gid: queued.gid)

        #expect(!(await manager.saveWhileReading(gallery: gallery, pageIndex: 1, data: last, extension: ".jpg")))
        #expect(!(await manager.saveWhileReading(gallery: queued, pageIndex: 1, data: last, extension: ".jpg")))
        #expect(!FileManager.default.fileExists(atPath: lastURL.path))
        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateDownload)
        #expect(await manager.getTaskState(gid: queued.gid) == DownloadManager.stateWait)
        #expect(await manager.getAllTasks().first { $0.gallery.gid == gallery.gid }?.canPause == true)

        await manager.pauseDownload(gid: gallery.gid)
        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateNone)
        #expect(!(await manager.saveWhileReading(gallery: gallery, pageIndex: 1, data: last, extension: ".jpg")))
        #expect(!FileManager.default.fileExists(atPath: lastURL.path))

        // Let the lane drain. The successor's start is a deterministic signal
        // that the paused gallery has relinquished the transfer slot.
        await activeTransfer.allowReturn()
        // Free this task if a broken baseline already marked it Finished.
        let successorState = await manager.getTaskState(gid: queued.gid)
        if successorState == DownloadManager.stateWait || successorState == DownloadManager.stateDownload {
            await queuedTransfer.waitUntilStarted()
        }
        #expect(await manager.saveWhileReading(gallery: gallery, pageIndex: 1, data: last, extension: ".jpg"))
        #expect(try Data(contentsOf: lastURL) == last)
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateFinish)
        await manager.pauseAllDownloads()
        await queuedTransfer.allowReturn()
    }

    @Test func cancelledReadingSyncDoesNotCreateAFileOrDownloadRecord() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(44)
        let manager = DownloadManager(database: store, directory: root, makeTransfer: { _, _, _ in
            fatalError("Reading sync must not start a transfer")
        })

        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await manager.saveWhileReading(
                gallery: gallery, pageIndex: 0, data: Data([1]), extension: ".jpg"
            )
        }.value
        #expect(!cancelled)
        #expect(try store.getDownload(gid: gallery.gid) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        #expect(await manager.saveWhileReading(
            gallery: gallery, pageIndex: 0, data: Data([1]), extension: ".jpg"
        ))
        #expect(try store.getDownload(gid: gallery.gid) != nil)
    }

    @Test func backgroundGrantWaitsForEveryTransferAndLeavesUserPauseAlone() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let first = fixture(961), second = fixture(962), paused = fixture(963)
        for (index, gallery) in [first, second, paused].enumerated() {
            try store.insertDownload(DownloadTaskPersistence.record(for: .init(
                gallery: gallery, state: gallery.gid == paused.gid ? DownloadManager.stateNone : DownloadManager.stateWait
            ), date: Date(timeIntervalSince1970: 100 - Double(index))))
        }
        let a = HeldTransfer(gid: first.gid), b = HeldTransfer(gid: second.gid)
        let factory = TransferSequence([a, b])
        let listener = RecordingListener()
        let manager = DownloadManager(database: store, directory: root, listener: listener,
                                      isApplicationActive: { false }, makeTransfer: { _, _, _ in factory.take() })
        let grant = Task { await manager.runPendingBackgroundDownloads() }
        await a.waitUntilStarted()
        #expect(await !manager.runPendingBackgroundDownloads())
        await a.allowReturn()
        await b.waitUntilStarted()
        #expect(await !manager.runPendingBackgroundDownloads())
        #expect(try store.getDownload(gid: first.gid)?.state == DownloadManager.stateFinish)
        await b.allowReturn()
        #expect(await grant.value)
        #expect(try store.getDownload(gid: second.gid)?.state == DownloadManager.stateFinish)
        #expect(await manager.getTaskState(gid: paused.gid) == DownloadManager.stateNone)
        #expect(await listener.started == [first.gid, second.gid])
    }

    @Test func cancelledBackgroundGrantNeverStartsWaitingWork() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(964)
        try store.insertDownload(DownloadTaskPersistence.record(for: .init(gallery: gallery)))
        let held = HeldTransfer(gid: gallery.gid)
        await held.allowReturn()
        let manager = DownloadManager(database: store, directory: root, isApplicationActive: { false },
                                      makeTransfer: { _, _, _ in held })
        let success = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await manager.runPendingBackgroundDownloads()
        }.value
        #expect(!success)
        #expect(await !held.hasStarted)
        #expect(await manager.getTaskState(gid: gallery.gid) == DownloadManager.stateWait)
    }

    @Test(arguments: [false, true])
    func expiringBackgroundGrantLeavesFilesAndDoesNotCancelForeground(foreground: Bool) async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(965)
        try store.insertDownload(DownloadTaskPersistence.record(for: .init(gallery: gallery)))
        let initial = HeldTransfer(gid: gallery.gid), resumed = HeldTransfer(gid: gallery.gid)
        let factory = TransferSequence([initial, resumed])
        let activation = await SimulatedActivation()
        let listener = RecordingListener()
        let manager = DownloadManager(database: store, directory: root, listener: listener,
                                      isApplicationActive: { activation.isActive },
                                      makeTransfer: { _, _, _ in factory.take() })
        let grant = Task { await manager.runPendingBackgroundDownloads() }
        await initial.waitUntilStarted()
        let page = manager.galleryDirectory(gid: gallery.gid, title: gallery.bestTitle).appendingPathComponent("00000001.png")
        let bytes = Data([7, 11, 23])
        // The engine creates the folder in download mode; this fake transfer does not.
        try FileManager.default.createDirectory(at: page.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: page)

        if foreground { await MainActor.run { activation.isActive = true } }
        grant.cancel()
        #expect(await !grant.value)
        #expect(await manager.getTaskState(gid: gallery.gid) ==
                (foreground ? DownloadManager.stateDownload : DownloadManager.stateWait))
        if !foreground {
            #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateWait)
            await MainActor.run { activation.isActive = true }
            await manager.recoverForegroundQueue()
        }
        await initial.allowReturn()
        if !foreground {
            await resumed.waitUntilStarted()
            await resumed.allowReturn()
        }
        await listener.waitUntilFinished()
        #expect(await initial.observedCancellation == !foreground)
        #expect(await listener.started == (foreground ? [gallery.gid] : [gallery.gid, gallery.gid]))
        #expect(try Data(contentsOf: page) == bytes)
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateFinish)
    }

    @Test func expirationDuringSettlementDoesNotStartNextBackgroundTransfer() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let first = fixture(966), next = fixture(967)
        for (index, gallery) in [first, next].enumerated() {
            try store.insertDownload(DownloadTaskPersistence.record(
                for: .init(gallery: gallery), date: Date(timeIntervalSince1970: 100 - Double(index))
            ))
        }
        let initial = HeldTransfer(gid: first.gid), queued = HeldTransfer(gid: next.gid)
        let settlement = HeldTransfer(gid: 0)
        let factory = TransferSequence([initial, queued])
        let listener = RecordingListener(beforeFinish: { await settlement.run { _ in } })
        let activation = await SimulatedActivation()
        let manager = DownloadManager(database: store, directory: root, listener: listener,
                                      isApplicationActive: { activation.isActive },
                                      makeTransfer: { _, _, _ in factory.take() })
        var storage = await manager.observeStorageChanges().makeAsyncIterator()
        _ = await storage.next()
        let grant = Task { await manager.runPendingBackgroundDownloads() }
        await initial.waitUntilStarted()
        await initial.allowReturn()
        await settlement.waitUntilStarted()
        #expect(try store.getDownload(gid: first.gid)?.state == DownloadManager.stateFinish)
        grant.cancel()
        #expect(await !grant.value)
        await settlement.allowReturn()
        _ = await storage.next()
        #expect(await manager.getTaskState(gid: next.gid) == DownloadManager.stateWait)
        #expect(await !queued.hasStarted)
        await MainActor.run { activation.isActive = true }
        await manager.recoverForegroundQueue()
        await queued.waitUntilStarted()
        await queued.allowReturn()
        await listener.waitUntilFinished(count: 2)
        #expect(await listener.successes == [true, true])
    }

    @Test func backgroundGrantReportsACommittedTransferFailure() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try EhDatabase(inMemory: true)
        let gallery = fixture(968)
        try store.insertDownload(DownloadTaskPersistence.record(for: .init(gallery: gallery)))
        let transfer = HeldTransfer(gid: gallery.gid, succeeds: false)
        await transfer.allowReturn()
        let manager = DownloadManager(database: store, directory: root, isApplicationActive: { false },
                                      makeTransfer: { _, _, _ in transfer })
        #expect(await !manager.runPendingBackgroundDownloads())
        #expect(try store.getDownload(gid: gallery.gid)?.state == DownloadManager.stateFailed)
        #expect(await manager.runPendingBackgroundDownloads()) // Failed rows aren't retried without user input.
    }

    /// 导入数据 lists Android's downloads as records (DownloadManager.addDownload): queued and
    /// downloading states reset to none, a missing label added. Android's DOWNLOADS table has
    /// no page count, so starting one looks it up first; without one it fails, retryable.
    @Test func importedDownloadsAreListedAndLookUpTheirPagesWhenStarted() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        // Not the in-memory store: that is the degraded fallback, which refuses imports.
        let db = try EhDatabase(storageURL: root.appendingPathComponent("library.sqlite"))
        let transfer = HeldTransfer(gid: 961)
        let factory = TransferSequence([transfer])
        let transferredPages = LockedValue(0)
        let manager = DownloadManager(database: db, directory: root, makeTransfer: { gallery, _, _ in
            transferredPages.set(gallery.pages)
            return factory.take()
        }, resolvePageCount: { gallery in
            guard gallery.gid == 961 else { throw CocoaError(.fileReadUnknown) }
            return 1
        })
        let listener = RecordingListener()
        await manager.setListener(listener)
        let queued = DownloadRecord(gid: 961, token: "neutral", title: "Imported queued",
                                    state: DownloadManager.stateWait, label: "Android")
        let running = DownloadRecord(gid: 962, token: "neutral", title: "Imported running",
                                     state: DownloadManager.stateDownload)
        try await manager.importAndroidData(AndroidData(downloads: [queued, running]), historyLimit: 100)
        let tasks = await manager.getAllTasks()
        #expect(Set(tasks.map(\.gallery.gid)) == [961, 962])
        #expect(tasks.allSatisfy { $0.state == DownloadManager.stateNone && $0.gallery.pages == 0 })
        #expect(try db.getAllDownloadLabels().map(\.label) == ["Android"])
        #expect(await manager.registeredDownloadIDs() == [961, 962])

        #expect(await manager.resumeDownload(gid: 961) == .applied(1))
        await transfer.waitUntilStarted()
        #expect(transferredPages.get() == 1)
        #expect(try db.getDownload(gid: 961)?.pages == 1)
        await transfer.allowReturn()
        await listener.waitUntilFinished(count: 1)
        #expect(try db.getDownload(gid: 961)?.state == DownloadManager.stateFinish)

        #expect(await manager.resumeDownload(gid: 962) == .applied(1))
        await listener.waitUntilFinished(count: 2)
        #expect(await listener.successes == [true, false])
        #expect(try db.getDownload(gid: 962)?.state == DownloadManager.stateFailed)
        #expect(await manager.getAllTasks().first { $0.gallery.gid == 962 }?.canResume == true)
    }

    /// 导出数据 writes each download's folder name, derived here, into DOWNLOAD_DIRNAME.
    @Test func exportNamesEachDownloadFolder() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try EhDatabase(inMemory: true)
        try db.insertDownload(DownloadTaskPersistence.record(for: .init(gallery: fixture(963), state: DownloadManager.stateFinish)))
        try db.insertDownload(DownloadTaskPersistence.record(for: .init(gallery: fixture(964), state: DownloadManager.stateNone)))
        try db.putDownloadDirname(gid: 964, dirname: "964-kept android name")
        let manager = DownloadManager(database: db, directory: root)
        let file = root.appendingPathComponent("export.db")
        try await manager.exportAndroidData(to: file)
        let data = try AndroidData(contentsOf: file)
        let names = Dictionary(uniqueKeysWithValues: data.downloadDirnames.map { ($0.gid, $0.dirname) })
        #expect(names == [963: DownloadManager.galleryDirectoryName(gid: 963, title: "Download fixture 963"),
                          964: "964-kept android name"])
    }

    private func fixture(_ gid: Int64) -> GalleryInfo {
        GalleryInfo(gid: gid, token: "neutral", title: "Download fixture \(gid)", pages: 1)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}

enum ActivationOrder: Sendable {
    case foregroundAfterExpiration, foregroundBeforeExpiration, backgroundAgainBeforeDrain
}

@MainActor
private final class SimulatedActivation {
    var isActive = false
}

private final class TransferSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var transfers: [HeldTransfer]
    init(_ transfers: [HeldTransfer]) { self.transfers = transfers }
    func take() -> HeldTransfer {
        lock.withLock { transfers.removeFirst() }
    }
}

private actor HeldTransfer: DownloadTransfer {
    private let gid: Int64
    private let lateWriteDirectory: URL?
    private let succeeds: Bool
    private var deliver: (@Sendable (SpiderEvent) async -> Void)?
    private var startedWaiter: CheckedContinuation<Void, Never>?
    private var returnWaiter: CheckedContinuation<Void, Never>?
    private var mayReturn = false
    private(set) var hasStarted = false
    private(set) var observedCancellation = false
    private(set) var didWriteLateFile = false

    init(gid: Int64, lateWriteDirectory: URL? = nil, succeeds: Bool = true) {
        self.gid = gid
        self.lateWriteDirectory = lateWriteDirectory
        self.succeeds = succeeds
    }

    func run(_ deliver: @escaping @Sendable (SpiderEvent) async -> Void) async {
        self.deliver = deliver
        hasStarted = true
        startedWaiter?.resume()
        startedWaiter = nil
        if !mayReturn { await withCheckedContinuation { returnWaiter = $0 } }
        observedCancellation = Task.isCancelled
        if let lateWriteDirectory {
            do {
                try FileManager.default.createDirectory(at: lateWriteDirectory, withIntermediateDirectories: true)
                try Data([1, 2, 3]).write(to: lateWriteDirectory.appendingPathComponent("00000001.jpg"))
                didWriteLateFile = true
            } catch {
                Issue.record("Failed to stage the deliberate late file")
            }
            await deliver(.pageSuccess(index: 0, finished: 1, downloaded: 1, total: 1))
        }
        // Android onFinish: every page finished, or one left over.
        await deliver(.finish(finished: succeeds ? 1 : 0, downloaded: 1, total: 1))
    }

    func waitUntilStarted() async {
        if !hasStarted { await withCheckedContinuation { startedWaiter = $0 } }
    }

    func allowReturn() {
        mayReturn = true
        returnWaiter?.resume()
        returnWaiter = nil
    }

    func emitPageLoaded(_ index: Int) async {
        await deliver?(.pageSuccess(index: index, finished: 0, downloaded: 0, total: 1))
    }

    func emitLateEvents() async {
        await deliver?(.pageSuccess(index: 0, finished: 1, downloaded: 1, total: 1))
        await deliver?(.get509(index: 0))
        await deliver?(.pageFailure(index: 0, error: .diskFull, finished: 1, downloaded: 2, total: 1))
    }
}

private actor RecordingListener: DownloadListener {
    private(set) var started: [Int64] = []
    private(set) var progress: [Int64] = []
    private(set) var finished: [Int64] = []
    private(set) var successes: [Bool] = []
    private(set) var diskFullCount = 0
    private(set) var limitCount = 0
    private(set) var completions: [(gid: Int64, batchID: UUID, isFinal: Bool)] = []
    private var finishWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    private let beforeFinish: @Sendable () async -> Void

    init(beforeFinish: @escaping @Sendable () async -> Void = {}) {
        self.beforeFinish = beforeFinish
    }

    func onDownloadStart(gid: Int64, title: String) { started.append(gid) }
    func onDownloadProgress(gid: Int64, title: String, downloaded: Int, total: Int, speed: Int64) {
        progress.append(gid)
    }
    func onDownloadFinish(gid: Int64, title: String, success: Bool, batchID: UUID, isBatchFinished: Bool) async {
        await beforeFinish()
        finished.append(gid)
        successes.append(success)
        completions.append((gid, batchID, isBatchFinished))
        let ready = finishWaiters.filter { $0.count <= finished.count }
        finishWaiters.removeAll { $0.count <= finished.count }
        for waiter in ready { waiter.continuation.resume() }
    }
    func on509Error() { limitCount += 1 }
    func onDiskFull() { diskFullCount += 1 }

    func waitUntilFinished(count: Int = 1) async {
        if finished.count < count { await withCheckedContinuation { finishWaiters.append((count, $0)) } }
    }
}

private final class LockedValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func set(_ newValue: Value) { lock.withLock { value = newValue } }
    func get() -> Value { lock.withLock { value } }
}
