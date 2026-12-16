import Foundation
import Testing
import EhModels
import EhSettings
@testable import EhSpider

struct DownloadQualityTests {
    @Test func independentSessionCookiesRetainAuthenticationAndNeverMutateSource() throws {
        let source = try #require(URLSessionConfiguration.ephemeral.httpCookieStorage)
        let web = try #require(URL(string: EhURL.host(for: .eHentai)))
        let api = try #require(URL(string: EhURL.apiUrl(for: .eHentai)))
        let foreign = try #require(URL(string: "https://fixture.invalid/"))
        for (name, value) in [("uconfig", "xr_980-xl_1-2-3-oi_y"), ("ipb_member_id", "synthetic")] {
            let cookie = try #require(HTTPCookie(properties: [
                .name: name, .value: value, .domain: ".e-hentai.org", .path: "/", .secure: "TRUE",
            ]))
            source.setCookie(cookie)
        }
        let unrelated = try #require(HTTPCookie(properties: [
            .name: "not-for-downloads", .value: "synthetic", .domain: ".fixture.invalid", .path: "/",
        ]))
        source.setCookie(unrelated)
        #expect(source.cookies(for: foreign)?.count == 1)
        let first = SpiderQueen.sessionConfiguration(inactivity: 15, proxy: .init(), downloadQuality: .x780,
                                                     sourceCookies: source)
        let second = SpiderQueen.sessionConfiguration(inactivity: 15, proxy: .init(), downloadQuality: .original,
                                                      sourceCookies: source)
        let firstCookies = try #require(first.httpCookieStorage)
        let secondCookies = try #require(second.httpCookieStorage)
        #expect(firstCookies !== secondCookies && firstCookies !== source && secondCookies !== source)
        #expect(firstCookies.cookies(for: api)?.first { $0.name == "uconfig" }?.value == "xl_1-2-3-xr_780-oi_n")
        #expect(firstCookies.cookies(for: web)?.first { $0.name == "ipb_member_id" }?.value == "synthetic")
        #expect(secondCookies.cookies(for: web)?.first { $0.name == "uconfig" }?.value == "xl_1-2-3-xr_a-oi_n")
        #expect(source.cookies(for: web)?.first { $0.name == "uconfig" }?.value == "xr_980-xl_1-2-3-oi_y")
        #expect(firstCookies.cookies(for: foreign)?.isEmpty ?? true)
    }

    @Test func selectedSizeReachesHTMLAndShowPageMetadataBeforeImageDownload() async throws {
        let gid: Int64 = 23918702
        let pages = 8 // More pages than workers, ensuring later showpage requests.
        let gallery = GalleryInfo(gid: gid, token: "neutral", title: "Download quality", pages: pages)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let source = try #require(URLSessionConfiguration.ephemeral.httpCookieStorage)
        let configuration = SpiderQueen.sessionConfiguration(inactivity: 15, proxy: .init(),
                                                               downloadQuality: .x1600, sourceCookies: source)
        let cookies = try #require(configuration.httpCookieStorage)
        let fixture = ResizedMetadataFixture(cookies: cookies)
        let registry = qualityRegistry(scratch: scratch) { mode, quality in
            // Only the download session carries the selected size; the reader's is never used.
            guard mode == .download else {
                return SpiderTransport(imageRequestTimeout: 10) { _ in
                    Issue.record("A download request used the reader's session")
                    throw URLError(.cancelled)
                }
            }
            #expect(quality == .x1600)
            return SpiderTransport(imageRequestTimeout: 10) { try await fixture.receive($0) }
        }
        registry.info.write(SpiderInfo(gid: gid, token: gallery.token, pages: pages,
                                       pTokenMap: Dictionary(uniqueKeysWithValues: (0..<pages).map { ($0, "abcd") })))
        let directory = scratch.appendingPathComponent("download")
        let lease = registry.registry.obtain(gallery, mode: .download, downloadDirectory: directory, downloadQuality: .x1600)
        let log = EventLog(lease.events)
        #expect(await log.waitForFinish())
        #expect(await fixture.htmlPages == 1)
        #expect(await fixture.apiPages == pages - 1)
        for page in 0..<pages {
            let path = try #require(SpiderInfoFile.getLocalImageURL(in: directory, pageIndex: page))
            #expect(try Data(contentsOf: path) == OriginalPageTransport.resampled)
        }
        registry.registry.release(lease)
    }

    @Test(arguments: [
        QualityCase(quality: .original, hasOriginal: true, expectedFile: "original.png"),
        QualityCase(quality: .original, hasOriginal: false, expectedFile: "scaled.png"),
        QualityCase(quality: .x780, hasOriginal: true, expectedFile: "scaled.png"),
    ])
    func downloadSelectsCorrectImageAndDoesNotCopyUnratedReaderCache(test: QualityCase) async throws {
        let gid = Int64.random(in: 91_000_000...99_000_000)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let gallery = GalleryInfo(gid: gid, token: "neutral", title: "Download quality", pages: 1)
        let fixture = QualityTransport(hasOriginal: test.hasOriginal)
        let registry = qualityRegistry(scratch: scratch) { _, _ in
            SpiderTransport(imageRequestTimeout: 10) { try await fixture.receive($0) }
        }
        registry.info.write(SpiderInfo(gid: gid, token: gallery.token, pages: 1, pTokenMap: [0: "abcd"]))
        #expect(registry.readerCache.set(Data([0xFF, 0xD8, 0xFF, 0xD9]), forKey: "image_\(gid)_0"))
        let directory = scratch.appendingPathComponent("download")
        let lease = registry.registry.obtain(gallery, mode: .download, downloadDirectory: directory,
                                             downloadQuality: test.quality)
        let log = EventLog(lease.events)
        #expect(await log.waitForFinish())
        #expect(await fixture.imageRequests == [test.expectedFile])
        let path = try #require(SpiderInfoFile.getLocalImageURL(in: directory, pageIndex: 0))
        #expect(try Data(contentsOf: path) == (test.expectedFile == "original.png" ? OriginalPageTransport.original : OriginalPageTransport.resampled))
        registry.registry.release(lease)
    }

    private func qualityRegistry(
        scratch: URL, transport: @escaping @Sendable (SpiderQueen.Mode, DownloadQuality?) -> SpiderTransport
    ) -> (registry: SpiderQueenRegistry, info: SpiderInfoCache, readerCache: SimpleDiskCache) {
        let cachePath = scratch.appendingPathComponent("reader-cache")
        try? FileManager.default.createDirectory(at: cachePath, withIntermediateDirectories: true)
        let readerCache = SimpleDiskCache(directory: cachePath, maxSize: 1_048_576)
        let info = SpiderInfoCache(directory: scratch.appendingPathComponent("spider_info"))
        let registry = SpiderQueenRegistry(environment: SpiderEnvironment(
            configuration: { SpiderConfiguration(workers: 5, preload: 0) },
            makeTransport: transport, spiderInfoCache: info, readerCache: readerCache))
        return (registry, info, readerCache)
    }
}

struct QualityCase: Sendable {
    let quality: DownloadQuality
    let hasOriginal: Bool
    let expectedFile: String
}

private actor QualityTransport {
    let hasOriginal: Bool
    private(set) var imageRequests: [String] = []
    init(hasOriginal: Bool) { self.hasOriginal = hasOriginal }

    func receive(_ request: URLRequest) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let type: String
        let data: Data
        if url.path.hasPrefix("/s/") {
            type = "text/html"
            data = Data(("""
                <img id="img" src="https://fixture.invalid/scaled.png">
                """ + (hasOriginal ? "<a href=\"https://fixture.invalid/original.png\">Download original</a>" : "")).utf8)
        } else {
            #expect(url.host == "fixture.invalid")
            type = "image/png"
            imageRequests.append(url.lastPathComponent)
            data = url.lastPathComponent == "original.png" ? OriginalPageTransport.original : OriginalPageTransport.resampled
        }
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                     headerFields: ["Content-Type": type]))
        return (data, response)
    }
}

private actor ResizedMetadataFixture {
    let cookies: HTTPCookieStorage
    private(set) var htmlPages = 0
    private(set) var apiPages = 0

    init(cookies: HTTPCookieStorage) { self.cookies = cookies }

    func receive(_ request: URLRequest) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let data: Data
        let type: String
        if url.path.hasPrefix("/s/") || url.path == "/api.php" {
            let config = try #require(cookies.cookies(for: url)?.first { $0.name == "uconfig" }?.value)
            let resolution = try #require(config.split(separator: "-").first { $0.hasPrefix("xr_") }?.dropFirst(3))
            let page: Int
            if request.httpMethod == "POST" {
                apiPages += 1
                let body = try #require(request.httpBody)
                let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
                #expect(json["method"] as? String == "showpage")
                #expect(json["showkey"] as? String == "fixture")
                page = try #require(json["page"] as? Int)
                let html = "<img id=\"img\" src=\"https://fixture.invalid/\(resolution)-\(page).png\">"
                data = try JSONSerialization.data(withJSONObject: ["i3": html, "s": "fixture"])
                type = "application/json"
            } else {
                htmlPages += 1
                page = try #require(url.lastPathComponent.split(separator: "-").last.flatMap { Int($0) })
                let html = "<img id=\"img\" src=\"https://fixture.invalid/\(resolution)-\(page).png\"><script>var showkey = \"fixture\";</script>"
                data = Data(html.utf8)
                type = "text/html"
            }
        } else {
            #expect(url.host == "fixture.invalid")
            #expect(cookies.cookies(for: url)?.isEmpty ?? true)
            data = OriginalPageTransport.resampled
            type = "image/png"
        }
        return (data, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                   headerFields: ["Content-Type": type])))
    }
}
