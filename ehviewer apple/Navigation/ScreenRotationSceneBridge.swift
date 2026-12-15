#if os(iOS)
import SwiftUI
import UIKit
import EhSettings

/// One policy is used both in UIKit's query and when an existing scene
/// needs geometry updated after any change to the shared preference.
enum ScreenRotationPolicy {
    static func mask(for value: Int, on idiom: UIUserInterfaceIdiom) -> UIInterfaceOrientationMask {
        switch value {
        case 1: .portrait
        case 2: .landscape
        default: idiom == .pad ? .all : .allButUpsideDown
        }
    }
}

/// The readers on screen. Android's reader is its own activity: while it is open,
/// 屏幕方向 applies (the rest of the app follows the device, reader.md G row 1, K)
/// and Back belongs to the reader, not to the scene underneath.
@MainActor @Observable
final class ReaderPresence {
    static let shared = ReaderPresence()
    private(set) var openReaders: Set<UUID> = []

    func setOpen(_ reader: UUID, _ open: Bool) {
        if open { if !openReaders.contains(reader) { openReaders.insert(reader) } }
        else if openReaders.contains(reader) { openReaders.remove(reader) }
        EhDiagnostics.setHitchOverlay(isAnyOpen ? "reader" : nil)
    }

    var isAnyOpen: Bool { !openReaders.isEmpty }

    var effectiveRotation: Int { isAnyOpen ? AppSettings.shared.screenRotation : 0 }
}

@MainActor
struct ScreenRotationRequestGate {
    struct Ticket: Equatable {
        let sceneID: String
        let mask: UIInterfaceOrientationMask
        let revision: UUID
    }

    private(set) var last: Ticket?

    mutating func claim(sceneID: String, active: Bool, mask: UIInterfaceOrientationMask) -> Ticket? {
        guard active, last?.sceneID != sceneID || last?.mask != mask else { return nil }
        let next = Ticket(sceneID: sceneID, mask: mask, revision: UUID())
        last = next
        return next
    }

    mutating func reject(_ ticket: Ticket) {
        if last == ticket { last = nil }
    }
}

struct ScreenRotationSceneBridge: ViewModifier {
    @State private var windowSource = WorkspaceNativeWindowSource()
    @State private var requests = ScreenRotationRequestGate()

    private var mode: Int { ReaderPresence.shared.effectiveRotation }

    func body(content: Content) -> some View {
        content
            .background {
                WorkspaceNativeWindowProbe { window in
                    windowSource.window = window
                    reconcile()
                }
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
            .onChange(of: mode, initial: true) { reconcile() }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification)) { event in
                guard let scene = event.object as? UIWindowScene,
                      windowSource.window?.windowScene === scene else { return }
                reconcile()
            }
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            .overlay(alignment: .bottomTrailing) {
                if EhOfflineUIFixture.enabled,
                   ProcessInfo.processInfo.environment["EH_FIXTURE_SCREEN_ROTATION"] == "1" {
                    Button("恢复测试横屏设置") {
                        _ = try? SettingsBackup.restoreAppJSON(Data(#"{"screen_rotation":2}"#.utf8))
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("fixture-restore-rotation")
                }
            }
            #endif
    }

    private func reconcile() {
        guard let window = windowSource.window, let scene = window.windowScene else { return }
        let mask = ScreenRotationPolicy.mask(for: mode, on: window.traitCollection.userInterfaceIdiom)
        let hasPriorRequest = requests.last?.sceneID == scene.session.persistentIdentifier
        guard let ticket = requests.claim(sceneID: scene.session.persistentIdentifier,
                                          active: scene.activationState == .foregroundActive, mask: mask) else { return }
        var controller = window.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        // Let the system choose normally at startup; don't manufacture a
        // rotation for an unlocked new window. UIKit may reject a lock in a
        // constrained iPad workspace. Keep the preference for the next activation.
        if !hasPriorRequest, mode != 1, mode != 2 { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            Task { @MainActor in
                requests.reject(ticket)
                debugLog("[ScreenRotation] Scene geometry request denied: \(error.localizedDescription)")
            }
        }
    }
}
#endif
