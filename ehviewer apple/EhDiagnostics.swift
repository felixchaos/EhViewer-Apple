import Foundation
#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

/// A small on-device log for problems that only show on a real device: no simulator on the
/// development Mac runs that device's OS version, so what a touch reached and where the main
/// thread stalled has to be read from the device itself.
///
/// Lines go to `Library/Application Support/Diagnostics/eh-diagnostics.log` in the app's
/// container (not shown in Files), capped at 512 KB with one older file kept. Nothing is sent
/// anywhere; the file is copied off the device over its developer connection.
nonisolated enum EhDiagnostics {
    private static let queue = DispatchQueue(label: "eh.diagnostics", qos: .utility)
    private static let launch = CFAbsoluteTimeGetCurrent()
    private static let limit = 512 * 1024

    private static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Diagnostics", isDirectory: true)
    }()
    private static var file: URL { directory.appendingPathComponent("eh-diagnostics.log") }
    private static var previousFile: URL { directory.appendingPathComponent("eh-diagnostics.previous.log") }

    /// Appends one line, stamped with the seconds since launch.
    static func log(_ message: @autoclosure () -> String) {
        let line = String(format: "%9.3f ", CFAbsoluteTimeGetCurrent() - launch) + message() + "\n"
        queue.async { append(line) }
    }

    private static func append(_ line: String) {
        let manager = FileManager.default
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        if let size = (try? manager.attributesOfItem(atPath: file.path))?[.size] as? Int, size > limit {
            try? manager.removeItem(at: previousFile)
            try? manager.moveItem(at: file, to: previousFile)
        }
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: file)
        }
    }

    // MARK: - Counters (main thread)

    @MainActor private static var counts: [String: Int] = [:]

    /// Counts an event (a view body, a geometry callback); totals are written every five seconds.
    @MainActor static func count(_ name: String) {
        counts[name, default: 0] += 1
    }

    // MARK: - Start

    @MainActor private static var started = false

    @MainActor static func start() {
        guard !started else { return }
        started = true
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let process = ProcessInfo.processInfo
        var header = "==== launch \(Date()) app \(version) (\(build)) \(machine) "
            + "\(process.operatingSystemVersionString) lowPower=\(process.isLowPowerModeEnabled) "
            + "thermal=\(process.thermalState.rawValue) memory=\(process.physicalMemory / 1_048_576)MB"
        #if os(iOS)
        header += " reduceMotion=\(UIAccessibility.isReduceMotionEnabled)"
            + " crossFade=\(UIAccessibility.prefersCrossFadeTransitions)"
            + " voiceOver=\(UIAccessibility.isVoiceOverRunning)"
            + " switchControl=\(UIAccessibility.isSwitchControlRunning)"
            + " assistiveTouch=\(UIAccessibility.isAssistiveTouchRunning)"
        #endif
        log(header)
        startStallMonitor()
        #if os(iOS)
        let center = NotificationCenter.default
        center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { installTouchProbes() }
            log("scene active")
        }
        center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            log("scene background")
        }
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            log("memory warning")
        }
        installTouchProbes()
        #endif
    }

    // MARK: - Main-thread stalls

    private static let pingQueue = DispatchQueue(label: "eh.diagnostics.ping", qos: .userInteractive)
    nonisolated(unsafe) private static var pingTimer: DispatchSourceTimer?
    /// Written on `pingQueue` only.
    nonisolated(unsafe) private static var pingOutstanding = false

    @MainActor private static var pings = 0
    @MainActor private static var late50 = 0
    @MainActor private static var late100 = 0
    @MainActor private static var late250 = 0
    @MainActor private static var worst = 0.0
    @MainActor private static var lastSummary = CFAbsoluteTimeGetCurrent()

    /// Asks the main thread to answer every 50 ms and records how late each answer is: a late
    /// answer is a frame (or many) the user saw freeze.
    private static func startStallMonitor() {
        let timer = DispatchSource.makeTimerSource(queue: pingQueue)
        timer.schedule(deadline: .now() + 0.05, repeating: 0.05, leeway: .milliseconds(5))
        timer.setEventHandler {
            guard !pingOutstanding else { return }
            pingOutstanding = true
            let sent = CFAbsoluteTimeGetCurrent()
            DispatchQueue.main.async {
                let delay = CFAbsoluteTimeGetCurrent() - sent
                pingQueue.async { pingOutstanding = false }
                MainActor.assumeIsolated { record(delay: delay) }
            }
        }
        timer.resume()
        pingTimer = timer
    }

    @MainActor private static func record(delay: Double) {
        pings += 1
        if delay > 0.05 { late50 += 1 }
        if delay > 0.1 { late100 += 1 }
        if delay > 0.25 {
            late250 += 1
            log(String(format: "STALL main thread %.0f ms", delay * 1000))
        }
        worst = max(worst, delay)
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastSummary >= 5 else { return }
        lastSummary = now
        if late50 > 0 || !counts.isEmpty {
            let bodies = counts.sorted { $0.value > $1.value }.prefix(12)
                .map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            log(String(format: "5s pings=%d >50ms=%d >100ms=%d >250ms=%d worst=%.0fms | %@",
                       pings, late50, late100, late250, worst * 1000, bodies))
        }
        pings = 0; late50 = 0; late100 = 0; late250 = 0; worst = 0
        counts.removeAll(keepingCapacity: true)
    }

    // MARK: - Touches

    #if os(iOS)
    @MainActor private static func installTouchProbes() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows
            where !(window.gestureRecognizers ?? []).contains(where: { $0 is TouchProbe }) {
                window.addGestureRecognizer(TouchProbe())
            }
        }
    }

    /// Watches touches without taking part: it never recognizes, cancels or delays anything.
    /// Records which view a touch reached and which recognizers got it, then how each ended.
    private final class TouchProbe: UIGestureRecognizer, UIGestureRecognizerDelegate {
        private var began: (time: TimeInterval, point: CGPoint)?
        private weak var touch: UITouch?
        private var watched: [UIGestureRecognizer] = []

        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        private static func name(_ object: AnyObject?) -> String {
            guard let object else { return "nil" }
            var text = String(describing: type(of: object))
            if text.count > 44 { text = String(text.prefix(44)) + "…" }
            return text
        }

        private static let states = ["possible", "began", "changed", "ended", "cancelled", "failed"]

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard touch == nil, let first = touches.first, let view else { return }
            touch = first
            let point = first.location(in: view)
            began = (first.timestamp, point)
            var chain: [String] = []
            var node: UIView? = first.view
            while let current = node, chain.count < 5 {
                chain.append(Self.name(current) + (current.isUserInteractionEnabled ? "" : "(off)"))
                node = current.superview
            }
            watched = (first.gestureRecognizers ?? []).filter { !($0 is TouchProbe) }
            let recognizers = watched.map { "\(Self.name($0))@\(Self.name($0.view))" }.joined(separator: ", ")
            EhDiagnostics.log(String(format: "touch down (%.0f,%.0f) of %.0fx%.0f hit: %@ | recognizers: %@",
                                     point.x, point.y, view.bounds.width, view.bounds.height,
                                     chain.joined(separator: " < "), recognizers))
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish(touches, "up") }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish(touches, "cancelled") }

        private func finish(_ touches: Set<UITouch>, _ how: String) {
            guard let touch, touches.contains(touch), let began, let view else { return }
            let point = touch.location(in: view)
            let duration = touch.timestamp - began.time
            let watched = watched
            self.touch = nil
            self.began = nil
            self.watched = []
            state = .failed
            // The other recognizers settle in this same pass of the run loop; read them after it.
            DispatchQueue.main.async {
                let ends = watched.filter { $0.state != .possible && $0.state != .failed }
                    .map { "\(Self.name($0))=\(Self.states[min($0.state.rawValue, 5)])" }
                    .joined(separator: ", ")
                EhDiagnostics.log(String(format: "touch %@ after %.2fs moved (%.0f,%.0f) | recognized: %@",
                                         how, duration, point.x - began.point.x, point.y - began.point.y,
                                         ends.isEmpty ? "none" : ends))
            }
        }

        override func reset() {
            super.reset()
            touch = nil
            began = nil
            watched = []
        }
    }
    #endif
}
