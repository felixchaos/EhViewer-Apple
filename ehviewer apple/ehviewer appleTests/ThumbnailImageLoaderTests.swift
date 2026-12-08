import EhModels
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Testing
@testable import ehviewer_apple

@MainActor
struct ThumbnailImageLoaderTests {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgSDsDAAGcATPhsmC5AAAAAElFTkSuQmCC")!

    @Test func publicCoverFallsBackAndDecodesAfterBaseReturns404() async throws {
        let url = try #require(URL(string: "https://ehgt.org/w/\(UUID().uuidString).png"))
        var recorded = [URLRequest]()
        let image = await ThumbnailImageLoader.load(url: url, site: .eHentai, fixCoverLink: false) { req in
            recorded.append(req)
            let isFallback = req.url?.host == "gt1.ehgt.org"
            return (isFallback ? png : Data(), try response(req, status: isFallback ? 200 : 404))
        }
        defer { recorded.forEach { URLCache.shared.removeCachedResponse(for: $0) } }

        #expect(image?.image.size.width == 1)
        #expect(recorded.compactMap { $0.url?.host } == ["ehgt.org", "gt1.ehgt.org"])
        #expect(recorded.allSatisfy { $0.value(forHTTPHeaderField: "Referer") == "https://e-hentai.org/" })
        #expect(recorded.first.flatMap { URLCache.shared.cachedResponse(for: $0) } == nil)
    }

    @Test func existingNumberedCoverNeverRetriesAnotherHostWhenFixIsOff() async throws {
        let url = try #require(URL(string: "https://gt2.ehgt.org/w/\(UUID().uuidString).png"))
        var recorded = [URLRequest]()
        let image = await ThumbnailImageLoader.load(url: url, site: .eHentai, fixCoverLink: false) { req in
            recorded.append(req)
            // Even a valid bitmap in a 404 should neither display nor cache.
            return (png, try response(req, status: 404))
        }
        defer { recorded.forEach { URLCache.shared.removeCachedResponse(for: $0) } }

        #expect(image == nil)
        #expect(recorded.compactMap(\.url) == [url])
        #expect(recorded.first.flatMap { URLCache.shared.cachedResponse(for: $0) } == nil)
    }

    @Test func coverSearchUsesOnlyTheBytesOfTheAcceptedFallback() async throws {
        let url = try #require(URL(string: "https://ehgt.org/w/\(UUID().uuidString).png"))
        let preferred = ThumbnailImageLoader.request(for: url, site: .eHentai)
        let loaded = await ThumbnailImageLoader.load(url: url, site: .eHentai, fixCoverLink: false) { req in
            let fallback = req.url?.host == "gt1.ehgt.org"
            return (fallback ? png : Data(), try response(req, status: fallback ? 200 : 404))
        }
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
        #expect(ThumbnailImageLoader.cachedCoverData(for: receipt) == nil)
    }

    private func response(_ req: URLRequest, status: Int) throws -> HTTPURLResponse {
        let url = try #require(req.url)
        return try #require(HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "image/png"]))
    }
}
