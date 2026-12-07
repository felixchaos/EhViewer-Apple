import Foundation

/// Manages one override for the supported display. UIKit brightness affects
/// the whole display, not just the reader's window.
@MainActor
final class ReaderBrightnessOwnership {
    struct Endpoint {
        let id: ObjectIdentifier
        let read: @MainActor () -> CGFloat
        let write: @MainActor (CGFloat) -> Void
    }

    private struct Request {
        let owner: UUID
        let endpoint: Endpoint
        let value: CGFloat
    }

    private struct Override {
        let request: Request
        let baseline: CGFloat
        let applied: CGFloat
    }

    private var requests: [Request] = []
    private var active: Override?
    private let tolerance: CGFloat = 0.001

    func update(_ owner: UUID, endpoint: Endpoint?, percent: Int?) {
        guard let endpoint, let percent else {
            remove(owner)
            return
        }

        let value = CGFloat(max(0, min(100, percent))) / 100
        if let existing = requests.first(where: { $0.owner == owner }),
           existing.endpoint.id == endpoint.id, existing.value == value { return }
        requests.removeAll { $0.owner == owner }
        let request = Request(owner: owner, endpoint: endpoint, value: value)
        requests.append(request)
        if let previous = active, previous.request.endpoint.id != endpoint.id {
            active = nil
            restore(previous)
        }
        apply(request)
    }

    func remove(_ owner: UUID) {
        requests.removeAll { $0.owner == owner }
        guard let previous = active, previous.request.owner == owner else { return }
        if let surviving = requests.last, surviving.endpoint.id == previous.request.endpoint.id,
           abs(surviving.endpoint.read() - previous.applied) < tolerance {
            // Same display: hand off without flashing the pre-reader level.
            apply(surviving)
            return
        }

        active = nil
        restore(previous)
        if let surviving = requests.last, surviving.endpoint.id != previous.request.endpoint.id {
            apply(surviving)
        }
        // When the display no longer holds our write, don't reapply a
        // surviving reader's old request over the user's manual brightness.
    }

    private func apply(_ request: Request) {
        let current = request.endpoint.read()
        guard current.isFinite, (0...1).contains(current) else { return }
        let baseline = active.flatMap { abs(current - $0.applied) < tolerance ? $0.baseline : nil } ?? current
        if abs(current - request.value) >= tolerance { request.endpoint.write(request.value) }
        active = Override(request: request, baseline: baseline, applied: request.endpoint.read())
    }

    private func restore(_ previous: Override) {
        let endpoint = previous.request.endpoint
        let current = endpoint.read()
        if abs(current - previous.applied) < tolerance,
           abs(current - previous.baseline) >= tolerance {
            endpoint.write(previous.baseline)
        }
    }
}

#if os(iOS)
import UIKit

extension ReaderBrightnessOwnership {
    static let shared = ReaderBrightnessOwnership()

    static func endpoint(for screen: UIScreen?) -> Endpoint? {
        // Resolve the contextual screen first. UIScreen.main is used only
        // to reject unsupported external screens, never as a write fallback.
        guard let screen, screen === UIScreen.main else { return nil }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled { return nil }
        #endif
        return Endpoint(id: ObjectIdentifier(screen), read: { screen.brightness }, write: { screen.brightness = $0 })
    }
}

#endif
