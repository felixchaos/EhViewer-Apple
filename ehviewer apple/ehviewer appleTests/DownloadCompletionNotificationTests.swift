@testable import EhDatabase
@testable import EhDownload
import Foundation
import Testing
import UserNotifications
@testable import ehviewer_apple

@MainActor
struct DownloadCompletionNotificationTests {
    @Test func targetWaitsForItsOwnActiveWindowAndReadyWorkspace() {
        let inbox = DownloadNotificationInbox()
        let a = DownloadNotificationWindowContext(sceneID: "A", isActive: true, acceptsUntargeted: true)
        let b = DownloadNotificationWindowContext(sceneID: "B", isActive: true, acceptsUntargeted: false)
        let backgroundB = DownloadNotificationWindowContext(sceneID: "B", isActive: false, acceptsUntargeted: false)
        inbox.receive(category: "DOWNLOADING", userInfo: ["gid": Int64(71)], targetSceneID: "B")
        #expect(inbox.take(for: a, isReady: true) == nil)
        #expect(inbox.take(for: backgroundB, isReady: true) == nil)
        #expect(inbox.take(for: b, isReady: false) == nil)
        #expect(inbox.pending.count == 1)
        #expect(inbox.take(for: b, isReady: true) == .task(71))
        #expect(inbox.take(for: b, isReady: true) == nil)
    }

    @Test func coldFallbackDoesNotStealOtherScenesRequestsAndOnlyDeliversOnce() {
        let inbox = DownloadNotificationInbox()
        let ambiguous = DownloadNotificationWindowContext(sceneID: "A", isActive: true, acceptsUntargeted: false)
        let foreground = DownloadNotificationWindowContext(sceneID: "A", isActive: true, acceptsUntargeted: true)
        let macBackground = DownloadNotificationWindowContext(sceneID: nil, isActive: false, acceptsUntargeted: true)
        inbox.receive(category: "DOWNLOADED", userInfo: ["action": "open_downloads"])
        inbox.receive(category: "DOWNLOADING", userInfo: ["gid": Int64(72)], targetSceneID: "B")
        inbox.receive(category: "DOWNLOADING", userInfo: ["gid": Int64(73)], targetSceneID: "C")
        #expect(inbox.take(for: ambiguous, isReady: true) == nil)
        #expect(inbox.take(for: macBackground, isReady: true) == nil)
        #expect(inbox.take(for: foreground, isReady: true) == .list)
        #expect(inbox.take(for: foreground, isReady: true) == nil)
        inbox.discard(sceneIDs: ["B"])
        #expect(inbox.pending.map(\.destination) == [.task(73)])
    }

    @Test func newestEligibleResponseWinsWithoutErasingUnrelatedWindow() {
        let inbox = DownloadNotificationInbox()
        let a = DownloadNotificationWindowContext(sceneID: "A", isActive: true, acceptsUntargeted: true)
        inbox.receive(category: "DOWNLOADING", userInfo: ["gid": Int64(74)], targetSceneID: "B")
        inbox.receive(category: "DOWNLOADED", userInfo: ["action": "open_downloads"])
        inbox.receive(category: "DOWNLOADING", userInfo: ["gid": Int64(75)], targetSceneID: "A")
        inbox.receive(category: "DOWNLOADING", userInfo: ["gid": Int64(76)], targetSceneID: "A")
        #expect(inbox.take(for: a, isReady: true) == .task(76))
        #expect(inbox.take(for: a, isReady: true) == nil)
        #expect(inbox.pending.map(\.destination) == [.task(74)])
    }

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
        #expect(sent.last?.content.body == "1 项下载成功，1 项下载失败")
        #expect(sent.last?.content.subtitle == "✓ Fixture A\n✗ Fixture B")
    }
}
