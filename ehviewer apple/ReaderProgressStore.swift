import Foundation

/// Reading progress persisted by gallery ID. The on-disk key and zero-based
/// page index are shared with the existing history, detail and preview UI.
nonisolated struct ReaderProgressStore {
    private let defaults: UserDefaults
    private static let recentGalleryKey = "eh_last_reading_gid"
    private static let recentTimeKey = "eh_last_reading_time"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func savedPage(for galleryID: Int64) -> Int? {
        defaults.object(forKey: key(for: galleryID)) as? Int
    }

    @MainActor
    func save(_ page: Int, for galleryID: Int64) {
        defaults.set(page, forKey: key(for: galleryID))
    }

    /// Clears only the selected saved pages, leaving History and the recent target intact.
    /// Returns true when the Home resume snapshot needs to be refreshed.
    @MainActor
    @discardableResult
    func resetSavedPages(for galleryIDs: Set<Int64>) -> Bool {
        let refreshResume = recentGalleryID.map { galleryIDs.contains($0) && savedPage(for: $0) != nil } ?? false
        for galleryID in galleryIDs {
            defaults.removeObject(forKey: key(for: galleryID))
        }
        return refreshResume
    }

    var recentGalleryID: Int64? {
        (defaults.object(forKey: Self.recentGalleryKey) as? NSNumber)?.int64Value
    }

    func recentGalleryID(now: Date, maxAge: TimeInterval) -> Int64? {
        let age = now.timeIntervalSince1970 - defaults.double(forKey: Self.recentTimeKey)
        guard (0..<maxAge).contains(age) else { return nil }
        return recentGalleryID
    }

    func setRecentGallery(_ galleryID: Int64, at date: Date) {
        defaults.set(galleryID, forKey: Self.recentGalleryKey)
        defaults.set(date.timeIntervalSince1970, forKey: Self.recentTimeKey)
    }

    /// Removing a History row invalidates the Home shortcut, not the saved
    /// reading page still used by detail, downloads and the reader.
    func clearRecentGallery() {
        defaults.removeObject(forKey: Self.recentGalleryKey)
        defaults.removeObject(forKey: Self.recentTimeKey)
    }

    /// Nil means no persisted page or valid request. An out-of-range
    /// explicit request must not silently become a resume.
    func openingPage(for galleryID: Int64, requested: Int?, pageCount: Int) -> Int? {
        if let requested {
            return (0..<max(0, pageCount)).contains(requested) ? requested : nil
        }
        guard pageCount > 0, let saved = savedPage(for: galleryID) else { return nil }
        return min(max(0, saved), pageCount - 1)
    }

    private func key(for galleryID: Int64) -> String { "reading_progress_\(galleryID)" }
}
