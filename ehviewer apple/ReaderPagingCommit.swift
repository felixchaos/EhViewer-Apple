/// One owner for a horizontal interaction, independent of how scrolling is observed.
struct ReaderPagingCommit {
    enum Surface: Hashable { case single, spread }

    struct Origin: Equatable {
        let surface: Surface
        let page: Int
        let selection: UInt64
        let viewport: UInt64
        let spreadLayout: UInt64
    }

    enum Outcome: Equatable {
        case unchanged
        case move(to: Int)
        case restoreExplicitAnchor
    }

    private var origin: Origin?

    mutating func begin(_ candidate: Origin) {
        // Tracking, dragging and a touch that interrupts inertia all belong to
        // the same interaction until that surface rests or is removed.
        if origin?.surface != candidate.surface { origin = candidate }
    }

    mutating func cancel(_ surface: Surface) {
        if origin?.surface == surface { origin = nil }
    }

    mutating func settle(at current: Origin, candidate: Int?, totalPages: Int) -> Outcome {
        // Idle from an outgoing viewport cannot consume the incoming gesture.
        guard let origin, origin.surface == current.surface else { return .unchanged }
        self.origin = nil
        guard origin == current else { return .restoreExplicitAnchor }
        guard let candidate, (0..<totalPages).contains(candidate), candidate != current.page else {
            return .unchanged
        }
        return .move(to: candidate)
    }
}
