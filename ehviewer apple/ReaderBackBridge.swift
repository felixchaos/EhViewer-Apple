#if os(iOS)
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Where a leading swipe began: the leading edge strip, or anywhere else in the shell's scenes.
enum LeadingSwipeOrigin: Equatable, CustomStringConvertible {
    case edge, content
    var description: String { self == .edge ? "edge" : "content" }
}

/// The window's one rightward drag for app-owned surfaces. The reader, Settings and window
/// activities take it from their leading edge strip only, as Back. The shell takes it from the
/// strip and, with `refusal` set, from anywhere in its scenes; it decides what the drag does once,
/// when it begins, from where it began (`WorkspaceNavigationSession.leadingSwipeAction`). UIKit
/// NavigationStack routes keep their own native interactive pop rather than registering here.
struct LeadingEdgeBackBridge: UIViewRepresentable {
    let enabled: Bool
    var requiresOwnedHit = true
    var visibleLeadingEdge: CGFloat? = nil
    /// Asked when a touch begins: names the gate that refuses a drag from that origin now, or nil.
    /// Without it only the strip takes touches. Set, a touch anywhere in the viewport may begin a
    /// content drag, which also refuses touches on a horizontal scroller, a text input or a
    /// control that tracks a drag, and drags that begin after a hold.
    var refusal: ((LeadingSwipeOrigin) -> String?)? = nil
    var onBegin: (LeadingSwipeOrigin) -> Void = { _ in }
    var onProgress: (CGFloat) -> Void = { _ in }
    let onFinish: (Bool, CGFloat) -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.requiresOwnedHit = requiresOwnedHit
        anchor.visibleLeadingEdge = visibleLeadingEdge
        anchor.refusal = refusal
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
        var refusal: ((LeadingSwipeOrigin) -> String?)?
        var onBegin: (LeadingSwipeOrigin) -> Void = { _ in }
        var onProgress: (CGFloat) -> Void = { _ in }
        var onFinish: (Bool, CGFloat) -> Void = { _, _ in }
        private weak var owningHost: UIView?
        /// The gate that refused the last content touch, for the log.
        private var lastContentRefusal: String?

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
            let inRows = point.y >= viewport.minY && point.y <= viewport.maxY
            let inStrip = inRows && point.x >= leading && point.x < trailing
            let origin: LeadingSwipeOrigin
            if inStrip {
                origin = .edge
            } else if refusal != nil, inRows, point.x >= trailing, point.x <= viewport.maxX {
                origin = .content
            } else {
                if point.x < 60 {
                    EhDiagnostics.log("edge strip touch x=\(Int(point.x)) receives=false owned=\(requiresOwnedHit) "
                                      + "viewport=\(Int(viewport.minX))..\(Int(viewport.maxX)) strip=\(Int(leading))..\(Int(trailing))")
                }
                return false
            }
            // One short line per edge touch: whether it was taken, or the gate that refused it. A
            // refused content touch is logged when its reason changes: under a reader or at the
            // root every touch is refused the same way.
            let gate = refusal?(origin) ?? (origin == .content ? contentHitRefusal(of: touch, at: point) : nil)
            if origin == .edge || (gate != nil && gate != lastContentRefusal) {
                EhDiagnostics.log("leading swipe touch \(origin) x=\(Int(point.x)) "
                                  + (gate.map { "refused=\($0)" } ?? "admitted") + " enabled=\(gestureRecognizer.isEnabled) "
                                  + "owned=\(requiresOwnedHit) strip=\(Int(leading))..\(Int(trailing))")
            }
            if origin == .content { lastContentRefusal = gate }
            guard gate == nil else { return false }
            edge.origin = origin
            return true
        }

        /// What under a content touch takes a sideways drag itself: a scroll view that can scroll
        /// sideways (content wider than its bounds), a text input, a control that tracks a drag, or
        /// a view or recognizer that says so (`LeadingSwipeExclusion`). Walks up from the touched
        /// view; the recognizer checks the touch's recognizers again when it begins (SwiftUI's
        /// scroll views are UIScrollViews on iOS 17 and 18+, but the touched view need not lie
        /// inside one on every release).
        private func contentHitRefusal(of touch: UITouch, at point: CGPoint) -> String? {
            var node = touch.view
            while let view = node {
                if let scroll = view as? UIScrollView, scroll.scrollsSideways {
                    return "horizontal scroller \(type(of: scroll)) content=\(Int(scroll.contentSize.width)) bounds=\(Int(scroll.bounds.width))"
                }
                if view is UITextField || view is UITextView { return "text input \(type(of: view))" }
                if let control = view as? UIControl, !(control is UIButton), control.isEnabled {
                    return "control \(type(of: control))"
                }
                if let exclusion = view as? LeadingSwipeExclusion, exclusion.excludesLeadingSwipe(touch) {
                    return "drag view \(type(of: view))"
                }
                for recognizer in view.gestureRecognizers ?? [] where recognizer.isEnabled {
                    if let exclusion = recognizer as? LeadingSwipeExclusion, exclusion.excludesLeadingSwipe(touch) {
                        return "drag recognizer \(type(of: recognizer))"
                    }
                }
                node = view.superview
            }
            return nil
        }

        /// A drag from the edge strip decides before a scroll view under it may pan: the strip is
        /// narrow, and the drawer or Back must not move together with a list. A drag begun in the
        /// scene leaves every pan as it is: it fails at the slop unless it runs rightward, and
        /// where it begins first UIKit ends the pans that have not; a pan that began in the same
        /// event runs beside it, which a vertical list does not show. Making every pan in the
        /// window wait would change how each scroll in the app starts.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let owningHost, let scroll = other.view as? UIScrollView,
                  other === scroll.panGestureRecognizer, scroll.isDescendant(of: owningHost) else { return false }
            // UIKit asks once per touch, after the touch was taken (`origin` is this touch's).
            EhDiagnostics.event(edge.origin == .edge ? "LeadingSwipe.panWaits" : "LeadingSwipe.panFree",
                                "\(type(of: scroll))")
            return edge.origin == .edge
        }

        @objc private func changed(_ gesture: InwardEdgeGesture) {
            if gesture.state != .changed {
                EhDiagnostics.log("edge gesture state=\(gesture.state.rawValue) origin=\(gesture.origin) "
                                  + "distance=\(Int(gesture.distance)) owned=\(requiresOwnedHit)")
            }
            switch gesture.state {
            case .began:
                onBegin(gesture.origin)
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

/// A view or recognizer that takes a sideways drag starting on it (the fast scroller's thumb, a
/// row's drag handle), so the shell's content swipe leaves that touch alone.
@MainActor
protocol LeadingSwipeExclusion: AnyObject {
    func excludesLeadingSwipe(_ touch: UITouch) -> Bool
}

extension UIScrollView {
    /// Content wider than the bounds: a sideways drag on it scrolls it.
    var scrollsSideways: Bool {
        isScrollEnabled && contentSize.width + adjustedContentInset.left + adjustedContentInset.right > bounds.width + 1
    }
}

@MainActor
private final class InwardEdgeGesture: UIGestureRecognizer, LeadingEdgeBackGesture {
    /// A content drag held this long before it passes the slop is someone else's: the shortest
    /// long press that leads into a drag in the app is 0.35 s (EhGalleryRow's cover reorder), the
    /// others 0.5 s (rows' long presses, context menus). The edge drag has no limit, as
    /// DrawerLayout moves the drawer with a held edge drag.
    static let contentHoldLimit: TimeInterval = 0.3

    /// Where the tracked touch began, set by the delegate when it takes the touch.
    var origin = LeadingSwipeOrigin.edge
    private weak var tracked: UITouch?
    private var start: CGPoint = .zero
    private var startTimestamp: TimeInterval = 0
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
        startTimestamp = touch.timestamp
        previousSample = start
        previousTimestamp = touch.timestamp
        // The touch's recognizers name a sideways scroller under it even where the touched view
        // does not lie inside it.
        if origin == .content, let scroll = touch.gestureRecognizers?.lazy
            .compactMap({ recognizer -> UIScrollView? in
                guard let scroll = recognizer.view as? UIScrollView, recognizer === scroll.panGestureRecognizer,
                      scroll.scrollsSideways else { return nil }
                return scroll
            }).first {
            EhDiagnostics.log("leading swipe touch content refused=horizontal scroller (recognizers) \(type(of: scroll)) "
                              + "content=\(Int(scroll.contentSize.width)) bounds=\(Int(scroll.bounds.width))")
            state = .failed
        }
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
            let held = tracked.timestamp - startTimestamp
            if origin == .content, held > Self.contentHoldLimit {
                EhDiagnostics.log("edge gesture decides failed origin=content held=\(Int(held * 1000))ms")
                state = .failed
                return
            }
            guard max(abs(x), abs(y)) >= 8 else { return }
            state = x > abs(y) ? .began : .failed
            // Not every scroll in the scene: a content drag that fails is logged when it ran
            // mostly rightward, which is the one a missed Back would be.
            if origin == .edge || state == .began || x * 2 > abs(y) {
                EhDiagnostics.log("edge gesture decides \(state == .began ? "began" : "failed") origin=\(origin) dx=\(Int(x)) dy=\(Int(y))")
            }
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
        origin = .edge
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
