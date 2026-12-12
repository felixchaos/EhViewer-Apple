import SwiftUI

@MainActor
final class DownloadNetworkPrompt {
    let galleryCount: Int
    private var start: (@MainActor () -> Void)?

    init(galleryCount: Int, start: @escaping @MainActor () -> Void) {
        self.galleryCount = galleryCount
        self.start = start
    }

    /// Confirm only the request shown to the user; a second tap cannot
    /// replace an outstanding request with a different gallery or batch.
    static func request(galleryCount: Int = 1, in pending: Binding<DownloadNetworkPrompt?>,
                        warningRequired: Bool? = nil,
                        start: @escaping @MainActor () -> Void) {
        guard galleryCount > 0, pending.wrappedValue == nil else { return }
        if warningRequired ?? requiresConfirmation {
            pending.wrappedValue = DownloadNetworkPrompt(galleryCount: galleryCount, start: start)
        } else {
            start()
        }
    }

    static var requiresConfirmation: Bool {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled,
           ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_NETWORK_CONFIRMATION"] == "1" {
            return true
        }
        #endif
        return GalleryActionService.shared.shouldWarnAboutCellular
    }

    static func respond(in pending: Binding<DownloadNetworkPrompt?>, confirmed: Bool) {
        guard let prompt = pending.wrappedValue else { return }
        pending.wrappedValue = nil
        prompt.complete(confirmed: confirmed)
    }

    fileprivate func complete(confirmed: Bool) {
        let action = start
        start = nil
        if confirmed { action?() }
    }
}
