//
//  HitchProfilerTests.swift
//  ehviewer appleTests
//
//  The hitch profiler samples the main thread only once it has been busy for 8 ms. Blocking
//  the main thread for 150 ms must leave a sampled stack through the blocking function and
//  count one busy period of 100 ms or more.
//

import Testing
import Foundation
@testable import ehviewer_apple

@MainActor
struct HitchProfilerTests {
    #if os(iOS) && arch(arm64)
    @Test func aBlockedMainThreadIsSampledInTheBlockingFunction() async throws {
        // Let the run loop wait once, so the block below starts a busy period of its own.
        try await Task.sleep(for: .milliseconds(50))
        let before = EhDiagnostics.hitchProfileForTesting()
        blockMainThreadForHitchProfilerTest(milliseconds: 150)
        // The run loop waits again: the period ends and the sampler sees it end.
        try await Task.sleep(for: .milliseconds(100))
        let after = EhDiagnostics.hitchProfileForTesting()

        #expect(after.over100 > before.over100)
        let blocked = after.stacks.filter { stack in stack.frames.contains(where: Self.isInBlockingFunction) }
        let samples = blocked.reduce(0) { $0 + $1.samples }
        // 150 ms, sampled every 3 ms from 8 ms on: a few dozen samples; ask for far fewer.
        #expect(samples >= 10, "samples in the blocking function: \(samples)")
    }

    private static func isInBlockingFunction(_ address: UInt) -> Bool {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let name = info.dli_sname else { return false }
        return String(cString: name).contains("blockMainThreadForHitchProfilerTest")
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
