import Foundation
import Testing
import EhModels
@testable import EhSpider

/// Android SpiderQueen's scheduling, pinned on the Swift queen with a scripted site.
@Suite(.timeLimit(.minutes(1))) struct SpiderQueenSchedulingTests {
    @Test(arguments: [1, 3, 10])
    func workerPoolCapsPagePipelines(workers: Int) async throws {
        let harness = try SpiderHarness(pages: 30, workers: workers, preload: 0)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.imageDelay = .milliseconds(15) }
        let (lease, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        for page in 0..<30 { lease.queen.request(page) }
        #expect(await log.waitForFinish())
        #expect(lease.queen.workerCount == workers)
        #expect(await harness.site.peakImages == workers)
        #expect(await harness.site.imageRequests.sorted() == Array(0..<30))
        harness.registry.release(lease)
    }

    @Test func workerCountIsClampedToAndroidRange() {
        #expect(SpiderConfiguration(workers: 0, preload: -1).workers == 1)
        #expect(SpiderConfiguration(workers: 12, preload: 200).workers == 10)
        #expect(SpiderConfiguration(workers: 12, preload: 200).preload == 100)
    }

    /// One worker makes the image order the scheduling order: force requests, then requests
    /// (FIFO), then the preload window of the latest request, then the download cursor.
    @Test func workersTakePagesInAndroidPriorityOrder() async throws {
        let harness = try SpiderHarness(pages: 20, workers: 1, preload: 2)
        defer { harness.cleanUp() }
        harness.seedTokens()
        let hold = Gate()
        await harness.site.configure { $0.imageGates[0] = hold }
        let (reader, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        reader.queen.request(0)
        #expect(await eventually { await harness.site.imageRequests == [0] })

        let (download, downloadLog) = harness.obtain(.download)
        #expect(download.queen === reader.queen)
        reader.queen.request(10)              // preload 11, 12
        reader.queen.request(14)              // preload replaced by 15, 16
        reader.queen.forceRequest(5)
        await hold.open()

        #expect(await downloadLog.waitForFinish())
        #expect(await harness.site.imageRequests == [0, 5, 10, 14, 15, 16, 1, 2, 3, 4, 6, 7, 8, 9, 11, 12, 13, 17, 18, 19])
        harness.registry.release(download)
        harness.registry.release(reader)
    }

    @Test func cancelRequestRemovesQueuedPageButNotTheOneInFlight() async throws {
        let harness = try SpiderHarness(pages: 6, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        harness.seedTokens()
        let hold = Gate()
        await harness.site.configure { $0.imageGates[0] = hold }
        let (lease, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        #expect(lease.queen.request(0) == .waiting)
        #expect(await eventually { await harness.site.imageRequests == [0] })
        #expect(lease.queen.request(0) == .loading(progress: nil))
        lease.queen.request(3)
        lease.queen.request(4)
        lease.queen.cancelRequest(3)
        lease.queen.cancelRequest(0)
        await hold.open()
        #expect(await log.waitForFinish())
        #expect(await harness.site.imageRequests == [0, 4])
        #expect(lease.queen.request(0) == .finished)
        #expect(lease.queen.imageData(0) == fixturePNG)
        harness.registry.release(lease)
    }

    @Test func requestReturnsAndroidPageStates() async throws {
        let harness = try SpiderHarness(pages: 2, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        harness.seedTokens()
        let half = Gate()
        await harness.site.configure {
            $0.chunkCount = 2
            $0.midTransferGates[0] = half
            $0.imageReplies[1] = Array(repeating: .status(404), count: 5)
        }
        let (lease, log) = harness.obtain(.read)
        #expect(lease.queen.size() == .waiting)
        #expect(await log.waitForPages())
        #expect(lease.queen.size() == .pages(2))
        #expect(lease.queen.request(0) == .waiting)
        #expect(await eventually {
            if case .loading(progress: let progress?) = lease.queen.request(0) { progress > 0.4 } else { false }
        })
        await half.open()
        #expect(await log.waitForPage(0))
        #expect(lease.queen.request(0) == .finished)

        lease.queen.request(1)
        #expect(await log.waitForPage(1))
        let failures = log.events.filter { if case .pageFailure(1, .badCode(404), _, _, _) = $0 { true } else { false } }
        #expect(failures.count == 1)
        harness.registry.release(lease)
    }

    @Test func plainRequestRetriesFailedPageAndForceRequestReloadsFinishedPage() async throws {
        let harness = try SpiderHarness(pages: 2, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.imageReplies[1] = Array(repeating: .status(404), count: 5) }
        let (lease, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        lease.queen.request(0)
        lease.queen.request(1)
        #expect(await log.waitForFinish())
        #expect(lease.queen.forceRequest(1) == .waiting) // Failed: reset and queued at once.
        #expect(await log.waitForFinish(count: 2))
        #expect(lease.queen.request(1) == .finished)
        #expect(lease.queen.forceRequest(0) == .waiting) // Finished: downloaded again.
        #expect(await log.waitForFinish(count: 3))
        #expect(await harness.site.imageRequests.filter { $0 == 0 }.count == 2)
        #expect(lease.queen.request(0) == .finished)
        harness.registry.release(lease)
    }
}

@Suite(.timeLimit(.minutes(1))) struct SpiderQueenTokenTests {
    @Test(arguments: [10, 20])
    func onePreviewFetchPerPreviewPageHoweverManyWorkersWait(width: Int) async throws {
        let harness = try SpiderHarness(pages: 45, previewWidth: width, workers: 10, preload: 0)
        defer { harness.cleanUp() }
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        let previews = await harness.site.previewRequests
        #expect(previews.sorted() == Array(0...((45 - 1) / width)))
        #expect(Set(previews).count == previews.count)
        #expect(await harness.site.imageRequests.sorted() == Array(0..<45))
        #expect(log.finishes.last == .finish(finished: 45, downloaded: 45, total: 45))
        #expect(lease.queen.currentSpiderInfo?.previewPerPage == width)
        await harness.registry.releaseAndDrain(lease)
        #expect(harness.registry.queen(for: harness.gallery.gid) == nil)

        // The token table was persisted: a second queen of the gallery, reading into a fresh
        // folder, loads a page without fetching any preview page.
        let empty = harness.root.appendingPathComponent("elsewhere", isDirectory: true)
        let (reader, readerLog) = harness.obtain(.read, directory: empty)
        #expect(reader.queen !== lease.queen)
        #expect(await readerLog.waitForPages())
        reader.queen.request(44)
        #expect(await readerLog.waitForPage(44))
        #expect(reader.queen.imageData(44) == fixturePNG)
        #expect(await harness.site.previewRequests.count == previews.count)
        harness.registry.release(reader)
    }

    @Test func persistedSpiderInfoIsWrittenToFolderAndCache() async throws {
        let harness = try SpiderHarness(pages: 3, workers: 2)
        defer { harness.cleanUp() }
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        let folder = try #require(SpiderInfoFile.read(from: harness.downloadDirectory))
        #expect(folder.gid == harness.gallery.gid && folder.pages == 3 && folder.pTokenMap.count == 3)
        let cached = try #require(harness.spiderInfoCache.read(gid: harness.gallery.gid))
        #expect(cached.pTokenMap == folder.pTokenMap)
        lease.queen.putStartPage(2)
        #expect(await eventually { harness.spiderInfoCache.read(gid: harness.gallery.gid)?.startPage == 2 })
        harness.registry.release(lease)
    }

    /// Android `getPTokenFromInternet` is tried twice: a stale preview width finds the wrong
    /// preview page first; the clamped second try learns the new width.
    @Test func stalePreviewWidthIsCorrectedByTheSecondTokenFetch() async throws {
        let harness = try SpiderHarness(pages: 42, previewWidth: 40, workers: 3)
        defer { harness.cleanUp() }
        let den = SpiderDen(galleryID: harness.gallery.gid, mode: .download, downloadDirectory: harness.downloadDirectory)
        den.setMode(.download)
        for page in 0..<40 { try #require(den.write(data: fixturePNG, index: page, extension: ".png")) }
        try SpiderInfoFile.write(SpiderInfo(gid: harness.gallery.gid, token: harness.gallery.token, pages: 42,
                                            previewPerPage: 20,
                                            pTokenMap: Dictionary(uniqueKeysWithValues: (0..<40).map {
                                                ($0, FakeGallerySite.token($0))
                                            })), to: harness.downloadDirectory)
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        #expect(await harness.site.previewRequests == [2, 1])
        #expect(await harness.site.imageRequests.sorted() == [40, 41])
        #expect(log.finishes.last == .finish(finished: 42, downloaded: 42, total: 42))
        #expect(lease.queen.currentSpiderInfo?.previewPerPage == 40)
        harness.registry.release(lease)
    }
}

@Suite(.timeLimit(.minutes(1))) struct SpiderQueenImageTests {
    @Test func firstPageReadsHTMLForTheShowKeyThenShowpage() async throws {
        let harness = try SpiderHarness(pages: 8, workers: 4)
        defer { harness.cleanUp() }
        harness.seedTokens()
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        #expect(await harness.site.htmlRequests.count == 1)
        let api = await harness.site.apiRequests
        #expect(api.count == 7)
        #expect(api.allSatisfy { $0.showKey == "k1" })
        // The showpage referer is the previous page (Android getGalleryPageApi).
        for call in api {
            #expect(call.referer == (call.page == 0 ? nil : EhURL.pageUrl(
                gid: harness.gallery.gid, index: call.page - 1,
                pToken: FakeGallerySite.token(call.page - 1), site: .eHentai)))
        }
        #expect(log.finishes.last == .finish(finished: 8, downloaded: 8, total: 8))
        harness.registry.release(lease)
    }

    @Test func rejectedShowKeyFallsBackToHTML() async throws {
        let harness = try SpiderHarness(pages: 5, workers: 1)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.rotateShowKeyAfterFirstHTML = true }
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        #expect(await harness.site.keyMismatches == 1)
        #expect(await harness.site.htmlRequests.count == 2)
        #expect(await harness.site.apiRequests.count == 4)
        #expect(log.finishes.last == .finish(finished: 5, downloaded: 5, total: 5))
        harness.registry.release(lease)
    }

    @Test func failedImageRetriesThroughHTMLWithSkipHathKey() async throws {
        let harness = try SpiderHarness(pages: 1, workers: 1)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.imageReplies[0] = [.status(404), .socketError] }
        let (lease, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        lease.queen.request(0)
        #expect(await log.waitForPage(0))
        let html = await harness.site.htmlRequests
        #expect(html.count == 3)
        #expect(!html[0].contains("nl="))
        #expect(html[1].hasSuffix("?nl=nl-1-1"))
        #expect(html[2].hasSuffix("?nl=nl-1-1&nl=nl-1-2"))
        #expect(await harness.site.imageRequests == [0, 0, 0])
        #expect(lease.queen.request(0) == .finished)
        harness.registry.release(lease)
    }

    @Test func retriesStopAfterFiveAttempts() async throws {
        let harness = try SpiderHarness(pages: 1, workers: 1)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.imageReplies[0] = Array(repeating: .status(500), count: 9) }
        let (lease, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        lease.queen.request(0)
        #expect(await log.waitForPage(0))
        #expect(await harness.site.htmlRequests.count == 5)
        #expect(await harness.site.imageRequests.count == 5)
        #expect(log.events.contains(.pageFailure(index: 0, error: .badCode(500), finished: 0, downloaded: 1, total: 1)))
        harness.registry.release(lease)
    }

    @Test func repeatedSkipHathKeyEndsTheRetries() async throws {
        let harness = try SpiderHarness(pages: 1, workers: 1)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure {
            $0.skipHathKeyStyle = .repeating
            $0.imageReplies[0] = Array(repeating: .status(500), count: 9)
        }
        let (lease, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        lease.queen.request(0)
        #expect(await log.waitForPage(0))
        #expect(await harness.site.htmlRequests.count == 2)
        #expect(await harness.site.imageRequests.count == 2)
        harness.registry.release(lease)
    }

    @Test func image509IsDetectedByItsURL() async throws {
        let harness = try SpiderHarness(pages: 1, workers: 1)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.htmlImageURL = { _ in "https://img.fixture.invalid/509.gif" } }
        let (lease, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        lease.queen.request(0)
        #expect(await log.waitForFinish())
        #expect(await harness.site.imageRequests.isEmpty)
        #expect(Array(log.events.dropFirst()) == [
            .get509(index: 0),
            .pageFailure(index: 0, error: .image509, finished: 0, downloaded: 1, total: 1),
            .finish(finished: 0, downloaded: 1, total: 1),
        ])
        #expect(lease.queen.request(0) == .waiting) // A plain request retries a failed page.
        harness.registry.release(lease)
    }

    @Test func listenerEventsFollowAndroidOrderOnSuccess() async throws {
        let harness = try SpiderHarness(pages: 1, workers: 1)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.chunkCount = 4 }
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        let events = log.events
        #expect(events.first == .getPages(1))
        #expect(Array(events.suffix(2)) == [
            .pageSuccess(index: 0, finished: 1, downloaded: 1, total: 1),
            .finish(finished: 1, downloaded: 1, total: 1),
        ])
        let progress = events.compactMap { event -> (Int64, Int64, Int)? in
            if case let .pageDownload(0, length, received, read) = event { (length, received, read) } else { nil }
        }
        // Throttled, but the first and the last chunk are reported and the bytes add up.
        #expect(progress.count >= 2)
        #expect(progress.last?.1 == Int64(fixturePNG.count))
        #expect(progress.reduce(0) { $0 + $1.2 } == fixturePNG.count)
        #expect(progress.allSatisfy { $0.0 == Int64(fixturePNG.count) })
        harness.registry.release(lease)
    }

    @Test func listenerEventsFollowAndroidOrderOnFailure() async throws {
        let harness = try SpiderHarness(pages: 1, workers: 1)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.imageReplies[0] = Array(repeating: .status(404), count: 5) }
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        #expect(log.events == [
            .getPages(1),
            .pageFailure(index: 0, error: .badCode(404), finished: 0, downloaded: 1, total: 1),
            .finish(finished: 0, downloaded: 1, total: 1),
        ])
        harness.registry.release(lease)
    }

    @Test func downloadFinishesWithFinishedAndDownloadedCounts() async throws {
        let harness = try SpiderHarness(pages: 6, workers: 3)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.imageReplies[3] = Array(repeating: .socketError, count: 5) }
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        #expect(log.finishes == [.finish(finished: 5, downloaded: 6, total: 6)])
        for page in [0, 1, 2, 4, 5] {
            let file = try #require(SpiderInfoFile.getLocalImageURL(in: harness.downloadDirectory, pageIndex: page))
            #expect(try Data(contentsOf: file) == fixturePNG)
        }
        #expect(SpiderInfoFile.getLocalImageURL(in: harness.downloadDirectory, pageIndex: 3) == nil)
        harness.registry.release(lease)
    }

    /// Android `callTimeout(downloadTimeout)`, in reading and downloading alike: a stalled
    /// transfer is abandoned and retried in place by the same worker; the others keep going.
    @Test(arguments: [SpiderQueen.Mode.read, .download])
    func stalledTransferIsRetriedInPlaceWhileOthersContinue(mode: SpiderQueen.Mode) async throws {
        let harness = try SpiderHarness(pages: 6, workers: 2)
        defer { harness.cleanUp() }
        harness.seedTokens()
        let site = harness.site
        await site.configure { $0.imageReplies[1] = [.stall(seconds: 5)] }
        let registry = SpiderQueenRegistry(environment: SpiderEnvironment(
            configuration: { SpiderConfiguration(workers: 2, preload: 0) },
            makeTransport: { mode, quality in
                var transport = site.transport(mode: mode, quality: quality)
                transport.imageTransferDeadline = SpiderQueen.imageTransferDeadline(downloadTimeout: 1)
                return transport
            },
            spiderInfoCache: harness.spiderInfoCache, readerCache: harness.readerCache))
        let lease = registry.obtain(harness.gallery, mode: mode, downloadDirectory: harness.downloadDirectory)
        let log = EventLog(lease.events)
        if mode == .read {
            #expect(await log.waitForPages())
            for page in 0..<6 { lease.queen.request(page) }
        }
        #expect(await log.wait { $0.filter { if case .pageSuccess = $0 { true } else { false } }.count == 6 })
        let requests = await site.imageRequests
        #expect(requests.filter { $0 == 1 }.count == 2)
        #expect(requests.sorted() == [0, 1, 1, 2, 3, 4, 5])
        registry.release(lease)
    }

    /// A transfer cancelled by the system (not by the queen's stop) is a socket error: the page
    /// is retried and finally fails, and its worker stays in the pool for the next pages.
    @Test func externallyCancelledTransferKeepsTheWorkerInThePool() async throws {
        let harness = try SpiderHarness(pages: 4, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.imageReplies[0] = Array(repeating: .cancelled, count: 5) }
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        #expect(log.finishes == [.finish(finished: 3, downloaded: 4, total: 4)])
        #expect(log.events.contains(.pageFailure(index: 0, error: .socket, finished: 0, downloaded: 1, total: 4)))
        #expect(await harness.site.imageRequests == [0, 0, 0, 0, 0, 1, 2, 3])
        // The single worker still serves a later request, and onFinish arrives again.
        #expect(lease.queen.forceRequest(0) == .waiting)
        #expect(await log.waitForFinish(count: 2))
        #expect(log.finishes.last == .finish(finished: 4, downloaded: 4, total: 4))
        #expect(lease.queen.workerCount == 1)
        harness.registry.release(lease)
    }

    @Test func plainTextBodyIsRejectedAndRetried() async throws {
        let harness = try SpiderHarness(pages: 1, workers: 1)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.imageReplies[0] = [.status(200)] }
        let (lease, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        lease.queen.request(0)
        #expect(await log.waitForPage(0))
        #expect(await harness.site.imageRequests == [0, 0])
        #expect(lease.queen.request(0) == .finished)
        harness.registry.release(lease)
    }

    /// A refresh (force request) that fails leaves the downloaded file where it was: no failed
    /// attempt writes anything, so there is nothing of its own to remove.
    @Test func failedRefreshKeepsTheDownloadedFile() async throws {
        let harness = try SpiderHarness(pages: 2, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.imageReplies[0] = [.ok] + Array(repeating: .socketError, count: 5) }
        let (download, downloadLog) = harness.obtain(.download)
        #expect(await downloadLog.waitForFinish())
        await harness.registry.releaseAndDrain(download)

        let (reader, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        #expect(reader.queen.forceRequest(0) == .waiting)
        #expect(await log.waitForPage(0))
        #expect(log.events.contains { if case .pageFailure(0, .socket, _, _, _) = $0 { true } else { false } })
        let names = try FileManager.default.contentsOfDirectory(atPath: harness.downloadDirectory.path)
        #expect(names.contains { $0.hasPrefix("00000001.") })
        // A plain request finds the file again and asks the network for nothing.
        reader.queen.request(0)
        #expect(await log.wait { $0.contains { if case .pageSuccess(0, _, _, _) = $0 { true } else { false } } })
        #expect(reader.queen.imageData(0) == fixturePNG)
        #expect(await harness.site.imageRequests.filter { $0 == 0 }.count == 6)
        harness.registry.release(reader)
    }
}

@Suite(.timeLimit(.minutes(1))) struct SpiderQueenRegistryTests {
    @Test func readerAndDownloadShareOneQueenAndModeFollowsReferences() async throws {
        let harness = try SpiderHarness(pages: 2, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        harness.seedTokens()
        let (reader, readerLog) = harness.obtain(.read)
        #expect(await readerLog.waitForPages())
        #expect(reader.queen.den.getMode() == .read)

        // Read mode stores into the reader cache, not the download folder.
        reader.queen.request(0)
        #expect(await readerLog.waitForPage(0))
        #expect(harness.readerCache.getData(forKey: "image_\(harness.gallery.gid)_0") == fixturePNG)
        #expect(SpiderInfoFile.getLocalImageURL(in: harness.downloadDirectory, pageIndex: 0) == nil)

        let (download, downloadLog) = harness.obtain(.download)
        #expect(download.queen === reader.queen)
        #expect(harness.registry.queen(for: harness.gallery.gid) === reader.queen)
        #expect(reader.queen.den.getMode() == .download)
        #expect(await downloadLog.waitForFinish())
        #expect(await readerLog.waitForFinish(count: 2))
        // Download mode copies the cached page and writes the new one into the folder.
        #expect(downloadLog.finishes == [.finish(finished: 2, downloaded: 2, total: 2)])
        #expect(await harness.site.imageRequests == [0, 1])
        for page in 0..<2 {
            #expect(SpiderInfoFile.getLocalImageURL(in: harness.downloadDirectory, pageIndex: page) != nil)
        }
        // Both listeners hear the same events.
        #expect(readerLog.events.suffix(downloadLog.events.count) == downloadLog.events[...])

        harness.registry.release(download)
        #expect(reader.queen.den.getMode() == .read)
        #expect(harness.registry.queen(for: harness.gallery.gid) === reader.queen)
        #expect(reader.queen.size() == .pages(2))
        harness.registry.release(reader)
        #expect(harness.registry.queen(for: harness.gallery.gid) == nil)
        #expect(reader.queen.size() == .failed)
        // Releasing twice changes nothing.
        harness.registry.release(reader)
    }

    @Test func downloadStartsFromLocalSpiderInfoWithoutTheGalleryPage() async throws {
        let harness = try SpiderHarness(pages: 3, workers: 2)
        defer { harness.cleanUp() }
        harness.seedTokens()
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        #expect(await harness.site.previewRequests.isEmpty)
        harness.registry.release(lease)
    }

    @Test func failedStartUpFinishesEveryListener() async throws {
        let harness = try SpiderHarness(pages: 0, workers: 1)
        defer { harness.cleanUp() }
        let (reader, readerLog) = harness.obtain(.read)
        #expect(await readerLog.waitForFinish())
        #expect(readerLog.events == [.finish(finished: 0, downloaded: 0, total: -1)])
        #expect(reader.queen.size() == .failed)
        let (download, downloadLog) = harness.obtain(.download)
        #expect(await downloadLog.waitForFinish())
        #expect(downloadLog.events == [.finish(finished: 0, downloaded: 0, total: -1)])
        harness.registry.release(download)
        harness.registry.release(reader)
    }
}

@Suite(.timeLimit(.minutes(1))) struct SpiderQueenDiagnosticsTests {
    private final class Lines: @unchecked Sendable {
        let lock = NSLock()
        var lines: [String] = []
        func append(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }

    @Test(arguments: [false, true])
    func logsStartUpOriginAndOneLinePerNetworkPage(seeded: Bool) async throws {
        let harness = try SpiderHarness(pages: 3, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        if seeded { harness.seedTokens() }
        let lines = Lines()
        harness.registry.setLogHandler { lines.append($0) }
        let (lease, log) = harness.obtain(.download)
        #expect(await log.waitForFinish())
        // A second pass finds every page on disk: no more page lines.
        harness.registry.release(lease)
        let all = lines.all
        let gid = harness.gallery.gid
        #expect(all.first?.hasPrefix("[Spider \(gid)] start: SpiderInfo from \(seeded ? "cache" : "network"), 3 pages, ") == true)
        let pages = all.filter { $0.contains("] page ") }
        #expect(pages.count == 3)
        #expect(pages[0].hasPrefix("[Spider \(gid)] page 1 from download: queued -, token "))
        #expect(pages[0].contains("url html"))
        #expect(pages[1].contains("url api"))
        #expect(pages.allSatisfy { $0.hasSuffix("\(fixturePNG.count) bytes, 1 attempts, finished") })
    }

    @Test func logLineNamesTheQueueAndTheFailure() async throws {
        let harness = try SpiderHarness(pages: 2, workers: 1, preload: 0)
        defer { harness.cleanUp() }
        harness.seedTokens()
        await harness.site.configure { $0.imageReplies[1] = Array(repeating: .status(404), count: 5) }
        let lines = Lines()
        harness.registry.setLogHandler { lines.append($0) }
        let (lease, log) = harness.obtain(.read)
        #expect(await log.waitForPages())
        lease.queen.forceRequest(0)
        lease.queen.request(1)
        #expect(await log.waitForPage(1))
        #expect(await eventually { lines.all.filter { $0.contains("] page ") }.count == 2 })
        let pages = lines.all.filter { $0.contains("] page ") }
        #expect(pages[0].contains("page 1 from force: queued "))
        #expect(pages[1].contains("page 2 from request: queued "))
        #expect(pages[1].hasSuffix("5 attempts, failed: Bad code: 404"))
        harness.registry.release(lease)
    }
}
