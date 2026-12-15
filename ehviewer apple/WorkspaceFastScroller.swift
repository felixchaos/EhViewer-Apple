#if os(iOS)
import SwiftUI
import UIKit

enum WorkspaceFastScrollSurface {
    case downloads, history, favorites

    var label: String {
        switch self {
        case .downloads: "快速滚动下载"
        case .history: "快速滚动历史"
        case .favorites: "快速滚动收藏"
        }
    }

    var identifier: String {
        switch self {
        case .downloads: "download-fast-scroll-thumb"
        case .history: "history-fast-scroll-thumb"
        case .favorites: "favorites-fast-scroll-thumb"
        }
    }
}

private struct WorkspaceFastScrollCaptureKey: EnvironmentKey {
    static let defaultValue: (@MainActor (UUID, Bool) -> Void)? = nil
}

private extension EnvironmentValues {
    var ehFastScrollCapture: (@MainActor (UUID, Bool) -> Void)? {
        get { self[WorkspaceFastScrollCaptureKey.self] }
        set { self[WorkspaceFastScrollCaptureKey.self] = newValue }
    }
}

/// A list whose position SwiftUI owns through `scrollPosition(id:)` (`ehScrollAnchor`): the
/// scroller moves it by naming the card at the thumb's place in that anchor. Moving the scroll
/// view's offset under SwiftUI left the anchor naming the card the drag started from, and
/// SwiftUI's next update scrolled the list back to it.
struct WorkspaceFastScrollPosition {
    /// The cards in list order.
    let ids: [Int64]
    let anchor: EhScrollAnchor

    @MainActor func scroll(to fraction: CGFloat) {
        guard !ids.isEmpty else { return }
        let id = ids[Int((CGFloat(ids.count - 1) * min(1, max(0, fraction))).rounded())]
        if anchor.id != id { anchor.id = id }
    }
}

private struct WorkspaceFastScrollModifier: ViewModifier {
    @Environment(\.ehFastScrollCapture) private var capture
    @Environment(\.ehWorkspaceIsActive) private var isActive
    @Environment(\.ehSceneIsSettled) private var isSettled
    @Environment(\.ehPalette) private var palette
    let surface: WorkspaceFastScrollSurface
    let enabled: Bool
    let topInset: CGFloat
    let position: WorkspaceFastScrollPosition?

    func body(content: Content) -> some View {
        // A representable never lies over content whose touches it does not own: on iPadOS 17
        // SwiftUI's wrapper around it takes every touch in its frame that the hosted view
        // refuses. The scroller is an anchor behind the list; its handle lives in the list's
        // scroll view, where only the handle's own frame takes touches.
        content.background {
            // The anchor finds its scroll view by on-screen geometry, which is final only
            // after a scene slide: attached mid-slide, it missed the list and never returned.
            if isActive && isSettled && enabled {
                // HandlerDrawable is tinted `widgetColorThemeAccent`.
                WorkspaceFastScroller(surface: surface, accent: EhColor.fabMini.uiColor(palette),
                                      topInset: topInset, position: position, capture: capture)
                    .allowsHitTesting(false)
            }
        }
    }
}

extension View {
    func ehFastScrollCapture(in captures: Binding<Set<UUID>>) -> some View {
        environment(\.ehFastScrollCapture) { token, active in
            if active { captures.wrappedValue.insert(token) }
            else { captures.wrappedValue.remove(token) }
        }
    }

    /// `topInset` is the FastScroller's top padding: 8dp, or `gallery_padding_top_search_bar`
    /// (64dp) under a SearchBar card, which the handle must not slide beneath (FavoritesScene).
    /// A list with a scroll anchor (`ehScrollAnchor`) passes it as `position`, so that one owner
    /// moves the list; without one the scroller sets the scroll view's offset itself.
    func ehWorkspaceFastScroll(_ surface: WorkspaceFastScrollSurface, enabled: Bool,
                               topInset: CGFloat = 8,
                               position: WorkspaceFastScrollPosition? = nil) -> some View {
        modifier(WorkspaceFastScrollModifier(surface: surface, enabled: enabled, topInset: topInset,
                                             position: position))
    }
}

/// A right-side drag handle for the currently displayed workspace viewport. The anchor measures
/// the viewport and finds its native scroll view, the one read/write authority; the handle is a
/// subview of that scroll view, kept in front of its content as UIKit's own indicators are.
private struct WorkspaceFastScroller: UIViewRepresentable {
    let surface: WorkspaceFastScrollSurface
    let accent: UIColor
    let topInset: CGFloat
    let position: WorkspaceFastScrollPosition?
    let capture: (@MainActor (UUID, Bool) -> Void)?

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.capture = capture
        anchor.position = position
        if anchor.topInset != topInset {
            anchor.topInset = topInset
            anchor.setNeedsLayout()
        }
        anchor.thumb.mark.backgroundColor = accent
        anchor.thumb.accessibilityLabel = surface.label
        anchor.thumb.accessibilityIdentifier = surface.identifier
        anchor.scheduleBinding()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) {
        anchor.disconnect()
    }

    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var capture: (@MainActor (UUID, Bool) -> Void)?
        var position: WorkspaceFastScrollPosition?
        /// Where a drag holds the thumb. Moving by card lands on a card's row, not on the
        /// finger's exact offset, so the thumb follows the finger until it is let go.
        private var heldFraction: CGFloat?
        private let token = UUID()
        private var capturing = false

        private func endCapture(deferred: Bool = false) {
            grabOffset = nil
            if heldFraction != nil {
                heldFraction = nil
                layoutThumb()
            }
            guard capturing else { return }
            capturing = false
            if deferred {
                // A viewport can detach during SwiftUI reconciliation.
                let notify = capture
                let token = token
                DispatchQueue.main.async { notify?(token, false) }
            } else {
                capture?(token, false)
            }
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === drag else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
            let velocity = drag.velocity(in: self)
            return limits != nil && abs(velocity.y) > abs(velocity.x)
        }

        /// A drag that begins on the handle moves the handle only: the list's own pan (and its
        /// pull to refresh) waits for the handle's to fail.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gestureRecognizer === drag && other === scroll?.panGestureRecognizer
        }

        let thumb = Thumb()
        private let drag = UIPanGestureRecognizer()
        /// The thumb's frame in this anchor's space, which the drag works in.
        private var thumbRect: CGRect = .zero
        private weak var scroll: UIScrollView?
        private var samples: [NSKeyValueObservation] = []
        private var bindingScheduled = false
        private var grabOffset: CGFloat?
        private var announcedPercent: Int?
        var topInset: CGFloat = 8
        private let edgeInset: CGFloat = 8
        private let hitHeight: CGFloat = 44

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            thumb.adjust = { [weak self] change in
                guard let self else { return }
                move(to: fraction + change)
            }
            drag.addTarget(self, action: #selector(dragged(_:)))
            drag.delegate = self
            drag.maximumNumberOfTouches = 1
            thumb.addGestureRecognizer(drag)
        }

        required init?(coder: NSCoder) { nil }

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
            endCapture(deferred: true)
            thumb.removeFromSuperview()
        }

        private func bindViewport() {
            guard bounds.height > hitHeight + topInset + edgeInset else { return }
            if let candidate = WorkspaceNativeScrollViewport.resolve(from: self) {
                connect(to: candidate)
                return
            }
            disconnect()
        }

        private func connect(to candidate: UIScrollView) {
            if scroll !== candidate {
                disconnect()
                scroll = candidate
                thumb.isHidden = true
                candidate.addSubview(thumb)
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

        private var travel: CGFloat { max(0, bounds.height - topInset - edgeInset - hitHeight) }

        /// Places the thumb on the anchor's right edge at the list's progress. The scroll view's
        /// bounds origin is its content offset, so the frame follows every offset change.
        private func layoutThumb() {
            guard let scroll, limits != nil, travel > 0 else {
                thumb.isHidden = true
                return
            }
            let progress = heldFraction ?? fraction
            let y = topInset + travel * progress
            let right = min(bounds.maxX, scroll.convert(scroll.bounds, to: self).maxX)
            thumbRect = CGRect(x: right - 30, y: y, width: 30, height: hitHeight)
            thumb.frame = convert(thumbRect, to: scroll)
            if scroll.subviews.last !== thumb { scroll.bringSubviewToFront(thumb) }
            let percent = Int((progress * 100).rounded())
            if announcedPercent != percent {
                announcedPercent = percent
                thumb.accessibilityValue = (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
            }
            thumb.isHidden = false
        }

        private func move(to fraction: CGFloat) {
            guard let scroll, let limits else { return }
            let fraction = min(1, max(0, fraction))
            if let position {
                if grabOffset != nil { heldFraction = fraction }
                position.scroll(to: fraction)
                layoutThumb()
                return
            }
            let y = limits.lowerBound + (limits.upperBound - limits.lowerBound) * fraction
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
        }

        @objc private func dragged(_ pan: UIPanGestureRecognizer) {
            let y = pan.location(in: self).y
            switch pan.state {
            case .began:
                capturing = true
                capture?(token, true)
                grabOffset = y - pan.translation(in: self).y - thumbRect.minY
                fallthrough
            case .changed, .ended:
                if let grabOffset, travel > 0 { move(to: (y - grabOffset - topInset) / travel) }
                if pan.state == .ended { endCapture() }
            case .cancelled, .failed:
                endCapture()
            default:
                break
            }
        }
    }

    /// The shell's content swipe leaves a drag on the thumb to the thumb.
    final class Thumb: UIView, LeadingSwipeExclusion {
        func excludesLeadingSwipe(_ touch: UITouch) -> Bool { true }
        let mark = UIView()
        var adjust: ((CGFloat) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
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
/// Locate only the measured viewport beside an anchor (in the list's background), not an
/// underlying retained tab, another window, or a nested scroll control.
@MainActor
enum WorkspaceNativeScrollViewport {
    static func resolve(from anchor: UIView) -> UIScrollView? {
        guard let window = anchor.window, anchor.bounds.width > 0, anchor.bounds.height > 0 else { return nil }
        let measured = anchor.convert(anchor.bounds, to: window)
        var branch = anchor
        while let parent = branch.superview, parent !== window {
            for sibling in parent.subviews where sibling !== branch {
                if let viewport = findViewport(in: sibling, matching: measured, window: window) { return viewport }
            }
            branch = parent
        }
        return nil
    }

    private static func matches(_ candidate: UIScrollView, _ measured: CGRect, window: UIWindow) -> Bool {
        guard candidate.isScrollEnabled else { return false }
        let frame = candidate.convert(candidate.bounds, to: window)
        let overlap = measured.intersection(frame)
        // UIKit can extend under the safe insets while the anchor's SwiftUI
        // frame stops before them. Still reject another or nested viewport.
        let insetAllowance = max(24, window.safeAreaInsets.top + window.safeAreaInsets.bottom + 2)
        return !overlap.isNull && overlap.width >= measured.width * 0.85
            && overlap.height >= measured.height * 0.96
            && frame.height <= measured.height + insetAllowance
    }

    private static func findViewport(in node: UIView, matching measured: CGRect, window: UIWindow) -> UIScrollView? {
        guard !node.isHidden, node.alpha > 0.01 else { return nil }
        if let candidate = node as? UIScrollView {
            return matches(candidate, measured, window: window) ? candidate : nil
        }
        for child in node.subviews {
            if let target = findViewport(in: child, matching: measured, window: window) { return target }
        }
        return nil
    }

}
#endif
