#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
import UIKit

/// `EH_FIXTURE_AUTOSCROLL=<points per second>`: a steady scroll of the tallest on-screen vertical
/// scroll view, driven by a display link from inside the app, for a sampling profiler on the host.
/// Starting `EH_FIXTURE_AUTOSCROLL_DELAY` seconds after launch (default 12) it moves the content
/// down for `EH_FIXTURE_AUTOSCROLL_SECONDS` (default 12), then writes one `autoscroll` line to the
/// diagnostics log: the main thread's CPU time, the frames, the late frames, the rows built and
/// the instructions and cycles the main thread retired (which, unlike CPU time, repeat within 1%
/// on a loaded host).
/// Unlike an XCTest drag it needs no accessibility snapshot of the app per stroke, so the main
/// thread is spent only on what scrolling the list costs.
@MainActor
final class EhFixtureAutoScroll: NSObject {
    private static var running: EhFixtureAutoScroll?

    private let speed: CGFloat
    private let duration: CFTimeInterval
    private var link: CADisplayLink?
    private var started: CFTimeInterval?
    private var last: CFTimeInterval?
    private weak var scroll: UIScrollView?
    private var startCPU: Double = 0
    private var startCounts: (UInt64, UInt64) = (0, 0)
    private var startRows = 0
    private var frames = 0
    /// Frames that came later than one and a half display periods after the previous one.
    private var late = 0

    private init(speed: CGFloat, duration: CFTimeInterval) {
        self.speed = speed
        self.duration = duration
    }

    static func startIfAsked() {
        let environment = ProcessInfo.processInfo.environment
        guard let speed = Double(environment["EH_FIXTURE_AUTOSCROLL"] ?? ""), speed > 0 else { return }
        let delay = Double(environment["EH_FIXTURE_AUTOSCROLL_DELAY"] ?? "") ?? 12
        let duration = Double(environment["EH_FIXTURE_AUTOSCROLL_SECONDS"] ?? "") ?? 12
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let driver = EhFixtureAutoScroll(speed: CGFloat(speed), duration: duration)
            running = driver
            driver.start()
        }
    }

    private func start() {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        scroll = windows.filter { !$0.isHidden }.compactMap(Self.tallestScrollView(in:))
            .max { $0.contentSize.height < $1.contentSize.height }
        startCPU = Self.mainThreadCPU()
        startCounts = Self.mainThreadCounts()
        startRows = Self.rowCount()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let scroll else { return stop() }
        let now = link.targetTimestamp
        let begin = started ?? now
        started = begin
        let step = CGFloat(now - (last ?? now)) * speed
        frames += 1
        if let last, now - last > 1.5 * (link.targetTimestamp - link.timestamp) { late += 1 }
        last = now
        let limit = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
        var offset = scroll.contentOffset
        offset.y = min(limit, offset.y + step)
        scroll.contentOffset = offset
        if now - begin >= duration || offset.y >= limit { stop() }
    }

    private func stop() {
        // The main thread's own CPU time over the scroll, which a busy host does not inflate
        // the way it inflates wall-clock samples, and the rows built meanwhile.
        let cpu = Self.mainThreadCPU() - startCPU
        let counts = Self.mainThreadCounts()
        let instructions = Double(counts.0 &- startCounts.0) / 1e6
        let cycles = Double(counts.1 &- startCounts.1) / 1e6
        let rows = Self.rowCount() - startRows
        // The instructions and cycles retired by the main thread (thread_selfcounts), which,
        // unlike CPU time, do not depend on whether the thread ran on a performance or an
        // efficiency core of a loaded host.
        EhDiagnostics.log(String(format: "autoscroll cpu=%.0fms frames=%d late=%d rows=%d cpu/row=%.2fms offset=%.0f minstr=%.0f mcycles=%.0f ghz=%.2f",
                                 cpu * 1000, frames, late, rows, rows > 0 ? cpu * 1000 / Double(rows) : 0,
                                 scroll?.contentOffset.y ?? -1, instructions, cycles, cpu > 0 ? cycles / 1000 / cpu : 0))
        link?.invalidate()
        link = nil
        Self.running = nil
    }

    private static func rowCount() -> Int {
        EhBodyCounter.summary(["GalleryRow"]).split(separator: "=").last.flatMap { Int($0) } ?? 0
    }

    private typealias SelfCounts = @convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32
    private static let selfCounts: SelfCounts? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "thread_selfcounts")
        .map { unsafeBitCast($0, to: SelfCounts.self) }

    /// Instructions and cycles of the calling thread (THSC_CPI).
    private static func mainThreadCounts() -> (UInt64, UInt64) {
        var buffer: (UInt64, UInt64) = (0, 0)
        guard let selfCounts else { return (0, 0) }
        let result = withUnsafeMutableBytes(of: &buffer) { selfCounts(1, $0.baseAddress!, 16) }
        return result == 0 ? buffer : (0, 0)
    }

    /// User and system time of the calling (main) thread, in seconds.
    private static func mainThreadCPU() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds) + Double(info.user_time.microseconds) / 1e6
            + Double(info.system_time.seconds) + Double(info.system_time.microseconds) / 1e6
    }

    private static func tallestScrollView(in view: UIView) -> UIScrollView? {
        var best: UIScrollView?
        var stack = [view]
        while let next = stack.popLast() {
            if next.isHidden || next.alpha == 0 { continue }
            if let scroll = next as? UIScrollView, let window = scroll.window,
               scroll.convert(scroll.bounds, to: window).intersects(window.bounds),
               scroll.contentSize.height > scroll.bounds.height,
               scroll.contentSize.height > (best?.contentSize.height ?? 0) {
                best = scroll
            }
            stack.append(contentsOf: next.subviews)
        }
        return best
    }
}
#endif
