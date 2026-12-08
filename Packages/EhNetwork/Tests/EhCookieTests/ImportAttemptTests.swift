import Foundation
import Testing
@testable import EhCookie

struct ImportAttemptTests {
    @Test func queuedCancelledAttemptCannotWriteAfterReplacementStarts() async {
        let old = EhCookieManager.ImportAttempt()
        let replacement = EhCookieManager.ImportAttempt()
        let writer = DispatchQueue(label: "test.import-attempt.writer")
        let releaseWriter = DispatchSemaphore(value: 0)
        let outcomes = await withCheckedContinuation { continuation in
            writer.async {
                releaseWriter.wait()
                var writes: [String] = []
                let first = old.commit { writes.append("cancelled"); return 1 }
                let second = replacement.commit { writes.append("replacement"); return 2 }
                let duplicate = replacement.commit { writes.append("duplicate"); return 3 }
                continuation.resume(returning: (first, second, duplicate, writes))
            }
            // A result is already queued, but the writer has not claimed it.
            old.cancel()
            releaseWriter.signal()
        }
        #expect(outcomes.0 == nil)
        #expect(outcomes.1 == 2)
        #expect(outcomes.2 == nil)
        #expect(outcomes.3 == ["replacement"])
    }

    @Test func dismissalDoesNotInterruptOrRepeatAnAcceptedWrite() {
        let attempt = EhCookieManager.ImportAttempt()
        var persisted: [String] = []
        let committed = attempt.commit {
            attempt.cancel()
            persisted.append("accepted")
            return 12
        }
        let next = attempt.commit { persisted.append("duplicate"); return 13 }
        #expect(committed == 12)
        #expect(next == nil)
        #expect(persisted == ["accepted"])
    }
}
