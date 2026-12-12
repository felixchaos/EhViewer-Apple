import Foundation
import Testing
import EhModels
@testable import EhDatabase
@testable import EhDownload

struct DownloadTimeOrderTests {
    private func task(_ gid: Int64, _ seconds: TimeInterval) -> DownloadTask {
        DownloadTask(gallery: GalleryInfo(gid: gid, token: "t", title: "\(gid)"),
                     createdAt: Date(timeIntervalSince1970: seconds))
    }

    @Test func defaultListIsNewestFirstAndTiesKeepQueueOrder() {
        let tasks = [task(1, 10), task(2, 30), task(3, 10), task(4, 20)]
        #expect(DownloadTimeOrder.newestFirst(tasks).map(\.gallery.gid) == [2, 4, 1, 3])
    }

    /// onMoveItem: the dragged row lands on the drop row's place and the rows between shift.
    @Test func moveTakesOnlyTheRowsBetweenStartAndDrop() {
        let shown: [Int64] = [1, 2, 3, 4, 5]
        #expect(DownloadTimeOrder.moved(2, to: 4, in: shown) == [3, 4, 2])
        #expect(DownloadTimeOrder.moved(4, to: 1, in: shown) == [4, 1, 2, 3])
        #expect(DownloadTimeOrder.moved(2, to: 2, in: shown) == nil)
        #expect(DownloadTimeOrder.moved(2, to: 9, in: shown) == nil)
    }

    /// EhDB.moveDownloadInfo: the rows trade the times they hold; a hidden row between them
    /// keeps its own, and ties are broken so the order survives a reload.
    @Test func timesStayInPlaceAndTheRowsTakeThemInTheirNewOrder() {
        let current: [Int64: Date] = [51: .init(timeIntervalSince1970: 300), 52: .init(timeIntervalSince1970: 200),
                                      53: .init(timeIntervalSince1970: 100)]
        let times = DownloadTimeOrder.times(for: [53, 51], current: current)
        #expect(times == [53: Date(timeIntervalSince1970: 300), 51: Date(timeIntervalSince1970: 100)])
        let tied = DownloadTimeOrder.times(for: [2, 1], current: [1: .init(timeIntervalSince1970: 5),
                                                                  2: .init(timeIntervalSince1970: 5)])
        #expect(tied[2]! > tied[1]!)
    }

    @Test func legacyOrderKeepsUnknownRowsInTheirSlots() {
        let natural: [Int64] = [88, 1, 9, 2, 8, 3, 7, 4]
        let saved: [Int64] = [2, 9, 3, 8, 1, 7, 4, 99]
        #expect(DownloadTimeOrder.legacyArrangement(saved, natural: natural) == [88, 2, 9, 3, 8, 1, 7, 4])
        #expect(DownloadTimeOrder.legacyArrangement([], natural: natural) == natural)
    }

    @Test func reorderPersistsTheTimesAndLeavesTheQueue() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("time-order-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let storage = root.appendingPathComponent("db.sqlite")
        let database = try EhDatabase(storageURL: storage)
        for (gid, seconds) in [(Int64(51), 300.0), (52, 200), (53, 100)] {
            try database.insertDownload(.init(gid: gid, token: "t", title: "\(gid)", pages: 1,
                                              state: DownloadManager.stateFinish,
                                              date: Date(timeIntervalSince1970: seconds)))
        }
        let library = root.appendingPathComponent("library", isDirectory: true)
        let manager = DownloadManager(database: database, directory: library)
        let queue = await manager.getAllTasks().map(\.gallery.gid)
        try await manager.reorderDownloads([53, 51])
        #expect(await manager.getAllTasks().map(\.gallery.gid) == queue)
        #expect(DownloadTimeOrder.newestFirst(await manager.getAllTasks()).map(\.gallery.gid) == [53, 52, 51])
        let reopened = DownloadManager(database: try EhDatabase(storageURL: storage), directory: library)
        #expect(DownloadTimeOrder.newestFirst(await reopened.getAllTasks()).map(\.gallery.gid) == [53, 52, 51])
    }
}
