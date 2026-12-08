import Foundation

/// App-wide in-flight budget for full reader-page decodes, not a cache limit.
/// Queued requests don't allocate pixels. An already-started decode keeps its
/// permit until ImageIO returns, even after its reader no longer wants the result.
@MainActor
final class ReaderDecodeAdmission {
    private struct Request {
        let id: UUID
        let reader: UUID
        let page: Int
        var visible: Bool
        let cancellation: Cancellation
        let operation: @Sendable () -> PlatformImage?
        let result: CheckedContinuation<PlatformImage?, Never>
    }

    private struct Running {
        let speculative: Bool
        let worker: Task<PlatformImage?, Never>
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

    func updateVisiblePages(_ pages: Set<Int>, reader: UUID) {
        for i in waiting.indices where waiting[i].reader == reader {
            waiting[i].visible = pages.contains(waiting[i].page)
        }
        drain()
    }

    func decode(
        reader: UUID, page: Int, visible: Bool, operation: @escaping @Sendable () -> PlatformImage?
    ) async -> PlatformImage? {
        guard !Task.isCancelled else { return nil }
        let id = UUID()
        let cancellation = Cancellation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { result in
                waiting.append(Request(id: id, reader: reader, page: page, visible: visible,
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
            guard let index = waiting.firstIndex(where: \.visible)
                ?? (speculation < speculativeLimit ? waiting.indices.first : nil) else { return }
            let request = waiting.remove(at: index)
            let worker = Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled, !request.cancellation.isCancelled else { return nil as PlatformImage? }
                return request.operation()
            }
            running[request.id] = Running(speculative: !request.visible, worker: worker)
            Task { @MainActor in
                let result = await worker.value
                running.removeValue(forKey: request.id)
                request.result.resume(returning: request.cancellation.isCancelled ? nil : result)
                drain()
            }
        }
    }

    func pendingPages(for reader: UUID) -> [Int] {
        waiting.filter { $0.reader == reader }.map(\.page)
    }
    var inFlightCount: Int { running.count }
}
