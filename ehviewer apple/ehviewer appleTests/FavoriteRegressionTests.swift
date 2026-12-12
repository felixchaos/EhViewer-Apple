import Combine
import Foundation
import SwiftUI
import Testing
import EhModels
import EhCookie
@testable import EhDatabase
#if os(iOS)
import UIKit
#endif
@testable import ehviewer_apple

@MainActor
@Suite(.serialized)
struct FavoriteRegressionTests {
    @Test(arguments: [false, true])
    func delayedCloudSuccessCannotPublishIntoANewerContext(backToOriginalSite: Bool) async {
        let old = CloudFavoriteContext(generation: UUID(), siteID: 0)
        var current = old
        var badgeSlot = 4
        var cachedDetailSlot = 4
        var requests = 0

        do {
            try await old.perform(current: { current }, request: {
                requests += 1
                await withCheckedContinuation { (response: CheckedContinuation<Void, Never>) in
                    Task { @MainActor in
                        current = CloudFavoriteContext(generation: UUID(), siteID: 1)
                        if backToOriginalSite {
                            current = CloudFavoriteContext(generation: UUID(), siteID: 0)
                        }
                        badgeSlot = -1
                        cachedDetailSlot = -1
                        response.resume()
                    }
                }
            }, commit: {
                badgeSlot = 2
                cachedDetailSlot = 2
            })
            Issue.record("A successful old request must not publish into the current cache")
        } catch is CloudFavoriteContext.Superseded {
            // The test models only the local commit; the old remote response succeeded.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        #expect(requests == 1)
        #expect(badgeSlot == -1)
        #expect(cachedDetailSlot == -1)
    }

    @Test func supersededBatchItemDoesNotSendWhileCurrentItemPublishes() async throws {
        let previous = CloudFavoriteContext(generation: UUID(), siteID: 0)
        let current = CloudFavoriteContext(generation: UUID(), siteID: 0)
        var requests = 0
        var commits = 0
        do {
            try await previous.perform(current: { current }, request: { requests += 1 }, commit: { commits += 1 })
            Issue.record("An invalidated batch must not start another request")
        } catch is CloudFavoriteContext.Superseded {
            // Remaining rows from the old selection should never be submitted.
        }
        #expect(requests == 0 && commits == 0)
        try await current.perform(current: { current }, request: { requests += 1 }, commit: { commits += 1 })
        #expect(requests == 1 && commits == 1)
    }

    @Test(arguments: [false, true])
    func delayedCloudMoveKeepsLocalOriginalAfterAccountReplacement(sameMember: Bool) async throws {
        let credentials = EhCookieManager.shared
        await credentials.signOutAndWait()
        let gid: Int64 = sameMember ? -189326 : -189327
        let db = EhDatabase.shared
        try db.insertLocalFavorite(.init(gid: gid, token: "unused", title: "Local favorite fixture"))
        defer {
            try? db.deleteLocalFavorite(gid: gid)
            GalleryStatusCache.shared.retireAccountSnapshots()
        }
        let actions = GalleryActionService.shared
        await credentials.applyImportedLogin(memberId: "970201", passHash: "fixture-a", igneous: nil)
        let previous = actions.cloudFavoriteContext
        do {
            try await actions.moveLocalFavoriteToCloud(gid: gid, token: "unused", slot: 4, context: previous) {
                await credentials.applyImportedLogin(memberId: sameMember ? "970201" : "970202",
                                                     passHash: "fixture-b", igneous: nil)
            }
            Issue.record("A delayed cloud success removed the local original")
        } catch is CloudFavoriteContext.Superseded {
            // B is already committed in the cookie store, before any UI notification.
        }
        #expect(try db.containsLocalFavorite(gid: gid))
        let gallery = GalleryInfo(gid: gid, token: "unused", favoriteSlot: -1)
        #expect(!GalleryStatusCache.shared.isCloudFavorited(gid: gid, fallback: false))
        let current = actions.cloudFavoriteContext
        try await actions.moveLocalFavoriteToCloud(gid: gid, token: "unused", slot: 4, context: current) {}
        #expect(!(try db.containsLocalFavorite(gid: gid)))
        #expect(GalleryStatusCache.shared.isFavorited(gallery))
        await credentials.signOutAndWait()
    }

    private func waitForLocalFavorite(_ expected: Bool, cache: GalleryStatusCache, gid: Int64) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while cache.isLocallyFavorited(gid: gid) != expected, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(cache.isLocallyFavorited(gid: gid) == expected)
    }

    @Test func warmAndColdDetailsUseLiveLocalState() async throws {
        let gid: Int64 = 900010189321 // loadDetail finds no gallery without a positive gid
        defer { GalleryCache.shared.removeDetail(gid: gid) }
        let gallery = GalleryInfo(gid: gid, token: "unused")
        let synthetic = GalleryDetail(info: gallery)
        let db = try EhDatabase(inMemory: true)
        let cache = GalleryStatusCache()
        let observer = Task { await cache.observeLocalFavoriteMembership(in: db) }
        defer { observer.cancel() }
        let scope = GalleryDetailScope(gid: gid, token: gallery.token,
                                       session: GalleryActionService.shared.cloudFavoriteContext)
        var calls = 0
        let vm = GalleryDetailViewModel()
        await vm.loadDetail(gid: gid, token: gallery.token, fetchDetail: { _ in calls += 1; return synthetic })
        #expect(!vm.isFavorited(in: scope, cache: cache))

        try db.insertLocalFavorite(.init(gid: gid, token: gallery.token, title: "Fixture"))
        try await waitForLocalFavorite(true, cache: cache, gid: gid)
        #expect(vm.isFavorited(in: scope, cache: cache))
        #expect(cache.isFavorited(gallery))
        #expect(calls == 1)

        vm.reset()
        await vm.loadDetail(gid: gid, token: gallery.token, fetchDetail: { _ in calls += 1; return synthetic })
        #expect(vm.isFavorited(in: scope, cache: cache))
        #expect(calls == 1)

        try db.deleteLocalFavorite(gid: gid)
        try await waitForLocalFavorite(false, cache: cache, gid: gid)
        #expect(!vm.isFavorited(in: scope, cache: cache))
        #expect(!cache.isFavorited(gallery))
        #expect(calls == 1)
    }

    @Test func cachedCloudAndLocalStateAreIndependent() async throws {
        let gid: Int64 = 900010189322
        defer {
            GalleryCache.shared.removeDetail(gid: gid)
            GalleryStatusCache.shared.resetCloudState()
        }
        let db = try EhDatabase(inMemory: true)
        let cache = GalleryStatusCache()
        let observer = Task { await cache.observeLocalFavoriteMembership(in: db) }
        defer { observer.cancel() }
        let gallery = GalleryInfo(gid: gid, token: "unused")
        let current = GalleryActionService.shared.cloudFavoriteContext
        let scope = GalleryDetailScope(gid: gid, token: gallery.token, session: current)
        GalleryCache.shared.putDetail(GalleryDetail(info: gallery, isFavorited: true))
        let vm = GalleryDetailViewModel()
        await vm.loadDetail(gid: gid, token: gallery.token, fetchDetail: { _ in
            Issue.record("Cached detail unexpectedly fetched")
            return GalleryDetail()
        })
        try db.insertLocalFavorite(.init(gid: gid, token: gallery.token, title: "Fixture"))
        try await waitForLocalFavorite(true, cache: cache, gid: gid)
        #expect(vm.isFavorited(in: scope, cache: cache))
        try db.deleteLocalFavorite(gid: gid)
        try await waitForLocalFavorite(false, cache: cache, gid: gid)
        #expect(vm.isFavorited(in: scope, cache: cache))

        GalleryActionService.shared.recordCloudFavorite(gid: gid, slot: -1)
        cache.recordCloudSlot(-1, gid: gid)
        #expect(!vm.isFavorited(in: scope, cache: cache))
        #expect(GalleryCache.shared.getDetail(gid: gid)?.isFavorited == false)
    }

    @Test func cloudMutationUpdatesHomeAndRemovesDepartedCategoryRows() {
        let gid: Int64 = -189323
        let item = GalleryInfo(gid: gid, token: "unused", favoriteSlot: 1)
        let home = GalleryListViewModel(filterGalleries: { _ in 0 })
        let category = GalleryListViewModel(filterGalleries: { _ in 0 })
        home.replaceLoadedGalleries([item])
        category.replaceLoadedGalleries([item])
        home.applyCloudFavoriteChange(gid: gid, slot: 2, mode: .home)
        category.applyCloudFavoriteChange(gid: gid, slot: 2, mode: .favorites(slot: 1))
        #expect(home.galleries.first?.favoriteSlot == 2)
        #expect(category.galleries.isEmpty)
    }

    @Test func localRemovalNeverCallsCloudAndFailureDoesNotFallThrough() async throws {
        var localCalls = 0
        var cloudCalls = 0
        enum FixtureError: Error { case local }
        let result = try await GalleryActionService.removePreferredFavorite(
            readLocal: { true }, removeLocal: { localCalls += 1 }, removeCloud: { cloudCalls += 1 })
        #expect(result == .local && localCalls == 1 && cloudCalls == 0)
        do {
            _ = try await GalleryActionService.removePreferredFavorite(
                readLocal: { true }, removeLocal: { throw FixtureError.local }, removeCloud: { cloudCalls += 1 })
            Issue.record("Failed local removal succeeded")
        } catch {}
        #expect(cloudCalls == 0)
        let cloudResult = try await GalleryActionService.removePreferredFavorite(
            readLocal: { false }, removeLocal: { localCalls += 1 }, removeCloud: { cloudCalls += 1 })
        #expect(cloudResult == .cloud && localCalls == 1 && cloudCalls == 1)
    }
}

#if os(iOS)
@MainActor private final class HeaderProbe: ObservableObject {
    @Published var width: CGFloat = 300
    @Published var populated = false
    var top: CGFloat?
}

@MainActor private struct HeaderFixture: View {
    @ObservedObject var probe: HeaderProbe
    var body: some View {
        ZStack {
            Color.clear
            VStack(spacing: 0) {
                EhPageHeader(title: "Fixture")
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("viewport")).minY } action: {
                        probe.top = $0
                    }
                if probe.populated { Color.gray.frame(height: 90) }
            }
            .ehTopAlignedPage()
        }
        .frame(width: probe.width, height: 360)
        .coordinateSpace(name: "viewport")
    }
}

@MainActor
struct FavoriteHeaderRegressionTests {
    @Test func sharedPageHeaderDoesNotCenterAsContentOrWidthChanges() async throws {
        let probe = HeaderProbe()
        let host = UIHostingController(rootView: HeaderFixture(probe: probe))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        for populated in [false, true, false] {
            probe.width = populated ? 600 : 300
            probe.populated = populated
            for _ in 0..<8 {
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(abs((probe.top ?? -100) - 0) < 1)
        }
    }
}
#endif

struct FavoriteSlotPickerPurposeTests {
    @Test func standardPickerStillLetsTheUserRememberOrClearTheDefault() {
        let picker = FavoriteSlotPickerPurpose.addFavorite
        #expect(picker.allowsLocalFolder)
        #expect(picker.allowsRemember)
        #expect(picker.defaultSlotUpdate(selectedSlot: 3, remember: true) == 3)
        #expect(picker.defaultSlotUpdate(selectedSlot: -1, remember: true) == -1)
        #expect(picker.defaultSlotUpdate(selectedSlot: 3, remember: false) == -2)
    }

    @Test func bulkMoveNeverTouchesTheExistingDefaultOrShowsRemember() {
        let picker = FavoriteSlotPickerPurpose.moveToCloud
        #expect(!picker.allowsLocalFolder)
        #expect(!picker.allowsRemember)
        #expect(picker.defaultSlotUpdate(selectedSlot: 8, remember: false) == nil)
        #expect(picker.defaultSlotUpdate(selectedSlot: 8, remember: true) == nil)
    }

    @Test func cancellingEitherPickerLeavesTheExistingDefaultAlone() {
        for picker in [FavoriteSlotPickerPurpose.addFavorite, .moveToCloud] {
            #expect(picker.defaultSlotUpdate(selectedSlot: nil, remember: false) == nil)
            #expect(picker.defaultSlotUpdate(selectedSlot: nil, remember: true) == nil)
        }
    }
}
