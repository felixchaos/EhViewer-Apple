import Foundation
import Testing
import EhModels
@testable import EhSpider

actor OriginalPageTransport {
    private(set) var requestedPaths: [String] = []
    let originalBody: Data
    let declaredLength: Int?
    static let original = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAE0lEQVR4nGMQWOAAQQwfGhQgCABDlAeB3NIycgAAAABJRU5ErkJggg==")!
    static let resampled = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aewoAAAAASUVORK5CYII=")!

    init(_ originalBody: Data, declaredLength: Int? = nil) {
        self.originalBody = originalBody
        self.declaredLength = declaredLength
    }

    func receive(_ request: URLRequest) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        requestedPaths.append(url.path)
        let body: Data
        var headers: [String: String]
        switch url.path {
        case "/s/abcd/29-1":
            body = Data(#"<img id="img" src="https://fixture.invalid/resampled.png"><a href="https://fixture.invalid/original.png">Download original</a>"#.utf8)
            headers = ["Content-Type": "text/html"]
        case "/original.png":
            #expect(url.host == "fixture.invalid")
            body = originalBody
            headers = ["Content-Type": "image/png"]
            if let declaredLength { headers["Content-Length"] = String(declaredLength) }
        case "/resampled.png":
            #expect(url.host == "fixture.invalid")
            body = Self.resampled
            headers = ["Content-Type": "image/png"]
        default:
            throw URLError(.badURL)
        }
        return (body, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                  headerFields: headers)))
    }
}

@Suite struct OriginalPageIntegrityTests {
    private func run(originalBody: Data, declaredLength: Int? = nil, existing: Data? = nil)
      async throws -> (paths: [String], finished: Bool, stored: Data?) {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("original-page-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let pages = scratch.appendingPathComponent("pages", isDirectory: true)
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        let cacheDir = scratch.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: false)
        let cache = SimpleDiskCache(directory: cacheDir, maxSize: 1_048_576)
        try #require(cache.set(OriginalPageTransport.resampled, forKey: "image_29_0"))
        let local = pages.appendingPathComponent("00000001.png")
        if let existing { try existing.write(to: local) }
        let gallery = GalleryInfo(gid: 29, token: "neutral", title: "Original fixture", pages: 1)
        let transport = OriginalPageTransport(originalBody, declaredLength: declaredLength)
        let info = SpiderInfoCache(directory: scratch.appendingPathComponent("spider_info"))
        info.write(SpiderInfo(gid: 29, token: "neutral", pages: 1, pTokenMap: [0: "abcd"]))
        let registry = SpiderQueenRegistry(environment: SpiderEnvironment(
            configuration: { SpiderConfiguration(workers: 1, preload: 0) },
            makeTransport: { _, _ in SpiderTransport(imageRequestTimeout: 2) { try await transport.receive($0) } },
            spiderInfoCache: info, readerCache: cache))
        let lease = registry.obtain(gallery, mode: .download, downloadDirectory: pages, downloadQuality: .original)
        let log = EventLog(lease.events)
        #expect(await log.waitForFinish())
        registry.release(lease)
        let finished = log.finishes.last == .finish(finished: 1, downloaded: 1, total: 1)
        return (await transport.requestedPaths, finished, try? Data(contentsOf: local))
    }

    @Test(arguments: [
        "/9j/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAAA6ADAAQAAAABAAAAAgAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgAAgADAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMAAgICAgICAwICAwUDAwMFBgUFBQUGCAYGBgYGCAoICAgICAgKCgoKCgoKCgwMDAwMDA4ODg4ODw8PDw8PDw8PD//bAEMBAgICBAQEBwQEBxALCQsQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEP/dAAQAAf/aAAwDAQACEQMRAD8A9G/sDQv+gbbf9+U/wo/sDQv+gbbf9+U/wrWor+SwP//Z",
        "R0lGODdhAwACAJEAAAAAAPCAIBCgQP///yH5BAQAAAAALAAAAAADAAIAAAIDlIMFADs=",
        "UklGRiIAAABXRUJQVlA4TBYAAAAvAkAAAA9wUPBDgB8IfP4DD3MQ0f8Q"
    ])
    func supportedEncodingsAcceptCompleteBytesAndRejectTruncation(encoded: String) throws {
        let data = try #require(Data(base64Encoded: encoded))
        let url = try #require(URL(string: "https://fixture.invalid/image"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil))
        #expect(DownloadedImageIntegrity.accepts(data, response: response))
        #expect(!DownloadedImageIntegrity.accepts(Data(data.dropLast(7)), response: response))
    }

    @Test func replacementWithDifferentExtensionTakesPrecedenceWithoutRemovingOldFile() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("page-alternate-\(UUID())")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        let broken = scratch.appendingPathComponent("00000001.jpg")
        let good = scratch.appendingPathComponent("00000001.png")
        try Data([0xFF, 0xD8, 0xFF, 0xAA]).write(to: broken)
        try OriginalPageTransport.original.write(to: good)
        #expect(SpiderInfoFile.getLocalImageURL(in: scratch, pageIndex: 0) == good)
        #expect(FileManager.default.fileExists(atPath: broken.path))
    }

    @Test func explicitOriginalBypassesResampledReaderCache() async throws {
        let result = try await run(originalBody: OriginalPageTransport.original)
        #expect(result.paths.contains("/original.png"))
        #expect(!result.paths.contains("/resampled.png"))
        #expect(result.finished)
        #expect(result.stored == OriginalPageTransport.original)
    }

    @Test func invalidHTTP200BodyDoesNotCompleteOrWriteFinalPage() async throws {
        let invalid = Data(repeating: 0x2A, count: 2048)
        let result = try await run(originalBody: invalid)
        #expect(result.paths.contains("/original.png"))
        #expect(!result.finished)
        #expect(result.stored == nil)
    }

    @Test func partialHTTP200BodyDoesNotCompleteOrWriteFinalPage() async throws {
        let bytes = OriginalPageTransport.original
        let result = try await run(originalBody: Data(bytes.dropLast(17)), declaredLength: bytes.count)
        #expect(result.paths.contains("/original.png"))
        #expect(!result.finished)
        #expect(result.stored == nil)
    }

    @Test func resumeReplacesNonEmptyTruncatedPage() async throws {
        let bytes = OriginalPageTransport.original
        let result = try await run(originalBody: bytes, existing: Data(bytes.dropLast(17)))
        #expect(result.paths.contains("/original.png"))
        #expect(result.finished)
        #expect(result.stored == bytes)
    }
}
