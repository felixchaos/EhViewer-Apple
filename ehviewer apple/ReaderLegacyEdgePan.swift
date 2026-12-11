#if os(iOS)
import SwiftUI
import UIKit

/// Simulator-only way to run the iOS 17 interaction implementations on a modern runtime.
enum ReaderLegacyGesturePath {
    static var enabled: Bool {
        if #available(iOS 18, *) { return forceForFixture }
        return true
    }

    static var forceForFixture: Bool {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        return EhOfflineUIFixture.enabled
            && ProcessInfo.processInfo.environment["EH_FIXTURE_LEGACY_READER_GESTURES"] == "1"
        #else
        return false
        #endif
    }
}

/// The edge strip's band in `view`: `edgeWidth` in from the visible content pane's edge (the
/// pane can end before the hosting view on a notched landscape phone, or before a neighboring
/// pane in a split view) and, where the pane reaches the window's safe area, on through the
/// inset to the screen edge, as DrawerLayout's edge sits at the window edge.
@MainActor
func edgeStrip(of view: UIView, leading: Bool, edgeWidth: CGFloat) -> CGRect {
    guard let window = view.window else { return view.bounds }
    let safe = view.convert(window.safeAreaLayoutGuide.layoutFrame, from: window)
    let screen = view.convert(window.bounds, from: window)
    let pane = view.bounds.intersection(safe)
    guard !pane.isEmpty else { return .null }
    if leading {
        let start = view.bounds.minX <= safe.minX + 1 ? screen.minX : pane.minX
        return CGRect(x: start, y: pane.minY, width: pane.minX + edgeWidth - start, height: pane.height)
    }
    let end = view.bounds.maxX >= safe.maxX - 1 ? screen.maxX : pane.maxX
    return CGRect(x: pane.maxX - edgeWidth, y: pane.minY, width: end - pane.maxX + edgeWidth, height: pane.height)
}

/// Attaches a directional edge recognizer only within the represented view.
struct ReaderLegacyEdgePan: UIViewRepresentable {
    let leading: Bool
    let edgeWidth: CGFloat
    let enabled: Bool
    /// Measure the strip from the safe area's edge, and take the inset past it too.
    var limitsToWindowSafeArea = false
    let onChange: (UIPanGestureRecognizer) -> Void

    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.isUserInteractionEnabled = false
        anchor.isAccessibilityElement = false
        return anchor
    }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.leading = leading
        anchor.edgeWidth = edgeWidth
        anchor.limitsToWindowSafeArea = limitsToWindowSafeArea
        anchor.isEnabled = enabled
        anchor.onChange = onChange
        anchor.scheduleAttach()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    /// Puts the pan on the view that receives the pane's edge touches. Nothing is changed inside
    /// a SwiftUI update: moving or disabling a recognizer that tracks a touch cancels it at once,
    /// and that cancel would reach SwiftUI state mid-update.
    @MainActor
    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var leading = true
        var edgeWidth: CGFloat = 24
        var limitsToWindowSafeArea = false
        var isEnabled = true
        var onChange: (UIPanGestureRecognizer) -> Void = { _ in }
        lazy var pan: UIPanGestureRecognizer = {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(changed(_:)))
            recognizer.maximumNumberOfTouches = 1
            recognizer.delegate = self
            return recognizer
        }()
        private var attachScheduled = false
        private var retryDelay: TimeInterval = 0.1

        override func didMoveToWindow() {
            super.didMoveToWindow()
            retryDelay = 0.1
            if window == nil { detach() } else { scheduleAttach() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            scheduleAttach()
        }

        func scheduleAttach(after delay: TimeInterval = 0) {
            guard !attachScheduled else { return }
            attachScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                attachScheduled = false
                attach()
            }
        }

        private var isTracking: Bool { pan.view != nil && (pan.state == .began || pan.state == .changed) }

        private func attach() {
            // A drag in progress keeps its view and its enabled state until the touch ends.
            guard !isTracking else { return scheduleAttach(after: 0.1) }
            pan.isEnabled = isEnabled
            guard let window, !bounds.isEmpty else { return detach() }
            if let target = edgeTarget(in: window) {
                retryDelay = 0.1
                guard pan.view !== target else { return }
                detach()
                target.addGestureRecognizer(pan)
            } else if let current = pan.view, isDescendant(of: current) {
                // Something covers the edge for now (a sheet): the view that had the pane keeps it.
            } else {
                // The pane is not built yet, or is covered: look again, less often.
                let delay = retryDelay
                retryDelay = min(retryDelay * 2, 2)
                scheduleAttach(after: delay)
            }
        }

        /// The nearest view above both this anchor and whatever a touch on the edge strip reaches:
        /// a recognizer sees only touches inside its view, and SwiftUI may draw the pane in a
        /// branch beside this background. Measured at points along the strip.
        private func edgeTarget(in window: UIWindow) -> UIView? {
            let strip = convert(limitsToWindowSafeArea ? edgeStrip(of: self, leading: leading, edgeWidth: edgeWidth)
                                                       : bounds, to: window)
            guard !strip.isNull, !strip.isEmpty else { return nil }
            let inset = min(edgeWidth, strip.width) / 2
            // Both ends of a strip that runs into the inset: the touch there must reach the target too.
            let xs = limitsToWindowSafeArea ? [strip.minX + 1, strip.maxX - 1]
                : [leading ? strip.minX + inset : strip.maxX - inset]
            var target: UIView? = superview
            for x in xs {
                for fraction in [0.25, 0.5, 0.75] {
                    let point = CGPoint(x: x, y: strip.minY + strip.height * fraction)
                    guard let hit = window.hitTest(point, with: nil) else { continue }
                    while let view = target, view !== window, !hit.isDescendant(of: view) { target = view.superview }
                }
            }
            guard let target, target !== window, target.isUserInteractionEnabled else { return nil }
            return target
        }

        func detach() { pan.view?.removeGestureRecognizer(pan) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let point = touch.location(in: self)
            guard window != nil else { return false }
            if limitsToWindowSafeArea {
                return edgeStrip(of: self, leading: leading, edgeWidth: edgeWidth).contains(point)
            }
            return bounds.contains(point)
                && (leading ? point.x < bounds.minX + edgeWidth : point.x >= bounds.maxX - edgeWidth)
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let velocity = pan.velocity(in: self)
            return (leading ? velocity.x : -velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard leading, let target = pan.view, let scroll = other.view as? UIScrollView,
                  other === scroll.panGestureRecognizer else { return false }
            return scroll.isDescendant(of: target)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !leading
        }

        @objc private func changed(_ pan: UIPanGestureRecognizer) { onChange(pan) }
    }
}
#endif
