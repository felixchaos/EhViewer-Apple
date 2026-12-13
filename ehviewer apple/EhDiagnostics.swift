import Foundation
#if os(iOS)
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

/// A small on-device log for problems that only show on a real device: no simulator on the
/// development Mac runs that device's OS version, so what a touch reached and where the main
/// thread stalled has to be read from the device itself.
///
/// Lines go to `Library/Application Support/Diagnostics/eh-diagnostics.log` in the app's
/// container (not shown in Files), capped at 2 MB with one older file kept. Nothing is sent
/// anywhere; the file is copied off the device over its developer connection.
nonisolated enum EhDiagnostics {
    private static let queue = DispatchQueue(label: "eh.diagnostics", qos: .utility)
    private static let launch = CFAbsoluteTimeGetCurrent()
    private static let limit = 2 * 1024 * 1024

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

    /// A line that must be on disk before the caller goes on (a hang report: the app may be
    /// killed next).
    private static func logNow(_ message: String) {
        let line = String(format: "%9.3f ", CFAbsoluteTimeGetCurrent() - launch) + message + "\n"
        queue.sync { append(line) }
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

    // MARK: - Counters

    private static let countLock = NSLock()
    nonisolated(unsafe) private static var counts: [String: Int] = [:]
    nonisolated(unsafe) private static var total = 0

    /// Every event counted since launch: it stands still while nothing on screen changes.
    static var totalCount: Int {
        countLock.lock()
        defer { countLock.unlock() }
        return total
    }

    /// Counts an event (a view body, a layout pass); totals are written every five seconds, and
    /// with every hang report.
    static func count(_ name: String, totalled: Bool = true) {
        countLock.lock()
        counts[name, default: 0] += 1
        if totalled { total += 1 }
        countLock.unlock()
    }

    private static func countSummary(reset: Bool, limit: Int = 24) -> String {
        countLock.lock()
        let snapshot = counts
        if reset { counts.removeAll(keepingCapacity: true) }
        countLock.unlock()
        return snapshot.sorted { $0.value > $1.value }.prefix(limit)
            .map { "\($0.key)=\($0.value)" }.joined(separator: " ")
    }

    nonisolated(unsafe) private static var eventCounts: [String: Int] = [:]

    /// Counts an event and writes its first forty occurrences, then every 2000th: enough to
    /// read a value that flips forever without filling the file.
    static func event(_ name: String, _ detail: @autoclosure () -> String) {
        countLock.lock()
        counts[name, default: 0] += 1
        total += 1
        let seen = eventCounts[name, default: 0] + 1
        eventCounts[name] = seen
        countLock.unlock()
        if seen <= 40 || seen % 2000 == 0 { log("\(name) #\(seen) \(detail())") }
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
        // Build 2026121206 stored the stage of an experiment that is gone; drop this line once
        // no device carries that build's settings.
        UserDefaults.standard.removeObject(forKey: "eh.diagnostics.traitStormStage")
        #if arch(arm64)
        mainThread = mach_thread_self()
        #endif
        startStallMonitor()
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        // Blocks the main thread once, to check that a hang is reported with its call stack.
        if let seconds = ProcessInfo.processInfo.environment["EH_FIXTURE_MAIN_HANG"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                // Under a UIKit method, so that the report has an Objective-C frame to name.
                UIView.performWithoutAnimation { Thread.sleep(forTimeInterval: seconds) }
            }
        }
        #endif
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
        // What can move a layout from outside it: the keyboard's frame and the key window.
        center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: nil) { note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            event("keyboard", "frame=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))")
        }
        center.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil, queue: nil) { note in
            event("keyWindow", "became \(note.object.map { String(describing: type(of: $0)) } ?? "nil")")
        }
        center.addObserver(forName: UIWindow.didResignKeyNotification, object: nil, queue: nil) { note in
            event("keyWindow", "resigned \(note.object.map { String(describing: type(of: $0)) } ?? "nil")")
        }
        installTouchProbes()
        installHooks()
        #endif
    }

    // MARK: - Who asks for layout, and what UIKit is told while the loop runs

    #if os(iOS)
    /// The reader's hosting view and its layer, as addresses: compared on every hooked call in
    /// the app, so nothing is retained. Everything in this section runs on the main thread.
    nonisolated(unsafe) private static var watchedView: UInt = 0
    nonisolated(unsafe) private static var watchedLayer: UInt = 0
    nonisolated(unsafe) private static weak var watchedHost: UIView?
    nonisolated(unsafe) private static var watchedRequests = 0
    nonisolated(unsafe) private static var requestsInLayout = 0
    nonisolated(unsafe) private static var insideViewRequest = false
    nonisolated(unsafe) private static var hostLayoutDepth = 0
    nonisolated(unsafe) private static var loopWindowStart = 0.0
    nonisolated(unsafe) private static var loopWindowCount = 0
    nonisolated(unsafe) private static var censusActive = false
    nonisolated(unsafe) private static var censusSeen: [String: Int] = [:]
    nonisolated(unsafe) private static var censusStacks = 0
    nonisolated(unsafe) private static var defersLayout = false
    /// A simulator run that puts requests off from the start, whatever the bisection says.
    nonisolated(unsafe) private static var fixtureDefersLayout = false
    nonisolated(unsafe) private static var deferredPending = false
    nonisolated(unsafe) private static var mappedClasses: Set<ObjectIdentifier> = []

    nonisolated(unsafe) private static weak var watcher: UIView?

    /// `watcher` is the probe that reports: when the reader's views are made again, the new
    /// probe arrives before the old one leaves, and the old one's leaving must change nothing.
    @MainActor static func watchLayoutRequests(of view: UIView?, by probe: UIView) {
        if view == nil, watcher !== probe { return }
        watcher = view == nil ? nil : probe
        if let view, view === watchedHost { return }
        watchedHost = view
        watchedView = view.map { UInt(bitPattern: Unmanaged.passUnretained($0).toOpaque()) } ?? 0
        watchedLayer = view.map { UInt(bitPattern: Unmanaged.passUnretained($0.layer).toOpaque()) } ?? 0
        watchedRequests = 0
        requestsInLayout = 0
        loopWindowCount = 0
        censusActive = false
        defersLayout = false
        guard let view else {
            log("layout requests watched on nothing")
            return
        }
        log("layout requests watched on \(className(view))")
        describeWatched(why: "opened")
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        // Lets a simulator run every hook's counting path and the put-off path, which only the
        // loop switches on.
        let environment = ProcessInfo.processInfo.environment
        if environment["EH_FIXTURE_CENSUS"] == "1" { restartCensus() }
        if environment["EH_FIXTURE_DEFER_LAYOUT"] == "1" {
            fixtureDefersLayout = true
            setDefersLayout(true)
        }
        #endif
    }

    /// From now on every hooked UIKit call is counted under its receiver's class, and the
    /// third call of each kind is logged with its call stack.
    @MainActor static func restartCensus() {
        censusSeen.removeAll(keepingCapacity: true)
        censusStacks = 0
        censusActive = true
        log("census on")
    }

    /// While on, a layout request the hosting view gets during its own layout is handed on a
    /// frame later instead of at once: the pass ends, and the next one starts from the run loop.
    @MainActor static func setDefersLayout(_ requested: Bool) {
        let on = requested || fixtureDefersLayout
        guard on != defersLayout else { return }
        defersLayout = on
        log("layout requests made during the host's own layout are \(on ? "put off a frame" : "passed on")")
    }

    private static func className(_ object: AnyObject) -> String {
        String(String(cString: object_getClassName(object)).prefix(72))
    }

    private static func address(_ object: AnyObject) -> String {
        String(format: "%lx", UInt(bitPattern: Unmanaged.passUnretained(object).toOpaque()))
    }

    /// The views around the watched hosting view, its children and its controller: a child
    /// whose address differs between two of these was made again in between.
    @MainActor static func describeWatched(why: String) {
        guard let host = watchedHost else { return }
        var text = "host surroundings (\(why)):"
        var node: UIView? = host
        while let view = node {
            let frame = view.frame
            text += "\n        ^ \(className(view)) \(address(view)) \(Int(frame.minX)),\(Int(frame.minY)) "
                + "\(Int(frame.width))x\(Int(frame.height)) subviews=\(view.subviews.count)"
            node = view.superview
        }
        for (index, child) in host.subviews.prefix(24).enumerated() {
            let frame = child.frame
            text += "\n        child \(index) \(className(child)) \(address(child)) \(Int(frame.minX)),\(Int(frame.minY)) "
                + "\(Int(frame.width))x\(Int(frame.height)) subviews=\(child.subviews.count)"
        }
        var responder: UIResponder? = host
        while let current = responder, !(current is UIViewController) { responder = current.next }
        if let controller = responder as? UIViewController {
            text += "\n        controller \(className(controller)) \(address(controller)) "
                + "style=\(controller.modalPresentationStyle.rawValue) "
                + "override=\(controller.overrideUserInterfaceStyle.rawValue) "
                + "presenting=\(controller.presentingViewController.map { className($0) } ?? "nil") "
                + "parent=\(controller.parent.map { className($0) } ?? "nil")"
            logMethodMap(of: controller, upTo: UIViewController.self)
        }
        log(text)
        logMethodMap(of: host, upTo: UIView.self)
    }

    /// Where each Objective-C method of an object's classes starts, once per class: SwiftUI's
    /// frames come without names on a device, and these are the doors UIKit calls it through.
    @MainActor static func logMethodMap(of object: AnyObject, upTo stop: AnyClass) {
        var type: AnyClass? = object_getClass(object)
        while let current = type, current != stop {
            type = class_getSuperclass(current)
            guard mappedClasses.insert(ObjectIdentifier(current)).inserted else { continue }
            var text = "method map \(String(cString: class_getName(current)).prefix(110)):"
            var methodCount: UInt32 = 0
            guard let list = class_copyMethodList(current, &methodCount) else { continue }
            for index in 0..<Int(methodCount) {
                let start = UInt(bitPattern: method_getImplementation(list[index]))
                var info = Dl_info()
                guard dladdr(UnsafeRawPointer(bitPattern: start), &info) != 0, let base = info.dli_fbase else { continue }
                let image = info.dli_fname.map { String(cString: $0) }?.split(separator: "/").last.map(String.init) ?? "?"
                text += String(format: "\n        %@ 0x%lx %@", image, start - UInt(bitPattern: base),
                               NSStringFromSelector(method_getName(list[index])))
            }
            free(list)
            log(text)
        }
    }

    /// One pass of the reader's hosting view: three hundred inside half a second is the loop.
    private static func hostLaidOut() {
        count("host.layout", totalled: false)
        let now = CFAbsoluteTimeGetCurrent()
        if now - loopWindowStart > 0.5 {
            loopWindowStart = now
            loopWindowCount = 0
        }
        loopWindowCount += 1
        guard loopWindowCount >= 300 else { return }
        loopWindowCount = 0
        loopWindowStart = now
        MainActor.assumeIsolated { EhReaderBisect.shared.loopContinues() }
    }

    /// The method a class implements itself: one it only inherits is left alone.
    private static func ownMethod(_ type: AnyClass, _ name: String) -> (Method, Selector)? {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type, selector) else {
            log("hook: \(NSStringFromClass(type)) has no \(name)")
            return nil
        }
        if let parent = class_getSuperclass(type), class_getInstanceMethod(parent, selector) == method {
            log("hook: \(NSStringFromClass(type)) inherits \(name)")
            return nil
        }
        return (method, selector)
    }

    @MainActor private static func installHooks() {
        hookHostLayout()
        hookLayoutRequests(UIView.self, "UIView.setNeedsLayout", isView: true)
        hookLayoutRequests(CALayer.self, "CALayer.setNeedsLayout", isView: false)
        // Calls that ask UIKit for something, not the ones UIKit makes to be overridden: UIKit
        // looks at who overrides those.
        for name in ["invalidateIntrinsicContentSize", "setNeedsUpdateConstraints", "setNeedsDisplay",
                     "removeFromSuperview", "layoutIfNeeded", "updateTraitsIfNeeded"] {
            hookPlain(UIView.self, name)
        }
        for name in ["setNeedsStatusBarAppearanceUpdate", "setNeedsUpdateOfHomeIndicatorAutoHidden",
                     "setNeedsUpdateOfScreenEdgesDeferringSystemGestures", "updateTraitsIfNeeded"] {
            hookPlain(UIViewController.self, name)
        }
        for name in ["setNeedsDisplay", "removeFromSuperlayer"] { hookPlain(CALayer.self, name) }
        for name in ["addSubview:", "bringSubviewToFront:", "sendSubviewToBack:", "setBackgroundColor:", "setTintColor:"] {
            hookObject(UIView.self, name)
        }
        hookObject(CALayer.self, "addSublayer:")
        hookObjectInteger(UIView.self, "insertSubview:atIndex:")
        for name in ["insertSubview:aboveSubview:", "insertSubview:belowSubview:"] { hookTwoObjects(UIView.self, name) }
        hookTwoObjects(UIViewController.self, "setOverrideTraitCollection:forChildViewController:")
        hookInteger(UIView.self, "setOverrideUserInterfaceStyle:")
        hookInteger(UIViewController.self, "setOverrideUserInterfaceStyle:")
    }

    /// Counts a hooked call under its receiver's class while the census is on.
    private static func censusCall(_ object: AnyObject, _ label: String) {
        guard Thread.isMainThread else { return }
        let name = String(String(cString: object_getClassName(object)).prefix(40)) + " " + label
        count(name, totalled: false)
        let seen = (censusSeen[name] ?? 0) + 1
        censusSeen[name] = seen
        guard seen == 3, censusStacks < 30 else { return }
        censusStacks += 1
        #if arch(arm64)
        let frames = Thread.callStackReturnAddresses.prefix(40).map { $0.uintValue }
        lookupQueue.async {
            logNow("census stack \(name):" + describe(frames))
            let names = objcMethodNames(holding: frames)
            if !names.isEmpty { logNow("census names:" + names) }
        }
        #endif
    }

    private static func hookPlain(_ type: AnyClass, _ name: String) {
        guard let (method, selector) = ownMethod(type, name) else { return }
        typealias Original = @convention(c) (AnyObject, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let label = name
        let block: @convention(block) (AnyObject) -> Void = { object in
            if censusActive { censusCall(object, label) }
            original(object, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private static func hookObject(_ type: AnyClass, _ name: String) {
        guard let (method, selector) = ownMethod(type, name) else { return }
        typealias Original = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let label = name
        let block: @convention(block) (AnyObject, AnyObject?) -> Void = { object, argument in
            if censusActive { censusCall(object, label) }
            original(object, selector, argument)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private static func hookTwoObjects(_ type: AnyClass, _ name: String) {
        guard let (method, selector) = ownMethod(type, name) else { return }
        typealias Original = @convention(c) (AnyObject, Selector, AnyObject?, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let label = name
        let block: @convention(block) (AnyObject, AnyObject?, AnyObject?) -> Void = { object, first, second in
            if censusActive { censusCall(object, label) }
            original(object, selector, first, second)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private static func hookObjectInteger(_ type: AnyClass, _ name: String) {
        guard let (method, selector) = ownMethod(type, name) else { return }
        typealias Original = @convention(c) (AnyObject, Selector, AnyObject?, Int) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let label = name
        let block: @convention(block) (AnyObject, AnyObject?, Int) -> Void = { object, argument, index in
            if censusActive { censusCall(object, label) }
            original(object, selector, argument, index)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private static func hookInteger(_ type: AnyClass, _ name: String) {
        guard let (method, selector) = ownMethod(type, name) else { return }
        typealias Original = @convention(c) (AnyObject, Selector, Int) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let label = name
        let block: @convention(block) (AnyObject, Int) -> Void = { object, value in
            if censusActive { censusCall(object, label) }
            original(object, selector, value)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// Wraps the layout of every view to know when the watched hosting view is inside its own.
    private static func hookHostLayout() {
        guard let (method, selector) = ownMethod(UIView.self, "layoutSublayersOfLayer:") else { return }
        typealias Original = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (AnyObject, AnyObject?) -> Void = { object, layer in
            let address = UInt(bitPattern: Unmanaged.passUnretained(object).toOpaque())
            guard address != 0, address == watchedView else {
                original(object, selector, layer)
                return
            }
            hostLaidOut()
            let depth = hostLayoutDepth
            hostLayoutDepth = depth + 1
            original(object, selector, layer)
            hostLayoutDepth = depth
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// Wraps `setNeedsLayout`: the watched view's requests are counted, the first ones logged
    /// with their call stacks (in a layout pass that never ends, this is who keeps asking),
    /// and, while requests are put off, the ones made during its own layout wait a frame.
    private static func hookLayoutRequests(_ type: AnyClass, _ kind: String, isView: Bool) {
        guard let (method, selector) = ownMethod(type, "setNeedsLayout") else { return }
        typealias Original = @convention(c) (AnyObject, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (AnyObject) -> Void = { object in
            let address = UInt(bitPattern: Unmanaged.passUnretained(object).toOpaque())
            guard address != 0, address == watchedView || address == watchedLayer, Thread.isMainThread else {
                if censusActive { censusCall(object, "setNeedsLayout") }
                original(object, selector)
                return
            }
            // The view's own request reaches its layer next: that one is the same request.
            if !isView, insideViewRequest {
                original(object, selector)
                return
            }
            if layoutRequested(kind) {
                guard !deferredPending else { return }
                deferredPending = true
                let retained = UInt(bitPattern: Unmanaged.passRetained(object).toOpaque())
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) {
                    deferredPending = false
                    guard let pointer = UnsafeRawPointer(bitPattern: retained) else { return }
                    let target = Unmanaged<AnyObject>.fromOpaque(pointer).takeRetainedValue()
                    original(target, NSSelectorFromString("setNeedsLayout"))
                }
                return
            }
            if isView { insideViewRequest = true }
            original(object, selector)
            if isView { insideViewRequest = false }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// Counts a layout request of the watched view; true when it is to wait a frame.
    private static func layoutRequested(_ kind: String) -> Bool {
        watchedRequests += 1
        let number = watchedRequests
        let inLayout = hostLayoutDepth > 0
        if inLayout { requestsInLayout += 1 }
        let inLayoutNumber = requestsInLayout
        count(inLayout ? "host.setNeedsLayout.inLayout" : "host.setNeedsLayout", totalled: false)
        if number <= 3 || (inLayout && inLayoutNumber <= 6) || number % 5000 == 0 {
            #if arch(arm64)
            let frames = Thread.callStackReturnAddresses.prefix(frameCapacity).map { $0.uintValue }
            let title = "layout request #\(number) (\(kind)\(inLayout ? ", during the host's own layout, #\(inLayoutNumber) of those" : "")):"
            lookupQueue.async {
                logNow(title + describe(frames))
                let names = objcMethodNames(holding: frames)
                if !names.isEmpty { logNow("layout request names:" + names) }
            }
            #endif
        }
        guard inLayout, defersLayout else { return false }
        count("host.layoutPutOff", totalled: false)
        return true
    }
    #endif

    // MARK: - Main-thread stalls

    private static let pingQueue = DispatchQueue(label: "eh.diagnostics.ping", qos: .userInteractive)
    /// Names call stacks taken on the main thread, away from the queue that times it.
    private static let lookupQueue = DispatchQueue(label: "eh.diagnostics.lookup", qos: .utility)
    nonisolated(unsafe) private static var pingTimer: DispatchSourceTimer?
    /// These four are read and written on `pingQueue` only.
    nonisolated(unsafe) private static var pingOutstanding = false
    nonisolated(unsafe) private static var pingSent = 0.0
    nonisolated(unsafe) private static var lastTick = 0.0
    nonisolated(unsafe) private static var hangReports = 0

    @MainActor private static var pings = 0
    @MainActor private static var late50 = 0
    @MainActor private static var late100 = 0
    @MainActor private static var late250 = 0
    @MainActor private static var worst = 0.0
    @MainActor private static var lastSummary = CFAbsoluteTimeGetCurrent()

    /// Asks the main thread to answer every 50 ms and records how late each answer is: a late
    /// answer is a frame (or many) the user saw freeze. An answer that is a second late or more
    /// is a hang: its reports carry what the main thread is running, since a hang that never
    /// ends writes nothing itself.
    private static func startStallMonitor() {
        let timer = DispatchSource.makeTimerSource(queue: pingQueue)
        timer.schedule(deadline: .now() + 0.05, repeating: 0.05, leeway: .milliseconds(5))
        timer.setEventHandler {
            let now = CFAbsoluteTimeGetCurrent()
            // A gap between ticks is time the whole process did not run (suspended in the
            // background): it is not the main thread's.
            if now - lastTick > 0.5 { pingSent += now - lastTick }
            lastTick = now
            if pingOutstanding {
                let stalled = now - pingSent
                let due = hangReports < 5 ? Double(hangReports + 1) : Double(hangReports - 3) * 5
                if stalled >= due, hangReports < 12 {
                    hangReports += 1
                    reportHang(stalled)
                }
                return
            }
            pingOutstanding = true
            pingSent = now
            hangReports = 0
            DispatchQueue.main.async {
                let delay = CFAbsoluteTimeGetCurrent() - now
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
        let bodies = countSummary(reset: true)
        if late50 > 0 || !bodies.isEmpty {
            log(String(format: "5s pings=%d >50ms=%d >100ms=%d >250ms=%d worst=%.0fms | %@",
                       pings, late50, late100, late250, worst * 1000, bodies))
        }
        pings = 0; late50 = 0; late100 = 0; late250 = 0; worst = 0
    }

    // MARK: - Hangs

    /// Written from `pingQueue` while the main thread has not answered for `stalled` seconds:
    /// the counters since the last summary and two samples of the main thread's call stack.
    private static func reportHang(_ stalled: Double) {
        var text = String(format: "HANG main thread %.1f s | %@", stalled, countSummary(reset: false, limit: 60))
        #if arch(arm64)
        var samples: [[UInt]] = []
        for sample in 0..<2 {
            let frames = mainThreadFrames()
            if let last = samples.last, last == frames {
                text += "\n      stack \(sample): same"
            } else {
                text += "\n      stack \(sample):" + describe(frames)
            }
            samples.append(frames)
            usleep(20_000)
        }
        // The stacks are on disk before anything else is looked up.
        logNow(text)
        let names = objcMethodNames(holding: samples.flatMap { $0 })
        if !names.isEmpty { logNow("HANG names:" + names) }
        #else
        logNow(text)
        #endif
    }

    #if arch(arm64)
    /// The main thread's Mach port, taken on the main thread at start.
    nonisolated(unsafe) private static var mainThread: thread_act_t = 0
    private static let frameCapacity = 44
    /// Used on `pingQueue` only; allocated once so that nothing allocates while the main thread
    /// is stopped (it may hold the allocator's lock).
    nonisolated(unsafe) private static let frameBuffer = UnsafeMutablePointer<UInt>.allocate(capacity: 44)

    /// Stops the main thread for a moment and walks its frame pointers. While it is stopped this
    /// only makes Mach calls and writes into `frameBuffer`: no allocation, no lock.
    private static func mainThreadFrames() -> [UInt] {
        let thread = mainThread
        let buffer = frameBuffer
        let capacity = frameCapacity
        let task = mach_task_self_
        guard thread != 0 else { return [] }
        var count = 0
        guard thread_suspend(thread) == KERN_SUCCESS else { return [] }
        var state = arm_thread_state64_t()
        var stateCount = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &state) { pointer in
            pointer.withMemoryRebound(to: natural_t.self, capacity: Int(stateCount)) {
                thread_get_state(thread, ARM_THREAD_STATE64, $0, &stateCount)
            }
        }
        if result == KERN_SUCCESS {
            buffer[0] = UInt(state.__pc)
            buffer[1] = UInt(state.__lr)
            count = 2
            var frame = UInt(state.__fp)
            while count < capacity, frame != 0, frame & 0x7 == 0 {
                var pair: (UInt, UInt) = (0, 0)
                var read: vm_size_t = 0
                let status = withUnsafeMutablePointer(to: &pair) {
                    vm_read_overwrite(task, vm_address_t(frame), 16, vm_address_t(UInt(bitPattern: $0)), &read)
                }
                guard status == KERN_SUCCESS, read == 16, pair.1 != 0 else { break }
                buffer[count] = pair.1 & 0x0000_000F_FFFF_FFFF
                count += 1
                guard pair.0 > frame else { break }
                frame = pair.0
            }
        }
        thread_resume(thread)
        return Array(UnsafeBufferPointer(start: buffer, count: count))
    }

    /// One line per frame: image, offset in the image (for the build's dSYM) and the nearest
    /// exported symbol. The system's frameworks carry no local symbols on a device, so for them
    /// that symbol is only a neighbour ("~").
    private static func describe(_ frames: [UInt]) -> String {
        var text = ""
        for (index, address) in frames.enumerated() {
            var info = Dl_info()
            guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let base = info.dli_fbase else {
                text += String(format: "\n        %2d ? 0x%lx", index, address)
                continue
            }
            let image = info.dli_fname.map { String(cString: $0) }?.split(separator: "/").last.map(String.init) ?? "?"
            var symbol = ""
            if let name = info.dli_sname, let start = info.dli_saddr {
                symbol = " ~" + String(cString: name).prefix(120) + "+\(address - UInt(bitPattern: start))"
            }
            text += String(format: "\n        %2d %@ 0x%lx%@", index, image, address - UInt(bitPattern: base), symbol)
        }
        return text
    }

    /// Addresses already looked up; guarded by `namesLock`.
    nonisolated(unsafe) private static var namedAddresses: Set<UInt> = []
    private static let namesLock = NSLock()

    private typealias ClassNamesForImage = @convention(c) (UnsafePointer<CChar>, UnsafeMutablePointer<UInt32>) -> UnsafeMutablePointer<UnsafePointer<CChar>>?
    private typealias LookUpClass = @convention(c) (UnsafePointer<CChar>) -> UnsafeRawPointer?
    private typealias GetClass = @convention(c) (UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias CopyMethodList = @convention(c) (UnsafeRawPointer?, UnsafeMutablePointer<UInt32>) -> UnsafeMutablePointer<UnsafeRawPointer?>?
    private typealias MethodPointer = @convention(c) (UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias SelectorName = @convention(c) (UnsafeRawPointer?) -> UnsafePointer<CChar>?

    private static func runtime<Function>(_ name: String, as type: Function.Type) -> Function? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    /// The Objective-C methods that hold UIKit's and Core Animation's frames, one per line as
    /// `image 0xoffset -[Class selector]+n`. The runtime is asked through its C functions with
    /// plain pointers only: a class that is merely held as an object can be sent a message,
    /// which runs its `+initialize` on this thread.
    private static func objcMethodNames(holding frames: [UInt]) -> String {
        guard let classNames = runtime("objc_copyClassNamesForImage", as: ClassNamesForImage.self),
              let lookUp = runtime("objc_lookUpClass", as: LookUpClass.self),
              let metaclass = runtime("object_getClass", as: GetClass.self),
              let methodList = runtime("class_copyMethodList", as: CopyMethodList.self),
              let implementation = runtime("method_getImplementation", as: MethodPointer.self),
              let selector = runtime("method_getName", as: MethodPointer.self),
              let selectorName = runtime("sel_getName", as: SelectorName.self) else { return "" }
        namesLock.lock()
        defer { namesLock.unlock() }
        var wanted: [String: [UInt]] = [:]
        var bases: [String: UInt] = [:]
        for address in Set(frames) where !namedAddresses.contains(address) {
            var info = Dl_info()
            guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let name = info.dli_fname,
                  let base = info.dli_fbase else { continue }
            let path = String(cString: name)
            guard path.hasSuffix("/UIKitCore") || path.hasSuffix("/QuartzCore") else { continue }
            wanted[path, default: []].append(address)
            bases[path] = UInt(bitPattern: base)
        }
        var text = ""
        for (path, addresses) in wanted {
            var best: [UInt: (start: UInt, name: String)] = [:]
            var classCount: UInt32 = 0
            guard let classes = classNames(path, &classCount) else { continue }
            for index in 0..<Int(classCount) {
                guard let type = lookUp(classes[index]) else { continue }
                let targets: [(UnsafeRawPointer?, String)] = [(type, "-"), (metaclass(type), "+")]
                for (target, sign) in targets {
                    var methodCount: UInt32 = 0
                    guard let target, let list = methodList(target, &methodCount) else { continue }
                    for item in 0..<Int(methodCount) {
                        let start = UInt(bitPattern: implementation(list[item]))
                        for address in addresses where start <= address && address - start < 20_000
                            && start > best[address]?.start ?? 0 {
                            let method = selectorName(selector(list[item])).map { String(cString: $0) } ?? "?"
                            best[address] = (start, "\(sign)[\(String(cString: classes[index])) \(method)]+\(address - start)")
                        }
                    }
                    free(list)
                }
            }
            free(classes)
            let image = path.split(separator: "/").last.map(String.init) ?? path
            for address in addresses.sorted() {
                namedAddresses.insert(address)
                guard let found = best[address] else { continue }
                text += String(format: "\n        %@ 0x%lx %@", image, address - (bases[path] ?? 0), found.name)
            }
        }
        return text
    }
    #endif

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

#if os(iOS)
/// Temporary, for one run on the device. On iPadOS 17 the reader's hosting view lays itself out
/// about a thousand times a second for ever once it opens, with no view body running, and no
/// simulator here runs that OS. While that loop lasts the reader leaves out one of its parts at
/// a time, then all of them, and at the end keeps every part but hands the hosting view's
/// layout requests on a frame late; the log shows which stage ended the loop. Stage 0 is the
/// reader as shipped. The stages start over when the reader goes from loading to showing pages:
/// the two states draw different things.
@MainActor @Observable
final class EhReaderBisect {
    static let shared = EhReaderBisect()
    nonisolated static let probeName = "readerProbe"

    struct Parts: OptionSet {
        let rawValue: Int
        static let spinner = Parts(rawValue: 1 << 0)
        static let header = Parts(rawValue: 1 << 1)
        static let bottomControls = Parts(rawValue: 1 << 2)
        static let panelAnimation = Parts(rawValue: 1 << 3)
        static let dialogs = Parts(rawValue: 1 << 4)
        static let systemBars = Parts(rawValue: 1 << 5)
        static let darkScheme = Parts(rawValue: 1 << 6)
        static let bridges = Parts(rawValue: 1 << 7)
        static let background = Parts(rawValue: 1 << 8)
        static let exports = Parts(rawValue: 1 << 9)
        static let edgeBack = Parts(rawValue: 1 << 10)
        static let viewport = Parts(rawValue: 1 << 11)
        static let coverBackground = Parts(rawValue: 1 << 12)
        static let all: Parts = [.spinner, .viewport, .header, .bottomControls, .panelAnimation, .dialogs,
                                 .systemBars, .darkScheme, .bridges, .background, .exports, .edgeBack,
                                 .coverBackground]
    }

    private static let stages: [(name: String, off: Parts, putsOff: Bool)] = [
        ("as shipped", [], false),
        ("without the loading spinner", .spinner, false),
        ("without the pages viewport", .viewport, false),
        ("without the info header", .header, false),
        ("without the bottom controls", .bottomControls, false),
        ("without the panel animation", .panelAnimation, false),
        ("without the dialog layer", .dialogs, false),
        ("without hiding the system bars", .systemBars, false),
        ("without preferredColorScheme", .darkScheme, false),
        ("without the window and key bridges", .bridges, false),
        ("without the background colour", .background, false),
        ("without the export presentations", .exports, false),
        ("without the edge-back modifier", .edgeBack, false),
        ("with an opaque cover background", .coverBackground, false),
        ("with none of these parts", .all, false),
        ("as shipped, with layout requests made during the layout put off a frame", [], true),
    ]

    private(set) var index = 0
    @ObservationIgnored private var phase = "closed"
    @ObservationIgnored private var windows = 0
    @ObservationIgnored private var lastAdvance = 0.0
    /// The stage whose part is being put back to see whether the loop returns with it.
    @ObservationIgnored private var checking: Int?
    /// The stage the reader stays at in this phase: the answer is in the log.
    @ObservationIgnored private var settled: Int?
    /// Counts the changes of stage, so that a timer started before one knows it is stale.
    @ObservationIgnored private var step = 0

    func has(_ part: Parts) -> Bool { !Self.stages[index].off.contains(part) }

    /// The reader's state changed (closed, loading, pages, failed): what ended the loop in
    /// the last one says nothing about this one.
    func enter(phase next: String) {
        guard next != phase else { return }
        EhDiagnostics.log("bisect: phase \(phase) → \(next); \(phase) ended at stage \(index) "
                          + "(\(Self.stages[index].name)) after \(windows) loop windows")
        phase = next
        windows = 0
        checking = nil
        settled = nil
        move(to: 0)
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        fixtureWalk()
        #endif
    }

    private func move(to stage: Int) {
        step += 1
        if index != stage { index = stage }
        EhDiagnostics.setDefersLayout(Self.stages[stage].putsOff)
    }

    /// Three hundred passes (or trait notifications) came inside half a second.
    func loopContinues() {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastAdvance >= 0.25 else { return }
        lastAdvance = now
        windows += 1
        if windows == 1 {
            EhDiagnostics.restartCensus()
            EhDiagnostics.describeWatched(why: "the loop began in phase \(phase)")
        }
        if let stage = checking {
            // Every part was back and so is the loop: that stage's part is needed for it.
            checking = nil
            let last = Self.stages.count - 1
            // A reader without its pages is no use to the person holding the device: for
            // that part, keep everything and put the layout requests off instead.
            let stay = phase == "pages" && Self.stages[stage].off.contains(.viewport) ? last : stage
            settled = stay
            EhDiagnostics.log("bisect: the loop came back with every part restored, so stage \(stage) "
                              + "(\(Self.stages[stage].name)) is what ends it; staying at stage \(stay) (\(Self.stages[stay].name))")
            move(to: stay)
            return
        }
        guard index + 1 < Self.stages.count else {
            EhDiagnostics.event("bisect.exhausted", "the loop outlasted every stage in phase \(phase)")
            return
        }
        if settled != nil {
            EhDiagnostics.log("bisect: the loop is back at the stage that had ended it; going on")
            settled = nil
        }
        move(to: index + 1)
        let stage = Self.stages[index]
        EhDiagnostics.log("bisect: loop continues in phase \(phase), stage \(index): \(stage.name)")
        let reached = index
        let mine = step
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard self.step == mine, self.phase != "closed" else { return }
            EhDiagnostics.log("bisect: the loop ended at stage \(reached) (\(stage.name)) in phase \(self.phase); "
                              + "restoring every part to see whether it comes back")
            EhDiagnostics.describeWatched(why: "the loop ended")
            // Taking a part out also makes SwiftUI build views again, which alone may end a
            // loop: only if the loop returns with the part is the part what it needs.
            self.checking = reached
            self.move(to: 0)
            let restored = self.step
            try? await Task.sleep(for: .seconds(3))
            guard self.step == restored, self.checking == reached else { return }
            self.checking = nil
            EhDiagnostics.log("bisect: the loop did not come back with every part restored; "
                              + "the reader stays as shipped")
        }
    }

    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    @ObservationIgnored private var walk = 0

    /// No simulator here has the loop, so a test walks the stages as the loop would, to check
    /// that the reader survives every one. `EH_FIXTURE_BISECT_WALK` is `all` (every stage,
    /// then the loop "ends" at the last), `viewport` (it ends where the pages are left out and
    /// comes back when they return) or `header` (it ends without the header and stays away).
    private func fixtureWalk() {
        walk += 1
        let mine = walk
        guard phase != "closed", let mode = ProcessInfo.processInfo.environment["EH_FIXTURE_BISECT_WALK"] else { return }
        let last = phase != "pages" || mode == "all" ? Self.stages.count - 1 : (mode == "viewport" ? 2 : 3)
        Task { @MainActor in
            while self.walk == mine, self.index < last, self.settled == nil {
                try? await Task.sleep(for: .milliseconds(300))
                guard self.walk == mine else { return }
                self.lastAdvance = 0
                self.loopContinues()
            }
            guard mode != "header" else { return }
            // The loop "comes back" once every part is restored.
            while self.walk == mine, self.settled == nil {
                try? await Task.sleep(for: .milliseconds(200))
                guard self.walk == mine, self.checking != nil else { continue }
                self.lastAdvance = 0
                self.loopContinues()
            }
        }
    }
    #endif
}

/// Applies a modifier, or not, for `EhReaderBisect`.
struct EhBisectOptional<Wrapped: ViewModifier>: ViewModifier {
    let installed: Bool
    let modifier: Wrapped

    func body(content: Content) -> some View {
        if installed { content.modifier(modifier) } else { content }
    }
}

/// A passive view that reports what UIKit tells it while it is laid out. A size, safe-area
/// inset or appearance that keeps flipping is how one layout pass never ends, and the device
/// that shows it has no debugger attached.
struct EhDiagnosticsProbe: UIViewRepresentable {
    let name: String

    func makeUIView(context: Context) -> ProbeView { ProbeView(name: name) }
    func updateUIView(_ view: ProbeView, context: Context) {}

    final class ProbeView: UIView {
        private let name: String
        private var size = CGSize(width: -1, height: -1)
        private var changes = 0
        private var windowStart = 0.0
        private var windowChanges = 0

        init(name: String) {
            self.name = name
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            EhDiagnostics.count(name + ".layout")
            guard bounds.size != size else { return }
            size = bounds.size
            EhDiagnostics.event(name + ".size", "\(Int(size.width))x\(Int(size.height))")
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            let insets = safeAreaInsets
            EhDiagnostics.event(name + ".safeArea", "top=\(insets.top) left=\(insets.left) bottom=\(insets.bottom) right=\(insets.right)")
        }

        override func traitCollectionDidChange(_ previous: UITraitCollection?) {
            super.traitCollectionDidChange(previous)
            let traits = traitCollection
            changes += 1
            // Which traits differ: the first few times, then now and then.
            if changes <= 6 || changes % 3000 == 0 {
                let changed = traits.changedTraits(from: previous).map { String(describing: $0) }.joined(separator: ", ")
                EhDiagnostics.log("\(name) trait change #\(changes): [\(changed)]")
                if changes <= 3 {
                    EhDiagnostics.log("\(name) traits before: \(previous?.description ?? "nil")")
                    EhDiagnostics.log("\(name) traits after: \(traits.description)")
                }
            }
            guard previous?.userInterfaceStyle != traits.userInterfaceStyle
                    || previous?.horizontalSizeClass != traits.horizontalSizeClass
                    || previous?.verticalSizeClass != traits.verticalSizeClass else {
                EhDiagnostics.count(name + ".otherTraits")
                noteStorm()
                return
            }
            EhDiagnostics.event(name + ".traits", "style \(previous?.userInterfaceStyle.rawValue ?? -1)→\(traits.userInterfaceStyle.rawValue) "
                                + "h=\(traits.horizontalSizeClass.rawValue) v=\(traits.verticalSizeClass.rawValue)")
        }

        /// Three hundred trait notifications inside half a second is the update loop that
        /// freezes the reader on iPadOS 17: tell the bisection to leave the next part out. (The
        /// hosting view's own passes are counted too; the bisection takes one step per window.)
        private func noteStorm() {
            guard name == EhReaderBisect.probeName else { return }
            let now = CFAbsoluteTimeGetCurrent()
            if now - windowStart > 0.5 {
                windowStart = now
                windowChanges = 0
            }
            windowChanges += 1
            guard windowChanges >= 300 else { return }
            windowChanges = 0
            windowStart = now
            EhReaderBisect.shared.loopContinues()
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            // SwiftUI's own view around this one: the door its children's traits come through.
            if name == EhReaderBisect.probeName, let superview { EhDiagnostics.logMethodMap(of: superview, upTo: UIView.self) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            EhDiagnostics.event(name + ".window", window == nil ? "left" : "entered")
            guard name == EhReaderBisect.probeName else { return }
            // The SwiftUI hosting view this probe sits in.
            var host: UIView?
            var node = superview
            while let view = node, host == nil {
                if String(describing: type(of: view)).contains("HostingView") { host = view }
                node = view.superview
            }
            EhDiagnostics.watchLayoutRequests(of: window == nil ? nil : host, by: self)
        }
    }
}
#endif

