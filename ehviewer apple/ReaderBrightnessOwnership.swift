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

    private struct Override {
        let owner: UUID
        let endpoint: Endpoint
        let baseline: CGFloat
        let applied: CGFloat
    }

    private var active: Override?
    private let tolerance: CGFloat = 0.001

    func update(_ owner: UUID, endpoint: Endpoint?, percent: Int?) {
        guard let endpoint, let percent else {
            remove(owner)
            return
        }

        if let previous = active, previous.endpoint.id != endpoint.id {
            remove(previous.owner)
        }

        let current = endpoint.read()
        guard current.isFinite, (0...1).contains(current) else { return }
        // Transfer the original baseline only while the previous write is
        // still in effect. A different readback belongs to the system/user.
        let baseline = active.flatMap { abs(current - $0.applied) < tolerance ? $0.baseline : nil } ?? current
        let desired = CGFloat(max(0, min(100, percent))) / 100
        if abs(current - desired) >= tolerance { endpoint.write(desired) }
        active = Override(owner: owner, endpoint: endpoint, baseline: baseline, applied: endpoint.read())
    }

    func remove(_ owner: UUID) {
        guard let previous = active, previous.owner == owner else { return }
        active = nil
        let current = previous.endpoint.read()
        if abs(current - previous.applied) < tolerance,
           abs(current - previous.baseline) >= tolerance {
            previous.endpoint.write(previous.baseline)
        }
    }
}

#if os(iOS)
import SwiftUI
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

struct ReaderBrightnessWindowProbe: UIViewRepresentable {
    let onScreen: (UIScreen?) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.onScreen = onScreen
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.onScreen = onScreen
    }

    final class ProbeView: UIView {
        var onScreen: ((UIScreen?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // A UIKit attach can occur during a SwiftUI view update. Report
            // the current window after that update, not the old attachment.
            Task { @MainActor [weak self] in
                guard let self else { return }
                onScreen?(window?.windowScene?.screen)
            }
        }
    }
}
#endif
