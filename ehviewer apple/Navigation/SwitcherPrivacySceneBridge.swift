#if os(iOS)
import EhSettings
import SwiftUI
import UIKit

/// Covers the owning native window rather than the SwiftUI root; a reader or
/// native presentation can be above the root view when the switcher snapshots it.
struct SwitcherPrivacySceneBridge: ViewModifier {
    @State private var shield = SwitcherPrivacyWindowShield()

    private var hidesPreview: Bool { AppSettings.shared.enableSecureScreen }

    func body(content: Content) -> some View {
        content
            .background {
                WorkspaceNativeWindowProbe { window in
                    shield.bind(window, enabled: hidesPreview)
                }
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
            .onChange(of: hidesPreview) { _, enabled in
                shield.refresh(enabled: enabled)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification)) { event in
                shield.transition(event.object as? UIScene, inactive: true, enabled: hidesPreview)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didEnterBackgroundNotification)) { event in
                shield.transition(event.object as? UIScene, inactive: true, enabled: hidesPreview)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification)) { event in
                shield.transition(event.object as? UIScene, inactive: false, enabled: hidesPreview)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)) { event in
                if shield.owns(event.object as? UIScene) { shield.bind(nil, enabled: false) }
            }
    }
}

@MainActor
final class SwitcherPrivacyWindowShield {
    private weak var window: UIWindow?
    private var inactive = false
    private var cover: UIView?

    private static func makeCover() -> UIView {
        let view = UIView()
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.isOpaque = true
        view.backgroundColor = .systemBackground
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true

        let icon = UIImageView(image: UIImage(systemName: "lock.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 40, weight: .regular)))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.tintColor = .tertiaryLabel
        view.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        return view
    }

    func bind(_ next: UIWindow?, enabled: Bool) {
        if window !== next {
            cover?.removeFromSuperview()
            window = next
            inactive = next?.windowScene.map { $0.activationState != .foregroundActive } ?? false
        }
        refresh(enabled: enabled)
    }

    func owns(_ scene: UIScene?) -> Bool {
        guard let scene, let ownScene = window?.windowScene else { return false }
        return scene === ownScene
    }

    func transition(_ scene: UIScene?, inactive: Bool, enabled: Bool) {
        guard owns(scene) else { return }
        self.inactive = inactive
        refresh(enabled: enabled)
    }

    func refresh(enabled: Bool) {
        guard enabled, inactive, let window else {
            cover?.removeFromSuperview()
            return
        }
        let cover = cover ?? Self.makeCover()
        self.cover = cover
        UIView.performWithoutAnimation {
            cover.frame = window.bounds
            if cover.superview !== window { window.addSubview(cover) }
            window.bringSubviewToFront(cover)
            cover.layoutIfNeeded()
        }
    }
}
#endif
