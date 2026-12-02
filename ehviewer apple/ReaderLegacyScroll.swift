#if os(iOS)
import SwiftUI
import UIKit

/// Fallback for the horizontal reader's scroll phase on iPadOS/iOS 17.
struct ReaderLegacyScroll: UIViewRepresentable {
    var onMovement: () -> Void
    var onRest: () -> Void

    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.isUserInteractionEnabled = false
        anchor.isAccessibilityElement = false
        return anchor
    }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.onMovement = onMovement
        anchor.onRest = onRest
        anchor.attach()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    @MainActor
    final class Anchor: UIView {
        var onMovement: () -> Void = {}
        var onRest: () -> Void = {}
        private weak var scroll: UIScrollView?
        private var ticks: CADisplayLink?
        private var idleFrames = 0

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            attach()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        func attach() {
            var node = window == nil ? nil : superview
            while node != nil && !(node is UIScrollView) { node = node?.superview }
            let candidate = node as? UIScrollView
            guard candidate !== scroll else { return }
            detach()
            scroll = candidate
            candidate?.panGestureRecognizer.addTarget(self, action: #selector(pan(_:)))
        }

        func detach() {
            scroll?.panGestureRecognizer.removeTarget(self, action: #selector(pan(_:)))
            forgetTicks()
            scroll = nil
        }

        @objc private func pan(_ pan: UIPanGestureRecognizer) {
            guard pan.state == .began || pan.state == .changed,
                  ticks == nil else { return }
            onMovement()
            let link = CADisplayLink(target: self, selector: #selector(sample))
            ticks = link
            link.add(to: .main, forMode: .common)
        }

        @objc private func sample() {
            guard let scroll, window != nil else { forgetTicks(); return }
            if scroll.isTracking || scroll.isDragging || scroll.isDecelerating {
                idleFrames = 0
            } else {
                idleFrames += 1
                if idleFrames >= 2 {
                    forgetTicks()
                    onRest()
                }
            }
        }

        private func forgetTicks() {
            ticks?.invalidate()
            ticks = nil
            idleFrames = 0
        }
    }
}
#endif
