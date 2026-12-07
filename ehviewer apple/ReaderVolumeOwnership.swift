import Foundation

/// One media-mode recipient per process. The reader's platform adapter supplies
/// the current native window eligibility rather than assuming visibility is focus.
@MainActor
final class ReaderVolumeOwnership<Window: AnyObject> {
    private struct Registration {
        weak var window: Window?
        let isEligible: () -> Bool
        let onStep: (Bool) -> Void
    }

    private struct Lease {
        let owner: UUID
        let windowID: ObjectIdentifier
        let generation: UUID
    }

    static var baseVolume: Float { 0.5 }
    private var registrations: [UUID: Registration] = [:]
    private var lease: Lease?
    private let install: (Window, @escaping (Float) -> Void) -> Bool
    private let stop: () -> Void
    private let recenter: () -> Void
    private let reverse: () -> Bool

    init(install: @escaping (Window, @escaping (Float) -> Void) -> Bool,
         stop: @escaping () -> Void,
         recenter: @escaping () -> Void,
         reverse: @escaping () -> Bool) {
        self.install = install
        self.stop = stop
        self.recenter = recenter
        self.reverse = reverse
    }

    func update(_ owner: UUID, window: Window?, isEligible: @escaping () -> Bool, onStep: @escaping (Bool) -> Void) {
        if let window {
            registrations[owner] = Registration(window: window, isEligible: isEligible, onStep: onStep)
        } else {
            registrations.removeValue(forKey: owner)
        }
        reconcile()
    }

    func remove(_ owner: UUID) {
        registrations.removeValue(forKey: owner)
        reconcile()
    }

    func owns(_ owner: UUID) -> Bool { lease?.owner == owner }

    private func soleEligible() -> (UUID, Window, Registration)? {
        var result: (UUID, Window, Registration)?
        for (owner, registration) in registrations {
            guard let window = registration.window, registration.isEligible() else { continue }
            guard result == nil else { return nil }
            result = (owner, window, registration)
        }
        return result
    }

    private func reconcile() {
        guard let (owner, window, _) = soleEligible() else {
            if lease != nil {
                lease = nil // Retire callbacks before touching the system session.
                stop()
            }
            return
        }
        let windowID = ObjectIdentifier(window)
        guard lease?.owner != owner || lease?.windowID != windowID else { return }
        let generation = UUID()
        lease = Lease(owner: owner, windowID: windowID, generation: generation)
        if !install(window, { [weak self] value in self?.deliver(value, generation: generation) }) {
            lease = nil
        }
    }

    private func deliver(_ volume: Float, generation: UUID) {
        guard let lease, lease.generation == generation else { return }
        guard let (owner, window, registration) = soleEligible(),
              owner == lease.owner, ObjectIdentifier(window) == lease.windowID else {
            reconcile()
            return // The event belongs to a retired or ambiguous window, never the next reader.
        }
        let delta = volume - Self.baseVolume
        guard abs(delta) > 0.005 else { return }
        registration.onStep(reverse() ? delta > 0 : delta < 0)
        if self.lease?.generation == generation { recenter() }
    }
}
