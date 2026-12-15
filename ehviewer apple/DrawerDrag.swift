import SwiftUI
#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

/// Where a finger drag of a drawer started. Both of MainActivity's drawers (left navigation,
/// right scene drawer) are children of one `com.hippo.drawerlayout.DrawerLayout`, so both run
/// through this one model.
enum DrawerDragSource: Equatable {
    /// Right drawer: the strip at the page's trailing edge opens it; a rightward drag over the
    /// scrim or the open drawer's lip closes it (the drawer's own pages take drags inside it).
    case trailingEdge, rightDrawer
    /// Left drawer: the shell's leading edge strip opens it; a leftward drag over the open
    /// drawer or its scrim closes it.
    case leadingEdge, leftDrawer

    var opens: Bool { self == .trailingEdge || self == .leadingEdge }

    /// DrawerLayout.onTouchEvent (ACTION_UP/CANCEL), for either drawer: a closed drawer opens
    /// once 10% of it shows (OPEN_SENSITIVITY 0.1), an open one closes once less than 90% of it
    /// shows (CLOSE_SENSITIVITY 0.9).
    func settles(distance: CGFloat, width: CGFloat) -> Bool {
        opens ? distance >= width * 0.1 : distance > width * 0.1
    }
}

enum DrawerDragID: Equatable {
    /// A UIKit recognizer's drag.
    case native(ObjectIdentifier)
    /// A drag named by its owner: a SwiftUI gesture, or one edge drag of the shell's strip.
    case token(UUID)
}

enum DrawerDragPhase {
    case begin(CGFloat), move(CGFloat), release(CGFloat), cancel
}

/// The only owner of a drawer's transient drag progress and the only decision about a drag
/// changing visibility. A stale move/release cannot begin a new transaction.
struct DrawerDragSession {
    private struct Drag {
        let id: DrawerDragID
        let source: DrawerDragSource
        let width: CGFloat
        var distance: CGFloat
    }

    private var drag: Drag?

    var isDragging: Bool { drag != nil }

    /// How far the drag in flight has travelled.
    var distance: CGFloat? { drag?.distance }

    mutating func retire() { drag = nil }

    /// How much of the drawer shows: 1 open, 0 closed, in between while a finger drags it.
    func fraction(isOpen: Bool) -> CGFloat {
        guard let drag, drag.source.opens != isOpen else {
            return isOpen ? 1 : 0
        }
        let traveled = min(1, max(0, drag.distance / drag.width))
        return isOpen ? 1 - traveled : traveled
    }

    /// Where the drag in flight settles if released after `distance`.
    func settlesOpen(after distance: CGFloat, isOpen: Bool) -> Bool {
        guard let drag else { return isOpen }
        return drag.source.settles(distance: distance, width: drag.width) ? drag.source.opens : isOpen
    }

    /// Returns the new visibility only after a valid release.
    mutating func receive(_ phase: DrawerDragPhase, from source: DrawerDragSource,
                          id: DrawerDragID, allowed: Bool, isOpen: Bool, width: CGFloat) -> Bool? {
        if case let .begin(distance) = phase {
            guard drag == nil, allowed, source.opens != isOpen, width > 0 else { return nil }
            drag = Drag(id: id, source: source, width: width, distance: distance)
            return nil
        }
        guard let active = drag, active.id == id, active.source == source else { return nil }
        guard allowed, source.opens != isOpen, active.width == width else { retire(); return nil }
        switch phase {
        case .begin: break
        case let .move(distance): drag?.distance = distance
        case let .release(distance):
            retire()
            if source.settles(distance: distance, width: width) { return source.opens }
        case .cancel: retire()
        }
        return nil
    }
}

enum DrawerMotion {
    /// DrawerLayout.startAnimation: LinearOutSlowInInterpolator, 300 ms (ANIMATE_TIME) for the
    /// drawer's whole width and that share of it for a drawer already partly out. A drawer
    /// going back to where the drag found it takes the full 300 ms (`staticDuration`).
    static func animation(travel: CGFloat = 1) -> Animation {
        .timingCurve(0, 0, 0.2, 1, duration: 0.3 * min(1, max(0.05, travel)))
    }

    /// The settle after a release: `shown` is how much of the drawer the finger left out.
    static func settle(shown: CGFloat, from isOpen: Bool, to open: Bool) -> Animation {
        animation(travel: open == isOpen ? 1 : (open ? 1 - shown : shown))
    }
}

typealias DrawerTouchInput = @MainActor @Sendable (DrawerDragID, DrawerDragPhase) -> Void

#if os(iOS)
extension DrawerDragPhase {
    init?(_ state: UIGestureRecognizer.State, distance: CGFloat) {
        switch state {
        case .began: self = .begin(distance)
        case .changed: self = .move(distance)
        case .ended: self = .release(distance)
        case .failed, .cancelled: self = .cancel
        default: return nil
        }
    }
}

/// One finger dragging a drawer one way: decided after 8 pt (ViewDragHelper's touch slop),
/// horizontal only, as DrawerLayout.onInterceptTouchEvent takes a drag only when `adx > ady`.
/// Once it begins it cancels the touch in the views under it, as an intercepted MotionEvent
/// becomes ACTION_CANCEL for the views under the drawer.
@MainActor
final class DrawerDragGesture: UIGestureRecognizer {
    /// The way the drag must go: leftward (opening the right drawer, closing the left one) or
    /// rightward.
    var rightward = false
    private weak var tracked: UITouch?
    private var start = CGPoint.zero
    private(set) var distance: CGFloat = 0
    /// What the 8 pt decision saw, for the device log.
    private(set) var decided: (dx: CGFloat, dy: CGFloat)?

    private func travel(to point: CGPoint) -> CGFloat { rightward ? point.x - start.x : start.x - point.x }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, touches.count == 1, let touch = touches.first else {
            state = state == .possible ? .failed : .cancelled
            return
        }
        tracked = touch
        start = touch.location(in: view)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        let point = tracked.location(in: view)
        let x = travel(to: point), y = abs(point.y - start.y)
        distance = max(0, x)
        if state == .possible {
            guard max(abs(x), y) >= 8 else { return }
            decided = (point.x - start.x, point.y - start.y)
            state = x > y ? .began : .failed
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        distance = max(0, travel(to: tracked.location(in: view)))
        state = state == .began || state == .changed ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .began || state == .changed ? .cancelled : .failed
    }

    override func reset() {
        super.reset()
        tracked = nil
        distance = 0
        decided = nil
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// Where a `DrawerDragInput` takes touches, in its anchor's frame.
enum DrawerDragRegion: Equatable {
    /// The whole frame.
    case whole
    /// The frame less this much at its leading side.
    case excludingLeading(CGFloat)
    /// The frame less this much at its trailing side.
    case excludingTrailing(CGFloat)
    /// A strip this wide in from the visible pane's trailing edge, and on through the window's
    /// safe-area inset to the screen edge (`trailingEdgeStrip`).
    case trailingEdge(CGFloat)
}

/// A drawer's finger drag in UIKit. The anchor lies in the background of the view whose frame
/// it measures and takes no touch itself (on iPadOS 17 a representable over content takes every
/// touch its UIView refuses); the recognizer goes on the window, as LeadingEdgeBackBridge's does,
/// and receives only touches inside `region`. A recognizer on a SwiftUI hosting view saw the
/// right drawer's edge touches on the iPad and never began.
///
/// An open drawer's scrim tap is this input's too (DrawerLayout.onTouchEvent closes the drawers
/// on an ACTION_UP that never left the touch slop over the content): a SwiftUI button there fired
/// on the release of a drag that had settled the drawer back open, since SwiftUI's own
/// recognizers do not yield to a UIKit one that began.
///
/// The window's recognizers see every touch in the window, whatever is drawn over the drawer's
/// scene. So the input takes none while it is not `enabled` (its scene is covered), nor while a
/// dialog or popup menu is up in the window layer: Android's dialog window takes every touch, and
/// a tap on a dialog's message over the scrim would otherwise close the drawer under it.
struct DrawerDragInput: UIViewRepresentable {
    @Environment(\.ehDialogs) private var dialogs
    /// Names the drag in the device log ("right drawer edge").
    let name: String
    var rightward = false
    let region: DrawerDragRegion
    var enabled = true
    /// Where a tap counts as the scrim's, and what it does.
    var tapRegion: DrawerDragRegion? = nil
    var onTap: (() -> Void)? = nil
    let input: (DrawerDragID, DrawerDragPhase) -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.name = name
        anchor.drag.rightward = rightward
        anchor.region = region
        anchor.tapRegion = tapRegion
        anchor.onTap = onTap
        anchor.input = input
        anchor.enabled = enabled
        anchor.dialogs = dialogs
        anchor.attach()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    @MainActor final class Anchor: UIView, UIGestureRecognizerDelegate {
        var name = "drawer"
        var region = DrawerDragRegion.whole
        var tapRegion: DrawerDragRegion?
        var onTap: (() -> Void)?
        var input: ((DrawerDragID, DrawerDragPhase) -> Void)?
        /// Asked when a touch begins. A drag in flight is the drag model's to refuse (`allowed`);
        /// disabling a recognizer that tracks a touch would cancel it inside a SwiftUI update.
        var enabled = true
        /// The window layer this input lies in (`EhDialogPresenter.isModalShown`).
        var dialogs: EhDialogPresenter?
        fileprivate lazy var drag: DrawerDragGesture = {
            let recognizer = DrawerDragGesture(target: self, action: #selector(changed(_:)))
            recognizer.delegate = self
            return recognizer
        }()
        /// Waits for the drag to fail: a touch that became a drag is no tap.
        private lazy var tap: UITapGestureRecognizer = {
            let recognizer = UITapGestureRecognizer(target: self, action: #selector(tapped))
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            recognizer.require(toFail: drag)
            return recognizer
        }()

        override init(frame: CGRect = .zero) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        private var isTracking: Bool { drag.state == .began || drag.state == .changed }

        func attach() {
            guard let window else { detach(); return }
            if drag.view !== window {
                detach()
                window.addGestureRecognizer(drag)
            }
            let tapView = tapRegion == nil ? nil : window
            if tap.view !== tapView {
                tap.view?.removeGestureRecognizer(tap)
                tapView?.addGestureRecognizer(tap)
            }
        }

        func detach() {
            guard let view = drag.view else { return }
            // A recognizer taken off its view sends nothing more: end its drag here.
            if isTracking { input?(.native(ObjectIdentifier(drag)), .cancel) }
            view.removeGestureRecognizer(drag)
            tap.view?.removeGestureRecognizer(tap)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard window != nil, enabled else { return false }
            let dialog = dialogs?.isModalShown == true
            let point = touch.location(in: self)
            if gestureRecognizer === tap { return !dialog && (tapRegion.map { contains(point, in: $0) } ?? false) }
            let receives = !dialog && contains(point, in: region)
            // Touches near the trailing edge strip, for the device log: which side of it they fell on.
            if case .trailingEdge(let width) = region {
                let strip = trailingEdgeStrip(of: self, edgeWidth: width)
                if !strip.isNull, point.x > strip.minX - 40 {
                    EhDiagnostics.log("\(name) touch x=\(Int(point.x)) receives=\(receives) dialog=\(dialog) "
                                      + "strip=\(Int(strip.minX))..\(Int(strip.maxX))")
                }
            }
            return receives
        }

        private func contains(_ point: CGPoint, in region: DrawerDragRegion) -> Bool {
            switch region {
            case .whole: return bounds.contains(point)
            case .excludingLeading(let width): return bounds.contains(point) && point.x >= bounds.minX + width
            case .excludingTrailing(let width): return bounds.contains(point) && point.x < bounds.maxX - width
            case .trailingEdge(let width): return trailingEdgeStrip(of: self, edgeWidth: width).contains(point)
            }
        }

        /// Scrolling under the drawer's drag goes on only once the drag has turned out not to be
        /// the drawer's (ViewDragHelper decides before the children see the move).
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === drag, let scroll = other.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }

        /// A rightward drag is the shell's swipe first where that takes it: from the leading edge
        /// strip with the right drawer out it is Back, which closes the drawer. A drag begun in the
        /// scene the shell's swipe refuses while the right drawer is out, leaving it to this one.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            gestureRecognizer === drag && drag.rightward && other is LeadingEdgeBackGesture
        }

        @objc private func tapped() {
            EhDiagnostics.log("\(name) scrim tap")
            onTap?()
        }

        @objc private func changed(_ gesture: DrawerDragGesture) {
            if gesture.state == .began, let decided = gesture.decided {
                EhDiagnostics.log("\(name) drag decides began dx=\(Int(decided.dx)) dy=\(Int(decided.dy))")
            }
            guard let phase = DrawerDragPhase(gesture.state, distance: gesture.distance) else { return }
            input?(.native(ObjectIdentifier(gesture)), phase)
        }
    }
}

/// The trailing edge strip in `view`: `edgeWidth` in from the visible pane's trailing edge (the
/// pane can end before the hosting view on a notched landscape phone) and, where the pane reaches
/// the window's safe area, on through the inset to the screen edge, as DrawerLayout's edge sits at
/// the window edge.
@MainActor
func trailingEdgeStrip(of view: UIView, edgeWidth: CGFloat) -> CGRect {
    guard let window = view.window else { return view.bounds }
    let safe = view.convert(window.safeAreaLayoutGuide.layoutFrame, from: window)
    let screen = view.convert(window.bounds, from: window)
    let pane = view.bounds.intersection(safe)
    guard !pane.isEmpty else { return .null }
    let end = view.bounds.maxX >= safe.maxX - 1 ? screen.maxX : pane.maxX
    return CGRect(x: pane.maxX - edgeWidth, y: pane.minY, width: end - pane.maxX + edgeWidth, height: pane.height)
}
#endif
