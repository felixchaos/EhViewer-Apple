import Foundation
import Testing
@testable import EhDatabase

@Suite(.timeLimit(.minutes(1)))
struct LibraryObservationTests {
    @Test
    func favoritesObserveFilteredCommittedRecordsAndRefreshOnResubscribe() async throws {
        let db = try EhDatabase(inMemory: true)
        var japaneseTitle = LocalFavoriteRecord(gid: 1, token: "fixture", title: "First")
        japaneseTitle.titleJpn = "Match Japanese"
        try db.insertLocalFavorite(japaneseTitle)
        try db.insertLocalFavorite(.init(gid: 2, token: "fixture", title: "Other"))
        var matches = db.observeLocalFavorites(query: "match").makeAsyncIterator()
        #expect(try await matches.next()?.map(\.gid) == [1])

        try db.deleteLocalFavorite(gid: 1)
        #expect(try await matches.next()?.isEmpty == true)

        // Reopening a previously hidden view starts from the already committed database.
        try db.insertLocalFavorite(.init(gid: 3, token: "fixture", title: "Match Regular",
                                         date: Date(timeIntervalSince1970: 4_000_000_000)))
        var resumed = db.observeLocalFavorites().makeAsyncIterator()
        #expect(try await resumed.next()?.map(\.gid) == [3, 2])
    }

    @Test
    func historyObservesInsertAndRetentionAsOneCommittedResult() async throws {
        let db = try EhDatabase(inMemory: true)
        try db.insertHistory(.init(gid: 1, token: "fixture", title: "Earlier",
                                   date: Date(timeIntervalSince1970: 100)))
        var snapshots = db.observeHistory(limit: 2).makeAsyncIterator()
        #expect(try await snapshots.next()?.map(\.gid) == [1])

        try db.insertHistory(.init(gid: 2, token: "fixture", title: "Later",
                                   date: Date(timeIntervalSince1970: 200)), retainingNewestAtMost: 1)
        #expect(try await snapshots.next()?.map(\.gid) == [2])

        try db.clearHistory()
        #expect(try await snapshots.next()?.isEmpty == true)
    }
}
