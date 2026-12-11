// Media-mode page turning. Ordinary keyboard page turners use the
// reader's responder chain instead of this process-wide audio observation.
#if os(iOS)
import AVFoundation
import MediaPlayer
import UIKit
import EhSettings

@MainActor
final class VolumeKeyPageTurner {
    static let shared = VolumeKeyPageTurner()

    private var observation: NSKeyValueObservation?
    private var volumeView: MPVolumeView?
    private var audioAcquired = false
    private var ignoreChangesUntil: TimeInterval = 0
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    private var fixtureReceiver: ((Float) -> Void)?
    #endif

    private lazy var ownership = ReaderVolumeOwnership<UIWindow>(
        install: { [weak self] window, receiver in self?.install(in: window, receive: receiver) ?? false },
        stop: { [weak self] in self?.stopTransport() },
        recenter: { [weak self] in self?.resetVolume() },
        // 反转音量键翻页方向 only flips them in 从右至左 (GA:580-597).
        reverse: { AppSettings.shared.reverseVolumePage && ReadingDirection.preferred == .rightToLeft }
    )

    private init() {}

    func update(_ owner: UUID, host: WorkspaceNativeWindowSource, enabled: Bool, onStep: @escaping (Bool) -> Void) {
        guard enabled, let window = host.window else {
            ownership.remove(owner)
            return
        }
        ownership.update(owner, window: window, isEligible: { [weak host, weak window] in
            guard let host, let window, host.window === window, AppSettings.shared.volumePage else { return false }
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.volumePagingFixture { return true }
            #endif
            return host.context?.acceptsUntargeted == true
        }, onStep: onStep)
    }

    func remove(_ owner: UUID) { ownership.remove(owner) }

    private func install(in window: UIWindow, receive: @escaping (Float) -> Void) -> Bool {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.volumePagingFixture {
            fixtureReceiver = receive
            return true
        }
        #endif
        let audio = AVAudioSession.sharedInstance()
        if !audioAcquired {
            do {
                try audio.setCategory(.ambient) // Ambient already mixes with other apps.
                try audio.setActive(true)
                audioAcquired = true
            } catch { return false }
        }
        observation?.invalidate()
        volumeView?.removeFromSuperview()
        let view = MPVolumeView(frame: CGRect(x: -4000, y: -4000, width: 1, height: 1))
        view.alpha = 0.0001
        view.isUserInteractionEnabled = false
        view.showsRouteButton = false
        window.addSubview(view)
        volumeView = view
        resetVolume()
        observation = audio.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor [weak self] in
                guard let self, ProcessInfo.processInfo.systemUptime >= ignoreChangesUntil else { return }
                receive(value)
            }
        }
        return true
    }

    private func stopTransport() {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        fixtureReceiver = nil
        #endif
        observation?.invalidate()
        observation = nil
        volumeView?.removeFromSuperview()
        volumeView = nil
        ignoreChangesUntil = 0
        if audioAcquired {
            audioAcquired = false
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    private func resetVolume() {
        guard let slider = volumeView?.subviews.compactMap({ $0 as? UISlider }).first else { return }
        ignoreChangesUntil = ProcessInfo.processInfo.systemUptime + 0.25
        slider.setValue(ReaderVolumeOwnership<UIWindow>.baseVolume, animated: false)
        slider.sendActions(for: .valueChanged)
    }

    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    func sendFixtureVolume(_ value: Float, owner: UUID) { fixtureDelivery(value, owner: owner)?() }

    func fixtureDelivery(_ value: Float, owner: UUID) -> (() -> Void)? {
        guard ownership.owns(owner), let receiver = fixtureReceiver else { return nil }
        return { receiver(value) }
    }
    #endif
}
#endif
