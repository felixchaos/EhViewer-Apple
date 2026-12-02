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

/// Attaches a directional edge recognizer only within the represented view.
struct ReaderLegacyEdgePan: UIViewRepresentable {
    let leading: Bool
    let edgeWidth: CGFloat
    let enabled: Bool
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
        anchor.pan.isEnabled = enabled
        anchor.onChange = onChange
        anchor.attach()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    @MainActor
    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var leading = true
        var edgeWidth: CGFloat = 24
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
                if frame.contains(viewport), view.isUserInteractionEnabled { break }
                target = view.superview
            }
            guard let target, target !== window else { detach(); return }
            guard pan.view !== target else { return }
            detach()
            target.addGestureRecognizer(pan)
        }

        func detach() { pan.view?.removeGestureRecognizer(pan) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let point = touch.location(in: self)
            return window != nil && bounds.contains(point)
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
