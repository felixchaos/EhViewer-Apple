#if os(iOS)
import SwiftUI
import UIKit

/// A right-side drag handle for the currently displayed download viewport.
/// The read/write authority is the one native scroll view beneath this overlay.
struct DownloadFastScroller: UIViewRepresentable {
    let accent: UIColor

    func makeUIView(context: Context) -> Track { Track() }

    func updateUIView(_ track: Track, context: Context) {
        track.thumb.mark.backgroundColor = accent
        track.scheduleBinding()
    }

    static func dismantleUIView(_ track: Track, coordinator: ()) {
        track.disconnect()
    }

    final class Track: UIView {
        let thumb = Thumb()
        private weak var scroll: UIScrollView?
        private var samples: [NSKeyValueObservation] = []
        private var bindingScheduled = false
        private var grabOffset: CGFloat?
        private let edgeInset: CGFloat = 8
        private let hitHeight: CGFloat = 44

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = false
            addSubview(thumb)
            thumb.isHidden = true
            thumb.adjust = { [weak self] change in
                guard let self else { return }
                move(to: fraction + change)
            }
            let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
            drag.maximumNumberOfTouches = 1
            thumb.addGestureRecognizer(drag)
        }

        required init?(coder: NSCoder) { nil }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            !thumb.isHidden && thumb.frame.contains(point)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { disconnect() } else { scheduleBinding() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            layoutThumb()
            if scroll == nil { scheduleBinding() }
        }

        func scheduleBinding() {
            guard window != nil, !bindingScheduled else { return }
            bindingScheduled = true
            // List and ScrollView attach their UIKit children during layout.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                bindingScheduled = false
                bindViewport()
            }
        }

        func disconnect() {
            samples.removeAll()
            scroll = nil
            grabOffset = nil
            thumb.isHidden = true
        }

        private func bindViewport() {
            guard let window, bounds.width > 0, bounds.height > hitHeight + 2 * edgeInset else { return }
            let measured = convert(bounds, to: window)
            var branch: UIView = self
            while let parent = branch.superview, parent !== window {
                // Start at the nearest ancestor, look only in sibling branches,
                // and require a geometric match. Never bind another retained tab.
                for sibling in parent.subviews where sibling !== branch {
                    if let candidate = findViewport(in: sibling, matching: measured, window: window) {
                        if scroll !== candidate {
                            disconnect()
                            scroll = candidate
                            samples = [
                                candidate.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                                    MainActor.assumeIsolated { self?.layoutThumb() }
                                },
                                candidate.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                                    MainActor.assumeIsolated { self?.layoutThumb() }
                                }
                            ]
                        }
                        layoutThumb()
                        return
                    }
                }
                branch = parent
            }
            disconnect()
        }

        private func findViewport(in node: UIView, matching measured: CGRect, window: UIWindow) -> UIScrollView? {
            guard !node.isHidden, node.alpha > 0.01 else { return nil }
            if let candidate = node as? UIScrollView, candidate.isScrollEnabled {
                let frame = candidate.convert(candidate.bounds, to: window)
                let overlap = measured.intersection(frame)
                if !overlap.isNull && overlap.width >= measured.width * 0.96
                    && overlap.height >= measured.height * 0.96
                    && frame.height <= measured.height * 1.06 {
                    return candidate
                }
                return nil
            }
            for child in node.subviews {
                if let target = findViewport(in: child, matching: measured, window: window) { return target }
            }
            return nil
        }

        private var limits: ClosedRange<CGFloat>? {
            guard let scroll else { return nil }
            let low = -scroll.adjustedContentInset.top
            let high = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
            guard high > low + 1, scroll.bounds.height > 0 else { return nil }
            return low...high
        }

        private var fraction: CGFloat {
            guard let scroll, let limits else { return 0 }
            return min(1, max(0, (scroll.contentOffset.y - limits.lowerBound) /
                                     (limits.upperBound - limits.lowerBound)))
        }

        private var travel: CGFloat { max(0, bounds.height - 2 * edgeInset - hitHeight) }

        private func layoutThumb() {
            guard limits != nil, travel > 0 else {
                thumb.isHidden = true
                return
            }
            let y = edgeInset + travel * fraction
            thumb.frame = CGRect(x: bounds.width - 30, y: y, width: 30, height: hitHeight)
            thumb.accessibilityValue = Double(fraction).formatted(.percent.precision(.fractionLength(0)))
            thumb.isHidden = false
        }

        private func move(to fraction: CGFloat) {
            guard let scroll, let limits else { return }
            let y = limits.lowerBound + (limits.upperBound - limits.lowerBound) * min(1, max(0, fraction))
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
        }

        @objc private func dragged(_ pan: UIPanGestureRecognizer) {
            let y = pan.location(in: self).y
            switch pan.state {
            case .began:
                grabOffset = y - pan.translation(in: self).y - thumb.frame.minY
                fallthrough
            case .changed, .ended:
                if let grabOffset, travel > 0 { move(to: (y - grabOffset - edgeInset) / travel) }
                if pan.state == .ended { grabOffset = nil }
            case .cancelled, .failed:
                grabOffset = nil
            default:
                break
            }
        }
    }

    final class Thumb: UIView {
        let mark = UIView()
        var adjust: ((CGFloat) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            accessibilityLabel = "快速滚动下载"
            accessibilityIdentifier = "download-fast-scroll-thumb"
            accessibilityTraits = .adjustable
            mark.isUserInteractionEnabled = false
            mark.layer.cornerRadius = 3
            addSubview(mark)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            mark.frame = CGRect(x: bounds.width - 10, y: (bounds.height - 28) / 2, width: 6, height: 28)
        }

        override func accessibilityIncrement() { adjust?(0.1) }
        override func accessibilityDecrement() { adjust?(-0.1) }
    }
}
#endif
