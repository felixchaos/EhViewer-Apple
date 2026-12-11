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

/// Edge of the visible content pane, which can end before the hosting view
/// on a notched landscape phone or before a neighboring pane in a split view.
@MainActor
func safeInteractionBounds(of view: UIView) -> CGRect {
    guard let window = view.window else { return view.bounds }
    return view.bounds.intersection(view.convert(window.safeAreaLayoutGuide.layoutFrame, from: window))
}

/// Attaches a directional edge recognizer only within the represented view.
struct ReaderLegacyEdgePan: UIViewRepresentable {
    let leading: Bool
    let edgeWidth: CGFloat
    let enabled: Bool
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
            let viewport = convert(bounds, to: window)
            let pane = limitsToWindowSafeArea
                ? viewport.intersection(window.safeAreaLayoutGuide.layoutFrame) : viewport
            guard !pane.isEmpty else { return nil }
            let inset = min(edgeWidth, pane.width) / 2
            let x = leading ? pane.minX + inset : pane.maxX - inset
            var target: UIView? = superview
            for fraction in [0.25, 0.5, 0.75] {
                let point = CGPoint(x: x, y: pane.minY + pane.height * fraction)
                guard let hit = window.hitTest(point, with: nil) else { continue }
                while let view = target, view !== window, !hit.isDescendant(of: view) { target = view.superview }
            }
            guard let target, target !== window, target.isUserInteractionEnabled else { return nil }
            return target
        }

        func detach() { pan.view?.removeGestureRecognizer(pan) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let point = touch.location(in: self)
            let pane = limitsToWindowSafeArea ? safeInteractionBounds(of: self) : bounds
            return window != nil && pane.contains(point)
                && (leading ? point.x < pane.minX + edgeWidth : point.x >= pane.maxX - edgeWidth)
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
