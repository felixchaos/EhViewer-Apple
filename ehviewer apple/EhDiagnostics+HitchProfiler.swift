import Foundation
import MachO
#if os(iOS)
import UIKit
#endif

/// Where the main thread spends the time of a dropped frame.
///
/// A run-loop observer notes when the main thread wakes and when it goes back to waiting; a
/// periodic summary counts the busy periods long enough to drop frames. A sampler thread looks
/// at that note every 3 ms and, only once the main thread has been busy for 8 ms, stops it for a
/// moment and walks its stack. Identical stacks are counted together under a short tag for what
/// is on screen (`setHitchContext`), and the most sampled ones are written to the log with the
/// app functions the samples were in. While
/// frames are smooth the main thread pays two timestamps per run-loop turn and is never stopped.
nonisolated extension EhDiagnostics {

    // MARK: - Context

    private static let contextLock = NSLock()
    nonisolated(unsafe) private static var contextNames = ["launch"]
    nonisolated(unsafe) private static var contextIDs = ["launch": 0]
    /// [0] the top scene's tag, [1] an overlay's tag plus one (the reader), 0 while none is up.
    /// Written on the main thread; the sampler reads them as whole words.
    private static let contextSlots: UnsafeMutablePointer<Int> = {
        let slots = UnsafeMutablePointer<Int>.allocate(capacity: 2)
        slots.initialize(repeating: 0, count: 2)
        return slots
    }()

    /// Names what the top scene shows ("home", "detail", ...), for the stacks sampled from now on.
    static func setHitchContext(_ tag: String) {
        contextSlots[0] = contextID(tag)
    }

    /// Names a layer over every scene (the reader) while it is up; nil when it closes.
    static func setHitchOverlay(_ tag: String?) {
        contextSlots[1] = tag.map { contextID($0) + 1 } ?? 0
    }

    private static func contextID(_ tag: String) -> Int {
        contextLock.lock()
        defer { contextLock.unlock() }
        if let id = contextIDs[tag] { return id }
        contextNames.append(tag)
        contextIDs[tag] = contextNames.count - 1
        return contextNames.count - 1
    }

    private static var currentContext: Int {
        let overlay = contextSlots[1]
        return overlay != 0 ? overlay - 1 : contextSlots[0]
    }

    private static func contextName(_ id: Int) -> String {
        contextLock.lock()
        defer { contextLock.unlock() }
        return id < contextNames.count ? contextNames[id] : "?"
    }

    // MARK: - The main thread's stack

    #if arch(arm64)
    /// The main thread's Mach port and the bounds of its stack, taken on the main thread at start.
    nonisolated(unsafe) private static var mainThread: thread_act_t = 0
    nonisolated(unsafe) private static var mainStackLow: UInt = 0
    nonisolated(unsafe) private static var mainStackHigh: UInt = 0
    /// SwiftUI's stacks run hundreds of frames deep; the walk stops here.
    static let walkCapacity = 512

    @MainActor static func captureMainThread() {
        let thread = pthread_self()
        mainStackHigh = UInt(bitPattern: pthread_get_stackaddr_np(thread))
        mainStackLow = mainStackHigh - UInt(pthread_get_stacksize_np(thread))
        mainThread = mach_thread_self()
    }

    /// Stops the main thread, walks its frame pointers into `buffer` (the pc, the link register,
    /// then one return address per frame, leaf first) and lets it go on. While it is stopped this
    /// makes Mach calls, reads the main thread's stack and writes into `buffer`: no allocation and
    /// no lock, as the main thread may hold the allocator's. A frame record is read only inside the
    /// stack's bounds, so a broken frame pointer ends the walk instead of faulting.
    static func walkMainThread(into buffer: UnsafeMutablePointer<UInt>, capacity: Int) -> Int {
        let thread = mainThread
        let stackHigh = mainStackHigh
        guard thread != 0, capacity >= 2, thread_suspend(thread) == KERN_SUCCESS else { return 0 }
        var count = 0
        var state = arm_thread_state64_t()
        var stateCount = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &state) { pointer in
            pointer.withMemoryRebound(to: natural_t.self, capacity: Int(stateCount)) {
                thread_get_state(thread, ARM_THREAD_STATE64, $0, &stateCount)
            }
        }
        if result == KERN_SUCCESS {
            let addressMask: UInt = 0x0000_000F_FFFF_FFFF
            buffer[0] = UInt(state.__pc) & addressMask
            buffer[1] = UInt(state.__lr) & addressMask
            count = 2
            let stackLow = max(mainStackLow, UInt(state.__sp))
            var frame = UInt(state.__fp)
            while count < capacity, frame & 0xF == 0, frame >= stackLow, frame <= stackHigh &- 16 {
                guard let record = UnsafePointer<UInt>(bitPattern: frame) else { break }
                // An async frame marks its saved frame pointer with bit 60; its record lies in
                // the task's context, off this stack, where the bounds check ends the walk.
                let next = record[0] & ~(UInt(1) << 60)
                let returnAddress = record[1] & addressMask
                guard returnAddress != 0 else { break }
                buffer[count] = returnAddress
                count += 1
                guard next > frame else { break }
                frame = next
            }
        }
        thread_resume(thread)
        return count
    }

    /// The `[low, high)` range of the app's own code: frames there are the ones a dSYM names.
    nonisolated(unsafe) private static var appCode: (low: UInt, high: UInt) = (0, 0)

    private static func findAppCode() {
        let header = #dsohandle.assumingMemoryBound(to: mach_header_64.self)
        var size: UInt = 0
        guard let text = getsegmentdata(header, "__TEXT", &size) else { return }
        let low = UInt(bitPattern: text)
        appCode = (low, low + size)
    }

    static func isAppCode(_ address: UInt) -> Bool {
        address >= appCode.low && address < appCode.high
    }

    /// The first `leaf` frames, and up to `app` frames of the app's own code from anywhere in the
    /// stack, leaf-most first; each with its depth.
    static func keptFrames(_ buffer: UnsafePointer<UInt>, count: Int, leaf: Int, app: Int)
        -> (app: [(index: Int, address: UInt)], leaf: [(index: Int, address: UInt)]) {
        var appFrames: [(index: Int, address: UInt)] = []
        for index in 0..<count where isAppCode(buffer[index]) {
            appFrames.append((index, buffer[index]))
            if appFrames.count == app { break }
        }
        // The link register repeats the first frame record's return address unless the leaf
        // function keeps no frame of its own; a repeat is left out.
        var leafFrames: [(index: Int, address: UInt)] = []
        for index in 0..<count where leafFrames.count < leaf {
            if index == 1, count > 2, buffer[1] == buffer[2] { continue }
            leafFrames.append((index, buffer[index]))
        }
        return (appFrames, leafFrames)
    }
    #endif

    // MARK: - Busy periods

    #if os(iOS)
    private static let ticksPerMillisecond: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return 1_000_000 * Double(info.denom) / Double(info.numer)
    }()

    private static func ticks(milliseconds: Double) -> UInt64 { UInt64(milliseconds * ticksPerMillisecond) }

    /// The Mach time at which the main thread last left its run loop's wait; 0 while it waits.
    /// Written by the main thread only; the sampler reads it as one aligned word.
    private static let busySince: UnsafeMutablePointer<UInt64> = {
        let word = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)
        word.initialize(to: 0)
        return word
    }()

    /// Busy periods since the last 5-second summary; main thread only.
    private struct BusyCounts {
        var over12 = 0, over25 = 0, over50 = 0, over100 = 0
        var time12: UInt64 = 0
    }
    nonisolated(unsafe) private static var busyCounts = BusyCounts()
    nonisolated(unsafe) private static var busyOver100SinceLaunch = 0
    nonisolated(unsafe) private static var busyLimits: (ms12: UInt64, ms25: UInt64, ms50: UInt64, ms100: UInt64) = (0, 0, 0, 0)

    /// The main thread is busy from the moment its run loop wakes (or a loop is entered or left,
    /// which happens inside work) until the loop goes back to waiting. Waiting at any depth of
    /// nested loops is idle, so nesting needs no bookkeeping: a nested loop that waits ends the
    /// period, and its exit starts the next one for the work around it. The wake observer runs
    /// before every other, the sleep observer after every other (Core Animation's commit included).
    @MainActor private static func installBusyObservers() {
        let busy = busySince
        busyLimits = (ticks(milliseconds: 12), ticks(milliseconds: 25), ticks(milliseconds: 50), ticks(milliseconds: 100))
        busy.pointee = mach_absolute_time()
        let wakes = CFRunLoopActivity.entry.rawValue | CFRunLoopActivity.afterWaiting.rawValue
        let wake = CFRunLoopObserverCreateWithHandler(nil, wakes, true, Int.min) { _, _ in
            if busy.pointee == 0 { busy.pointee = mach_absolute_time() }
        }
        let sleeps = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue
        let sleep = CFRunLoopObserverCreateWithHandler(nil, sleeps, true, Int.max) { _, activity in
            if activity == .exit {
                if busy.pointee == 0 { busy.pointee = mach_absolute_time() }
                return
            }
            let start = busy.pointee
            guard start != 0 else { return }
            busy.pointee = 0
            busyPeriodEnded(mach_absolute_time() &- start)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), wake, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), sleep, .commonModes)
    }

    private static func busyPeriodEnded(_ length: UInt64) {
        let limits = busyLimits
        guard length >= limits.ms12 else { return }
        busyCounts.over12 += 1
        busyCounts.time12 &+= length
        if length >= limits.ms25 { busyCounts.over25 += 1 }
        if length >= limits.ms50 { busyCounts.over50 += 1 }
        if length >= limits.ms100 {
            busyCounts.over100 += 1
            busyOver100SinceLaunch += 1
        }
    }

    /// The busy periods since the last call, for the 5-second summary; empty when there were none.
    @MainActor static func takeBusySummary() -> String {
        let counts = busyCounts
        busyCounts = BusyCounts()
        guard counts.over12 > 0 else { return "" }
        return String(format: " busy>=12ms=%d >=25ms=%d >=50ms=%d >=100ms=%d busyTime=%.0fms",
                      counts.over12, counts.over25, counts.over50, counts.over100,
                      Double(counts.time12) / ticksPerMillisecond)
    }
    #endif

    // MARK: - Sampler

    #if os(iOS) && arch(arm64)
    private static let samplePeriodMilliseconds = 3.0
    private static let sampleAfterMilliseconds = 8.0
    private static let keptLeafFrames = 12
    private static let keptAppFrames = 40
    /// Distinct stacks kept; past it those seen once are dropped.
    private static let maximumStacks = 3000
    private static let dumpedStacks = 20
    private static let dumpBytes = 58_000
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    /// A UI test lasts less than a minute; it gets dumps to read.
    private static let dumpInterval = 10.0
    #else
    private static let dumpInterval = 300.0
    #endif

    /// 1 while the app is in the foreground and the sampler runs. Written on the main thread.
    private static let samplerActive: UnsafeMutablePointer<Int> = {
        let word = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        word.initialize(to: 1)
        return word
    }()
    private static let samplerWake = DispatchSemaphore(value: 0)

    private struct StackKey: Hashable {
        let context: Int
        let frames: [UInt]
    }

    private struct StackEntry {
        var samples: Int
        let app: [(index: Int, address: UInt)]
        let leaf: [(index: Int, address: UInt)]
    }

    /// Every sampled stack since launch. Written by the sampler, read by the test hook.
    private static let profileLock = NSLock()
    nonisolated(unsafe) private static var profile: [StackKey: StackEntry] = [:]
    nonisolated(unsafe) private static var profileSamples = 0
    /// Samples by the leaf-most app function on the stack (where the app's own code was when the
    /// main thread was busy), with one address of it to print.
    nonisolated(unsafe) private static var appFunctionSamples: [UInt: (count: Int, address: UInt)] = [:]
    private static let dumpedAppFunctions = 15

    /// One busy period being sampled; the sampler thread's own.
    private struct Period {
        var start: UInt64 = 0
        var context = 0
        var samples = 0
        /// The leaf-most app frame of each sample, by function, with one address to print.
        var topFrames: [UInt: (count: Int, address: UInt)] = [:]
    }

    @MainActor static func startHitchProfiler() {
        findAppCode()
        _ = contextSlots
        _ = ticksPerMillisecond
        installBusyObservers()
        if UIApplication.shared.applicationState == .background { samplerActive.pointee = 0 }
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            guard samplerActive.pointee == 0 else { return }
            samplerActive.pointee = 1
            samplerWake.signal()
        }
        // The sampler writes the profile when it sees this, before the app is suspended.
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            samplerActive.pointee = 0
        }
        let thread = Thread { runSampler() }
        thread.name = "eh.diagnostics.hitch-sampler"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private static func runSampler() {
        let buffer = UnsafeMutablePointer<UInt>.allocate(capacity: walkCapacity)
        let busy = busySince
        let active = samplerActive
        let period = ticks(milliseconds: samplePeriodMilliseconds)
        let threshold = ticks(milliseconds: sampleAfterMilliseconds)
        let dumpEvery = ticks(milliseconds: dumpInterval * 1000)
        var current = Period()
        var unwritten = false
        var lastDump = mach_absolute_time()
        var deadline = lastDump
        while true {
            if active.pointee == 0 {
                if current.start != 0 { finish(&current, end: mach_absolute_time()) }
                if unwritten { dumpProfile(why: "background") }
                unwritten = false
                samplerWake.wait()
                lastDump = mach_absolute_time()
                deadline = lastDump
                continue
            }
            deadline &+= period
            if deadline <= mach_absolute_time() { deadline = mach_absolute_time() &+ period }
            mach_wait_until(deadline)
            let start = busy.pointee
            let now = mach_absolute_time()
            if current.start != 0, start != current.start { finish(&current, end: now) }
            if start != 0, now > start, now - start >= threshold {
                if current.start == 0 { current = Period(start: start, context: currentContext) }
                if takeSample(buffer, into: &current) { unwritten = true }
            } else if unwritten, now &- lastDump >= dumpEvery {
                dumpProfile(why: "periodic")
                unwritten = false
                lastDump = now
            }
        }
    }

    private static func takeSample(_ buffer: UnsafeMutablePointer<UInt>, into period: inout Period) -> Bool {
        let count = walkMainThread(into: buffer, capacity: walkCapacity)
        guard count > 0 else { return false }
        // The main thread runs again from here on.
        let kept = keptFrames(buffer, count: count, leaf: keptLeafFrames, app: keptAppFrames)
        var frames: [UInt] = []
        frames.reserveCapacity(kept.app.count + kept.leaf.count + 1)
        for frame in kept.app { frames.append(function(of: frame.address)) }
        frames.append(.max)
        for frame in kept.leaf { frames.append(function(of: frame.address)) }
        let key = StackKey(context: period.context, frames: frames)
        profileLock.lock()
        if profile[key] != nil {
            profile[key]?.samples += 1
        } else {
            if profile.count >= maximumStacks { profile = profile.filter { $0.value.samples > 1 } }
            if profile.count < maximumStacks { profile[key] = StackEntry(samples: 1, app: kept.app, leaf: kept.leaf) }
        }
        profileSamples += 1
        if let top = kept.app.first {
            appFunctionSamples[function(of: top.address), default: (0, top.address)].count += 1
        }
        profileLock.unlock()
        period.samples += 1
        if let top = kept.app.first {
            period.topFrames[function(of: top.address), default: (0, top.address)].count += 1
        }
        return true
    }

    /// Function starts by address, the sampler's own; emptied when it grows large.
    nonisolated(unsafe) private static var functionStarts: [UInt: UInt] = [:]

    /// Stacks are counted by function, not by address: the pc moves inside a function from one
    /// sample to the next, and a loop or a view update reaches the same functions from slightly
    /// different call sites. A frame counts by the start of its nearest symbol (on a device, the
    /// nearest exported one for the system's frameworks); the printed frames keep their addresses.
    private static func function(of address: UInt) -> UInt {
        if let start = functionStarts[address] { return start }
        var info = Dl_info()
        var start = address
        if dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let symbol = info.dli_saddr {
            start = UInt(bitPattern: symbol)
        }
        if functionStarts.count >= 50_000 { functionStarts.removeAll(keepingCapacity: true) }
        functionStarts[address] = start
        return start
    }

    /// A period of 100 ms or more gets one line at once, with the app frame its samples were in
    /// most often, so a single bad moment can be found in the timeline.
    private static func finish(_ period: inout Period, end: UInt64) {
        let milliseconds = Double(end &- period.start) / ticksPerMillisecond
        if milliseconds >= 100, period.samples > 0 {
            let top = period.topFrames.values.max { $0.count < $1.count }
            let frame = top.map { String(format: "%d/%d: ", $0.count, period.samples) + frameText($0.address) }
                ?? "none of \(period.samples) samples"
            log(String(format: "HITCH ~%.0f ms [%@] %d samples | top app frame %@",
                       milliseconds, contextName(period.context), period.samples, frame))
        }
        period = Period()
    }

    /// The most sampled stacks since launch, each as a header line and then its frames in the
    /// hang report's format: app frames, a separator, the leaf frames.
    private static func dumpProfile(why: String) {
        profileLock.lock()
        let top = profile.sorted { $0.value.samples > $1.value.samples }.prefix(dumpedStacks)
        let total = profileSamples
        let distinct = profile.count
        let functions = appFunctionSamples.values.sorted { $0.count > $1.count }.prefix(dumpedAppFunctions)
        profileLock.unlock()
        var text = String(format: "PROFILE (%@) main thread busy over %.0f ms, since launch: %d samples every %.0f ms "
                          + "(%.0f ms) in %d stacks", why, sampleAfterMilliseconds, total,
                          samplePeriodMilliseconds, Double(total) * samplePeriodMilliseconds, distinct)
        text += "\n      by the leaf-most app function on the stack:"
        for (rank, function) in functions.enumerated() {
            text += String(format: "\n      %d samples %.0f ms:", function.count, Double(function.count) * samplePeriodMilliseconds)
            text += describe([(index: rank + 1, address: function.address)])
        }
        text += "\n      top \(top.count) stacks:"
        for (rank, stack) in top.enumerated() {
            var part = String(format: "\n      #%d [%@] %d samples %.0f ms", rank + 1, contextName(stack.key.context),
                              stack.value.samples, Double(stack.value.samples) * samplePeriodMilliseconds)
            part += stack.value.app.isEmpty ? "\n        -- no app frames" : describe(stack.value.app)
            part += "\n        -- leaf frames"
            part += describe(stack.value.leaf)
            if text.utf8.count + part.utf8.count > dumpBytes {
                text += "\n      (\(top.count - rank) more stacks left out to keep the dump small)"
                break
            }
            text += part
        }
        logNow(text)
    }
    #endif

    // MARK: - Test hook

    #if DEBUG && os(iOS) && arch(arm64)
    /// Every stack sampled since launch (all kept frames, app frames first) with its context and
    /// sample count, and the number of busy periods of 100 ms or more since launch.
    @MainActor static func hitchProfileForTesting() -> (stacks: [(context: String, samples: Int, frames: [UInt])], over100: Int) {
        profileLock.lock()
        let entries = Array(profile)
        profileLock.unlock()
        let stacks = entries.map { entry in
            (context: contextName(entry.key.context), samples: entry.value.samples,
             frames: (entry.value.app + entry.value.leaf).map { $0.address })
        }
        return (stacks, busyOver100SinceLaunch)
    }
    #endif
}
