import Foundation
import Testing
import EhModels
import EhSettings
@testable import EhSpider

/// A neutral, one-pixel PNG.
let fixturePNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aewoAAAAASUVORK5CYII=")!

/// A one-shot latch a fake request can wait on.
actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

/// A scripted e-hentai gallery: detail pages with preview links, `/s/` pages, `api.php`
/// `showpage` and an image host. It records every request so tests can count them.
actor FakeGallerySite {
    enum ImageReply: Sendable {
        case ok
        case status(Int)
        case socketError
        /// A transfer cancelled by someone other than the queen (the system).
        case cancelled
        case stall(seconds: Double)
    }

    let gid: Int64
    let pages: Int
    let previewWidth: Int
    private(set) var showKey = "k1"
    var rotateShowKeyAfterFirstHTML = false
    var skipHathKeyStyle: SkipHathKeyStyle = .distinct
    var htmlImageURL: (@Sendable (Int) -> String)?
    var hasOriginal = false
    var imageDelay: Duration = .zero
    var chunkCount = 1
    var imageReplies: [Int: [ImageReply]] = [:]
    var imageGates: [Int: Gate] = [:]
    /// Called after the first chunk of an image, before the rest arrives.
    var midTransferGates: [Int: Gate] = [:]

    enum SkipHathKeyStyle: Sendable { case distinct, repeating, none }

    private(set) var previewRequests: [Int] = []
    private(set) var htmlRequests: [String] = []
    private(set) var apiRequests: [(page: Int, showKey: String, referer: String?)] = []
    private(set) var keyMismatches = 0
    private(set) var imageRequests: [Int] = []
    private(set) var imagePaths: [String] = []
    private(set) var peakImages = 0
    private var activeImages = 0
    private var imageAttempts: [Int: Int] = [:]
    private var htmlCount = 0

    init(gid: Int64, pages: Int, previewWidth: Int = 20) {
        self.gid = gid
        self.pages = pages
        self.previewWidth = previewWidth
    }

    func configure(_ change: @Sendable (isolated FakeGallerySite) -> Void) { change(self) }

    static func token(_ index: Int) -> String { String(format: "%010x", 0xabc00 + index) }

    nonisolated func transport(mode: SpiderQueen.Mode, quality: DownloadQuality?) -> SpiderTransport {
        SpiderTransport(readTimeout: 10,
                        receive: { try await self.serve($0) },
                        receiveImage: { try await self.serveImage($0, progress: $1) })
    }

    private func response(_ url: URL, status: Int = 200, type: String, length: Int? = nil) -> HTTPURLResponse {
        var headers = ["Content-Type": type]
        if let length { headers["Content-Length"] = String(length) }
        return HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    func serve(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        if url.path.hasPrefix("/g/") {
            let page = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "p" }?.value.flatMap(Int.init) ?? 0
            previewRequests.append(page)
            try await Task.sleep(for: .milliseconds(20))
            return (Data(detailPage(page).utf8), response(url, type: "text/html"))
        }
        if url.path.hasPrefix("/s/") {
            htmlRequests.append(url.absoluteString)
            htmlCount += 1
            let number = try #require(Int(url.path.split(separator: "-").last ?? ""))
            let key = showKey
            if rotateShowKeyAfterFirstHTML && htmlCount == 1 { showKey = "k2" }
            let nl: String
            switch skipHathKeyStyle {
            case .distinct: nl = "<a href=\"#\" id=\"loadfail\" onclick=\"return nl('nl-\(number)-\(htmlCount)')\">Reload</a>"
            case .repeating: nl = "<a href=\"#\" id=\"loadfail\" onclick=\"return nl('same')\">Reload</a>"
            case .none: nl = ""
            }
            let image = htmlImageURL?(number - 1) ?? imageURL(number - 1)
            let original = hasOriginal ? "<a href=\"https://img.fixture.invalid/original-\(number - 1).png\">Download original</a>" : ""
            let html = "<img alt=\"\" id=\"img\" src=\"\(image)\" style=\"\">\(nl)\(original)<script>var showkey=\"\(key)\";</script>"
            return (Data(html.utf8), response(url, type: "text/html"))
        }
        if url.path == "/api.php" {
            let body = try #require(request.httpBody)
            let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            let page = try #require(json["page"] as? Int) - 1
            let key = try #require(json["showkey"] as? String)
            apiRequests.append((page, key, request.value(forHTTPHeaderField: "Referer")))
            let reply: [String: Any]
            if key != showKey {
                keyMismatches += 1
                reply = ["error": "Key mismatch"]
            } else {
                reply = [
                    "i3": "<a href=\"#\"><img id=\"img\" src=\"\(imageURL(page))\" style=\"\" /></a>",
                    "i6": "<a href=\"#\" id=\"loadfail\" onclick=\"return nl('api-\(page)')\">Reload</a>",
                    "s": showKey,
                ]
            }
            return (try JSONSerialization.data(withJSONObject: reply), response(url, type: "application/json"))
        }
        throw URLError(.unsupportedURL)
    }

    private func imageURL(_ index: Int) -> String { "https://img.fixture.invalid/\(index).png" }

    private func detailPage(_ page: Int) -> String {
        let previewPages = (pages + previewWidth - 1) / previewWidth
        var html = "<table><tr><td class=\"gdt1\">Length:</td><td class=\"gdt2\">\(pages) pages</td></tr></table>"
        html += "<table class=\"ptt\"><tr><td onclick=\"x\"><a href=\"https://e-hentai.org/g/\(gid)/x/\">\(previewPages)</a></td>"
        html += "<td onclick=\"x\"><a href=\"https://e-hentai.org/g/\(gid)/x/?p=1\">&gt;</a></td></tr></table>"
        let start = page * previewWidth
        for index in start..<max(start, min(start + previewWidth, pages)) {
            html += "<a href=\"https://e-hentai.org/s/\(Self.token(index))/\(gid)-\(index + 1)\"><div title=\"Page \(index + 1):\"></div></a>"
        }
        return html
    }

    func serveImage(_ request: URLRequest, progress: @escaping SpiderTransport.Progress) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        #expect(url.host == "img.fixture.invalid")
        imagePaths.append(url.path)
        let name = url.deletingPathExtension().lastPathComponent
        let index = Int(name.split(separator: "-").last ?? "") ?? -1
        imageRequests.append(index)
        let attempt = imageAttempts[index, default: 0]
        imageAttempts[index] = attempt + 1
        activeImages += 1
        peakImages = max(peakImages, activeImages)
        defer { activeImages -= 1 }

        if let gate = imageGates[index] { await gate.wait() }
        if imageDelay > .zero { try await Task.sleep(for: imageDelay) }
        let replies = imageReplies[index] ?? []
        switch attempt < replies.count ? replies[attempt] : .ok {
        case .ok: break
        case .status(let code): return (Data("<html>error</html>".utf8), response(url, status: code, type: "text/html"))
        case .socketError: throw URLError(.networkConnectionLost)
        case .cancelled: throw URLError(.cancelled)
        case .stall(let seconds): try await Task.sleep(for: .seconds(seconds))
        }
        let data = fixturePNG
        let length = Int64(data.count)
        let chunks = max(1, chunkCount)
        var received = 0
        for chunk in 0..<chunks {
            let end = chunk == chunks - 1 ? data.count : data.count * (chunk + 1) / chunks
            let read = end - received
            received = end
            progress(length, Int64(received), read)
            if chunk == 0, let gate = midTransferGates[index] { await gate.wait() }
            if chunks > 1 { try await Task.sleep(for: .milliseconds(120)) }
        }
        return (data, response(url, type: "image/png", length: data.count))
    }
}

/// An isolated registry with its own caches and folders, driven by a fake site.
final class SpiderHarness: @unchecked Sendable {
    let root: URL
    let registry: SpiderQueenRegistry
    let site: FakeGallerySite
    let gallery: GalleryInfo
    let readerCache: SimpleDiskCache
    let spiderInfoCache: SpiderInfoCache

    init(pages: Int, previewWidth: Int = 20, workers: Int = 3, preload: Int = 5,
         downloadOriginImage: Bool = false, readReleaseDelay: Duration = .seconds(3),
         root existingRoot: URL? = nil) throws {
        let gid = Int64.random(in: 1_000_000...9_000_000)
        root = existingRoot ?? FileManager.default.temporaryDirectory.appendingPathComponent("spider-\(UUID())")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("reader"), withIntermediateDirectories: true)
        readerCache = SimpleDiskCache(directory: root.appendingPathComponent("reader"), maxSize: 64 * 1024 * 1024)
        spiderInfoCache = SpiderInfoCache(directory: root.appendingPathComponent("spider_info"))
        let site = FakeGallerySite(gid: gid, pages: pages, previewWidth: previewWidth)
        self.site = site
        gallery = GalleryInfo(gid: gid, token: "0123456789", title: "Spider fixture", pages: pages)
        let configuration = SpiderConfiguration(workers: workers, preload: preload,
                                                downloadOriginImage: downloadOriginImage)
        registry = SpiderQueenRegistry(environment: SpiderEnvironment(
            configuration: { configuration },
            makeTransport: { site.transport(mode: $0, quality: $1) },
            spiderInfoCache: spiderInfoCache, readerCache: readerCache, readReleaseDelay: readReleaseDelay))
    }

    var downloadDirectory: URL { root.appendingPathComponent("download", isDirectory: true) }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }

    /// Pre-seed every page token in the spider-info cache, so no preview page is fetched.
    func seedTokens() {
        spiderInfoCache.write(spiderInfo(tokens: 0..<gallery.pages))
    }

    /// A SpiderInfo of this gallery holding the tokens of `tokens`.
    func spiderInfo(tokens: Range<Int>, previewWidth: Int? = nil) -> SpiderInfo {
        let width = previewWidth ?? gallery.pages
        return SpiderInfo(gid: gallery.gid, token: gallery.token, pages: gallery.pages,
                          previewPages: (gallery.pages + width - 1) / width, previewPerPage: width,
                          pTokenMap: Dictionary(uniqueKeysWithValues: tokens.map { ($0, FakeGallerySite.token($0)) }))
    }

    func obtain(_ mode: SpiderQueen.Mode, directory: URL? = nil, quality: DownloadQuality? = nil,
                seed: SpiderInfo? = nil) -> (SpiderLease, EventLog) {
        let lease = registry.obtain(gallery, mode: mode, downloadDirectory: directory ?? downloadDirectory,
                                    downloadQuality: quality, seed: seed)
        return (lease, EventLog(lease.events))
    }
}

/// Collects a lease's events in order.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var collected: [SpiderEvent] = []
    private var ended = false
    private var task: Task<Void, Never>?

    init(_ events: AsyncStream<SpiderEvent>) {
        task = Task { [weak self] in
            for await event in events { self?.append(event) }
            self?.lock.withLock { self?.ended = true }
        }
    }

    private func append(_ event: SpiderEvent) { lock.withLock { collected.append(event) } }

    /// The lease's event stream has finished.
    var isEnded: Bool { lock.withLock { ended } }

    var events: [SpiderEvent] { lock.withLock { collected } }

    var finishes: [SpiderEvent] {
        events.filter { if case .finish = $0 { true } else { false } }
    }

    /// Wait (bounded) until the collected events satisfy `condition`.
    @discardableResult
    func wait(timeout: Duration = .seconds(20), until condition: ([SpiderEvent]) -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition(events) { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition(events)
    }

    func waitForPages() async -> Bool {
        await wait { $0.contains { if case .getPages = $0 { true } else { false } } }
    }

    func waitForFinish(count: Int = 1) async -> Bool {
        await wait { events in events.filter { if case .finish = $0 { true } else { false } }.count >= count }
    }

    func waitForPage(_ index: Int) async -> Bool {
        await wait { events in events.contains {
            switch $0 {
            case .pageSuccess(let page, _, _, _), .pageFailure(let page, _, _, _, _): page == index
            default: false
            }
        } }
    }
}

/// Wait (bounded) until an async condition holds.
func eventually(timeout: Duration = .seconds(10), _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}
