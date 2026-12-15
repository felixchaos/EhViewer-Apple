import Foundation
import MachO
#if os(iOS)
import UIKit
#endif

/// Where the main thread spends the time of a dropped frame.
///
/// A run-loop observer notes when the main thread wakes and when it goes back to waiting; the
/// 5-second summary counts the busy periods long enough to drop frames. A sampler thread looks at
/// that note every 3 ms and, once the main thread has been busy for 4 ms, stops it for a moment
/// and walks its stack. A period's samples are kept aside while it runs and join the profile only
/// if it lasted 12 ms or more, so the profile is exactly the busy periods the `busy>=12ms` counter
/// counts. Samples are counted under a short tag for what is on screen (`setHitchContext`): by app
/// function, by library on the stack, by leaf library and leaf function, and by whole stack. While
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

    // MARK: Loaded images

    /// One loaded image's code.
    private struct LoadedImage {
        let low: UInt
        let high: UInt
        /// Names the image in the tables: the `low` of the first image loaded under its name, as a
        /// simulator loads some frameworks twice.
        let id: UInt
        let name: String
        /// Inside the app's bundle: the executable, and in Debug its dylib and the test bundle.
        let isApp: Bool
        /// The system's base libraries, under every framework's code.
        let isBase: Bool
        let isCoreFoundation: Bool
        /// Holds GSEventRunModal, on which the main run loop runs.
        let isGraphicsServices: Bool
    }

    private static let imagesLock = NSLock()
    /// Sorted by `low`; rebuilt when the number of loaded images changes. Guarded by `imagesLock`.
    nonisolated(unsafe) private static var loadedImages: [LoadedImage] = []
    nonisolated(unsafe) private static var loadedImagesByID: [UInt: LoadedImage] = [:]
    nonisolated(unsafe) private static var loadedImageCount: UInt32 = 0

    private static let baseLibraryPrefixes = ["libsystem_", "libobjc", "libswiftCore", "libswift_Concurrency",
                                              "libdispatch", "libc++", "dyld"]

    /// Holds `imagesLock`.
    private static func refreshImages() {
        let count = _dyld_image_count()
        guard count != loadedImageCount else { return }
        loadedImageCount = count
        let bundle = Bundle.main.bundlePath + "/"
        let resolvedBundle = URL(fileURLWithPath: Bundle.main.bundlePath).resolvingSymlinksInPath().path + "/"
        var list: [LoadedImage] = []
        var ids: [String: UInt] = [:]
        for image in loadedImages { ids[image.name] = image.id }
        for index in 0..<count {
            guard let header = _dyld_get_image_header(index), let rawPath = _dyld_get_image_name(index) else { continue }
            var size: UInt = 0
            let text = header.withMemoryRebound(to: mach_header_64.self, capacity: 1) { getsegmentdata($0, "__TEXT", &size) }
            guard let text, size > 0 else { continue }
            let path = String(cString: rawPath)
            let name = path.split(separator: "/").last.map(String.init) ?? path
            let low = UInt(bitPattern: text)
            let id = ids[name] ?? low
            ids[name] = id
            list.append(LoadedImage(low: low, high: low + size, id: id, name: name,
                                    isApp: path.hasPrefix(bundle) || path.hasPrefix(resolvedBundle),
                                    isBase: name == "CoreFoundation" || baseLibraryPrefixes.contains { name.hasPrefix($0) },
                                    isCoreFoundation: name == "CoreFoundation",
                                    isGraphicsServices: name == "GraphicsServices"))
        }
        list.sort { $0.low < $1.low }
        loadedImages = list
        for image in list where image.id == image.low { loadedImagesByID[image.id] = image }
    }

    /// The index in `loadedImages` of the image holding `address`. Holds `imagesLock`.
    private static func imageIndex(of address: UInt) -> Int? {
        func search() -> Int? {
            var low = 0, high = loadedImages.count
            while low < high {
                let middle = (low + high) / 2
                if loadedImages[middle].low <= address { low = middle + 1 } else { high = middle }
            }
            guard low > 0, address < loadedImages[low - 1].high else { return nil }
            return low - 1
        }
        if let found = search() { return found }
        // An image loaded since the table was made.
        let before = loadedImageCount
        refreshImages()
        return loadedImageCount != before ? search() : nil
    }

    /// The first `leaf` frames, and up to `app` frames of the app's own code (the ones a dSYM
    /// names) from anywhere in the stack, leaf-most first; each with its depth.
    static func keptFrames(_ buffer: UnsafePointer<UInt>, count: Int, leaf: Int, app: Int)
        -> (app: [(index: Int, address: UInt)], leaf: [(index: Int, address: UInt)]) {
        var appFrames: [(index: Int, address: UInt)] = []
        imagesLock.lock()
        if loadedImages.isEmpty { refreshImages() }
        for index in 0..<count where imageIndex(of: buffer[index]).map({ loadedImages[$0].isApp }) ?? false {
            appFrames.append((index, buffer[index]))
            if appFrames.count == app { break }
        }
        imagesLock.unlock()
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

    /// The last periods of 12 ms or more, as (length, start) pairs in a ring the main thread
    /// writes and the sampler reads a tick later: the exact length of a period the sampler saw end.
    private static let longPeriodSlots = 16
    private static let longPeriods: UnsafeMutablePointer<UInt64> = {
        let words = UnsafeMutablePointer<UInt64>.allocate(capacity: 2 * longPeriodSlots)
        words.initialize(repeating: 0, count: 2 * longPeriodSlots)
        return words
    }()
    nonisolated(unsafe) private static var nextLongPeriod = 0

    /// Busy periods since the last 5-second summary; main thread only.
    private struct BusyCounts {
        var over12 = 0, over25 = 0, over50 = 0, over100 = 0
        var time12: UInt64 = 0
    }
    nonisolated(unsafe) private static var busyCounts = BusyCounts()
    nonisolated(unsafe) private static var busyOver12SinceLaunch = 0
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
        _ = longPeriods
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
            busyPeriodEnded(start: start, length: mach_absolute_time() &- start)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), wake, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), sleep, .commonModes)
    }

    private static func busyPeriodEnded(start: UInt64, length: UInt64) {
        let limits = busyLimits
        guard length >= limits.ms12 else { return }
        let slot = nextLongPeriod % longPeriodSlots
        nextLongPeriod &+= 1
        longPeriods[2 * slot] = length
        longPeriods[2 * slot + 1] = start
        busyCounts.over12 += 1
        busyCounts.time12 &+= length
        busyOver12SinceLaunch += 1
        if length >= limits.ms25 { busyCounts.over25 += 1 }
        if length >= limits.ms50 { busyCounts.over50 += 1 }
        if length >= limits.ms100 {
            busyCounts.over100 += 1
            busyOver100SinceLaunch += 1
        }
    }

    /// The length the main thread recorded for the period that began at `start`, if it lasted
    /// 12 ms or more.
    private static func recordedLength(ofPeriodStartingAt start: UInt64) -> UInt64? {
        for slot in 0..<longPeriodSlots where longPeriods[2 * slot + 1] == start {
            return longPeriods[2 * slot]
        }
        return nil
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
    private static let sampleAfterMilliseconds = 4.0
    private static let profiledPeriodMilliseconds = 12.0
    private static let keptLeafFrames = 12
    private static let keptAppFrames = 40
    /// Distinct stacks kept; past it those seen once are dropped.
    private static let maximumStacks = 3000
    private static let dumpedStacks = 12
    private static let dumpedContexts = 6
    private static let tableRows = 8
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

    /// Frame 0's image, and when that is a base library the first image above it that is not.
    private struct LeafLibrary: Hashable {
        let leaf: UInt
        let caller: UInt
    }

    /// What one sample says, worked out on the sampler thread after the main thread runs again.
    private struct Sample {
        let key: StackKey
        let app: [(index: Int, address: UInt)]
        let leaf: [(index: Int, address: UInt)]
        /// The leaf-most app function above the run loop other than `main`; 0 when there is none.
        let appFunction: UInt
        let appAddress: UInt
        /// Every image on the stack above the run loop, once each.
        let images: [UInt]
        let leafLibrary: LeafLibrary
        let leafFunction: UInt
        let leafAddress: UInt
    }

    /// One context's tables. Function keys are function starts; 0 is "no app code".
    private struct ContextTables {
        var samples = 0
        var appFunctions: [UInt: (count: Int, address: UInt)] = [:]
        var images: [UInt: Int] = [:]
        var leafLibraries: [LeafLibrary: Int] = [:]
        /// With the pc of one sample in the function, to print.
        var leafFunctions: [UInt: (count: Int, address: UInt)] = [:]
    }

    /// The profile since launch. Written by the sampler, read by the test hook.
    private static let profileLock = NSLock()
    nonisolated(unsafe) private static var profile: [StackKey: StackEntry] = [:]
    nonisolated(unsafe) private static var contextTables: [Int: ContextTables] = [:]
    nonisolated(unsafe) private static var profileSamples = 0
    /// Samples of periods that ended under 12 ms, dropped.
    nonisolated(unsafe) private static var droppedSamples = 0

    /// One busy period being sampled; the sampler thread's own.
    private struct Period {
        var start: UInt64 = 0
        var context = 0
        var samples: [Sample] = []
    }

    @MainActor static func startHitchProfiler() {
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
        let profiled = ticks(milliseconds: profiledPeriodMilliseconds)
        let dumpEvery = ticks(milliseconds: dumpInterval * 1000)
        imagesLock.lock()
        refreshImages()
        imagesLock.unlock()
        var current = Period()
        // Periods seen to end at the last tick: by this one the main thread's record of their
        // length is there to read.
        var ended: [Period] = []
        var unwritten = false
        var lastDump = mach_absolute_time()
        var deadline = lastDump
        while true {
            if active.pointee == 0 {
                for period in ended where finish(period) { unwritten = true }
                ended.removeAll()
                // The period running now (the main thread handling the move to the background).
                if current.start != 0 {
                    let length = mach_absolute_time() &- current.start
                    if length >= profiled { commit(current, length: length) ; unwritten = true } else { drop(current) }
                    current = Period()
                }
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
            for period in ended where finish(period) { unwritten = true }
            ended.removeAll()
            let start = busy.pointee
            let now = mach_absolute_time()
            if current.start != 0, start != current.start {
                ended.append(current)
                current = Period()
            }
            if start != 0, now > start, now - start >= threshold {
                if current.start == 0 { current = Period(start: start, context: currentContext) }
                if let sample = takeSample(buffer, context: current.context) { current.samples.append(sample) }
            } else if unwritten, ended.isEmpty, now &- lastDump >= dumpEvery {
                dumpProfile(why: "periodic")
                unwritten = false
                lastDump = now
            }
        }
    }

    /// A period that ended joins the profile if the main thread recorded it as 12 ms or more.
    private static func finish(_ period: Period) -> Bool {
        guard let length = recordedLength(ofPeriodStartingAt: period.start) else {
            drop(period)
            return false
        }
        commit(period, length: length)
        return true
    }

    private static func drop(_ period: Period) {
        guard !period.samples.isEmpty else { return }
        profileLock.lock()
        droppedSamples += period.samples.count
        profileLock.unlock()
    }

    private static func commit(_ period: Period, length: UInt64) {
        guard !period.samples.isEmpty else { return }
        profileLock.lock()
        var tables = contextTables[period.context] ?? ContextTables()
        for sample in period.samples {
            if profile[sample.key] != nil {
                profile[sample.key]?.samples += 1
            } else {
                if profile.count >= maximumStacks { profile = profile.filter { $0.value.samples > 1 } }
                if profile.count < maximumStacks {
                    profile[sample.key] = StackEntry(samples: 1, app: sample.app, leaf: sample.leaf)
                }
            }
            tables.samples += 1
            tables.appFunctions[sample.appFunction, default: (0, sample.appAddress)].count += 1
            for image in sample.images { tables.images[image, default: 0] += 1 }
            tables.leafLibraries[sample.leafLibrary, default: 0] += 1
            tables.leafFunctions[sample.leafFunction, default: (0, sample.leafAddress)].count += 1
        }
        contextTables[period.context] = tables
        profileSamples += period.samples.count
        profileLock.unlock()
        let milliseconds = Double(length) / ticksPerMillisecond
        if milliseconds >= 100 { logHitch(period, milliseconds: milliseconds) }
    }

    /// A period of 100 ms or more gets one line at once, so a single bad moment can be found in
    /// the timeline: its app function and the libraries most often on its stack.
    private static func logHitch(_ period: Period, milliseconds: Double) {
        var functions: [UInt: (count: Int, address: UInt)] = [:]
        var images: [UInt: Int] = [:]
        for sample in period.samples {
            if sample.appFunction != 0 {
                functions[sample.appFunction, default: (0, sample.appAddress)].count += 1
            }
            for image in sample.images { images[image, default: 0] += 1 }
        }
        let app = functions.values.max { $0.count < $1.count }
            .map { String(format: "%d/%d ", $0.count, period.samples.count) + frameText($0.address) } ?? "no app code"
        imagesLock.lock()
        let libraries = images.filter { loadedImagesByID[$0.key].map { !$0.isBase && !$0.isApp } ?? false }
            .sorted { $0.value > $1.value }.prefix(3)
            .map { "\(loadedImagesByID[$0.key]?.name ?? "?") \($0.value)" }.joined(separator: " ")
        imagesLock.unlock()
        log(String(format: "HITCH %.0f ms [%@] %d samples | app: %@ | in: %@", milliseconds,
                   contextName(period.context), period.samples.count, app, libraries.isEmpty ? "-" : libraries))
    }

    /// Function starts by address, the sampler's own; emptied when it grows large.
    nonisolated(unsafe) private static var functionStarts: [UInt: UInt] = [:]
    /// Starts of the functions at the root of the main thread (`main`).
    nonisolated(unsafe) private static var rootFunctions: Set<UInt> = []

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
            if let name = info.dli_sname {
                let text = String(cString: name)
                if text == "main" || text == "__debug_main_executable_dylib_entry_point" || text.hasSuffix("$mainyyFZ") {
                    rootFunctions.insert(start)
                }
            }
        }
        if functionStarts.count >= 50_000 { functionStarts.removeAll(keepingCapacity: true) }
        functionStarts[address] = start
        return start
    }

    /// Walks the main thread and works out what the stack says, once it runs again.
    private static func takeSample(_ buffer: UnsafeMutablePointer<UInt>, context: Int) -> Sample? {
        let count = walkMainThread(into: buffer, capacity: walkCapacity)
        guard count > 0 else { return nil }
        // The main thread runs again from here on.
        let kept = keptFrames(buffer, count: count, leaf: keptLeafFrames, app: keptAppFrames)
        var frames: [UInt] = []
        frames.reserveCapacity(kept.app.count + kept.leaf.count + 1)
        for frame in kept.app { frames.append(function(of: frame.address)) }
        frames.append(.max)
        for frame in kept.leaf { frames.append(function(of: frame.address)) }

        imagesLock.lock()
        let imageIndices = (0..<count).map { imageIndex(of: buffer[$0]) }
        let images = loadedImages
        imagesLock.unlock()
        func image(_ depth: Int) -> LoadedImage? { imageIndices[depth].map { images[$0] } }
        // The frames under the work: from the root up through the main run loop's own
        // CoreFoundation frames (start, main, UIApplicationMain, GSEventRunModal, CFRunLoopRun, its
        // callout). Every stack has them, so they say nothing; the frames above them are the work.
        // The run loop is the deepest CoreFoundation frame, called from GraphicsServices; a stack
        // without it (launch, or one cut short at an async frame) is all work.
        var work = count
        var index = count - 1
        while index >= 0, !(image(index)?.isCoreFoundation ?? false) { index -= 1 }
        if index >= 0, index + 1 < count, image(index + 1)?.isGraphicsServices ?? false {
            while index >= 0, image(index)?.isCoreFoundation ?? false { index -= 1 }
            work = index + 1
        }
        var appFunction: UInt = 0
        var appAddress: UInt = 0
        var onStack: [UInt] = []
        for depth in 0..<work {
            guard let frameImage = image(depth) else { continue }
            if !onStack.contains(frameImage.id) { onStack.append(frameImage.id) }
            if appFunction == 0, frameImage.isApp {
                let start = function(of: buffer[depth])
                if !rootFunctions.contains(start) {
                    appFunction = start
                    appAddress = buffer[depth]
                }
            }
        }
        var leafLibrary = LeafLibrary(leaf: 0, caller: 0)
        if let leafImage = image(0) {
            var callerLow: UInt = 0
            if leafImage.isBase {
                for depth in 1..<count {
                    if let caller = image(depth), !caller.isBase {
                        callerLow = caller.id
                        break
                    }
                }
            }
            leafLibrary = LeafLibrary(leaf: leafImage.id, caller: callerLow)
        }
        return Sample(key: StackKey(context: context, frames: frames), app: kept.app, leaf: kept.leaf,
                      appFunction: appFunction, appAddress: appAddress, images: onStack,
                      leafLibrary: leafLibrary, leafFunction: function(of: buffer[0]), leafAddress: buffer[0])
    }

    /// The profile since launch: samples per context, then for the most sampled contexts their
    /// app functions, libraries on the stack, leaf libraries and leaf functions, then the most
    /// sampled whole stacks in the hang report's frame format (app frames, a separator, leaf frames).
    /// The tables always fit; stacks are left out first to keep the dump small.
    private static func dumpProfile(why: String) {
        profileLock.lock()
        let stacks = profile.sorted { $0.value.samples > $1.value.samples }.prefix(dumpedStacks)
        let contexts = contextTables.sorted { $0.value.samples > $1.value.samples }
        let total = profileSamples
        let distinct = profile.count
        profileLock.unlock()
        imagesLock.lock()
        let imageNames = loadedImagesByID.mapValues(\.name)
        imagesLock.unlock()
        func percent(_ count: Int, of total: Int) -> String { String(format: "%.0f%%", 100 * Double(count) / Double(max(total, 1))) }
        func milliseconds(_ samples: Int) -> String { String(format: "%.0f ms", Double(samples) * samplePeriodMilliseconds) }

        var text = String(format: "PROFILE (%@) main thread in busy periods of %.0f ms or more (the busy>=12ms periods), "
                          + "sampled every %.0f ms from %.0f ms in: %d samples (%@) since launch in %d stacks",
                          why, profiledPeriodMilliseconds, samplePeriodMilliseconds, sampleAfterMilliseconds,
                          total, milliseconds(total), distinct)
        text += "\n      by context:"
        for (context, tables) in contexts {
            text += "\n        \(contextName(context)) \(tables.samples) samples \(milliseconds(tables.samples))"
        }
        for (context, tables) in contexts.prefix(dumpedContexts) {
            let name = contextName(context)
            let all = tables.samples
            text += "\n      [\(name)] app function, leaf-most above the run loop (\(all) samples):"
            for row in tables.appFunctions.sorted(by: { $0.value.count > $1.value.count }).prefix(tableRows) {
                text += "\n        \(row.value.count) samples \(percent(row.value.count, of: all)):"
                text += row.key == 0 ? " (no app code on the stack)" : describe([(index: 0, address: row.value.address)])
            }
            text += "\n      [\(name)] libraries on the stack above the run loop:"
            for row in tables.images.sorted(by: { $0.value > $1.value }).prefix(tableRows) {
                text += "\n        \(imageNames[row.key] ?? "?") \(row.value) \(percent(row.value, of: all))"
            }
            text += "\n      [\(name)] leaf library:"
            for row in tables.leafLibraries.sorted(by: { $0.value > $1.value }).prefix(tableRows) {
                let leaf = imageNames[row.key.leaf] ?? "?"
                let label = row.key.caller == 0 ? leaf : "\(leaf) < \(imageNames[row.key.caller] ?? "?")"
                text += "\n        \(label) \(row.value) \(percent(row.value, of: all))"
            }
            text += "\n      [\(name)] leaf function:"
            for row in tables.leafFunctions.sorted(by: { $0.value.count > $1.value.count }).prefix(tableRows) {
                text += "\n        \(row.value.count) samples \(percent(row.value.count, of: all)):"
                    + describe([(index: 0, address: row.value.address)])
            }
        }
        text += "\n      top \(stacks.count) stacks:"
        for (rank, stack) in stacks.enumerated() {
            var part = "\n      #\(rank + 1) [\(contextName(stack.key.context))] \(stack.value.samples) samples "
                + milliseconds(stack.value.samples)
            part += stack.value.app.isEmpty ? "\n        -- no app frames" : describe(stack.value.app)
            part += "\n        -- leaf frames"
            part += describe(stack.value.leaf)
            if text.utf8.count + part.utf8.count > dumpBytes {
                text += "\n      (\(stacks.count - rank) more stacks left out to keep the dump small)"
                break
            }
            text += part
        }
        logNow(text)
    }
    #endif

    // MARK: - Test hook

    #if DEBUG && os(iOS) && arch(arm64)
    struct HitchProfileSnapshot {
        /// Every stack since launch: its context, samples and kept frames (app frames first).
        var stacks: [(context: String, samples: Int, frames: [UInt])]
        /// Per context, the app-function table: an address in each function (0 for no app code).
        var appFunctions: [String: [(address: UInt, samples: Int)]]
        var droppedSamples: Int
        var over12: Int
        var over100: Int
    }

    @MainActor static func hitchProfileForTesting() -> HitchProfileSnapshot {
        profileLock.lock()
        let entries = Array(profile)
        let tables = contextTables
        let dropped = droppedSamples
        profileLock.unlock()
        let stacks = entries.map { entry in
            (context: contextName(entry.key.context), samples: entry.value.samples,
             frames: (entry.value.app + entry.value.leaf).map { $0.address })
        }
        var appFunctions: [String: [(address: UInt, samples: Int)]] = [:]
        for (context, table) in tables {
            appFunctions[contextName(context)] = table.appFunctions.map { (address: $0.key == 0 ? 0 : $0.value.address, samples: $0.value.count) }
        }
        return HitchProfileSnapshot(stacks: stacks, appFunctions: appFunctions, droppedSamples: dropped,
                                    over12: busyOver12SinceLaunch, over100: busyOver100SinceLaunch)
    }
    #endif
}
