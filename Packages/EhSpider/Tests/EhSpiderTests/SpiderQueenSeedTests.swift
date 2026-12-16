import Foundation
import Testing
import EhModels
@testable import EhSpider

/// What a client already knows (the detail page's count and preview tokens) seeds the queen,
/// and the registry's public seams: a replacement transport and a preload cap for new queens.
@Suite(.timeLimit(.minutes(1))) struct SpiderQueenSeedTests {
    @Test func seedReplacesTheGalleryPageRequest() async throws {
        let harness = try SpiderHarness(pages: 10, previewWidth: 10, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        let (lease, log) = harness.obtain(.read, seed: harness.spiderInfo(tokens: 0..<10, previewWidth: 10))
        #expect(await log.waitForPages())
        #expect(log.events.first == .getPages(10))
        lease.queen.request(3)
        #expect(await log.waitForPage(3))
        #expect(log.events.contains { if case .pageSuccess(3, _, _, _) = $0 { true } else { false } })
        #expect(await harness.site.previewRequests.isEmpty)
        // The seed is persisted like any SpiderInfo the queen started from.
        #expect(harness.spiderInfoCache.read(gid: harness.gallery.gid)?.pTokenMap.count == 10)
        harness.registry.release(lease)
    }

    @Test func seedOfAnotherGalleryOrWithoutPagesIsIgnored() async throws {
        for seed in [SpiderInfo(gid: 1, token: "0123456789", pages: 4), SpiderInfo(pages: 0)] {
            let harness = try SpiderHarness(pages: 4, workers: 1, preload: 0)
            defer { harness.cleanUp() }
            var invalid = seed
            if invalid.gid != 1 { invalid.gid = harness.gallery.gid; invalid.token = harness.gallery.token }
            let (lease, log) = harness.obtain(.read, seed: invalid)
            #expect(await log.waitForPages())
            #expect(await harness.site.previewRequests == [0])
            harness.registry.release(lease)
        }
    }

    @Test func seedTokensFillGapsInALocalSpiderInfo() async throws {
        let harness = try SpiderHarness(pages: 40, previewWidth: 20, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        // A local SpiderInfo from an earlier session knows only the first preview page.
        harness.spiderInfoCache.write(harness.spiderInfo(tokens: 0..<20, previewWidth: 20))
        // The detail grid handed over the second one.
        let (lease, log) = harness.obtain(.read, seed: harness.spiderInfo(tokens: 20..<40, previewWidth: 20))
        #expect(await log.waitForPages())
        lease.queen.request(30)
        #expect(await log.waitForPage(30))
        #expect(await harness.site.previewRequests.isEmpty)
        #expect(harness.spiderInfoCache.read(gid: harness.gallery.gid)?.pTokenMap.count == 40)
        harness.registry.release(lease)
    }

    @Test func seedIsUnusedByAQueenThatAlreadyRuns() async throws {
        let harness = try SpiderHarness(pages: 4, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        let (first, firstLog) = harness.obtain(.read)
        #expect(await firstLog.waitForPages())
        let (second, _) = harness.obtain(.read, seed: harness.spiderInfo(tokens: 0..<4))
        #expect(second.queen === first.queen)
        #expect(second.queen.size() == .pages(4))
        #expect(await harness.site.previewRequests == [0])
        harness.registry.release(second)
        harness.registry.release(first)
    }

    @Test func publicRegistryUsesItsOwnStorageAndTheReplacementTransportOfNewQueens() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("spider-public-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = FakeGallerySite(gid: 4_242, pages: 3)
        let second = FakeGallerySite(gid: 4_242, pages: 3)
        let registry = SpiderQueenRegistry(directory: root, workers: 1, preload: 0) {
            first.transport(mode: $0, quality: nil)
        }
        let gallery = GalleryInfo(gid: 4_242, token: "0123456789", title: "Public registry", pages: 3)
        let lease = registry.obtain(gallery, mode: .read)
        let log = EventLog(lease.events)
        #expect(await log.waitForPages())
        lease.queen.request(0)
        #expect(await log.waitForPage(0))
        #expect(lease.queen.imageData(0) == fixturePNG)
        registry.release(lease)

        registry.setTransport { second.transport(mode: $0, quality: nil) }
        let next = registry.obtain(gallery, mode: .read)
        let nextLog = EventLog(next.events)
        #expect(await nextLog.waitForPages())
        next.queen.forceRequest(1)
        #expect(await nextLog.waitForPage(1))
        #expect(await second.imageRequests == [1])
        #expect(await first.imageRequests == [0])
        registry.release(next)
    }

    @Test func preloadLimitCapsTheWindowOfNewQueens() async throws {
        let harness = try SpiderHarness(pages: 12, workers: 1, preload: 5)
        defer { harness.cleanUp() }
        harness.seedTokens()
        harness.registry.setPreloadLimit(2)
        let (lease, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        lease.queen.request(0)
        #expect(await log.waitForFinish())
        #expect(await harness.site.imageRequests == [0, 1, 2])
        harness.registry.release(lease)
    }
}
