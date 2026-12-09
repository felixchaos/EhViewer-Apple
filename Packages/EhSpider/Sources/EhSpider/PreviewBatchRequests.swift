import Foundation

/// A preview document yields several page tokens. One active request per key,
/// regardless of how many independently owned pages are waiting for it.
public actor PreviewBatchRequests<Key: Hashable & Sendable> {
    private struct Flight {
        let id = UUID()
        let task: Task<[Int: String], Error>
        var waiters: Set<UUID>
    }

    private var flights: [Key: Flight] = [:]
    private var retired = false

    public init() {}

    public func load(
        key: Key, request: @escaping @Sendable () async throws -> [Int: String]
    ) async throws -> [Int: String] {
        try Task.checkCancellation()
        guard !retired else { throw CancellationError() }
        let waiter = UUID()
        var flight = flights[key] ?? Flight(task: Task { try await request() }, waiters: [])
        flight.waiters.insert(waiter)
        flights[key] = flight
        let id = flight.id
        let work = flight.task

        defer { release(waiter, key: key, flight: id, cancelIfUnused: false) }
        let tokens = try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            Task { await self.release(waiter, key: key, flight: id, cancelIfUnused: true) }
        }
        try Task.checkCancellation()
        guard !retired else { throw CancellationError() }
        return tokens
    }

    /// End a reader's request scope. A later reader owns a different pool.
    public func retire() {
        retired = true
        for flight in flights.values { flight.task.cancel() }
        flights.removeAll()
    }

    #if DEBUG
    func activeWaiterCount(for key: Key) -> Int { flights[key]?.waiters.count ?? 0 }
    #endif

    private func release(_ waiter: UUID, key: Key, flight id: UUID, cancelIfUnused: Bool) {
        guard var flight = flights[key], flight.id == id, flight.waiters.remove(waiter) != nil else { return }
        if flight.waiters.isEmpty {
            flights.removeValue(forKey: key)
            if cancelIfUnused { flight.task.cancel() }
        } else {
            flights[key] = flight
        }
    }
}
