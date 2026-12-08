import Observation
import EhSpider

/// One application-wide owner for Settings receipts. The reader cache still
/// owns disk I/O and enforces the live capacity independently of Settings.
@MainActor
@Observable
final class ReaderCacheMaintenance {
    enum Usage: Equatable {
        case loading, unavailable, bytes(Int64)
    }

    enum ClearStatus: Equatable {
        case idle, clearing, failed
    }

    static let shared = ReaderCacheMaintenance(
        measure: { await SpiderDen.readCacheUsage() },
        trim: { await SpiderDen.applyReadCacheLimit() },
        clear: { try await SpiderDen.clearReadCache() },
        didClear: { EhToast.success("已清空阅读缓存") }
    )

    private(set) var usage: Usage = .loading
    private(set) var clearStatus: ClearStatus = .idle

    private enum Command: CaseIterable, Hashable { case clear, trim, measure }

    @ObservationIgnored private var pending: Set<Command> = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    private let measure: @MainActor () async -> Int64?
    private let trim: @MainActor () async -> Int64?
    private let clear: @MainActor () async throws -> Void
    private let didClear: @MainActor () -> Void

    init(measure: @escaping @MainActor () async -> Int64?,
         trim: @escaping @MainActor () async -> Int64?,
         clear: @escaping @MainActor () async throws -> Void,
         didClear: @escaping @MainActor () -> Void = {}) {
        self.measure = measure
        self.trim = trim
        self.clear = clear
        self.didClear = didClear
    }

    func requestMeasurement() {
        // A running command will already provide a measurement. Multiple
        // mounted Settings pages must not queue separate directory scans.
        guard worker == nil else { return }
        enqueue(.measure)
    }

    func capacityDidChange() {
        // The disk cache reads the current preference when work executes.
        // Never capture and apply an older capacity from a Settings page.
        enqueue(.trim)
    }

    func requestClear() {
        guard clearStatus != .clearing else { return }
        clearStatus = .clearing
        enqueue(.clear)
    }

    private func enqueue(_ command: Command) {
        if command != .measure { pending.remove(.measure) }
        pending.insert(command)
        guard worker == nil else { return }
        worker = Task { await drain() }
    }

    private func drain() async {
        // Pending clear takes priority over trimming; each mutation already
        // returns authoritative bytes, so only scan if no trim will follow.
        while let command = Command.allCases.first(where: pending.contains) {
            pending.remove(command)
            let bytes: Int64?
            switch command {
            case .measure:
                bytes = await measure()
            case .trim:
                bytes = await trim()
            case .clear:
                let outcome: ClearStatus
                do {
                    try await clear()
                    outcome = .idle
                } catch {
                    outcome = .failed
                }
                // Reading can write new pages during a clear, and a failed
                // clear may remove some entries. Never fabricate zero bytes.
                bytes = pending.contains(.trim) ? nil : await measure()
                clearStatus = outcome
                if outcome == .idle { didClear() }
            }
            // Suppress a snapshot overtaken by a pending clear or resize.
            if pending.isEmpty { usage = bytes.map(Usage.bytes) ?? .unavailable }
        }
        worker = nil
    }

    func waitForIdle() async { await worker?.value }
}
