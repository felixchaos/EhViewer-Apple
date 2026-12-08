import Foundation

/// One admission policy for synchronous bitmap work. Reader and thumbnail pools
/// have independent budgets, so a grid cannot queue ahead of the open page.
/// Queued requests don't allocate pixels. An already-started decode keeps its
/// permit until ImageIO returns, even after its consumer no longer wants the result.
@MainActor
final class BitmapDecodeAdmission<Output: Sendable> {
    private struct Request {
        let id: UUID
        let owner: UUID?
        let item: Int
        var preferred: Bool
        let cancellation: Cancellation
        let operation: @Sendable () -> Output?
        let result: CheckedContinuation<Output?, Never>
    }

    private struct Running {
        let speculative: Bool
        let worker: Task<Output?, Never>
    }

    private nonisolated final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        nonisolated(unsafe) private var cancelled = false
        nonisolated var isCancelled: Bool { lock.withLock { cancelled } }
        nonisolated func cancel() { lock.withLock { cancelled = true } }
    }

    private let capacity: Int
    private let speculativeLimit: Int
    private var waiting: [Request] = []
    private var running: [UUID: Running] = [:]

    init(capacity: Int) {
        self.capacity = max(1, capacity)
        self.speculativeLimit = max(1, capacity - 1)
    }

    func prioritize(_ items: Set<Int>, owner: UUID) {
        for i in waiting.indices where waiting[i].owner == owner {
            waiting[i].preferred = items.contains(waiting[i].item)
        }
        drain()
    }

    func decode(
        owner: UUID? = nil, item: Int = 0, preferred: Bool = true,
        operation: @escaping @Sendable () -> Output?
    ) async -> Output? {
        guard !Task.isCancelled else { return nil }
        let id = UUID()
        let cancellation = Cancellation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { result in
                waiting.append(Request(id: id, owner: owner, item: item, preferred: preferred,
                                       cancellation: cancellation, operation: operation, result: result))
                drain()
            }
        } onCancel: {
            cancellation.cancel()
            Task { @MainActor [weak self] in self?.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        if let position = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: position).result.resume(returning: nil)
        } else {
            // Do not free this slot yet: a synchronous decoder may still be inside ImageIO.
            running[id]?.worker.cancel()
        }
        drain()
    }

    private func drain() {
        // A cancellation handler can be waiting to return to the main actor.
        // Notice its thread-safe token before choosing the next request.
        for i in waiting.indices.reversed() where waiting[i].cancellation.isCancelled {
            waiting.remove(at: i).result.resume(returning: nil)
        }

        while running.count < capacity {
            let speculation = running.values.count(where: \.speculative)
            guard let index = waiting.firstIndex(where: \.preferred)
                ?? (speculation < speculativeLimit ? waiting.indices.first : nil) else { return }
            let request = waiting.remove(at: index)
            let worker = Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled, !request.cancellation.isCancelled else { return nil as Output? }
                return request.operation()
            }
            running[request.id] = Running(speculative: !request.preferred, worker: worker)
            Task { @MainActor in
                let result = await worker.value
                running.removeValue(forKey: request.id)
                request.result.resume(returning: request.cancellation.isCancelled ? nil : result)
                drain()
            }
        }
    }

    func pendingItems(for owner: UUID) -> [Int] {
        waiting.filter { $0.owner == owner }.map(\.item)
    }
    var inFlightCount: Int { running.count }
    var pendingCount: Int { waiting.count }
}
