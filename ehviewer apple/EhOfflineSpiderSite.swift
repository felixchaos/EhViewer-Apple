#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
import Foundation
import UIKit
import EhModels
import EhSpider

/// The page engine's network in an offline UI-fixture session, installed with
/// `SpiderQueenRegistry.setTransport`. It serves the gallery pages, `/s/` pages, `showpage`
/// replies and images of the fixture galleries that are read online, scripts their slow and
/// failing pages, and answers every other request as if there were no network.
actor EhOfflineSpiderSite {
    /// What this launch's fixture serves, read once on the main actor.
    struct Configuration: Sendable {
        var syntheticGID: Int64
        /// EH_FIXTURE_DISK_READER: every request is counted and rejected.
        var diskReader = false
        /// EH_FIXTURE_READER_LOADING (paged modes): the synthetic gallery is read online.
        var loadingMode: String?
        /// EH_FIXTURE_PREVIEW_ROUTE_TEST, and whether the grid's batch 4 is unavailable.
        var previewRoute = false
        var gridHandoff = false
        /// EH_FIXTURE_DIRECT_COLD galleries and their page files; the first one's first
        /// gallery-page request answers 503.
        var coldGalleries: Set<Int64> = []
        var busyGallery: Int64?
        var coldPage: @Sendable (Int) -> URL = { _ in URL(fileURLWithPath: "/dev/null") }
    }

    nonisolated let configuration: Configuration

    init(configuration: Configuration) {
        self.configuration = configuration
    }

    private struct Gallery: Sendable {
        let pages: Int
        let previewWidth: Int
        /// The 10-character page token of a page.
        let token: @Sendable (Int) -> String
        /// Grid batches the site cannot serve.
        var unavailableBatches: Set<Int> = []
        /// The first gallery-page request answers 503 (a busy server).
        var busyFirstDetail = false
        let imageURL: @Sendable (Int) -> String
    }

    private var detailRequests: [Int64: Int] = [:]
    private var imageAttempts: [Int: Int] = [:]
    /// Pages whose first attempt failed, and those of them whose page HTML was read again
    /// since (the engine retries a failed image through its page HTML at once).
    private var failedPages: Set<Int> = []
    private var htmlAfterFailure: Set<Int> = []
    private var loadingImages: [Int: Data] = [:]

    private static let showKey = "fixturekey"

    nonisolated func transport(_ mode: SpiderQueen.Mode) -> SpiderTransport {
        SpiderTransport(receive: { try await self.serve($0) },
                        receiveImage: { try await self.serveImage($0, progress: $1) })
    }

    /// The pages of the reader-loading gallery, rendered when the fixture is seeded.
    func setLoadingImages(_ images: [Int: Data]) { loadingImages = images }

    // MARK: - Galleries

    private static func token(_ index: Int) -> String { String(format: "%010x", 0xf1c00 + index) }

    private static func imageHost(_ gid: Int64, _ index: Int) -> String {
        "https://eh-offline-fixture.invalid/spider/\(gid)/\(index).png"
    }

    private func gallery(_ gid: Int64) async throws -> Gallery? {
        let synthetic = configuration.syntheticGID
        if gid == synthetic, configuration.diskReader {
            // The disk-cache reader must render without asking the site anything.
            try await MainActor.run { try EhOfflineUIFixture.diskReaderTrace.rejectMetadata() as Void }
        }
        if gid == synthetic, configuration.loadingMode != nil {
            return Gallery(pages: 3, previewWidth: 20, token: Self.token,
                           imageURL: { Self.imageHost(gid, $0) })
        }
        if gid == synthetic, configuration.previewRoute {
            // The detail grid's own links: /s/a1b2c3d4e5/<gid>-N, eight previews a batch.
            return Gallery(pages: 40, previewWidth: 8, token: { _ in "a1b2c3d4e5" },
                           unavailableBatches: configuration.gridHandoff ? [4] : [],
                           imageURL: { "https://reader-directory-fixture.invalid/\($0)" })
        }
        if configuration.coldGalleries.contains(gid) {
            return Gallery(pages: 3, previewWidth: 20, token: Self.token,
                           busyFirstDetail: gid == configuration.busyGallery,
                           imageURL: { Self.imageHost(gid, $0) })
        }
        return nil
    }

    // MARK: - Pages

    private func serve(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let parts = url.path.split(separator: "/").map(String.init)
        if parts.count >= 2, parts[0] == "g", let gid = Int64(parts[1]), let gallery = try await gallery(gid) {
            detailRequests[gid, default: 0] += 1
            if gallery.busyFirstDetail, detailRequests[gid] == 1 {
                return (Data("Service busy, 99 pages".utf8), Self.response(url, status: 503, type: "text/html"))
            }
            let batch = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "p" }?.value.flatMap(Int.init) ?? 0
            guard !gallery.unavailableBatches.contains(batch) else { throw URLError(.resourceUnavailable) }
            return (Data(Self.detailPage(gid: gid, gallery: gallery, batch: batch).utf8),
                    Self.response(url, type: "text/html"))
        }
        if parts.count == 3, parts[0] == "s", let last = parts[2].split(separator: "-").last,
           let gid = Int64(parts[2].split(separator: "-").first ?? ""), let number = Int(last),
           let gallery = try await gallery(gid), (1...gallery.pages).contains(number) {
            if gid == configuration.syntheticGID, failedPages.contains(number - 1) {
                htmlAfterFailure.insert(number - 1)
            }
            let html = "<img alt=\"\" id=\"img\" src=\"\(gallery.imageURL(number - 1))\" style=\"\">"
                + "<script>var showkey=\"\(Self.showKey)\";</script>"
            return (Data(html.utf8), Self.response(url, type: "text/html"))
        }
        if url.path == "/api.php", let body = request.httpBody,
           let json = try JSONSerialization.jsonObject(with: body) as? [String: Any],
           let gid = (json["gid"] as? NSNumber)?.int64Value, let page = json["page"] as? Int,
           let gallery = try await gallery(gid), (1...gallery.pages).contains(page) {
            let reply: [String: Any] = [
                "i3": "<a href=\"#\"><img id=\"img\" src=\"\(gallery.imageURL(page - 1))\" style=\"\" /></a>",
                "s": Self.showKey,
            ]
            return (try JSONSerialization.data(withJSONObject: reply), Self.response(url, type: "application/json"))
        }
        throw URLError(.notConnectedToInternet)
    }

    private static func detailPage(gid: Int64, gallery: Gallery, batch: Int) -> String {
        let previewPages = (gallery.pages + gallery.previewWidth - 1) / gallery.previewWidth
        var html = "<table><tr><td class=\"gdt1\">Length:</td><td class=\"gdt2\">\(gallery.pages) pages</td></tr></table>"
        html += "<table class=\"ptt\"><tr><td onclick=\"x\"><a href=\"https://e-hentai.org/g/\(gid)/x/\">\(previewPages)</a></td>"
        html += "<td onclick=\"x\"><a href=\"https://e-hentai.org/g/\(gid)/x/?p=1\">&gt;</a></td></tr></table>"
        let start = batch * gallery.previewWidth
        for index in start..<max(start, min(start + gallery.previewWidth, gallery.pages)) {
            html += "<a href=\"https://e-hentai.org/s/\(gallery.token(index))/\(gid)-\(index + 1)\">"
                + "<div title=\"Page \(index + 1):\"></div></a>"
        }
        return html
    }

    private static func response(_ url: URL, status: Int = 200, type: String, length: Int? = nil) -> HTTPURLResponse {
        var headers = ["Content-Type": type]
        if let length { headers["Content-Length"] = String(length) }
        return HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    // MARK: - Images

    private func serveImage(_ request: URLRequest,
                            progress: @escaping SpiderTransport.Progress) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        if url.host == "reader-directory-fixture.invalid" {
            guard let data = await MainActor.run(body: { EhOfflineUIFixture.coverImageData(for: url) }) else {
                throw URLError(.resourceUnavailable)
            }
            return (data, Self.response(url, type: "image/png", length: data.count))
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard url.host == "eh-offline-fixture.invalid", parts.count == 3, parts[0] == "spider",
              let gid = Int64(parts[1]), let index = Int(parts[2].split(separator: ".").first ?? "") else {
            throw URLError(.notConnectedToInternet)
        }
        if gid == configuration.syntheticGID, configuration.loadingMode != nil {
            return try await serveLoadingImage(url, index: index, progress: progress)
        }
        guard configuration.coldGalleries.contains(gid),
              let data = try? Data(contentsOf: configuration.coldPage(index)) else {
            throw URLError(.notConnectedToInternet)
        }
        return (data, Self.response(url, type: "image/png", length: data.count))
    }

    /// EH_FIXTURE_READER_LOADING: every page takes about 5 s to report a known percentage (20 %,
    /// 80 % for the third page), then 6 s more; the slower page takes 12 s more on its first
    /// attempt. The failing pages fail their first attempt, and the engine's immediate retry
    /// of it through the page HTML; a later attempt (the user's) loads.
    private func serveLoadingImage(_ url: URL, index: Int,
                                   progress: @escaping SpiderTransport.Progress) async throws -> (Data, URLResponse) {
        let attempt = imageAttempts[index, default: 0]
        imageAttempts[index] = attempt + 1
        if htmlAfterFailure.remove(index) != nil {
            throw URLError(.networkConnectionLost)
        }
        let mode = configuration.loadingMode ?? ""
        let reversed = mode != "spread" && mode.hasPrefix("spread")
        let slowerPage = reversed ? 1 : 2
        try await Task.sleep(for: .seconds(5))
        let percent: Int64 = index == 2 ? 80 : 20
        progress(100, percent, Int(percent))
        try await Task.sleep(for: .seconds(attempt == 0 && index == slowerPage ? 12 : 6))
        let failing: Set<Int> = mode == "spread-error" ? [1] : mode == "spread-error-both" ? [1, 2] : []
        if attempt == 0, failing.contains(index) {
            failedPages.insert(index)
            throw URLError(.networkConnectionLost)
        }
        guard let data = loadingImages[index] else { throw URLError(.resourceUnavailable) }
        return (data, Self.response(url, type: "image/png", length: data.count))
    }
}
#endif
