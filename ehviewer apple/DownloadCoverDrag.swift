import Foundation
import EhDownload
import EhModels

/// The cover drag's switch (Settings.getDragDownloadGallery) and the one-time move of the
/// order earlier versions kept in UserDefaults into the download times, where Android keeps it.
enum DownloadCoverDrag {
    static let enabledKey = "downloads_cover_drag_enabled"
    /// Earlier versions' display permutation of every download ID.
    private static let legacyOrderKey = "downloads_manual_display_ids"

    /// Rewrites the times so the newest-first list shows the saved arrangement, then forgets it.
    static func migrateLegacyOrder(_ manager: DownloadManager, defaults: UserDefaults = .standard) async {
        guard let data = defaults.data(forKey: legacyOrderKey) else { return }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        // Fixtures start from their seeded times unless a test keeps them across launches.
        guard EhOfflineUIFixture.keepsDisplayOrder else { defaults.removeObject(forKey: legacyOrderKey); return }
        #endif
        let saved = (try? JSONDecoder().decode([Int64].self, from: data)) ?? []
        if !saved.isEmpty {
            let natural = await manager.getAllTasks().map(\.gallery.gid)
            do { try await manager.reorderDownloads(DownloadTimeOrder.legacyArrangement(saved, natural: natural)) }
            catch { return }  // Kept for the next visit.
        }
        defaults.removeObject(forKey: legacyOrderKey)
    }
}
