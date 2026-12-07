import Foundation
import EhDatabase
import EhSettings

/// The normal reader and History actions mutate their shared state here.
@MainActor
enum ReadingHistoryStore {
    static func recordRead(_ record: HistoryRecord) throws {
        try EhDatabase.shared.insertHistory(record, retainingNewestAtMost: AppSettings.shared.historyInfoSize)
        ReaderProgressStore().setRecentGallery(record.gid, at: record.date)
    }

    static func remove(_ gids: Set<Int64>) throws {
        guard !gids.isEmpty else { return }
        try EhDatabase.shared.deleteHistory(gids: gids)
        invalidateRecentTarget(ifMatching: gids)
    }

    static func clear() throws {
        try EhDatabase.shared.clearHistory()
        invalidateRecentTarget()
    }

    private static func invalidateRecentTarget(ifMatching gids: Set<Int64>? = nil) {
        let progress = ReaderProgressStore()
        guard let recent = progress.recentGalleryID, gids?.contains(recent) ?? true else { return }
        progress.clearRecentGallery()
        NotificationCenter.default.post(name: .continueReadingChanged, object: nil)
    }
}
