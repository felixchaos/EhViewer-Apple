//
//  ReaderTapDetector.swift
//  ehviewer apple
//
//  Android GestureDetector's tap rules for the reader (docs/android-spec/reader.md D.1, D.2): a
//  second tap within the double-tap timeout and slop of the first is a double tap; any other tap
//  is confirmed once the timeout passes. One deliberate difference: two quick taps in different
//  places both count. Android's ACTION_DOWN removes the earlier tap's pending confirmation and
//  UIKit's single-tap-requires-double-tap-to-fail pair drops the later one; both lose a tap.
//

#if os(iOS)
import UIKit

@MainActor
final class ReaderTapDetector {
    /// ViewConfiguration.DOUBLE_TAP_TIMEOUT.
    static let timeout: TimeInterval = 0.3
    /// ViewConfiguration.DOUBLE_TAP_SLOP (100dp).
    static let slop: CGFloat = 100

    private let onSingle: (CGPoint) -> Void
    private let onDouble: (CGPoint) -> Void
    private var pending: (point: CGPoint, token: Int)?
    private var live: Set<Int> = []
    private var nextToken = 0

    init(onSingle: @escaping (CGPoint) -> Void, onDouble: @escaping (CGPoint) -> Void) {
        self.onSingle = onSingle
        self.onDouble = onDouble
    }

    func tap(at point: CGPoint) {
        if let pending, hypot(pending.point.x - point.x, pending.point.y - point.y) <= Self.slop {
            live.remove(pending.token)
            self.pending = nil
            onDouble(point)
            return
        }
        // A tap far from a pending one leaves that one to be confirmed on its own timer.
        nextToken += 1
        let token = nextToken
        live.insert(token)
        pending = (point, token)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) { [weak self] in
            guard let self, self.live.remove(token) != nil else { return }
            if self.pending?.token == token { self.pending = nil }
            self.onSingle(point)
        }
    }

    /// Drops a tap waiting to be confirmed (a drag or pinch began).
    func cancel() {
        if let pending { live.remove(pending.token) }
        pending = nil
    }
}
#endif
