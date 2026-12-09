import Foundation
import Testing
@testable import EhSpider

private actor PreviewTrace {
    private(set) var requests: [Int] = []

    func load(_ page: Int) async throws -> [Int: String] {
        requests.append(page)
        try await Task.sleep(for: .milliseconds(150))
        return [page * 20: "fixture"]
    }
}

@Suite struct DownloadPreviewRequestsTests {
    @Test func simultaneousPagesInTheSamePreviewGroupShareOneRequest() async throws {
        let pool = PreviewBatchRequests<Int>()
        let trace = PreviewTrace()
        async let first = pool.load(key: 0) { try await trace.load(0) }
        async let second = pool.load(key: 0) { try await trace.load(0) }
        async let third = pool.load(key: 1) { try await trace.load(1) }
        let (a, b, c) = try await (first, second, third)
        #expect(a == [0: "fixture"])
        #expect(b == a)
        #expect(c == [20: "fixture"])
        #expect(await trace.requests.sorted() == [0, 1])
    }

    @Test func cancelledPreviewIsNotReusedOnResume() async throws {
        let pool = PreviewBatchRequests<Int>()
        let trace = PreviewTrace()
        let batch = Task { try await pool.load(key: 0) { try await trace.load(0) } }
        for _ in 0..<100 where await trace.requests.isEmpty {
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await trace.requests == [0])
        batch.cancel()
        do {
            _ = try await batch.value
            Issue.record("Retired download retained its preview result")
        } catch is CancellationError {}
        let resumed = try await pool.load(key: 0) { try await trace.load(0) }
        #expect(resumed == [0: "fixture"])
        #expect(await trace.requests == [0, 0])
    }

    @Test func retiredReaderRejectsLateJoinsAndNewReaderLoadsFresh() async throws {
        let pool = PreviewBatchRequests<Int>()
        let trace = PreviewTrace()
        let old = Task { try await pool.load(key: 0) { try await trace.load(0) } }
        for _ in 0..<100 where await trace.requests.isEmpty {
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await trace.requests == [0])
        await pool.retire()
        do {
            _ = try await old.value
            Issue.record("An old reader kept its preview result")
        } catch is CancellationError {}
        do {
            _ = try await pool.load(key: 0) {
                Issue.record("A retired request scope started new work")
                return [:]
            }
            Issue.record("A retired request scope accepted a wait")
        } catch is CancellationError {}
        let nextScope = PreviewBatchRequests<Int>()
        let new = try await nextScope.load(key: 0) { [0: "new"] }
        #expect(new == [0: "new"])
    }

    @Test func failedPreviewCanBeRequestedAgain() async throws {
        let pool = PreviewBatchRequests<Int>()
        do {
            _ = try await pool.load(key: 0) { throw URLError(.timedOut) }
            Issue.record("A transport error was lost")
        } catch let error as URLError {
            #expect(error.code == .timedOut)
        }
        let fresh = try await pool.load(key: 0) { [0: "fresh"] }
        #expect(fresh == [0: "fresh"])
    }

    #if DEBUG
    @Test func cancelledPageDoesNotCancelItsPeer() async throws {
        let pool = PreviewBatchRequests<Int>()
        let response = HeldPreviewResponse()
        let first = Task { try await pool.load(key: 0) { await response.read() } }
        await response.waitUntilStarted()
        let peer = Task {
            try await pool.load(key: 0) {
                Issue.record("Overlapping waiter started another request")
                return [:]
            }
        }
        for _ in 0..<250 where await pool.activeWaiterCount(for: 0) != 2 {
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await pool.activeWaiterCount(for: 0) == 2)
        first.cancel()
        for _ in 0..<250 where await pool.activeWaiterCount(for: 0) != 1 {
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await pool.activeWaiterCount(for: 0) == 1)
        await response.finish()
        let retained = try await peer.value
        #expect(retained == [0: "retained"])
        do {
            _ = try await first.value
            Issue.record("A cancelled page received a preview result")
        } catch is CancellationError {}
    }
    #endif
}

#if DEBUG
private actor HeldPreviewResponse {
    private var start: CheckedContinuation<Void, Never>?
    private var held: CheckedContinuation<[Int: String], Never>?

    func waitUntilStarted() async {
        if held == nil { await withCheckedContinuation { start = $0 } }
    }

    func read() async -> [Int: String] {
        await withCheckedContinuation {
            held = $0
            start?.resume()
            start = nil
        }
    }

    func finish() {
        held?.resume(returning: [0: "retained"])
        held = nil
    }
}
#endif
