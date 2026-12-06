import EhModels
import EhSettings
import Foundation

/// One application entry point for site preference changes. A startup
/// selection records intent; only an authenticated app can use the private
/// site. The access token is not a prerequisite for the first request.
@MainActor
enum GallerySiteSession {
    static let didChange = Notification.Name("gallerySiteChanged")

    static var requestedSite: EhSite { AppSettings.shared.gallerySite }

    static var effectiveSite: EhSite {
        allowedSite(requestedSite, signedIn: AccountProfileStore.shared.isSignedIn)
    }

    static func allowedSite(_ requested: EhSite, signedIn: Bool) -> EhSite {
        signedIn ? requested : .eHentai
    }

    static func confirmStartupSelection(_ site: EhSite) {
        AppSettings.shared.hasSelectedSite = true
        commit(site)
    }

    @discardableResult
    static func selectInApp(_ site: EhSite) -> Bool {
        let account = AccountProfileStore.shared
        account.synchronize()
        guard allowedSite(site, signedIn: account.isSignedIn) == site else { return false }
        commit(site)
        return true
    }

    static func enterGuestMode() {
        AppSettings.shared.skipSignIn = true
        commit(.eHentai)
    }

    static func reconcileAccount(signedIn: Bool, preservingStartupChoice: Bool) {
        guard !preservingStartupChoice else { return }
        commit(allowedSite(requestedSite, signedIn: signedIn))
    }

    static func reconcileRestoredSettings(previousSite: EhSite) {
        let account = AccountProfileStore.shared
        account.synchronize()
        let usable = allowedSite(requestedSite, signedIn: account.isSignedIn)
        if requestedSite != usable { AppSettings.shared.gallerySite = usable }
        if previousSite != usable { publishChange() }
    }

    private static func commit(_ site: EhSite) {
        guard requestedSite != site else { return }
        AppSettings.shared.gallerySite = site
        publishChange()
    }

    private static func publishChange() {
        GalleryStatusCache.shared.retireAccountSnapshots()
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}
