import Foundation
import Testing
import EhModels
@testable import EhDatabase
@testable import ehviewer_apple

@MainActor
struct ReadingHistoryStoreTests {
    @Test func openUsesExistingMetadataUntilAValidDetailReplacesIt() async throws {
        let database = try EhDatabase(inMemory: true)
        let defaults = try temporaryDefaults()
        defer { defaults.values.removePersistentDomain(forName: defaults.name) }
        let progress = ReaderProgressStore(defaults: defaults.values)
        let history = ReadingHistoryStore(database: database, progress: progress)

        var favorite = LocalFavoriteRecord(gid: 12, token: "reader", title: "Favorite metadata")
        favorite.simpleTags = ["theme:orchard"]
        favorite.titleJpn = "Alternate fixture title"
        try database.insertLocalFavorite(favorite)
        let browse = GalleryInfo(gid: 12, token: "reader", title: "Browse metadata")
        let foreign = GalleryInfo(gid: 12, token: "another-token", title: "Wrong gallery")

        try await history.recordOpen(gid: 12, token: "reader", pages: 2, detail: foreign, browseHint: browse, limit: 100)
        var recorded = try #require(try database.getHistory(gid: 12))
        #expect(recorded.title == "Favorite metadata")
        #expect(recorded.titleJpn == "Alternate fixture title")
        #expect(recorded.simpleTags == ["theme:orchard"])
        #expect(recorded.pages == 2)

        try database.insertDownload(.init(gid: 12, token: "reader", title: "Download metadata"))
        progress.save(1, for: 12)
        try await history.recordOpen(gid: 12, token: "reader", pages: 3, detail: nil, browseHint: browse, limit: 100)
        recorded = try #require(try database.getHistory(gid: 12))
        #expect(recorded.title == "Favorite metadata")
        #expect(recorded.simpleTags == ["theme:orchard"])
        #expect(recorded.pages == 3)
        #expect(await history.resumeSnapshot()?.progress == 1)

        let detail = GalleryInfo(gid: 12, token: "reader", title: "Fresh detail")
        try await history.recordOpen(gid: 12, token: "reader", pages: 4, detail: detail, browseHint: browse, limit: 100)
        #expect(try database.getHistory(gid: 12)?.title == "Fresh detail")
        try await history.remove([12])
        await history.readerDidClose(gid: 12)
        #expect(await history.resumeSnapshot() == nil)
        #expect(progress.savedPage(for: 12) == 1)
    }

    @Test func downloadFallbackIsCommittedButCanceledOrMismatchedOpensDoNotPublish() async throws {
        let database = try EhDatabase(inMemory: true)
        let defaults = try temporaryDefaults()
        defer { defaults.values.removePersistentDomain(forName: defaults.name) }
        let progress = ReaderProgressStore(defaults: defaults.values)
        let history = ReadingHistoryStore(database: database, progress: progress)
        try database.insertDownload(.init(gid: 20, token: "fixture", title: "Downloaded title", pages: 8))
        try await history.recordOpen(gid: 20, token: "fixture", pages: 8, detail: nil, browseHint: nil, limit: 100)
        #expect(await history.resumeSnapshot()?.record.title == "Downloaded title")

        let foreign = GalleryInfo(gid: 21, token: "foreign", title: "Ignore mismatched browse")
        try await history.recordOpen(gid: 21, token: "fixture", pages: 8, detail: nil, browseHint: foreign, limit: 100)
        #expect(try database.getHistory(gid: 21) == nil)
        #expect(progress.recentGalleryID == 20)

        let late = Task {
            try await history.recordOpen(
                gid: 21, token: "foreign", pages: 8, detail: nil, browseHint: foreign, limit: 100)
        }
        late.cancel()
        do {
            try await late.value
            Issue.record("A canceled reader must not write History.")
        } catch is CancellationError { }
        #expect(try database.getHistory(gid: 21) == nil)
        try await history.clear()
        await history.readerDidClose(gid: 20)
        #expect(await history.resumeSnapshot() == nil)
        #expect(progress.recentGalleryID == nil)
    }

    private func temporaryDefaults() throws -> (name: String, values: UserDefaults) {
        let name = "ReadingHistoryStoreTests.\(UUID().uuidString)"
        return (name, try #require(UserDefaults(suiteName: name)))
    }
}
