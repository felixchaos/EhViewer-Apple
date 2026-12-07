@testable import EhDatabase
@testable import EhDownload
import Foundation
import Testing
import UserNotifications
@testable import ehviewer_apple

@MainActor
struct DownloadCompletionNotificationTests {
    @Test func stopFromNotificationPausesPersistedRunningAndWaitingWithoutAView() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try EhDatabase(inMemory: true)
        let entries = [(Int64(71), DownloadManager.stateDownload), (72, DownloadManager.stateWait),
                       (73, DownloadManager.stateFinish)]
        for (gid, state) in entries {
            try database.insertDownload(.init(gid: gid, token: "fixture", title: "Fixture \(gid)", state: state))
        }
        let queue = DownloadManager(database: database, directory: directory)
        var removed = [String]()
        let service = DownloadNotificationService(send: { _ in }, remove: { removed.append($0) },
                                                  pauseQueue: { await queue.pauseAllDownloads() })

        await service.handleAction("STOP_ALL", category: "DOWNLOADED", userInfo: [:])
        #expect(try database.getDownload(gid: 72)?.state == DownloadManager.stateWait)
        #expect(removed.isEmpty)

        await service.handleAction("STOP_ALL", category: "DOWNLOADING", userInfo: [:])
        #expect(try database.getDownload(gid: 71)?.state == DownloadManager.stateNone)
        #expect(try database.getDownload(gid: 72)?.state == DownloadManager.stateNone)
        #expect(try database.getDownload(gid: 73)?.state == DownloadManager.stateFinish)
        #expect(removed == ["ehviewer.downloading"])
    }

    @Test func failedNotificationPauseDoesNotDismissProgress() async {
        var removed = [String]()
        let service = DownloadNotificationService(send: { _ in }, remove: { removed.append($0) },
                                                  pauseQueue: { .failed })
        await service.handleAction("STOP_ALL", category: "DOWNLOADING", userInfo: [:])
        #expect(removed.isEmpty)
    }

    @Test func newBatchDoesNotCountEarlierCompletedItemsOrDismissTheirNotification() {
        var sent = [UNNotificationRequest]()
        var removed = [String]()
        let service = DownloadNotificationService(send: { sent.append($0) }, remove: { removed.append($0) })

        service.onDownloadFinish(gid: 71, title: "Fixture A", success: true, batchID: UUID(), isBatchFinished: false)
        #expect(sent.last?.content.body == "Fixture A")
        service.onDownloadFinish(gid: 73, title: "Fixture C", success: true, batchID: UUID(), isBatchFinished: true)

        #expect(sent.map { $0.content.body } == ["Fixture A", "Fixture C"])
        #expect(sent.map { $0.content.subtitle } == ["", ""])
        #expect(!removed.contains("ehviewer.downloaded"))
        service.clearCompletedItems()
        #expect(removed.last == "ehviewer.downloaded")
    }

    @Test func uninterruptedBatchStillAggregatesSuccessAndFailure() {
        var sent = [UNNotificationRequest]()
        let service = DownloadNotificationService(send: { sent.append($0) }, remove: { _ in })
        let batch = UUID()
        service.onDownloadFinish(gid: 71, title: "Fixture A", success: true, batchID: batch, isBatchFinished: false)
        service.onDownloadFinish(gid: 72, title: "Fixture B", success: false, batchID: batch, isBatchFinished: true)
        #expect(sent.last?.content.body == "1 个成功，1 个失败")
        #expect(sent.last?.content.subtitle == "✓ Fixture A\n✗ Fixture B")
    }
}
