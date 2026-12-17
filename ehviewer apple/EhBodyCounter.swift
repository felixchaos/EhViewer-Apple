import SwiftUI

/// Counts a view body for `EhDiagnostics` (the device log's five-second totals). Fixture builds on
/// the simulator also keep each name's total since launch, which UI tests read through
/// `EhFixtureProbe` to prove what a navigation step re-evaluates.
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
/// Counters UI tests read, as accessibility elements at the shell's root: with
/// `EH_FIXTURE_BODY_COUNTS=1` the body counts of the shell and the list pages
/// (`fixture-body-counts`), with `EH_FIXTURE_WRAPPER_HITS=1` the hosted classes of representable
/// wrappers that took, or on iPadOS 17 would take, a touch (`fixture-wrapper-hits`). The
/// `TimelineView` re-reads the counters on its own schedule, so showing them re-evaluates none
/// of the counted bodies.
struct EhFixtureProbe: View {
    private static let environment = ProcessInfo.processInfo.environment
    private static let showsBodyCounts = environment["EH_FIXTURE_BODY_COUNTS"] == "1"
    private static let showsWrapperHits = environment["EH_FIXTURE_WRAPPER_HITS"] == "1"
    private static let names = ["GalleryRow", "EhGalleryListCard", "GalleryListView", "MainTabView",
                                "FavoritesScene", "HistoryView", "DownloadsScene", "DrawerAccountHeader",
                                "GalleryDetailView", "GalleryTagFlowLayout", "EhWindowOverlayItem",
                                "EhWindowOverlayKey.reduce", "GalleryRightDrawerPages",
                                "NavigationDrawerPanel"]

    var body: some View {
        if EhFixtureAutoNavigate.isAsked {
            // Shown once the measurement ends: nothing re-reads it while it runs.
            if let text = EhFixtureAutoNavigate.result.text {
                Text("Fixture autonav")
                    .accessibilityIdentifier("fixture-autonav-result")
                    .accessibilityValue(Text(verbatim: text))
                    .font(.caption2)
                    .allowsHitTesting(false)
            }
        } else if Self.showsBodyCounts || Self.showsWrapperHits {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                VStack(alignment: .leading, spacing: 2) {
                    if Self.showsBodyCounts {
                        Text("Fixture bodies")
                            .accessibilityIdentifier("fixture-body-counts")
                            .accessibilityValue(Text(verbatim: EhBodyCounter.summary(Self.names)))
                    }
                    #if os(iOS)
                    if Self.showsWrapperHits {
                        Text("Fixture wrapper hits")
                            .accessibilityIdentifier("fixture-wrapper-hits")
                            .accessibilityValue(Text(verbatim: EhDiagnostics.wrapperHitSummary))
                    }
                    #endif
                }
                .font(.caption2)
            }
            .padding(4).background(.black).foregroundStyle(.white)
            .allowsHitTesting(false)
        }
    }
}
#endif
