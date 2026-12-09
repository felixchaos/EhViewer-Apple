#if os(macOS)
import AppKit

/// One owner for a scroll sequence: native panning or at most one page turn.
struct ReaderArtworkWheelRouting {
    enum Action: Equatable {
        case native
        case consume
        case turn(forward: Bool)
    }

    enum Route {
        case undecided
        case native
        case paging(forward: Bool, amount: CGFloat)
        case spent
    }

    private var trackpad: Route = .native
    private var unphased: Route = .undecided
    private var lastUnphasedTime: TimeInterval?
    private static let edgeTolerance: CGFloat = 1
    private static let preciseTurnDistance: CGFloat = 40
    private static let wheelQuietInterval: TimeInterval = 0.25

    mutating func route(delta: CGPoint, phase: NSEvent.Phase, momentum: NSEvent.Phase,
                        precise: Bool, time: TimeInterval, document: CGRect,
                        visible: CGRect, allowsPageTurn: Bool) -> Action {
        if !momentum.isEmpty {
            // Momentum may finish an artwork pan, but never start or finish a page turn.
            switch trackpad {
            case .native, .undecided: return .native
            case .paging, .spent: return .consume
            }
        }

        if !phase.isEmpty {
            if phase.contains(.mayBegin) || phase.contains(.began) {
                trackpad = .undecided
            }
            if phase.contains(.cancelled) || phase.contains(.ended) {
                switch trackpad {
                case .native, .undecided:
                    trackpad = .native
                    return .native
                case .paging, .spent:
                    trackpad = .spent
                    return .consume
                }
            }
            return Self.step(&trackpad, delta: delta, threshold: Self.preciseTurnDistance,
                             document: document, visible: visible, allowsPageTurn: allowsPageTurn)
        }

        // Notched wheels, and devices that report precise deltas without phases.
        if lastUnphasedTime.map({ time < $0 || time - $0 >= Self.wheelQuietInterval }) ?? true {
            unphased = .undecided
        }
        lastUnphasedTime = time
        return Self.step(&unphased, delta: delta, threshold: precise ? Self.preciseTurnDistance : 0,
                         document: document, visible: visible, allowsPageTurn: allowsPageTurn)
    }

    private static func step(_ route: inout Route, delta: CGPoint, threshold: CGFloat,
                             document: CGRect, visible: CGRect, allowsPageTurn: Bool) -> Action {
        if case .undecided = route {
            guard delta != .zero else { return .native }
            let vertical = abs(delta.y) > abs(delta.x)
            let forward = delta.y < 0
            // The artwork document is flipped. Negative vertical delta moves
            // the viewport toward its larger Y. Read the native clip, not the
            // zoom factor: original/fill/fixed artwork can overflow even at 1x.
            let room = forward ? document.maxY - visible.maxY : visible.minY - document.minY
            route = vertical && room <= edgeTolerance && allowsPageTurn
                ? .paging(forward: forward, amount: 0) : .native
        }
        switch route {
        case .undecided, .native:
            return .native
        case .spent:
            return .consume
        case let .paging(forward, amount):
            guard allowsPageTurn else {
                route = .spent
                return .consume
            }
            let directedDelta = forward ? -delta.y : delta.y
            let distance = max(0, amount + directedDelta)
            if distance > 0, distance >= threshold {
                route = .spent
                return .turn(forward: forward)
            }
            route = .paging(forward: forward, amount: distance)
            return .consume
        }
    }
}

final class ReaderArtworkScrollView: NSScrollView {
    var onWheelPageTurn: ((Bool) -> Void)?
    private var wheel = ReaderArtworkWheelRouting()

    override func scrollWheel(with event: NSEvent) {
        guard let documentView else { super.scrollWheel(with: event); return }
        switch wheel.route(delta: CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY),
                           phase: event.phase, momentum: event.momentumPhase,
                           precise: event.hasPreciseScrollingDeltas, time: event.timestamp,
                           document: documentView.bounds, visible: documentVisibleRect,
                           allowsPageTurn: onWheelPageTurn != nil) {
        case .native:
            super.scrollWheel(with: event)
        case .consume:
            break
        case let .turn(forward):
            onWheelPageTurn?(forward)
        }
    }
}
#endif
