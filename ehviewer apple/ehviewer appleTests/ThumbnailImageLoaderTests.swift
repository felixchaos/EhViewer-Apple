import EhModels
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Testing
@testable import ehviewer_apple

/// Serialized: one test swaps `URLCache.shared`, which the others read.
@MainActor @Suite(.serialized)
struct ThumbnailImageLoaderTests {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgSDsDAAGcATPhsmC5AAAAAElFTkSuQmCC")!

    @Test func publicCoverFallsBackAndDecodesAfterBaseReturns404() async throws {
        let url = try #require(URL(string: "https://ehgt.org/w/\(UUID().uuidString).png"))
        var recorded = [URLRequest]()
        let loader = ThumbnailImageLoader { req in
            recorded.append(req)
            let isFallback = req.url?.host == "gt1.ehgt.org"
            return (isFallback ? png : Data(), try response(req, status: isFallback ? 200 : 404))
        }
        let image = await loader.load(url: url, site: .eHentai, fixCoverLink: false)
        defer { recorded.forEach { URLCache.shared.removeCachedResponse(for: $0) } }

        #expect(image?.image.size.width == 1)
        #expect(recorded.compactMap { $0.url?.host } == ["ehgt.org", "gt1.ehgt.org"])
        #expect(recorded.allSatisfy { $0.value(forHTTPHeaderField: "Referer") == "https://e-hentai.org/" })
        #expect(recorded.first.flatMap { URLCache.shared.cachedResponse(for: $0) } == nil)
    }

    @Test func existingNumberedCoverNeverRetriesAnotherHostWhenFixIsOff() async throws {
        let url = try #require(URL(string: "https://gt2.ehgt.org/w/\(UUID().uuidString).png"))
        var recorded = [URLRequest]()
        let loader = ThumbnailImageLoader { req in
            recorded.append(req)
            // Even a valid bitmap in a 404 should neither display nor cache.
            return (png, try response(req, status: 404))
        }
        let image = await loader.load(url: url, site: .eHentai, fixCoverLink: false)
        defer { recorded.forEach { URLCache.shared.removeCachedResponse(for: $0) } }

        #expect(image == nil)
        #expect(recorded.compactMap(\.url) == [url])
        #expect(recorded.first.flatMap { URLCache.shared.cachedResponse(for: $0) } == nil)
    }

    @Test func coverSearchUsesOnlyTheBytesOfTheAcceptedFallback() async throws {
        let url = try #require(URL(string: "https://ehgt.org/w/\(UUID().uuidString).png"))
        let preferred = ThumbnailImageLoader.request(for: url, site: .eHentai)
        let loader = ThumbnailImageLoader { req in
            let fallback = req.url?.host == "gt1.ehgt.org"
            return (fallback ? png : Data(), try response(req, status: fallback ? 200 : 404))
        }
        let loaded = await loader.load(url: url, site: .eHentai, fixCoverLink: false)
        let receipt = try #require(loaded?.receipt)
        #expect(receipt.request.url?.host == "gt1.ehgt.org")
        let changed = png + Data([0x00])
        defer {
            URLCache.shared.removeCachedResponse(for: preferred)
            URLCache.shared.removeCachedResponse(for: receipt.request)
        }

        URLCache.shared.storeCachedResponse(.init(response: try response(preferred, status: 200), data: changed), for: preferred)
        #expect(ThumbnailImageLoader.cachedCoverData(for: receipt) == png)

        URLCache.shared.storeCachedResponse(.init(response: try response(receipt.request, status: 200), data: changed),
                                           for: receipt.request)
        #expect(ThumbnailImageLoader.cachedCoverData(for: receipt) == nil)
        URLCache.shared.removeCachedResponse(for: receipt.request)
        // URLCache does not promise that a removed entry is gone: it can read an earlier store of
        // the same request back from its files. What must hold is that nothing but the accepted
        // bytes is ever returned, with the preferred URL's entry holding other bytes all along.
        let afterRemoval = ThumbnailImageLoader.cachedCoverData(for: receipt)
        #expect(afterRemoval == nil || afterRemoval == png)
    }

    @Test func equivalentConsumersShareARequestAndOneCanLeave() async throws {
        let url = try fixtureURL()
        let source = HeldSource()
        let loader = ThumbnailImageLoader(fetch: source.fetch)
        let a = Task { await loader.load(url: url, site: .eHentai, fixCoverLink: false) }
        let b = Task { await loader.load(url: url, site: .eHentai, fixCoverLink: false) }
        defer { a.cancel(); b.cancel(); source.finishAll() }

        try await requireState { source.entries.count == 1 && loader.activeConsumers == 2 }
        a.cancel()
        try await requireState { loader.activeConsumers == 1 }
        #expect(await a.value == nil)
        source.finish(0, bytes: png)
        let result = await b.value
        #expect(result?.receipt.request.url == url)
        #expect(source.entries.count == 1)
    }

    @Test func lastConsumerLetsAReplacementFinishBeforeOldTransportReturns() async throws {
        let url = try fixtureURL()
        let source = HeldSource()
        let loader = ThumbnailImageLoader(fetch: source.fetch)
        let abandoned = Task { await loader.load(url: url, site: .eHentai, fixCoverLink: false) }
        defer { abandoned.cancel(); source.finishAll() }
        try await requireState { source.entries.count == 1 }
        abandoned.cancel()
        try await requireState { loader.activeConsumers == 0 }
        #expect(await abandoned.value == nil)

        let replacement = Task { await loader.load(url: url, site: .eHentai, fixCoverLink: false) }
        defer { replacement.cancel() }
        try await requireState { source.entries.count == 2 && loader.activeConsumers == 1 }
        source.finish(1, bytes: png)
        let result = await replacement.value
        let receipt = try #require(result?.receipt)
        #expect(source.entries[0].continuation != nil)
        source.finish(0, bytes: png + Data([0]))
        try await requireState { source.returned.count == 2 }
        #expect(ThumbnailImageLoader.cachedCoverData(for: receipt) == png)
    }

    @Test func separateAccountGenerationsNeverJoinAFlight() async throws {
        let url = try fixtureURL()
        let source = HeldSource()
        let loader = ThumbnailImageLoader(fetch: source.fetch)
        let a = CloudFavoriteContext(generation: UUID(), siteID: EhSite.eHentai.rawValue)
        let b = CloudFavoriteContext(generation: UUID(), siteID: EhSite.eHentai.rawValue)
        let one = Task { await loader.load(url: url, site: .eHentai, fixCoverLink: false, context: a) }
        let two = Task { await loader.load(url: url, site: .eHentai, fixCoverLink: false, context: b) }
        defer { one.cancel(); two.cancel(); source.finishAll() }
        try await requireState { source.entries.count == 2 && loader.activeConsumers == 2 }
        source.finish(0, bytes: png)
        source.finish(1, bytes: png)
        #expect(await one.value != nil)
        #expect(await two.value != nil)
    }

    @Test func queuedThumbnailCancelsBeforeDecodingWithoutInterruptingAnotherImage() async throws {
        let admission = BitmapDecodeAdmission<LoadedThumbnail>(capacity: 1)
        let gate = DispatchSemaphore(value: 0)
        let (started, marker) = AsyncStream<Void>.makeStream()
        let holding = Task {
            await admission.decode {
                marker.yield(())
                _ = gate.wait(timeout: .now() + 5)
                return nil
            }
        }
        defer { gate.signal() }
        for await _ in started { break }
        let first = ThumbnailImageLoader.request(for: try fixtureURL(), site: .eHentai)
        let next = ThumbnailImageLoader.request(for: try fixtureURL(), site: .eHentai)
        let stale = Task { await ThumbnailDecoder.decode(png, for: first, admission: admission) }
        let fresh = Task { await ThumbnailDecoder.decode(png, for: next, admission: admission) }
        defer { stale.cancel(); fresh.cancel() }

        try await requireState { admission.inFlightCount == 1 && admission.pendingCount == 2 }
        holding.cancel()
        stale.cancel()
        #expect(await stale.value == nil)
        #expect(admission.inFlightCount == 1)
        #expect(admission.pendingCount == 1)
        gate.signal()
        _ = await holding.value
        let image = await fresh.value
        #expect(image?.image.size.width == 1)
        #expect(image?.receipt.request.url == next.url)
        #expect(admission.inFlightCount == 0)
    }

    /// The URL cache lives in a database and files on disk; a list builds a row for each cover
    /// it loads, so looking a cover up or storing it must not happen on the main thread.
    @Test func coverCacheIsReadAndWrittenOffTheMainThread() async throws {
        let url = try fixtureURL()
        let probe = MainThreadCacheProbe()
        probe.marker = url.lastPathComponent
        let shared = URLCache.shared
        URLCache.shared = probe
        defer { URLCache.shared = shared }
        let loader = ThumbnailImageLoader { req in (png, try response(req, status: 200)) }
        defer { probe.removeCachedResponse(for: ThumbnailImageLoader.request(for: url, site: .eHentai)) }

        #expect(await loader.load(url: url, site: .eHentai, fixCoverLink: false) != nil)
        #expect(probe.lookups > 0)
        #expect(probe.stores > 0)
        #expect(probe.onMainThread == 0)
    }

    /// Counts the cache calls for one cover, and those of them made on the main thread.
    nonisolated private final class MainThreadCacheProbe: URLCache, @unchecked Sendable {
        /// Inherits URLCache's initializers, which call each other: one of its own would have to
        /// override them all.
        var marker = ""
        private let lock = NSLock()
        private var counts = (lookups: 0, stores: 0, onMainThread: 0)
        var lookups: Int { lock.withLock { counts.lookups } }
        var stores: Int { lock.withLock { counts.stores } }
        var onMainThread: Int { lock.withLock { counts.onMainThread } }

        private func note(_ request: URLRequest, store: Bool) {
            guard request.url?.lastPathComponent == marker else { return }
            let main = Thread.isMainThread
            lock.withLock {
                if store { counts.stores += 1 } else { counts.lookups += 1 }
                if main { counts.onMainThread += 1 }
            }
        }

        override func cachedResponse(for request: URLRequest) -> CachedURLResponse? {
            note(request, store: false)
            return super.cachedResponse(for: request)
        }

        override func storeCachedResponse(_ cachedResponse: CachedURLResponse, for request: URLRequest) {
            note(request, store: true)
            super.storeCachedResponse(cachedResponse, for: request)
        }
    }

    private func fixtureURL() throws -> URL {
        try #require(URL(string: "https://thumbnail-test.invalid/\(UUID().uuidString).png"))
    }

    private func requireState(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition(), "Timed out waiting for thumbnail request ownership")
    }

    @MainActor private final class HeldSource {
        struct Entry {
            var continuation: CheckedContinuation<(Data, URLResponse), any Error>?
            let request: URLRequest
        }
        private(set) var entries: [Entry] = []
        private(set) var returned: Set<Int> = []

        func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
            let index = entries.count
            defer { returned.insert(index) }
            return try await withCheckedThrowingContinuation {
                entries.append(.init(continuation: $0, request: request))
            }
        }

        func finish(_ index: Int, bytes: Data) {
            guard let continuation = entries[index].continuation,
                  let url = entries[index].request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 200,
                                                 httpVersion: nil, headerFields: ["Content-Type": "image/png"]) else { return }
            entries[index].continuation = nil
            continuation.resume(returning: (bytes, response))
        }

        func finishAll() {
            for index in entries.indices {
                let entry = entries[index]
                entries[index].continuation = nil
                entry.continuation?.resume(throwing: CancellationError())
                URLCache.shared.removeCachedResponse(for: entry.request)
            }
        }
    }

    private func response(_ req: URLRequest, status: Int) throws -> HTTPURLResponse {
        let url = try #require(req.url)
        return try #require(HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "image/png"]))
    }
}
