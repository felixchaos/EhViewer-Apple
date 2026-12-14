import SwiftUI

/// Counts a view body for `EhDiagnostics` (the device log's five-second totals). Fixture builds on
/// the simulator also keep each name's total since launch, which UI tests read through
/// `EhFixtureBodyCountProbe` to prove what a navigation step re-evaluates.
nonisolated enum EhBodyCounter {
    static func count(_ name: String) {
        EhDiagnostics.count(name)
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        lock.lock()
        totals[name, default: 0] += 1
        lock.unlock()
        #endif
    }

    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    private static let lock = NSLock()
    nonisolated(unsafe) private static var totals: [String: Int] = [:]

    /// `name=count` for the given names, in that order, since launch.
    static func summary(_ names: [String]) -> String {
        lock.lock()
        defer { lock.unlock() }
        return names.map { "\($0)=\(totals[$0, default: 0])" }.joined(separator: " ")
    }
    #endif
}

#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
/// With `EH_FIXTURE_BODY_COUNTS=1`, one accessibility element at the shell's root whose value
/// lists the body counts of the shell and the list pages. The `TimelineView` re-reads the
/// counters on its own schedule, so showing them re-evaluates none of the counted bodies.
struct EhFixtureBodyCountProbe: View {
    static let isEnabled = ProcessInfo.processInfo.environment["EH_FIXTURE_BODY_COUNTS"] == "1"
    private static let names = ["GalleryRow", "EhGalleryListCard", "GalleryListView", "MainTabView",
                                "FavoritesScene", "HistoryView", "DownloadsScene"]

    var body: some View {
        if Self.isEnabled {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                Text("Fixture bodies").font(.caption2)
                    .accessibilityIdentifier("fixture-body-counts")
                    .accessibilityValue(Text(verbatim: EhBodyCounter.summary(Self.names)))
            }
            .padding(4).background(.black).foregroundStyle(.white)
            .allowsHitTesting(false)
        }
    }
}
#endif
