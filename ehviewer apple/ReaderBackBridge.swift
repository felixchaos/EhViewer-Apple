#if os(iOS)
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Observe the physical window edge before either the pager or a loaded image
/// can claim the drag. Scope the recognizer to this reader's presentation.
struct ReaderBackBridge: UIViewRepresentable {
    let enabled: Bool
    let onProgress: (CGFloat) -> Void
    let onFinish: (Bool, CGFloat) -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.onProgress = onProgress
        anchor.onFinish = onFinish
        if anchor.edge.isEnabled != enabled { anchor.edge.isEnabled = enabled }
        anchor.attach()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) {
        anchor.detach()
    }

    @MainActor
    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var onProgress: (CGFloat) -> Void = { _ in }
        var onFinish: (Bool, CGFloat) -> Void = { _, _ in }
        private weak var readerHost: UIView?

        fileprivate lazy var edge: InwardEdgeGesture = {
            let gesture = InwardEdgeGesture(target: self, action: #selector(changed(_:)))
            gesture.delegate = self
            return gesture
        }()

        override init(frame: CGRect = .zero) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            attach()
        }

        func attach() {
            guard let window, !bounds.isEmpty else { detach(); return }
            var node = next
            var host: UIView?
            while let current = node, current !== window {
                if let controller = current as? UIViewController, let root = controller.viewIfLoaded,
                   root.window === window, root.isUserInteractionEnabled, isDescendant(of: root) {
                    host = root
                    break
                }
                node = current.next
            }
            guard let host else { return }
            guard edge.view !== window || readerHost !== host else { return }
            detach()
            readerHost = host
            window.addGestureRecognizer(edge)
        }

        func detach() {
            edge.view?.removeGestureRecognizer(edge)
            readerHost = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let readerHost, let window, let hit = touch.view else { return false }
            let viewport = convert(bounds, to: window)
            let point = touch.location(in: window)
            guard hit === readerHost || hit.isDescendant(of: readerHost)
                    || (point.x < viewport.minX && readerHost.isDescendant(of: hit)) else { return false }
            return point.x >= window.bounds.minX && point.x < window.bounds.minX + 24
                && point.y >= viewport.minY && point.y <= viewport.maxY
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let readerHost, let scroll = other.view as? UIScrollView,
                  other === scroll.panGestureRecognizer else { return false }
            return scroll.isDescendant(of: readerHost)
        }

        @objc private func changed(_ gesture: InwardEdgeGesture) {
            switch gesture.state {
            case .began, .changed: onProgress(min(bounds.width, gesture.distance))
            case .ended:
                onFinish(gesture.distance > 80 || gesture.releaseVelocity > 500, bounds.width)
            case .cancelled: onFinish(false, bounds.width)
            default: break
            }
        }
    }
}

@MainActor
private final class InwardEdgeGesture: UIGestureRecognizer {
    private weak var tracked: UITouch?
    private var start: CGPoint = .zero
    private(set) var distance: CGFloat = 0
    private(set) var releaseVelocity: CGFloat = 0
    private var previousSample = CGPoint.zero
    private var previousTimestamp: TimeInterval = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, touches.count == 1, let touch = touches.first else {
            state = state == .possible ? .failed : .cancelled
            return
        }
        tracked = touch
        start = touch.location(in: view)
        previousSample = start
        previousTimestamp = touch.timestamp
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        let current = tracked.location(in: view)
        let x = current.x - start.x
        let y = current.y - start.y
        distance = max(0, x)
        let interval = tracked.timestamp - previousTimestamp
        if interval > 0 {
            releaseVelocity = interval <= 0.12 ? (current.x - previousSample.x) / interval : 0
            previousSample = current
            previousTimestamp = tracked.timestamp
        }
        if state == .possible {
            guard max(abs(x), abs(y)) >= 8 else { return }
            state = x > abs(y) ? .began : .failed
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        distance = max(0, tracked.location(in: view).x - start.x)
        // A briefly moved and then held edge drag must still be cancellable.
        if tracked.timestamp - previousTimestamp > 0.12 { releaseVelocity = 0 }
        state = state == .began || state == .changed ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .began || state == .changed ? .cancelled : .failed
    }

    override func reset() {
        super.reset()
        tracked = nil
        distance = 0
        releaseVelocity = 0
        previousSample = .zero
        previousTimestamp = 0
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
#endif
