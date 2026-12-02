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
        private weak var gestureHost: UIView?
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
            let target = leading ? readerGestureHost(in: window) : nearestGestureHost(in: window, viewport: viewport)
            guard let target, target !== window else { detach(); return }
            guard pan.view !== target else { return }
            detach()
            gestureHost = target
            target.addGestureRecognizer(pan)
        }

        private func nearestGestureHost(in window: UIWindow, viewport: CGRect) -> UIView? {
            var target = superview
            while let view = target, view !== window {
                let frame = view.convert(view.bounds, to: window).insetBy(dx: -1, dy: -1)
                if frame.contains(viewport), view.isUserInteractionEnabled { return view }
                target = view.superview
            }
            return nil
        }

        private func readerGestureHost(in window: UIWindow) -> UIView? {
            // A representable's immediate background host may be a sibling of
            // the artwork. A recognizer on that host never sees artwork touches.
            // Find the enclosing presentation's view, not a window-wide handler.
            var node: UIResponder? = next
            while let current = node, current !== window {
                if let controller = current as? UIViewController, let root = controller.viewIfLoaded,
                   root.window === window, root.isUserInteractionEnabled, isDescendant(of: root) {
                    return root
                }
                node = current.next
            }
            // SwiftUI can give us a view hierarchy before linking its responder
            // chain. Capture via the highest existing ancestor in that case.
            var ancestor = superview
            var best: UIView?
            while let view = ancestor, view !== window {
                if view.isUserInteractionEnabled { best = view }
                ancestor = view.superview
            }
            return best
        }

        func detach() {
            pan.view?.removeGestureRecognizer(pan)
            gestureHost = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard window != nil, let gestureHost, let hit = touch.view,
                  hit === gestureHost || hit.isDescendant(of: gestureHost) else { return false }
            let point = touch.location(in: self)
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
