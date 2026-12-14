#if os(iOS)
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Shared leading-edge drag for app-owned surfaces: Back on the reader and window activities;
/// in the shell, Back or the left drawer as the shell decides when a drag begins. UIKit
/// NavigationStack routes keep their own native interactive pop rather than registering here.
struct LeadingEdgeBackBridge: UIViewRepresentable {
    let enabled: Bool
    var requiresOwnedHit = true
    var visibleLeadingEdge: CGFloat? = nil
    var onBegin: () -> Void = {}
    var onProgress: (CGFloat) -> Void = { _ in }
    let onFinish: (Bool, CGFloat) -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.requiresOwnedHit = requiresOwnedHit
        anchor.visibleLeadingEdge = visibleLeadingEdge
        anchor.onBegin = onBegin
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
        var requiresOwnedHit = true
        var visibleLeadingEdge: CGFloat?
        var onBegin: () -> Void = {}
        var onProgress: (CGFloat) -> Void = { _ in }
        var onFinish: (Bool, CGFloat) -> Void = { _, _ in }
        private weak var owningHost: UIView?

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
            EhDiagnostics.count("EdgeBackBridge.layout")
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
            guard let host = requiresOwnedHit ? host : window else { return }
            guard edge.view !== window || owningHost !== host else { return }
            detach()
            owningHost = host
            window.addGestureRecognizer(edge)
        }

        func detach() {
            edge.view?.removeGestureRecognizer(edge)
            owningHost = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let owningHost, let window, let hit = touch.view else {
                EhDiagnostics.log("edge strip touch dropped: host=\(owningHost != nil) window=\(window != nil) hit=\(touch.view != nil)")
                return false
            }
            let viewport = convert(bounds, to: window)
            let point = touch.location(in: window)
            if requiresOwnedHit {
                guard hit === owningHost || hit.isDescendant(of: owningHost)
                        || (point.x < viewport.minX && owningHost.isDescendant(of: hit)) else { return false }
            }
            // A touch just inside the landscape safe-area inset must work,
            // as well as a touch on artwork that extends behind the inset.
            // For a centered/narrow pane, start from that pane instead of
            // reserving the unrelated physical window edge.
            let safeLeading = window.safeAreaLayoutGuide.layoutFrame.minX
            let startsNearWindowEdge = viewport.minX <= safeLeading + 1
            let leading = startsNearWindowEdge ? window.bounds.minX : viewport.minX
            let panelLeading = visibleLeadingEdge ?? viewport.minX
            let trailing = min(viewport.maxX, max(viewport.minX, safeLeading, panelLeading) + 24)
            let receives = point.x >= leading && point.x < trailing
                && point.y >= viewport.minY && point.y <= viewport.maxY
            if point.x < 60 {
                EhDiagnostics.log("edge strip touch x=\(Int(point.x)) receives=\(receives) enabled=\(gestureRecognizer.isEnabled) "
                                  + "owned=\(requiresOwnedHit) viewport=\(Int(viewport.minX))..\(Int(viewport.maxX)) "
                                  + "strip=\(Int(leading))..\(Int(trailing))")
            }
            return receives
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let owningHost, let scroll = other.view as? UIScrollView,
                  other === scroll.panGestureRecognizer else { return false }
            return scroll.isDescendant(of: owningHost)
        }

        @objc private func changed(_ gesture: InwardEdgeGesture) {
            if gesture.state != .changed {
                EhDiagnostics.log("edge gesture state=\(gesture.state.rawValue) distance=\(Int(gesture.distance)) owned=\(requiresOwnedHit)")
            }
            switch gesture.state {
            case .began:
                onBegin()
                onProgress(min(bounds.width, gesture.distance))
            case .changed:
                onProgress(min(bounds.width, gesture.distance))
            case .ended:
                onFinish(gesture.distance > 80 || gesture.releaseVelocity > 500, bounds.width)
            case .cancelled: onFinish(false, bounds.width)
            default: break
            }
        }
    }
}

/// Marks the leading-edge Back gesture, so a page drag can let Back go first.
protocol LeadingEdgeBackGesture: UIGestureRecognizer {}

@MainActor
private final class InwardEdgeGesture: UIGestureRecognizer, LeadingEdgeBackGesture {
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
            EhDiagnostics.log("edge gesture decides \(x > abs(y) ? "began" : "failed") dx=\(Int(x)) dy=\(Int(y))")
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

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        // A scroll/pager under the active app surface cannot take away Back.
        // Leave system-level and other modal gestures to normal UIKit arbitration.
        // The shell passes the current top-level drawer/workspace as its
        // scope; stale UIKit pop/scroll recognizers below must not consume
        // it. The bridge still gives up vertical and interior gestures.
        if (delegate as? LeadingEdgeBackBridge.Anchor)?.requiresOwnedHit == false { return false }
        if let scroll = preventingGestureRecognizer.view as? UIScrollView,
           preventingGestureRecognizer === scroll.panGestureRecognizer { return false }
        return super.canBePrevented(by: preventingGestureRecognizer)
    }
}
#endif
