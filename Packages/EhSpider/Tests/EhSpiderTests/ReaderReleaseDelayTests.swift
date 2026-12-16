import Foundation
import Testing
import EhModels
@testable import EhSpider

/// Android `EhGalleryProvider.stop`: the listener goes at once, the read reference 3 s later
/// (`ReleaseTask`); `SpiderQueenRegistry.releaseReader` with an injected delay.
@Suite(.timeLimit(.minutes(1))) struct ReaderReleaseDelayTests {
    @Test func pageInFlightAcrossReleaseAndReobtainLoadsOnce() async throws {
        let harness = try SpiderHarness(pages: 3, workers: 1, preload: 0, readReleaseDelay: .seconds(60))
        defer { harness.cleanUp() }
        harness.seedTokens()
        let gate = Gate()
        await harness.site.configure { $0.imageGates[0] = gate }
        let (reader, readerLog) = harness.obtain(.read)
        #expect(await readerLog.waitForPages())
        _ = reader.queen.request(0)
        #expect(await eventually { await harness.site.imageRequests == [0] })

        harness.registry.releaseReader(reader)
        // The listener is gone at once; the queen and its transfer stay.
        #expect(await eventually { readerLog.isEnded })
        #expect(harness.registry.queen(for: harness.gallery.gid) === reader.queen)
        #expect(reader.queen.isRunning)

        let (again, againLog) = harness.obtain(.read)
        #expect(again.queen === reader.queen)
        if case .failed = again.queen.request(0) { Issue.record("The page in flight was dropped") }
        await gate.open()
        #expect(await againLog.waitForPage(0))
        #expect(again.queen.imageData(0) == fixturePNG)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await harness.site.imageRequests == [0])

        // The delayed reference still holds the queen after the new reader's release.
        harness.registry.release(again)
        #expect(harness.registry.queen(for: harness.gallery.gid) === reader.queen)
        #expect(reader.queen.isRunning)
    }

    @Test func withoutReobtainTheQueenStopsAfterTheDelay() async throws {
        let harness = try SpiderHarness(pages: 2, workers: 1, preload: 0, readReleaseDelay: .milliseconds(200))
        defer { harness.cleanUp() }
        harness.seedTokens()
        let (reader, readerLog) = harness.obtain(.read)
        #expect(await readerLog.waitForPages())
        harness.registry.releaseReader(reader)
        #expect(harness.registry.queen(for: harness.gallery.gid) === reader.queen)
        #expect(await eventually { harness.registry.queen(for: harness.gallery.gid) == nil })
        #expect(reader.queen.size() == .failed)
        #expect(!reader.queen.isRunning)
        // Releasing again changes nothing.
        harness.registry.releaseReader(reader)
        harness.registry.release(reader)

        let (next, nextLog) = harness.obtain(.read)
        #expect(next.queen !== reader.queen)
        #expect(await nextLog.waitForPages())
        harness.registry.release(next)
    }

    @Test func downloadReleaseIsNotDelayed() async throws {
        let harness = try SpiderHarness(pages: 2, workers: 1, preload: 0, readReleaseDelay: .seconds(60))
        defer { harness.cleanUp() }
        harness.seedTokens()
        let (download, downloadLog) = harness.obtain(.download)
        #expect(await downloadLog.waitForFinish())
        harness.registry.release(download)
        #expect(harness.registry.queen(for: harness.gallery.gid) == nil)
        #expect(download.queen.size() == .failed)
    }

    @Test func downloadReleasedBesideADelayedReaderLeavesADeletedFolderDeleted() async throws {
        let harness = try SpiderHarness(pages: 2, workers: 1, preload: 0, readReleaseDelay: .seconds(60))
        defer { harness.cleanUp() }
        harness.seedTokens()
        let gate = Gate()
        await harness.site.configure { $0.imageGates[0] = gate }
        let (reader, readerLog) = harness.obtain(.read)
        #expect(await readerLog.waitForPages())
        harness.registry.releaseReader(reader)

        // A download of the same gallery joins the queen the closed reader still holds.
        let (download, _) = harness.obtain(.download)
        #expect(download.queen === reader.queen)
        #expect(await eventually { await harness.site.imageRequests.contains(0) })
        #expect(FileManager.default.fileExists(atPath: harness.downloadDirectory.path))

        // Deleted while page 0 is in flight, as DownloadManager does after releaseAndDrain.
        await harness.registry.releaseAndDrain(download)
        #expect(harness.registry.queen(for: harness.gallery.gid) === reader.queen)
        #expect(reader.queen.den.getMode() == .read)
        try FileManager.default.removeItem(at: harness.downloadDirectory)
        await gate.open()
        #expect(await eventually { reader.queen.request(0) == .finished })
        #expect(!FileManager.default.fileExists(atPath: harness.downloadDirectory.path))
        #expect(harness.readerCache.getData(forKey: "image_\(harness.gallery.gid)_0") == fixturePNG)
    }

    @Test func aFailedQueenThatOnlyClosedReadersHoldIsNotHandedOutAgain() async throws {
        let harness = try SpiderHarness(pages: 0, workers: 1, readReleaseDelay: .seconds(60))
        defer { harness.cleanUp() }
        let (reader, readerLog) = harness.obtain(.read)
        #expect(await readerLog.waitForFinish())
        #expect(!reader.queen.isRunning)
        harness.registry.releaseReader(reader)
        let (again, _) = harness.obtain(.read)
        #expect(again.queen !== reader.queen)
        #expect(harness.registry.queen(for: harness.gallery.gid) === again.queen)
        harness.registry.release(again)
    }
}
