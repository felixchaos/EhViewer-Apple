//
//  EhScrollCellPan.swift
//  ehviewer apple
//
//  A pan that starts on a part of a list cell and wins over the list's own scroll, as
//  advrecyclerview's swipe and drag managers take the touch from RecyclerView.
//

#if os(iOS)
import SwiftUI
import UIKit

/// Place it behind the region that starts the pan (`.background`). One recognizer per
/// scroll view serves every anchor; the scroll view's pan waits for it to fail. A SwiftUI
/// DragGesture on each cell can monopolize a vertical scroll before establishing its axis.
struct EhScrollCellPan: UIViewRepresentable {
    enum Start {
        /// HistoryScene's swipe: a mostly horizontal move to the left.
        case leftward
        /// DownloadAdapter.onCheckCanStartDrag: any move.
        case anyMove
    }

    enum Phase { case began, changed, ended, cancelled }

    struct Value {
        var translation: CGSize
        var velocity: CGSize
        /// The finger in window coordinates (SwiftUI's `.global`).
        var location: CGPoint
    }

    let start: Start
    let onChange: (Phase, Value) -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.start = start
        anchor.onChange = onChange
        anchor.attach()
    }
    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    final class Anchor: UIView {
        var start: Start = .anyMove
        var onChange: (Phase, Value) -> Void = { _, _ in }
        private weak var pan: Pan?

        override init(frame: CGRect = .zero) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() { super.didMoveToWindow(); attach() }
        override func layoutSubviews() { super.layoutSubviews(); attach() }

        func attach() {
            guard window != nil else { detach(); return }
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    guard pan?.view !== scroll else { return }
                    detach()
                    let recognizer = scroll.gestureRecognizers?.compactMap { $0 as? Pan }.first ?? Pan(scroll: scroll)
                    recognizer.anchors.add(self)
                    pan = recognizer
                    return
                }
                ancestor = view.superview
            }
            detach()
        }

        func detach() {
            guard let pan else { return }
            self.pan = nil
            pan.anchors.remove(self)
            if pan.anchors.allObjects.isEmpty { pan.view?.removeGestureRecognizer(pan) }
        }
    }

    final class Pan: UIPanGestureRecognizer, UIGestureRecognizerDelegate, LeadingSwipeExclusion {
        let anchors = NSHashTable<Anchor>.weakObjects()
        private weak var target: Anchor?
        private var active: ((Phase, Value) -> Void)?

        init(scroll: UIScrollView) {
            super.init(target: nil, action: nil)
            maximumNumberOfTouches = 1
            delegate = self
            addTarget(self, action: #selector(update(_:)))
            scroll.addGestureRecognizer(self)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            target = anchors.allObjects.first { anchor in
                anchor.window != nil && anchor.bounds.contains(touch.location(in: anchor))
            }
            return target != nil
        }

        /// A touch on a drag handle (`anyMove`) moves the row whichever way it goes, so the shell's
        /// content swipe leaves it alone; a leftward-only swipe leaves a rightward drag to it.
        func excludesLeadingSwipe(_ touch: UITouch) -> Bool {
            anchors.allObjects.contains { anchor in
                anchor.start == .anyMove && anchor.window != nil && anchor.bounds.contains(touch.location(in: anchor))
            }
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let target else { return false }
            switch target.start {
            case .leftward:
                let speed = velocity(in: view)
                return -speed.x > 2 * abs(speed.y)
            case .anyMove:
                return true
            }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scroll = view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }

        @objc private func update(_ sender: UIPanGestureRecognizer) {
            let moved = translation(in: view), speed = velocity(in: view)
            let value = Value(translation: CGSize(width: moved.x, height: moved.y),
                              velocity: CGSize(width: speed.x, height: speed.y),
                              location: location(in: nil))
            // The pan keeps the handler it started with: moving rows may take the anchor
            // out of the hierarchy before the finger lifts.
            switch sender.state {
            case .began:
                active = target?.onChange
                active?(.began, value)
            case .changed: active?(.changed, value)
            case .ended:
                active?(.ended, value)
                active = nil
            case .cancelled, .failed:
                active?(.cancelled, value)
                active = nil
            default: break
            }
        }
    }
}
#endif
