#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
import Foundation
import Observation

/// `EH_FIXTURE_AUTONAV=<cycles>`: navigation steps driven from inside the app, for measuring what
/// one step costs the main thread without XCTest asking the app for accessibility snapshots
/// meanwhile. `EH_FIXTURE_AUTONAV_DELAY` seconds after launch (default 8) it measures an idle
/// stretch, then `<cycles>` detail cycles (the first list card's tap, then Back) and `<cycles>`
/// drawer cycles (open, then close), each step followed by `EH_FIXTURE_AUTONAV_STEP` seconds
/// (default 1.2) for the slide and the page's loading to end, then `<cycles>` cycles of the list's
/// right drawer (open, then close). One warm-up cycle of each kind runs
/// before its measured ones and is reported on its own (`first`). For each kind it logs and
/// publishes (`result`, shown by `EhFixtureProbe` as `fixture-autonav-result`) the main thread's
/// retired instructions per cycle, less the idle stretch's per the same time, and the counted
/// bodies per cycle.
@MainActor
enum EhFixtureAutoNavigate {
    /// The shell's own steps, as its controls take them.
    struct Shell {
        let back: @MainActor () -> Void
        let setDrawer: @MainActor (Bool) -> Void
        /// Begins a leading edge drag of the left drawer and holds it at this share of its width.
        let holdDrawer: @MainActor (CGFloat) -> Void
    }

    @MainActor @Observable
    final class Result {
        var text: String?
    }

    static var shell: Shell?
    /// The first card of the list on screen, as a tap on it opens it.
    static var openFirstRow: (@MainActor () -> Void)?
    /// Opens or closes the right drawer of the list on screen, as its button and scrim do.
    static var setRightDrawer: (@MainActor (Bool) -> Void)?
    static let result = Result()

    static let isAsked = Int(ProcessInfo.processInfo.environment["EH_FIXTURE_AUTONAV"] ?? "").map { $0 > 0 } ?? false

    static let counted = ["MainTabView", "DrawerAccountHeader", "GalleryListView", "GalleryRow", "EhGalleryListCard",
                          "GalleryDetailView", "GalleryTagFlowLayout", "EhWindowOverlayItem", "EhWindowOverlayKey.reduce",
                          "GalleryRightDrawerPages", "NavigationDrawerPanel"]

    private static var cycles = 0
    private static var step: Double = 1.2
    private static var lines: [String] = []

    static func startIfAsked() {
        let environment = ProcessInfo.processInfo.environment
        guard let count = Int(environment["EH_FIXTURE_AUTONAV"] ?? ""), count > 0 else { return }
        cycles = count
        step = Double(environment["EH_FIXTURE_AUTONAV_STEP"] ?? "") ?? 1.2
        let delay = Double(environment["EH_FIXTURE_AUTONAV_DELAY"] ?? "") ?? 8
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            await run()
        }
    }

    /// `EH_FIXTURE_DRAWER_HOLD=<share>`: two seconds after the shell appears, the left drawer is
    /// dragged open from the leading edge to that share of its width and held there, for a
    /// screenshot of the drawer mid-way.
    static func holdDrawerIfAsked() {
        guard let share = Double(ProcessInfo.processInfo.environment["EH_FIXTURE_DRAWER_HOLD"] ?? "") else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            shell?.holdDrawer(CGFloat(share))
        }
    }

    private static func pause() async {
        try? await Task.sleep(for: .seconds(step))
    }

    private static func bodies() -> [String: Int] {
        var values: [String: Int] = [:]
        for pair in EhBodyCounter.summary(counted).split(separator: " ") {
            let parts = pair.split(separator: "=")
            if parts.count == 2 { values[String(parts[0])] = Int(parts[1]) ?? 0 }
        }
        return values
    }

    /// `EH_FIXTURE_AUTONAV_DIR`: a host directory the run marks for a sampling profiler there:
    /// `pid`, then `<kind>-first` and `<kind>` as each kind's warm-up and measured cycles begin.
    private static func mark(_ name: String, _ text: String = "") {
        guard let directory = ProcessInfo.processInfo.environment["EH_FIXTURE_AUTONAV_DIR"], !directory.isEmpty else { return }
        try? text.write(toFile: directory + "/" + name, atomically: true, encoding: .utf8)
    }

    private static func run() async {
        mark("pid", "\(getpid())")
        // The idle main thread over the time one cycle takes, for the cycles' baseline.
        let idleStart = EhFixtureAutoScroll.mainThreadCounts().0
        for _ in 0..<(2 * cycles) { await pause() }
        let idle = Double(EhFixtureAutoScroll.mainThreadCounts().0 &- idleStart) / 1e6 / Double(cycles)
        lines.append(String(format: "idle minstr/cycle=%.1f", idle))

        await measure("detail", idle: idle) {
            openFirstRow?()
            await pause()
            shell?.back()
            await pause()
        }
        // A detail page standing still once it has loaded: it should cost nothing.
        openFirstRow?()
        await pause()
        await measure("still", idle: idle, warmUp: false) { await pause() }
        shell?.back()
        await pause()
        await measure("drawer", idle: idle) {
            shell?.setDrawer(true)
            await pause()
            shell?.setDrawer(false)
            await pause()
        }
        await measure("right", idle: idle) {
            setRightDrawer?(true)
            await pause()
            setRightDrawer?(false)
            await pause()
        }
        let text = lines.joined(separator: " | ")
        EhDiagnostics.log("autonav \(text)")
        result.text = text
    }

    private static func measure(_ name: String, idle: Double, warmUp: Bool = true, cycle: () async -> Void) async {
        // The first cycle also pays for what is built once: the page's loading, its images'
        // decoding, the drawer's first appearance.
        mark(name + "-first")
        let firstStart = EhFixtureAutoScroll.mainThreadCounts().0
        if warmUp { await cycle() }
        let first = Double(EhFixtureAutoScroll.mainThreadCounts().0 &- firstStart) / 1e6
        mark(name)
        let before = bodies()
        let start = EhFixtureAutoScroll.mainThreadCounts().0
        for _ in 0..<cycles { await cycle() }
        let instructions = Double(EhFixtureAutoScroll.mainThreadCounts().0 &- start) / 1e6 / Double(cycles)
        let after = bodies()
        let perCycle = counted.map { name -> String in
            let delta = Double(after[name, default: 0] - before[name, default: 0]) / Double(cycles)
            return "\(name)=\(String(format: "%g", delta))"
        }
        lines.append(String(format: "%@ first=%.1f minstr/cycle=%.1f net=%.1f ", name, first, instructions,
                            instructions - idle)
                     + perCycle.joined(separator: " "))
    }
}
#endif
