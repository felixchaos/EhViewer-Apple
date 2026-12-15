//
//  HitchProfilerTests.swift
//  ehviewer appleTests
//
//  The hitch profiler samples the main thread from 4 ms into a busy period and keeps the
//  samples only of periods that last 12 ms or more. Blocking the main thread for 150 ms must leave
//  samples in the blocking function, in the whole stacks and in the app-function table of the
//  context set at the time, and count one busy period of 100 ms or more; blocking it for 8 ms must
//  leave none.
//

import Testing
import Foundation
@testable import ehviewer_apple

@MainActor @Suite(.serialized)
struct HitchProfilerTests {
    #if os(iOS) && arch(arm64)
    @Test func aBlockedMainThreadIsSampledInTheBlockingFunction() async throws {
        EhDiagnostics.setHitchContext("hitch test")
        // Let the run loop wait once, so the block below starts a busy period of its own.
        try await Task.sleep(for: .milliseconds(50))
        let before = EhDiagnostics.hitchProfileForTesting()
        blockMainThreadForHitchProfilerTest(milliseconds: 150)
        // The run loop waits again: the period ends and the sampler sees it end.
        try await Task.sleep(for: .milliseconds(100))
        let after = EhDiagnostics.hitchProfileForTesting()

        #expect(after.over100 > before.over100)
        // 150 ms, sampled every 3 ms from 4 ms on: a few dozen samples; ask for far fewer.
        let inStacks = Self.samples(in: "blockMainThreadForHitchProfilerTest", after)
        #expect(inStacks >= 10, "samples in the blocking function: \(inStacks)")
        let inTable = (after.appFunctions["hitch test"] ?? [])
            .filter { Self.isIn("blockMainThreadForHitchProfilerTest", $0.address) }
            .reduce(0) { $0 + $1.samples }
        #expect(inTable >= 10, "app-function rows of the test's context: \(after.appFunctions["hitch test"] ?? [])")
    }

    @Test func aPeriodUnder12MillisecondsAddsNoSamples() async throws {
        EhDiagnostics.setHitchContext("hitch test")
        var sampledAndDropped = false
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(50))
            let before = EhDiagnostics.hitchProfileForTesting()
            blockMainThreadBrieflyForHitchProfilerTest(milliseconds: 8)
            try await Task.sleep(for: .milliseconds(50))
            let after = EhDiagnostics.hitchProfileForTesting()
            // Only when no period of 12 ms or more ended meanwhile (something else could have
            // stretched this one).
            guard after.over12 == before.over12 else { continue }
            let added = Self.samples(in: "blockMainThreadBrieflyForHitchProfilerTest", after)
                - Self.samples(in: "blockMainThreadBrieflyForHitchProfilerTest", before)
            #expect(added == 0)
            if after.droppedSamples > before.droppedSamples { sampledAndDropped = true }
        }
        // The sampler did look at those periods: it took samples and then dropped them.
        #expect(sampledAndDropped)
    }

    private static func samples(in function: String, _ snapshot: EhDiagnostics.HitchProfileSnapshot) -> Int {
        snapshot.stacks.filter { stack in stack.frames.contains { isIn(function, $0) } }.reduce(0) { $0 + $1.samples }
    }

    private static func isIn(_ function: String, _ address: UInt) -> Bool {
        var info = Dl_info()
        guard address != 0, dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let name = info.dli_sname else { return false }
        return String(cString: name).contains(function)
    }
    #endif
}

/// Keeps the main thread busy, as a slow view update would, without leaving this function.
@inline(never) func blockMainThreadForHitchProfilerTest(milliseconds: Double) {
    let end = CFAbsoluteTimeGetCurrent() + milliseconds / 1000
    var spins = 0
    while CFAbsoluteTimeGetCurrent() < end { spins &+= 1 }
    withExtendedLifetime(spins) {}
}

/// The same for a period too short to drop a frame on its own.
@inline(never) func blockMainThreadBrieflyForHitchProfilerTest(milliseconds: Double) {
    let end = CFAbsoluteTimeGetCurrent() + milliseconds / 1000
    var spins = 0
    while CFAbsoluteTimeGetCurrent() < end { spins &+= 1 }
    withExtendedLifetime(spins) {}
}
