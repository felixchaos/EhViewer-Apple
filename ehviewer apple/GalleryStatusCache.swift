import Foundation
import EhDownload
import EhDatabase
import EhModels
import EhSettings
import EhCookie

/// Read-only row badges. Download membership comes from the registered queue;
/// cloud favorite changes are kept separately for the current account.
@Observable
@MainActor
final class GalleryStatusCache {
    static let shared = GalleryStatusCache()

    private var downloadedGids: Set<Int64> = []
    private var favoritedGids: Set<Int64> = []
    private var changedCloudSlots: [Int64: Int] = [:]
    private var cloudFavoriteGeneration = UUID()
    @ObservationIgnored private var downloadMembershipTask: Task<Void, Never>?
    @ObservationIgnored private var localFavoriteMembershipTask: Task<Void, Never>?

    func isDownloaded(gid: Int64) -> Bool { downloadedGids.contains(gid) }
    func isLocallyFavorited(gid: Int64) -> Bool { favoritedGids.contains(gid) }
    /// The cloud folder this session last set, -1 once removed; nil when unchanged here.
    func cloudSlot(gid: Int64) -> Int? { changedCloudSlots[gid] }

    func isCloudFavorited(gid: Int64, fallback: Bool) -> Bool {
        changedCloudSlots[gid].map { $0 >= 0 } ?? fallback
    }

    func isFavorited(_ gallery: GalleryInfo) -> Bool {
        isLocallyFavorited(gid: gallery.gid)
            || isCloudFavorited(gid: gallery.gid, fallback: gallery.favoriteSlot >= 0)
    }

    func recordCloudSlot(_ slot: Int, gid: Int64) {
        changedCloudSlots[gid] = slot
    }

    var cloudFavoriteContext: CloudFavoriteContext {
        CloudFavoriteContext(generation: cloudFavoriteGeneration, siteID: AppSettings.shared.gallerySite.rawValue,
                             accountRevision: EhCookieManager.shared.sessionRevision)
    }

    func resetCloudState() {
        cloudFavoriteGeneration = UUID()
        changedCloudSlots.removeAll()
    }

    func retireAccountSnapshots() {
        resetCloudState()
        GalleryCache.shared.clearAccountSnapshots()
        UserDefaults.standard.removeObject(forKey: "fav_last_sync")
    }

    func observeLocalFavoriteMembership(in database: EhDatabase) async {
        do {
            for try await ids in database.observeLocalFavoriteIDs() {
                guard !Task.isCancelled else { return }
                if favoritedGids != ids { favoritedGids = ids }
            }
        } catch {
            guard !Task.isCancelled else { return }
            debugLog("[Favorites] Badge observation failed: \(error)")
        }
    }

    /// One process-wide observer per source, even when multiple windows are mounted.
    func activate() {
        guard downloadMembershipTask == nil else { return }
        localFavoriteMembershipTask = Task { await observeLocalFavoriteMembership(in: .shared) }
        downloadMembershipTask = Task { [weak self] in
            let manager = AppDownloadRuntime.manager
            for await _ in await manager.observeRegisteredDownloads() {
                let ids = await manager.registeredDownloadIDs()
                guard !Task.isCancelled, let self else { return }
                if self.downloadedGids != ids { self.downloadedGids = ids }
            }
        }
    }
}
