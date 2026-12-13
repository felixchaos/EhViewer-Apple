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

/// A list whose position SwiftUI owns through `scrollPosition(id:)`: the scroller moves it by
/// naming the card at the thumb's place in that binding. Moving the scroll view's offset under
/// SwiftUI left the binding naming the card the drag started from, and SwiftUI's next update
/// scrolled the list back to it.
///
/// The scroller names the first card of a row. Named, a card in a later column is scrolled to
/// horizontally as well: in a landscape two-column grid the vertical list then sat 124 pt to
/// the right (contentOffset.x -124), cut at the window's edge, until something reset it.
struct WorkspaceFastScrollPosition {
    /// The cards in list order.
    let ids: [Int64]
    let binding: Binding<Int64?>
    /// The grid's columns: `ids` fill its rows in order.
    var columns = 1

    @MainActor func scroll(to fraction: CGFloat) {
        guard !ids.isEmpty else { return }
        let columns = max(1, columns)
        let rows = (ids.count + columns - 1) / columns
        let row = Int((CGFloat(rows - 1) * min(1, max(0, fraction))).rounded())
        let id = ids[row * columns]
        if binding.wrappedValue != id { binding.wrappedValue = id }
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
        content.overlay {
            // The track finds its scroll view by on-screen geometry, which is final only
            // after a scene slide: attached mid-slide, it missed the list and never returned.
            if isActive && isSettled && enabled {
                // HandlerDrawable is tinted `widgetColorThemeAccent`.
                WorkspaceFastScroller(surface: surface, accent: EhColor.fabMini.uiColor(palette),
                                      topInset: topInset, position: position, capture: capture)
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
    /// A list with a `scrollPosition(id:)` binding passes it as `position`, so that one owner
    /// moves the list; without one the scroller sets the scroll view's offset itself.
    func ehWorkspaceFastScroll(_ surface: WorkspaceFastScrollSurface, enabled: Bool,
                               topInset: CGFloat = 8,
                               position: WorkspaceFastScrollPosition? = nil) -> some View {
        modifier(WorkspaceFastScrollModifier(surface: surface, enabled: enabled, topInset: topInset,
                                             position: position))
    }
}

/// A right-side drag handle for the currently displayed workspace viewport.
/// The read/write authority is the one native scroll view beneath this overlay.
private struct WorkspaceFastScroller: UIViewRepresentable {
    let surface: WorkspaceFastScrollSurface
    let accent: UIColor
    let topInset: CGFloat
    let position: WorkspaceFastScrollPosition?
    let capture: (@MainActor (UUID, Bool) -> Void)?

    func makeUIView(context: Context) -> Track { Track() }

    func updateUIView(_ track: Track, context: Context) {
        track.capture = capture
        track.position = position
        if track.topInset != topInset {
            track.topInset = topInset
            track.setNeedsLayout()
        }
        track.thumb.mark.backgroundColor = accent
        track.thumb.accessibilityLabel = surface.label
        track.thumb.accessibilityIdentifier = surface.identifier
        track.scheduleBinding()
    }

    static func dismantleUIView(_ track: Track, coordinator: ()) {
        track.disconnect()
    }

    final class Track: UIView, UIGestureRecognizerDelegate {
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
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: self)
            return limits != nil && abs(velocity.y) > abs(velocity.x)
        }

        let thumb = Thumb()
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
            isAccessibilityElement = false
            addSubview(thumb)
            thumb.isHidden = true
            thumb.adjust = { [weak self] change in
                guard let self else { return }
                move(to: fraction + change)
            }
            let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
            drag.delegate = self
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
            endCapture(deferred: true)
            thumb.isHidden = true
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

        private func layoutThumb() {
            guard limits != nil, travel > 0 else {
                thumb.isHidden = true
                return
            }
            let progress = heldFraction ?? fraction
            let y = topInset + travel * progress
            let right = scroll.map { min(bounds.maxX, $0.convert($0.bounds, to: self).maxX) } ?? bounds.maxX
            thumb.frame = CGRect(x: right - 30, y: y, width: 30, height: hitHeight)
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
                grabOffset = y - pan.translation(in: self).y - thumb.frame.minY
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

    final class Thumb: UIView {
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
/// Locate only the measured viewport adjacent to an overlay, not an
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
        // UIKit can extend under the safe insets while the thumb's SwiftUI
        // overlay stops before them. Still reject another or nested viewport.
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
