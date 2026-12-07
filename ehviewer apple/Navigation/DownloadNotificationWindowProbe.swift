import SwiftUI
import Combine
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Only the window that hosts the current workspace can supply its identity.
/// Weak ownership avoids retaining dismissed coordinator/hosting windows.
@MainActor
final class DownloadNotificationWindowSource {
    static let updates = Publishers.MergeMany(changes.map { NotificationCenter.default.publisher(for: $0) })
    #if os(iOS)
    weak var window: UIWindow?
    static let changes: [Notification.Name] = [
        UIWindow.didBecomeKeyNotification, UIWindow.didResignKeyNotification,
        UIScene.didActivateNotification, UIScene.willDeactivateNotification, UIScene.didDisconnectNotification
    ]

    var context: DownloadNotificationWindowContext? {
        guard let window, let scene = window.windowScene else { return nil }
        let active = scene.activationState == .foregroundActive
        let unambiguousKeyScene = active && window.isKeyWindow &&
            UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }
                .filter { $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow) }
                .count == 1
        return .init(sceneID: scene.session.persistentIdentifier, isActive: active,
                     acceptsUntargeted: unambiguousKeyScene)
    }
    #elseif os(macOS)
    weak var window: NSWindow?
    static let changes: [Notification.Name] = [
        NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
        NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification
    ]

    var context: DownloadNotificationWindowContext? {
        guard let window else { return nil }
        return .init(sceneID: nil, isActive: NSApp?.isActive == true, acceptsUntargeted: window.isKeyWindow)
    }
    #endif
}

#if os(iOS)
struct DownloadNotificationWindowProbe: UIViewRepresentable {
    var onMove: (UIWindow?) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.onMove = onMove
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.onMove = onMove }

    final class Probe: UIView {
        var onMove: ((UIWindow?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            Task { @MainActor [weak self] in
                guard let self else { return }
                onMove?(window)
            }
        }
    }
}
#elseif os(macOS)
struct DownloadNotificationWindowProbe: NSViewRepresentable {
    var onMove: (NSWindow?) -> Void

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.onMove = onMove
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) { probe.onMove = onMove }

    final class Probe: NSView {
        var onMove: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            Task { @MainActor [weak self] in
                guard let self else { return }
                onMove?(window)
            }
        }
    }
}
#endif
