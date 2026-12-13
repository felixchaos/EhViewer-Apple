import Foundation
import Observation

/// One lifetime rule for reader-owned, process-wide system flags.
/// Capture the existing value on first use and restore it after the last reader leaves.
@MainActor
final class ReaderSystemFlagOwnership {
    private var owners: Set<UUID> = []
    private var originalFlag: Bool?
    private let readFlag: @MainActor () -> Bool
    private let writeFlag: @MainActor (Bool) -> Void

    var hasOwners: Bool { !owners.isEmpty }

    init(readFlag: @escaping @MainActor () -> Bool, writeFlag: @escaping @MainActor (Bool) -> Void) {
        self.readFlag = readFlag
        self.writeFlag = writeFlag
    }

    func update(_ reader: UUID, requested: Bool) {
        guard requested else { remove(reader); return }
        let first = owners.isEmpty
        owners.insert(reader)
        if first {
            let baseline = readFlag()
            originalFlag = baseline
            if !baseline { writeFlag(true) }
        }
    }

    func remove(_ reader: UUID) {
        guard owners.remove(reader) != nil, owners.isEmpty, let originalFlag else { return }
        self.originalFlag = nil
        if readFlag() != originalFlag { writeFlag(originalFlag) }
    }
}

struct ReaderBatterySample: Equatable {
    let percentage: Int
    let charging: Bool

    init?(fraction: Float, charging: Bool) {
        guard (0...1).contains(fraction) else { return nil }
        percentage = Int((fraction * 100).rounded())
        self.charging = charging
    }
}

/// Every visible HUD reads the same device snapshot, updated only when readers request it.
@MainActor @Observable
final class ReaderBatteryStatus {
    private(set) var sample: ReaderBatterySample?
    private let monitoring: ReaderSystemFlagOwnership
    private let readSample: @MainActor () -> ReaderBatterySample?
    #if os(iOS)
    @ObservationIgnored private var observation: AnyCancellable?
    #endif

    init(monitoring: ReaderSystemFlagOwnership, readSample: @escaping @MainActor () -> ReaderBatterySample?) {
        self.monitoring = monitoring
        self.readSample = readSample
    }

    func update(_ reader: UUID, requested: Bool) {
        let wasMonitoring = monitoring.hasOwners
        monitoring.update(reader, requested: requested)
        if wasMonitoring != monitoring.hasOwners { refresh() }
    }

    func refresh() {
        let next = monitoring.hasOwners ? readSample() : nil
        if sample != next {
            EhDiagnostics.event("reader.battery", next.map { "\($0.percentage)% charging=\($0.charging)" } ?? "none")
            sample = next
        }
    }

    func remove(_ reader: UUID) { update(reader, requested: false) }
}

#if os(iOS)
import UIKit
import Combine

extension ReaderSystemFlagOwnership {
    static let idleTimer = ReaderSystemFlagOwnership(
        readFlag: { UIApplication.shared.isIdleTimerDisabled },
        writeFlag: { UIApplication.shared.isIdleTimerDisabled = $0 }
    )
}

extension ReaderBatteryStatus {
    static let shared: ReaderBatteryStatus = {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            let fakeMonitor = ReaderSystemFlagOwnership(readFlag: { false }, writeFlag: { _ in })
            return ReaderBatteryStatus(monitoring: fakeMonitor) {
                // "1" is a battery at 61 %; "charging" is the same one on a charger.
                guard let battery = ProcessInfo.processInfo.environment["EH_FIXTURE_READER_BATTERY"] else { return nil }
                return ReaderBatterySample(fraction: 0.61, charging: battery == "charging")
            }
        }
        #endif
        let monitor = ReaderSystemFlagOwnership(
            readFlag: { UIDevice.current.isBatteryMonitoringEnabled },
            writeFlag: { UIDevice.current.isBatteryMonitoringEnabled = $0 }
        )
        let status = ReaderBatteryStatus(monitoring: monitor) {
            ReaderBatterySample(fraction: UIDevice.current.batteryLevel, charging: UIDevice.current.batteryState == .charging)
        }
        let center = NotificationCenter.default
        status.observation = Publishers.Merge(
            center.publisher(for: UIDevice.batteryLevelDidChangeNotification),
            center.publisher(for: UIDevice.batteryStateDidChangeNotification)
        ).sink { [weak status] _ in
            Task { @MainActor [weak status] in status?.refresh() }
        }
        return status
    }()
}
#endif
