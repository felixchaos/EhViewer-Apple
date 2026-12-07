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

    private init() {
        NotificationCenter.default.addObserver(
            forName: .galleryFavoriteChanged, object: nil, queue: .main
        ) { [weak self] note in
            guard let gid = note.userInfo?["gid"] as? Int64 else { return }
            let local = note.userInfo?["local"] as? Bool
            let cloudSlot = note.userInfo?["cloudSlot"] as? Int
            MainActor.assumeIsolated {
                guard let self else { return }
                if let local {
                    if local { self.favoritedGids.insert(gid) }
                    else { self.favoritedGids.remove(gid) }
                }
                if let cloudSlot { self.changedCloudSlots[gid] = cloudSlot }
            }
        }
    }

    func isDownloaded(gid: Int64) -> Bool { downloadedGids.contains(gid) }
    func isFavorited(gid: Int64) -> Bool { favoritedGids.contains(gid) }

    /// 已收藏 = 云端收藏夹里有，或本地收藏里有。
    /// 对齐 Android：本地收藏和云端收藏在列表上是同一个心形标记。
    func isFavorited(_ gallery: GalleryInfo) -> Bool {
        (changedCloudSlots[gallery.gid] ?? gallery.favoriteSlot) >= 0 || favoritedGids.contains(gallery.gid)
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

    func reloadLocalFavorites() {
        if let records = try? EhDatabase.shared.getAllLocalFavorites() {
            favoritedGids = Set(records.map(\.gid))
        }
    }

    /// One process-wide observer, even when multiple windows are mounted.
    func activate() {
        guard downloadMembershipTask == nil else { return }
        reloadLocalFavorites()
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
