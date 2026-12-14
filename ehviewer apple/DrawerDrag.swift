import SwiftUI
#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

/// Where a finger drag of a drawer started. Both of MainActivity's drawers (left navigation,
/// right scene drawer) are children of one `com.hippo.drawerlayout.DrawerLayout`, so both run
/// through this one model.
enum DrawerDragSource: Equatable {
    /// Right drawer: the page's content, the trailing edge strip, the open drawer's lip, the
    /// strip of scrim at the leading edge.
    case content, trailingEdge, drawerLip, backScrim
    /// Left drawer: the shell's leading edge strip opens it; a leftward drag over the open
    /// drawer or its scrim closes it.
    case leadingEdge, leftDrawer

    var opens: Bool { self == .content || self == .trailingEdge || self == .leadingEdge }

    func settles(distance: CGFloat, projected: CGFloat, width: CGFloat) -> Bool {
        switch self {
        // DrawerLayout.onTouchEvent (ACTION_UP/CANCEL): a closed drawer opens once 10% of it
        // shows (OPEN_SENSITIVITY 0.1)…
        case .content, .leadingEdge: distance >= width * 0.1
        // …and an open one closes once less than 90% of it shows (CLOSE_SENSITIVITY 0.9).
        case .leftDrawer: distance > width * 0.1
        case .trailingEdge, .drawerLip: distance > width * 0.3 || projected > 200
        case .backScrim: distance >= 80
        }
    }
}

enum DrawerDragID: Equatable {
    /// A UIKit recognizer's drag.
    case native(ObjectIdentifier)
    /// A drag named by its owner: a SwiftUI gesture, or one edge drag of the shell's strip.
    case token(UUID)
}

enum DrawerDragPhase {
    case begin(CGFloat), move(CGFloat), release(CGFloat, projected: CGFloat), cancel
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
        guard let drag, drag.source.opens != isOpen, drag.source != .backScrim else {
            return isOpen ? 1 : 0
        }
        let traveled = min(1, max(0, drag.distance / drag.width))
        return isOpen ? 1 - traveled : traveled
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
        case let .release(distance, projected):
            retire()
            if source.settles(distance: distance, projected: projected, width: width) { return source.opens }
        case .cancel: retire()
        }
        return nil
    }
}

typealias DrawerTouchInput = @MainActor @Sendable (DrawerDragID, DrawerDragPhase) -> Void

#if os(iOS)
extension DrawerDragPhase {
    init?(_ state: UIGestureRecognizer.State, distance: CGFloat, projected: CGFloat = 0) {
        switch state {
        case .began: self = .begin(distance)
        case .changed: self = .move(distance)
        case .ended: self = .release(distance, projected: projected)
        case .failed, .cancelled: self = .cancel
        default: return nil
        }
    }
}

/// One finger dragging leftward: decided after 8 pt (ViewDragHelper's touch slop), horizontal
/// only, as DrawerLayout.onInterceptTouchEvent takes a drag only when `adx > ady`. Once it
/// begins it cancels the touch in the views under it, as an intercepted MotionEvent becomes
/// ACTION_CANCEL for the drawer's rows.
@MainActor
final class LeftwardDrawerDragGesture: UIGestureRecognizer {
    private weak var tracked: UITouch?
    private var start = CGPoint.zero
    private(set) var distance: CGFloat = 0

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
        let x = start.x - point.x, y = abs(point.y - start.y)
        distance = max(0, x)
        if state == .possible {
            guard max(abs(x), y) >= 8 else { return }
            state = x > y ? .began : .failed
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        distance = max(0, start.x - tracked.location(in: view).x)
        state = state == .began || state == .changed ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .began || state == .changed ? .cancelled : .failed
    }

    override func reset() {
        super.reset()
        tracked = nil
        distance = 0
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
#endif
