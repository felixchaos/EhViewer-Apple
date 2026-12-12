import Foundation
import EhDatabase
import EhModels
import EhSettings

/// One owner for history commands and the Home resume target. SQLite work runs
/// on this actor, not on the reader's UI. Page offsets still belong to the reader.
actor ReadingHistoryStore {
    static let shared = ReadingHistoryStore(database: .shared, progress: .init())

    private let database: EhDatabase
    private let progress: ReaderProgressStore

    init(database: EhDatabase, progress: ReaderProgressStore) {
        self.database = database
        self.progress = progress
    }

    @MainActor static func noteReaderOpened(gid: Int64, token: String, pages: Int, browseHint: GalleryInfo?) async throws {
        let detail = GalleryCache.shared.getDetail(gid: gid)?.info
        let limit = AppSettings.shared.historyInfoSize
        try await shared.recordOpen(gid: gid, token: token, pages: pages, detail: detail, browseHint: browseHint, limit: limit)
    }

    /// EhDB.putHistoryInfo with the GalleryInfo a scene was handed: GalleryDetailScene opened
    /// from a list (ACTION_GALLERY_INFO) before its detail loads, and DownloadManager adding a
    /// download. A hint without a title (a bare gid/token link) records nothing.
    @MainActor static func noteGalleryOpened(_ hint: GalleryInfo) async throws {
        let limit = AppSettings.shared.historyInfoSize
        let detail = GalleryCache.shared.getDetail(gid: hint.gid)?.info
        guard detail != nil || [hint.title, hint.titleJpn].contains(where: {
            !($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { return }
        try await shared.recordOpen(gid: hint.gid, token: hint.token, pages: detail?.pages ?? hint.pages,
                                    detail: detail, browseHint: hint, limit: limit)
    }

    @MainActor static func noteDetailLoaded(_ info: GalleryInfo) async throws {
        let limit = AppSettings.shared.historyInfoSize
        try await shared.recordOpen(gid: info.gid, token: info.token, pages: info.pages,
                                    detail: info, browseHint: nil, limit: limit)
    }

    func recordOpen(
        gid: Int64, token: String, pages: Int, detail: GalleryInfo?, browseHint: GalleryInfo?, limit: Int
    ) throws {
        try Task.checkCancellation()
        let detailedRecord = matchingRecord(detail, gid: gid, token: token)
        let browse = browseHint.flatMap { hint in
            [hint.title, hint.titleJpn].compactMap { $0 }.contains {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } ? matchingRecord(hint, gid: gid, token: token) : nil
        }
        if let committed = try database.recordOpenedGallery(
            gid: gid, pages: pages, detail: detailedRecord, browseHint: browse, maxCount: limit) {
            // Run on the same actor, after SQLite commits. A deletion cannot
            // clear the target between this commit and its publication.
            progress.setRecentGallery(committed.gid, at: committed.date)
        }
    }

    func observeHistory(limit: Int) -> LibraryObservation<[HistoryRecord]> {
        database.observeHistory(limit: limit)
    }

    func resumeSnapshot() -> ContinueReadingSnapshot? {
        guard let gid = progress.recentGalleryID(now: Date(), maxAge: 86_400),
              let row = try? database.getHistory(gid: gid) else { return nil }
        return ContinueReadingSnapshot(record: row, progress: progress.savedPage(for: gid))
    }

    func readerDidClose(gid: Int64) async {
        guard progress.recentGalleryID == gid else { return }
        await Self.notifyResumeChanged()
    }

    func remove(_ gids: Set<Int64>) async throws {
        guard !gids.isEmpty else { return }
        try database.deleteHistory(gids: gids)
        if invalidateRecentTarget(ifMatching: gids) { await Self.notifyResumeChanged() }
    }

    func clear() async throws {
        try database.clearHistory()
        if invalidateRecentTarget() { await Self.notifyResumeChanged() }
    }

    private func invalidateRecentTarget(ifMatching gids: Set<Int64>? = nil) -> Bool {
        guard let recent = progress.recentGalleryID, gids?.contains(recent) ?? true else { return false }
        progress.clearRecentGallery()
        return true
    }

    private func matchingRecord(_ info: GalleryInfo?, gid: Int64, token: String) -> HistoryRecord? {
        guard let info, info.gid == gid, info.token == token else { return nil }
        var record = HistoryRecord(
            gid: gid, token: token, title: info.bestTitle, titleJpn: info.titleJpn,
            thumb: info.thumb, category: info.category.rawValue, posted: info.posted,
            uploader: info.uploader, rating: info.rating, simpleLanguage: info.simpleLanguage)
        record.simpleTags = info.simpleTags
        return record
    }

    @MainActor private static func notifyResumeChanged() {
        NotificationCenter.default.post(name: .continueReadingChanged, object: nil)
    }
}

nonisolated struct ContinueReadingSnapshot: Sendable {
    let record: HistoryRecord
    let progress: Int?
}
