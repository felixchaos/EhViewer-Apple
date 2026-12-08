import Foundation
import Testing
@testable import ehviewer_apple

@MainActor
struct ReaderCacheMaintenanceTests {
    @Test func mountedScreensShareOneMeasurementAndCanRefreshAfterItSettles() async throws {
        let disk = DiskGate()
        let store = disk.makeStore()
        var work = disk.events.stream.makeAsyncIterator()
        store.requestMeasurement()
        store.requestMeasurement()
        let first = try #require(await work.next())
        #expect(first.operation == .measure)
        store.requestMeasurement()
        first.finish(56)
        await store.waitForIdle()
        #expect(store.usage == .bytes(56))
        #expect(disk.operations == [.measure])

        store.requestMeasurement()
        let later = try #require(await work.next())
        later.finish(23)
        await store.waitForIdle()
        #expect(store.usage == .bytes(23))
        #expect(disk.operations == [.measure, .measure])
    }

    @Test func clearSupersedesStaleMeasurementAndUsesOnePendingCapacityChange() async throws {
        let disk = DiskGate()
        let store = disk.makeStore()
        var work = disk.events.stream.makeAsyncIterator()
        store.requestMeasurement()
        let stale = try #require(await work.next())
        store.requestClear()
        store.requestClear()
        store.capacityDidChange()
        store.capacityDidChange()
        #expect(store.clearStatus == .clearing)
        stale.finish(393)

        let clear = try #require(await work.next())
        #expect(clear.operation == .clear)
        #expect(store.usage == .loading)
        store.requestMeasurement()
        clear.finish(0)
        let currentTrim = try #require(await work.next())
        #expect(currentTrim.operation == .trim)
        #expect(store.usage == .loading)
        currentTrim.finish(12)
        await store.waitForIdle()
        #expect(store.usage == .bytes(12))
        #expect(store.clearStatus == .idle)
        #expect(disk.clearNotices == 1)
        #expect(disk.operations == [.measure, .clear, .trim])
    }

    @Test func failedClearReportsPartialBytesAndSuccessfulRetryReadsNewBytesInsteadOfZero() async throws {
        let disk = DiskGate()
        let store = disk.makeStore()
        var work = disk.events.stream.makeAsyncIterator()
        store.requestClear()
        let failed = try #require(await work.next())
        failed.finish(nil)
        let partial = try #require(await work.next())
        partial.finish(24)
        await store.waitForIdle()
        #expect(store.usage == .bytes(24))
        #expect(store.clearStatus == .failed)
        #expect(disk.clearNotices == 0)

        store.requestMeasurement()
        let fresh = try #require(await work.next())
        fresh.finish(26)
        await store.waitForIdle()
        #expect(store.usage == .bytes(26))
        #expect(store.clearStatus == .failed)

        store.requestClear()
        let retry = try #require(await work.next())
        retry.finish(0)
        let concurrentWrite = try #require(await work.next())
        concurrentWrite.finish(5)
        await store.waitForIdle()
        #expect(store.usage == .bytes(5))
        #expect(store.clearStatus == .idle)
        #expect(disk.clearNotices == 1)
        #expect(disk.operations == [.clear, .measure, .measure, .clear, .measure])
    }

    @Test func multipleLimitEditsCoalesceAndAnOlderTrimCannotPublishUsage() async throws {
        let disk = DiskGate()
        let store = disk.makeStore()
        var work = disk.events.stream.makeAsyncIterator()
        store.capacityDidChange()
        let old = try #require(await work.next())
        #expect(old.operation == .trim)
        store.capacityDidChange()
        store.capacityDidChange()
        store.capacityDidChange()
        old.finish(17)
        let current = try #require(await work.next())
        #expect(current.operation == .trim)
        #expect(store.usage == .loading)
        current.finish(6)
        await store.waitForIdle()
        #expect(store.usage == .bytes(6))
        #expect(disk.operations == [.trim, .trim])
    }

    @MainActor private final class DiskGate {
        enum Operation { case clear, measure, trim }
        struct Request {
            let operation: Operation
            let finish: @Sendable (Int64?) -> Void
        }

        let events = AsyncStream<Request>.makeStream()
        private(set) var operations: [Operation] = []
        private(set) var clearNotices = 0

        func makeStore() -> ReaderCacheMaintenance {
            ReaderCacheMaintenance(
                measure: { await self.perform(.measure) },
                trim: { await self.perform(.trim) },
                clear: {
                    guard await self.perform(.clear) != nil else { throw CocoaError(.fileWriteNoPermission) }
                },
                didClear: { self.clearNotices += 1 }
            )
        }

        private func perform(_ operation: Operation) async -> Int64? {
            operations.append(operation)
            return await withCheckedContinuation { continuation in
                events.continuation.yield(Request(operation: operation, finish: { continuation.resume(returning: $0) }))
            }
        }
    }
}
