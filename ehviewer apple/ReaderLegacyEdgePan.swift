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
        anchor.pan.isEnabled = enabled
        anchor.onChange = onChange
        anchor.attach()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    @MainActor
    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var leading = true
        var edgeWidth: CGFloat = 24
        var limitsToWindowSafeArea = false
        var onChange: (UIPanGestureRecognizer) -> Void = { _ in }
        lazy var pan: UIPanGestureRecognizer = {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(changed(_:)))
            recognizer.maximumNumberOfTouches = 1
            recognizer.delegate = self
            return recognizer
        }()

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
            let viewport = convert(bounds, to: window)
            var target = superview
            while let view = target, view !== window {
                let frame = view.convert(view.bounds, to: window).insetBy(dx: -1, dy: -1)
                if frame.contains(viewport), view.isUserInteractionEnabled,
                   !limitsToWindowSafeArea || containsPaneScroll(view, viewport: viewport, in: window) {
                    break
                }
                target = view.superview
            }
            guard let target, target !== window else { detach(); return }
            guard pan.view !== target else { return }
            detach()
            target.addGestureRecognizer(pan)
        }

        // A background representable can be in a SwiftUI sibling branch of
        // the List. Attach to its first common interactive ancestor rather
        // than to a background-only host that cannot receive row touches.
        private func containsPaneScroll(_ view: UIView, viewport: CGRect, in window: UIWindow) -> Bool {
            guard !view.isHidden, view.isUserInteractionEnabled else { return false }
            let overlap = viewport.intersection(view.convert(view.bounds, to: window))
            guard overlap.width >= viewport.width * 0.6, overlap.height >= viewport.height * 0.3 else { return false }
            if view is UIScrollView { return true }
            return view.subviews.contains { containsPaneScroll($0, viewport: viewport, in: window) }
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
