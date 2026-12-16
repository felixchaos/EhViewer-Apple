// Never present in a normal build. An explicit simulator build is required.
#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
import Foundation
import SwiftUI
import UIKit
import ImageIO
@_spi(OfflineFixtures) import EhDownload
import EhAPI
import EhCookie
import EhDatabase
import EhModels
import EhParser
import EhSettings
import EhSpider

@MainActor
enum EhOfflineUIFixture {
    static let enabled = ProcessInfo.processInfo.environment["EH_OFFLINE_UI_FIXTURE"] == "1"
    static let autoPageScenario = enabled ? ProcessInfo.processInfo.environment["EH_FIXTURE_AUTO_PAGE"] : nil
    static let autoPageFixture = autoPageScenario != nil
    static let artworkPlacementFixture = autoPageScenario == "artwork-placement"
    static let fixedScaleFixture = autoPageScenario == "fixed-artwork-scale"
    static let volumePagingFixture = enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_VOLUME_PAGING"] == "1"
    static let readerPhaseFixture = volumePagingFixture && ProcessInfo.processInfo.environment["EH_FIXTURE_READER_PHASE"] == "1"
    static let tallVolumeFixture = volumePagingFixture && ProcessInfo.processInfo.environment["EH_FIXTURE_TALL_VOLUME"] == "1"
    static let readerGestureFixture = enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_READER_GESTURES"] == "1"
    static let verticalGestureFixture = readerGestureFixture && ProcessInfo.processInfo.environment["EH_FIXTURE_VERTICAL_GESTURES"] == "1"
    static let horizontalTallPanFixture = readerGestureFixture && ProcessInfo.processInfo.environment["EH_FIXTURE_HORIZONTAL_TALL_PAN"] == "1"
    static let previewRouteProbe = enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_PREVIEW_ROUTE_TEST"] == "1"
    static let gridReaderHandoffProbe = previewRouteProbe
        && ProcessInfo.processInfo.environment["EH_FIXTURE_GRID_READER_HANDOFF"] == "1"
    static let deepReaderDirectory = enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_DEEP_READER_DIRECTORY"] == "1"
    static var drawerBackdropSample: URL? {
        guard enabled, ProcessInfo.processInfo.environment["EH_FIXTURE_DRAWER_BACKDROP"] == "1" else { return nil }
        return URL.temporaryDirectory.appendingPathComponent("drawer-background-fixture.png")
    }

    private static func seedDrawerBackdropSample() {
        guard let sample = drawerBackdropSample else { return }
        let png = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 100)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 100))
        }
        try? png.write(to: sample, options: .atomic)
    }

    static let avatarFileFixtureID: UUID? = {
        guard enabled, let raw = ProcessInfo.processInfo.environment["EH_FIXTURE_AVATAR_FILES"] else { return nil }
        return UUID(uuidString: raw)
    }()

    static let drawerAccounts = enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_DRAWER_ACCOUNTS"] == "1"
    static let cookieLoginFlow = drawerAccounts && ProcessInfo.processInfo.environment["EH_FIXTURE_COOKIE_LOGIN_FLOW"] == "1"
    static let inlineLoginFlow = drawerAccounts && ProcessInfo.processInfo.environment["EH_FIXTURE_INLINE_LOGIN_FLOW"] == "1"
    static let reauthenticationFlow = cookieLoginFlow &&
        ProcessInfo.processInfo.environment["EH_FIXTURE_REAUTHENTICATION"] == "1"
    static let delayedWebLoginFlow = inlineLoginFlow &&
        ProcessInfo.processInfo.environment["EH_FIXTURE_DELAYED_WEB_LOGIN"] == "1"
    static var requestWebLoginSnapshot: (() -> Void)?
    private static var heldWebLoginSnapshots: [([HTTPCookie]) -> Void] = []
    private static var webLoginSnapshotIndex = 0

    static func captureWebLoginSnapshot() { requestWebLoginSnapshot?() }

    static func holdWebLoginSnapshot(_ receive: @escaping ([HTTPCookie]) -> Void) {
        heldWebLoginSnapshots.append(receive)
    }

    static func releaseWebLoginSnapshot() {
        guard !heldWebLoginSnapshots.isEmpty else { return }
        webLoginSnapshotIndex += 1
        let member = webLoginSnapshotIndex == 1 ? "970021" : "970022"
        let pair = [(EhCookieManager.keyIPBMemberId, member),
                    (EhCookieManager.keyIPBPassHash, String(repeating: "a", count: 32))]
        let cookies = pair.compactMap { name, value in
            HTTPCookie(properties: [.name: name, .value: value, .domain: "forums.e-hentai.org", .path: "/"])
        }
        heldWebLoginSnapshots.removeFirst()(cookies)
    }

    static let inlineStartupLogin = inlineLoginFlow && ProcessInfo.processInfo.environment["EH_FIXTURE_LOGIN_STARTUP"] == "1"
    private static let startupSiteID = ProcessInfo.processInfo.environment["EH_FIXTURE_SITE_STARTUP"]
        .flatMap { UUID(uuidString: $0) }
    static let startupSiteFlow = inlineLoginFlow && startupSiteID != nil
    static let startupAdmissionFlow = startupSiteFlow && ProcessInfo.processInfo.environment["EH_FIXTURE_ADMISSION"] == "1"
    static let commentAuthFixture = drawerAccounts && ProcessInfo.processInfo.environment["EH_FIXTURE_COMMENT_AUTH"] == "signed-in"
    static var drawerMember: String? = commentAuthFixture ? "970021" : nil

    private static func seedStartupSite() {
        guard startupSiteFlow, let id = startupSiteID?.uuidString else { return }
        let marker = "eh_offline_startup_site_fixture"
        guard UserDefaults.standard.string(forKey: marker) != id else { return }
        AppSettings.shared.showWarning = startupAdmissionFlow
        AppSettings.shared.enableSecurity = startupAdmissionFlow
        if startupAdmissionFlow { AppSettings.shared.securityDelay = 0 }
        AppSettings.shared.skipSignIn = false
        AppSettings.shared.hasSelectedSite = false
        AppSettings.shared.gallerySite = .eHentai
        UserDefaults.standard.set(id, forKey: marker)
    }

    static func switchDrawerMember(_ member: String?) {
        drawerMember = member
        let profile = AccountProfileStore.shared
        profile.synchronize()
        profile.broadcastSessionChange()
    }

    static func setDrawerFixtureAvatar() {
        let profile = AccountProfileStore.shared
        guard let id = profile.memberID else { return }
        let png = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).pngData { context in
            (id == "970021" ? UIColor.systemRed : UIColor.systemBlue).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        try? profile.setAvatar(png, for: id)
    }

    private static var drawerQuotaRequests = 0
    static func drawerQuotaResponse() async -> HomeDetail? {
        guard ProcessInfo.processInfo.environment["EH_FIXTURE_DRAWER_QUOTA"] == "1" else { return nil }
        drawerQuotaRequests += 1
        let request = drawerQuotaRequests
        try? await Task.sleep(for: .milliseconds(350))
        switch request {
        case 1:
            return HomeParser.parse("""
                <p>You are currently at <strong>0</strong> towards your account limit of <strong>5,000</strong>.</p>
                <p>You can reset your image quota by spending <strong>25</strong> GP.</p>
                <h2>Total GP Gained</h2><div class="homebox"><table>
                  <tr><td>1,200</td><td>GP from gallery visits</td></tr>
                  <tr><td>0</td><td>GP from torrent completions</td></tr>
                  <tr><td>25</td><td>GP from archive downloads</td></tr>
                  <tr><td>6</td><td>GP from Hentai@Home</td></tr>
                </table></div>
                """)
        case 2: return HomeDetail(currentUsed: 31, totalLimit: 5_000, resetCost: 30)
        default: return nil
        }
    }

    private static var readerDirectoryRequests: [Int: Int] = [:]

    static func directoryPreviews(batch: Int) -> PreviewSet {
        .large((batch * 8..<min(batch * 8 + 8, 40)).map {
            LargePreview(position: $0, imageUrl: "https://reader-directory-fixture.invalid/\($0)",
                         pageUrl: previewRouteProbe ? "/s/a1b2c3d4e5/\(synthetic.gid)-\($0 + 1)" : "")
        })
    }

    static func fetchDirectoryPreviews(batch: Int) async throws -> (PreviewSet, Int) {
        readerDirectoryRequests[batch, default: 0] += 1
        if batch == 3, readerDirectoryRequests[batch] == 1 {
            try await Task.sleep(for: .seconds(12))
        }
        return (directoryPreviews(batch: batch), 5)
    }

    /// `EH_FIXTURE_RICH_DETAIL=1`: the synthetic gallery's detail as a typical gallery shows it,
    /// six tag groups and twenty sprite previews cut from one JPEG sheet (the site's normal
    /// previews), the sheet in URLCache where `SpriteSheetCache` reads it.
    static func richDetail() -> GalleryDetail {
        let sheetURL = "https://ehgt.org/fixture/rich-detail-sprite.jpg"
        let tile = CGSize(width: 100, height: 142)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: tile.width * 20, height: tile.height), format: format)
            .jpegData(withCompressionQuality: 0.9) { context in
                // Noise and gradients, so the sheet decodes like a photographic one.
                var seed: UInt64 = 0x9E3779B97F4A7C15
                for x in stride(from: 0, to: Int(tile.width) * 20, by: 4) {
                    for y in stride(from: 0, to: Int(tile.height), by: 4) {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        let noise = CGFloat(seed >> 56) / 255
                        UIColor(hue: CGFloat(x) / (tile.width * 20), saturation: 0.5 + noise / 2,
                                brightness: 0.4 + CGFloat(y) / tile.height / 2, alpha: 1).setFill()
                        context.fill(CGRect(x: x, y: y, width: 4, height: 4))
                    }
                }
            }
        if let url = URL(string: sheetURL),
           let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                          headerFields: ["Content-Type": "image/jpeg"]) {
            URLCache.shared.storeCachedResponse(.init(response: response, data: jpeg), for: URLRequest(url: url))
        }
        let previews = (0..<20).map {
            NormalPreview(position: $0, imageUrl: sheetURL, pageUrl: "", offsetX: $0 * Int(tile.width), offsetY: 0,
                          clipWidth: Int(tile.width), clipHeight: Int(tile.height))
        }
        let tags: [GalleryTagGroup] = [
            .init(groupName: "language", tags: ["chinese", "translated"]),
            .init(groupName: "parody", tags: ["fixture parody one", "fixture parody two"]),
            .init(groupName: "character", tags: (1...5).map { "fixture character \($0)" }),
            .init(groupName: "artist", tags: ["fixture artist"]),
            .init(groupName: "male", tags: (1...6).map { "fixture male tag \($0)" }),
            .init(groupName: "female", tags: (1...14).map { "fixture female tag \($0)" }),
        ]
        return GalleryDetail(info: synthetic, tags: tags, previewPages: 2, previewSet: .normal(previews))
    }

    static func fetchFullGridPreviews(batch: Int) async throws -> PreviewSet {
        if ProcessInfo.processInfo.environment["EH_FIXTURE_GRID_DIRECT_JUMP"] == "1", (1...2).contains(batch) {
            // These batches are irrelevant to a direct jump; the fixture
            // intentionally cannot serve them even if the footer preloads.
            throw URLError(.resourceUnavailable)
        }
        return try await fetchDirectoryPreviews(batch: batch).0
    }

    private static var previewPageRequests = 0

    /// GalleryPreviewsScene's pages: the deep directory's five, eight previews a page.
    /// `EH_FIXTURE_PREVIEW_PAGES`: `fail-once` fails the first request, `empty` serves none,
    /// `fast` serves the fourth page without its first-request delay.
    static func galleryPreviewPage(_ page: Int) async throws -> (PreviewSet, Int) {
        previewPageRequests += 1
        switch ProcessInfo.processInfo.environment["EH_FIXTURE_PREVIEW_PAGES"] {
        case "fail-once" where previewPageRequests == 1:
            try await Task.sleep(for: .milliseconds(300))
            throw URLError(.timedOut)
        case "empty":
            return (.large([]), 1)
        case "fast" where deepReaderDirectory:
            try await Task.sleep(for: .milliseconds(300))
            if ProcessInfo.processInfo.environment["EH_FIXTURE_GRID_DIRECT_JUMP"] == "1", (1...2).contains(page) {
                throw URLError(.resourceUnavailable)
            }
            return (directoryPreviews(batch: page), 5)
        default:
            break
        }
        guard deepReaderDirectory else { throw URLError(.notConnectedToInternet) }
        try await Task.sleep(for: .milliseconds(300))
        return (try await fetchFullGridPreviews(batch: page), 5)
    }

    static let largeReaderPages = enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_LARGE_READER"] == "1"
    static let readerEnabled = ProcessInfo.processInfo.environment["EH_FIXTURE_LOCAL_READER"] == "1"
    /// The Android reader shots' gallery (shots/android-reader/index.md): 14 flat pastel pages of
    /// 1200×1700 px with a big page number; pages 6 and 11 are 2400×1700.
    static let readerShotsFixture = enabled && readerEnabled
        && ProcessInfo.processInfo.environment["EH_FIXTURE_READER_SHOTS"] == "1"
    static let encodedExportFixture = ProcessInfo.processInfo.environment["EH_FIXTURE_ENCODED_EXPORT"] == "1"
    @MainActor @Observable
    final class DiskReaderTrace {
        private(set) var metadataRequests = 0
        func rejectMetadata<T>() throws -> T {
            metadataRequests += 1
            throw URLError(.notConnectedToInternet)
        }
    }
    static let diskReaderTrace = DiskReaderTrace()

    static let diskReaderMode: String? = {
        guard enabled, let mode = ProcessInfo.processInfo.environment["EH_FIXTURE_DISK_READER"],
              ["seed", "reuse"].contains(mode) else { return nil }
        return mode
    }()
    static let readerLoadingMode: String? = {
        guard enabled, let mode = ProcessInfo.processInfo.environment["EH_FIXTURE_READER_LOADING"],
              ["spread", "spread-reverse", "spread-error", "spread-error-both", "spread-wide-page", "mixed-page-layout", "vertical", "horizontal"].contains(mode) else { return nil }
        return mode
    }()
    static let mixedPageLayout = readerLoadingMode == "mixed-page-layout"
    /// The paged loading modes read the synthetic gallery online, through the page engine's
    /// fixture transport (`EhOfflineSpiderSite`), so their slow and failing pages are scripted
    /// where the network would be. The layout modes stay local downloads.
    static let readsLoadingGalleryOnline = readerLoadingMode.map { !["spread-wide-page", "mixed-page-layout"].contains($0) } ?? false
    static let downloadProgressReset = enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_PROGRESS_RESET"] == "1"
    static let synthetic = GalleryInfo(
        gid: readerShotsFixture ? 900010000180 : mixedPageLayout ? 900010000153 : fixedScaleFixture ? 900010000152 : artworkPlacementFixture ? 900010000151 : gridReaderHandoffProbe ? 900010007399 : previewRouteProbe ? 900010007391 : diskReaderMode != nil ? 900010000147 : downloadProgressReset ? 900010000146 : autoPageFixture ? 900010000041 : largeReaderPages ? 900010000040 : deepReaderDirectory ? 900010000039 : readerLoadingMode == "spread-wide-page" ? 900010000037 : horizontalTallPanFixture ? 900010000038 : (verticalGestureFixture ? 900010000036 : (readerGestureFixture ? 900010000035 : (tallVolumeFixture ? 900010000034
            : (readerLoadingMode != nil ? 900010000043 : (encodedExportFixture ? 900010000031 : 900010000001))))),
        token: "fixture", title: downloadProgressReset ? "Progress reset fixture" : "Synthetic Gallery",
        thumb: ProcessInfo.processInfo.environment["EH_FIXTURE_DETAIL_COVER"] == "1" ? coverPreviewFixtureURL.absoluteString : nil,
        uploader: ProcessInfo.processInfo.environment["EH_FIXTURE_DETAIL_LINKS"] == "1" ? "Fixture Artist" : nil,
        pages: readerShotsFixture ? 14 : autoPageFixture || mixedPageLayout ? 5 : largeReaderPages ? 6 : deepReaderDirectory ? 40 : readerEnabled ? 3 : 0
    )
    static let galleryInfoMode: String? = {
        guard enabled else { return nil }
        return ProcessInfo.processInfo.environment["EH_FIXTURE_GALLERY_INFO"]
    }()

    private static func seedGalleryVersions() -> [NewVersion] {
        guard galleryInfoMode == "gallery-versions" else { return [] }
        let first = GalleryInfo(gid: 900010019005, token: "aa22334455", title: "Atlas Revised", pages: 30)
        let second = GalleryInfo(gid: 900010019006, token: "bb22334455", title: "Atlas Field Edition", pages: 36)
        let html = """
        <link rel="canonical" href="https://e-hentai.org/g/900010019001/aabbccddee/">
        <h1 id="gn">Field Atlas</h1><div id="gnd">Newer versions:
        <a href="https://e-hentai.org/g/900010019005/aa22334455/">Atlas Revised</a>, 2026-01-02 12:00<br>
        <a href="https://fixture.invalid/?go=https://e-hentai.org/g/900010019008/dd22334455/">Foreign URL</a>, 2025-01-01<br>
        <a href="/g/900010019006/bb22334455/">Atlas Field Edition</a>, 2026-03-04 13:00<br>
        <a href="/g/900010019006/bb22334455/">Duplicate Field Edition</a><br>
        <a href="/g/900010019001/aabbccddee/">Original Self Link</a><br>
        </div>
        """
        GalleryCache.shared.putDetail(.init(info: first))
        GalleryCache.shared.putDetail(.init(info: second))
        return (try? GalleryDetailParser.parse(html).newVersions) ?? []
    }

    private static var coverSearchFixtureURL: URL? {
        guard let galleryInfoMode, galleryInfoMode.hasPrefix("cover-search-") else { return nil }
        let host = galleryInfoMode == "cover-search-fallback" ? "ehgt.org" : "eh-offline-fixture.invalid"
        return URL(string: "https://\(host)/\(galleryInfoMode).png")
    }
    private static let firstCoverMatch = GalleryInfo(
        gid: 900010019003, token: "eeff112233", title: "First botanical match", pages: 7
    )
    private static let secondCoverMatch = GalleryInfo(
        gid: 900010019004, token: "ff11223344", title: "Second botanical match", pages: 5
    )
    private enum CoverSearchFixtureError: Error { case rejected }
    private static var coverSearchAttempts = 0
    private static var coverAppendAttempts = 0

    static var coverSearchSessionFixture: Bool { galleryInfoMode == "cover-search-session" }
    private static var coverSessionRotated = false

    static func rotateCoverSearchSession() {
        guard coverSearchSessionFixture else { return }
        coverSessionRotated = true
        AccountProfileStore.shared.broadcastSessionChange()
        seedCoverSearch()
        GalleryCache.shared.putDetail(.init(info: galleryInfoChild))
    }

    static func coverSearchFirstPage(image: Data) async throws -> GalleryListResult? {
        guard enabled else { return nil }
        guard coverSearchFixtureURL != nil, galleryInfoMode != "cover-search-missing",
              image.starts(with: [0xff, 0xd8, 0xff]) else { throw CoverSearchFixtureError.rejected }
        if galleryInfoMode == "cover-search-fallback" {
            // The original fallback is 120px. The preferred cache entry added
            // after display is 72px; reject it if the search selects it instead.
            guard let url = coverSearchFixtureURL,
                  let preferred = URLCache.shared.cachedResponse(for:
                      ThumbnailImageLoader.request(for: url, site: GallerySiteSession.effectiveSite)),
                  imageWidth(preferred.data) == 72, imageWidth(image) == 120 else {
                throw CoverSearchFixtureError.rejected
            }
        }
        coverSearchAttempts += 1
        let attempt = coverSearchAttempts
        try await Task.sleep(for: .milliseconds(350))
        if coverSearchSessionFixture && coverSessionRotated {
            return GalleryListResult(galleries: [secondCoverMatch], pages: -1)
        }
        if galleryInfoMode == "cover-search-retry", attempt == 1 { throw CoverSearchFixtureError.rejected }
        let cursor = galleryInfoMode == "cover-search-untrusted"
            ? "https://fixture.invalid/?f_shash=atlas&next=42" : "/?f_shash=atlas&next=42"
        return GalleryListResult(galleries: [firstCoverMatch], pages: -1, nextHref: cursor)
    }

    static func coverSearchNextPage(url: URL) async throws -> GalleryListResult? {
        guard enabled else { return nil }
        guard galleryInfoMode == "cover-search-retry" || coverSearchSessionFixture,
              url.absoluteString == "https://e-hentai.org/?f_shash=atlas&next=42" else {
            throw CoverSearchFixtureError.rejected
        }
        if coverSearchSessionFixture {
            // A network task already dispatched can complete despite retirement.
            await Task.detached { try? await Task.sleep(for: .seconds(5)) }.value
            return GalleryListResult(galleries: [secondCoverMatch], pages: -1)
        }
        coverAppendAttempts += 1
        if coverAppendAttempts == 1 { throw CoverSearchFixtureError.rejected }
        return GalleryListResult(galleries: [firstCoverMatch, secondCoverMatch], pages: -1,
                                 nextHref: "/?f_shash=atlas&next=42")
    }

    private static func seedCoverSearch() {
        guard let url = coverSearchFixtureURL else { return }
        let site = GallerySiteSession.effectiveSite
        let preferred = ThumbnailImageLoader.request(for: url, site: site)
        URLCache.shared.removeCachedResponse(for: preferred)
        if galleryInfoMode == "cover-search-fallback",
           let fallback = URL(string: "https://gt1.ehgt.org/cover-search-fallback.png") {
            storeFixtureCover(coverSearchPNG(width: 120), url: fallback)
        } else if galleryInfoMode != "cover-search-missing" {
            storeFixtureCover(coverSearchPNG(width: 120), url: url)
        }
        GalleryCache.shared.putDetail(.init(info: firstCoverMatch))
        GalleryCache.shared.putDetail(.init(info: secondCoverMatch))
    }

    static func isCoverSearchFixture(_ url: URL) -> Bool { url == coverSearchFixtureURL }

    static func seedPreferredCoverAfterFallbackDisplay(_ receipt: ThumbnailReceipt) {
        guard galleryInfoMode == "cover-search-fallback",
              receipt.request.url?.host == "gt1.ehgt.org", let url = coverSearchFixtureURL else { return }
        storeFixtureCover(coverSearchPNG(width: 72), url: url)
    }

    private static func storeFixtureCover(_ data: Data, url: URL) {
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                             headerFields: ["Content-Type": "image/png"]) else { return }
        let request = ThumbnailImageLoader.request(for: url, site: GallerySiteSession.effectiveSite)
        URLCache.shared.storeCachedResponse(.init(response: response, data: data), for: request)
    }

    private enum GalleryRefreshFixtureError: Error { case rejected }
    private static var galleryRefreshRequests = 0

    static func galleryRefreshResponse(gid: Int64, forceReload: Bool) async throws -> GalleryDetail? {
        guard enabled else { return nil }
        if let gallery = fastLibraryGallery(gid: gid) { return .init(info: gallery) }
        guard galleryInfoMode?.hasPrefix("refresh-") == true, gid == galleryInfoChild.gid, forceReload else {
            throw GalleryRefreshFixtureError.rejected
        }
        galleryRefreshRequests += 1
        let count = galleryRefreshRequests
        try await Task.sleep(for: .milliseconds(500))
        if (galleryInfoMode == "refresh-wide" && count == 1)
            || (galleryInfoMode == "refresh-retry" && count == 2) {
            var info = galleryInfoChild
            info.title = "Fresh Atlas & Sky+"
            info.pages = 32
            return .init(info: info, ratingCount: 18)
        }
        throw GalleryRefreshFixtureError.rejected
    }

    /// `EH_FIXTURE_EH_EVENT=1`: news.php answers with the daily event pane (three paragraphs,
    /// the last with a link), in place of the request SplashActivity sends at launch.
    static var ehEventNewsPage: String? {
        guard enabled, ProcessInfo.processInfo.environment["EH_FIXTURE_EH_EVENT"] == "1" else { return nil }
        return """
        <html><body><div id="newsouter"><div id="newsinner">
        <div id="eventpane" style="width:720px; height:80px; text-align:center !important">
          <p style="font-size:10pt; font-weight:bold">It is the dawn of a new day!</p>
          <p>Reflecting on your journey so far, you find that you are a little wiser.</p>
          <p>You gain <strong>30</strong> EXP, <strong>10,393</strong> Credits!
            <a href="https://e-hentai.org/news.php?fixture=event">Read the news</a></p>
        </div></div></div></body></html>
        """
    }

    static var galleryResourceFixture: Bool { galleryInfoMode?.hasPrefix("resource-") == true }
    private enum GalleryResourceFixtureError: Error { case rejected }
    private static var galleryTorrentRequests = 0

    static func galleryTorrents(gid: Int64) async throws -> [TorrentInfo]? {
        guard enabled else { return nil }
        guard galleryResourceFixture, gid == galleryInfoChild.gid else { throw GalleryResourceFixtureError.rejected }
        galleryTorrentRequests += 1
        if galleryInfoMode == "resource-signed", galleryTorrentRequests == 1 {
            throw GalleryResourceFixtureError.rejected
        }
        return [.init(url: "https://fixture.invalid/atlas.torrent", name: "Field Atlas fixture", posted: "2025-05-06")]
    }

    private static var torrentFileRequests = 0
    /// The .torrent behind the fixture's list row. `resource-torrent`: the first request fails,
    /// later ones answer with a small bencoded file, each after a moment so the progress shows.
    static func torrentFile(_ url: URL) async throws -> Data {
        guard galleryInfoMode == "resource-torrent", url.absoluteString == "https://fixture.invalid/atlas.torrent"
        else { throw URLError(.notConnectedToInternet) }
        torrentFileRequests += 1
        try await Task.sleep(for: .seconds(3))
        if torrentFileRequests == 1 { throw URLError(.timedOut) }
        return Data("d8:announce32:https://fixture.invalid/announce4:infod6:lengthi42e4:name15:Field Atlas.zipee".utf8)
    }

    /// A previous run's saved torrent would answer before any request.
    private static func clearTorrentFolder() {
        try? FileManager.default.removeItem(at: TorrentDownloader.shared.directory)
    }

    static func galleryHathOptions(gid: Int64) throws -> ArchiveListResult? {
        guard enabled else { return nil }
        guard galleryInfoMode == "resource-signed", gid == galleryInfoChild.gid else { throw GalleryResourceFixtureError.rejected }
        return ArchiveListResult(paramOr: "fixture", archives: [("1280x", "1280 px · 14 MB")])
    }

    static func galleryArchiveOptions(gid: Int64) throws -> ArchiverData? {
        guard enabled else { return nil }
        guard galleryInfoMode == "resource-signed", gid == galleryInfoChild.gid else { throw GalleryResourceFixtureError.rejected }
        var data = ArchiverData()
        data.originalSize = "24 MB"
        data.originalCost = "12 GP"
        data.originalUrl = "https://fixture.invalid/archive-original"
        data.resampleSize = "14 MB"
        data.resampleCost = "6 GP"
        data.resampleUrl = "https://fixture.invalid/archive-resample"
        return data
    }

    private enum GalleryRatingFixtureError: Error { case requestFailed }
    private static var galleryRatingRequests = 0

    static func galleryRatingResponse(gid: Int64, rating: Float) async throws -> RateResult? {
        guard enabled else { return nil }
        guard gid == galleryInfoChild.gid, let galleryInfoMode else { throw GalleryRatingFixtureError.requestFailed }
        galleryRatingRequests += 1
        let count = galleryRatingRequests
        try await Task.sleep(for: .milliseconds(500))
        switch (galleryInfoMode, count, rating) {
        case ("rating-retry", 2, 2.5): return RateResult(rating: 4.18, ratingCount: 18)
        case ("rating-wide", 1, 1.0): return RateResult(rating: 3.93, ratingCount: 18)
        case ("rating-session", 1, _): return RateResult(rating: 3.81, ratingCount: 22)
        default: throw GalleryRatingFixtureError.requestFailed
        }
    }

    static var ratingSessionFixture: Bool { galleryInfoMode == "rating-session" }

    static func rotateRatingSession(gid: Int64, token: String) {
        guard ratingSessionFixture, gid == galleryInfoChild.gid, token == galleryInfoChild.token else { return }
        AccountProfileStore.shared.broadcastSessionChange()
        var updated = galleryInfoChild
        updated.rating = 3.75
        GalleryCache.shared.putDetail(.init(info: updated, apiUid: 42, apiKey: "replacement-fixture", ratingCount: 21))
    }

    static var detailSessionFixture: Bool { galleryInfoMode == "detail-session" }

    static func rotateDetailSession(gid: Int64, token: String) {
        guard detailSessionFixture, gid == galleryInfoChild.gid, token == galleryInfoChild.token else { return }
        if commentAuthFixture {
            switchDrawerMember(nil)
        } else {
            AccountProfileStore.shared.broadcastSessionChange()
        }
        var info = galleryInfoChild
        info.title = "Atlas in the New Session"
        GalleryCache.shared.putDetail(.init(info: info, comments: .init(comments: [
            .init(id: 709, user: "New session fixture", comment: "Current comments only")
        ])))
    }

    private static let galleryInfoChild = GalleryInfo(
        gid: 900010019001, token: "aabbccddee", title: "Field Atlas [Spring] & Sky+",
        titleJpn: "野外図鑑", thumb: coverSearchFixtureURL?.absoluteString, category: .misc, posted: "2025-05-06 07:08",
        uploader: "Fixture Botanist", rating: 4.25, pages: 24, favoriteName: "Field Notes"
    )
    private static let galleryInfoParent = GalleryInfo(
        gid: 900010019002, token: "112233aabb", title: "Original Atlas", pages: 18
    )

    private static let similarGalleryFixture: GalleryDetail? = {
        let mode = ProcessInfo.processInfo.environment["EH_FIXTURE_SIMILAR_GALLERY"]
        let gid: Int64, title: String, uploader: String?, artists: [String]
        switch mode {
        case "title":
            (gid, title, uploader, artists) = (900010018001, "[Circle] (Event) Atlas & Sky+ ch. 1-3 [ENG]", "Secondary Uploader", ["secondary artist"])
        case "artist":
            (gid, title, uploader, artists) = (900010018002, "{Group} ~Edition~", "Secondary Uploader", ["first artist", "second artist"])
        case "uploader":
            (gid, title, uploader, artists) = (900010018003, "(Event)", "Fallback Uploader", [])
        case "missing":
            (gid, title, uploader, artists) = (900010018004, "[Metadata only]", nil, [])
        default:
            return nil
        }
        return .init(info: .init(gid: gid, token: "fixture", title: title, titleJpn: "表示タイトル", uploader: uploader),
                     tags: [.init(groupName: "group", tags: ["not an artist"]), .init(groupName: "artist", tags: artists)])
    }()
    private static let secondLayoutGallery = GalleryInfo(
        gid: 900010000145, token: "fixture", title: "Second layout fixture", pages: 3
    )
    static let workspaceFixture = enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_WORKSPACES"] == "1"
    static let workspaceA = "artist:fixture first"
    static let workspaceB = "group:fixture second"
    static let workspaceCloudGid: Int64 = 900010010120
    static let workspaceLocalGid: Int64 = 900010010121

    static let cloud = GalleryInfo(gid: 900010000002, token: "fixture", title: "Synthetic Cloud Gallery", favoriteSlot: 0)

    private static let coldReaderMode = ProcessInfo.processInfo.environment["EH_FIXTURE_DIRECT_COLD"]
    private static let coldGallery = GalleryInfo(
        gid: 900010000030, token: "fixture", title: "First visit fixture", pages: 3
    )
    private static let missingCountGallery = GalleryInfo(
        gid: 900010000032, token: "fixture", title: "Missing page count fixture"
    )
    private static let previousGallery = GalleryInfo(
        gid: 900010000031, token: "fixture", title: "Previous visit fixture", pages: 3
    )

    private static func seedColdReader() {
        guard let mode = coldReaderMode else { return }
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "reader_tutorial_shown")
        defaults.set(true, forKey: "gallery_show_progress")
        if mode == "reset" || mode == "missing-reset" || mode == "scrolled-reset" {
            let gallery = mode == "missing-reset" ? missingCountGallery : coldGallery
            try? EhDatabase.shared.deleteHistory(gid: gallery.gid)
            try? EhDatabase.shared.deleteLocalFavorite(gid: gallery.gid)
            defaults.removeObject(forKey: "reading_progress_\(gallery.gid)")
            try? EhDatabase.shared.insertHistory(.init(gid: previousGallery.gid, token: previousGallery.token,
                                                       title: previousGallery.title ?? "", pages: 3, date: Date()))
            defaults.set(previousGallery.gid, forKey: "eh_last_reading_gid")
            defaults.set(Date().timeIntervalSince1970, forKey: "eh_last_reading_time")
            defaults.set(0, forKey: "reading_progress_\(previousGallery.gid)")
        }
        // Numbered images the fixture site serves for these galleries, with no download or detail record.
        SpiderDen.initialize()
        for index in 0..<3 {
            let path = coldReaderPage(index)
            let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 180)).image { context in
                UIColor.systemBlue.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 120, height: 180))
                String(index + 1).draw(at: CGPoint(x: 32, y: 50), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 42), .foregroundColor: UIColor.white
                ])
            }
            if let bytes = image.pngData() { try? bytes.write(to: path, options: .atomic) }
        }
    }

    nonisolated static func coldReaderPage(_ index: Int) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("cold-reader-page-\(index).png")
    }

    // MARK: - The page engine's network

    private(set) static var spiderSite: EhOfflineSpiderSite?

    /// Every queen of this session reads the fixture site instead of the network.
    static func installSpiderSite() {
        let site = EhOfflineSpiderSite(configuration: .init(
            syntheticGID: synthetic.gid,
            diskReader: diskReaderMode != nil,
            loadingMode: readsLoadingGalleryOnline ? readerLoadingMode : nil,
            previewRoute: previewRouteProbe,
            gridHandoff: gridReaderHandoffProbe,
            coldGalleries: coldReaderMode == nil ? [] : [coldGallery.gid, previousGallery.gid, missingCountGallery.gid],
            busyGallery: missingCountGallery.gid,
            coldPage: { coldReaderPage($0) }))
        spiderSite = site
        SpiderQueenRegistry.shared.setTransport { site.transport($0) }
    }

    // Keep this UI test independent of other synthetic scenarios on a reused simulator.
    private static var downloadSearchBase: Int64? {
        guard enabled, let input = ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_SEARCH"],
              UUID(uuidString: input) != nil, let offset = Int64(input.prefix(8), radix: 16) else { return nil }
        return 900020000000 + offset * 10
    }

    static var downloadSearchIDs: Set<Int64>? {
        downloadSearchBase.map { base in Set((0..<5).map { base + Int64($0) }) }
    }

    private static let orphanedDownloadLabel = ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_ORPHAN"]

    private static func seedDownloadSearch() async -> Bool {
        guard let base = downloadSearchBase else { return false }
        let manager = AppDownloadRuntime.manager
        let values: [(String, String?, [String])] = [
            ("Crown Match", nil, ["character:ice crown", "language:english"]),
            ("Crown Wrong Namespace", nil, ["artist:ice crown", "language:english"]),
            ("Crown Missing Language", nil, ["character:ice crown", "language:french"]),
            ("Crown Other Label", nil, ["character:ice crown", "language:english"]),
            ("Exact Title", "Joined", ["character:solar wing"])
        ]
        let data = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 24)).image { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 24))
        }.pngData()
        guard let data else { return false }
        try? EhDatabase.shared.insertDownloadLabel("Other Fixture Label")
        if ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_LABEL_RENAME"] == "1" {
            try? EhDatabase.shared.insertDownloadLabel("Reserved Fixture Label")
        }
        for (index, value) in values.enumerated() {
            let gid = base + Int64(index)
            let gallery = GalleryInfo(gid: gid, token: "fixture", title: value.0, titleJpn: value.1, pages: 1,
                                      simpleTags: index == 0 ? nil : value.2)
            if index == 0 {
                try? EhDatabase.shared.saveGalleryTags(gid: gid, groups: [
                    .init(groupName: "character", tags: ["ice crown"]),
                    .init(groupName: "language", tags: ["english"])
                ])
            }
            await manager.saveWhileReading(gallery: gallery, pageIndex: 0, data: data, extension: ".png")
            let label = index == 0 ? orphanedDownloadLabel : index == 3 ? "Other Fixture Label" : nil
            await manager.seedLegacyDownloadGroup(gid: gid, label: label)
            guard await manager.getDownloadedPageCount(gid: gid) == 1 else { return false }
        }
        return true
    }

    /// A relaunch inside one test keeps the drag switch and the download times a drag wrote.
    static var keepsDisplayOrder: Bool {
        ProcessInfo.processInfo.environment["EH_FIXTURE_KEEP_DISPLAY_ORDER"] == "1"
    }

    static var downloadPaginationFixture: Bool {
        enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_PAGINATION"] == "1"
    }

    static var downloadCoverRouteFixture: Bool {
        downloadPaginationFixture && ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_COVER_ROUTE"] == "1"
    }
    static let localDownloadCoverGID: Int64 = -900030000052

    static let downloadPaginationIDs: Range<Int64> = {
        let extra = ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_REORDER"] == "1" ? Int64(1) : 0
        return 900030000001..<(900030000502 + extra)
    }()

    static var downloadNotificationGID: Int64 {
        ["warm", "targeted-warm"].contains(ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_NOTIFICATION"] ?? "")
            ? 900030000294 : 900030000255
    }
    static var downloadNotificationTrigger: Bool {
        downloadPaginationFixture && ["warm", "targeted-warm"].contains(ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_NOTIFICATION"] ?? "")
    }

    private static func seedDownloadPagination() {
        AppSettings.shared.recentDownloadLabel = nil
        let wide = ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOADS_WIDE"] == "1"
        let reorder = ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_REORDER"] == "1"
        var seededDates: [Int64: Date] = [:]
        defer {
            // A cover drag rewrites these times; the next test starts from the seeded order.
            if !keepsDisplayOrder { try? EhDatabase.shared.updateDownloadDates(seededDates) }
        }
        for (offset, gid) in downloadPaginationIDs.enumerated() {
            let item = offset + 1
            let wideNeighbor = [51, 52, 53].contains(item)
            let title = "Pagination fixture \(item)"
            seededDates[gid] = Date(timeIntervalSince1970: 1_700_000_000 - Double(offset))
            // A relaunch that keeps the order keeps the times a drag wrote.
            let kept = wideNeighbor && keepsDisplayOrder ? (try? EhDatabase.shared.getDownload(gid: gid))?.date : nil
            if wide && item == 51 {
                seedRetainedDownloadFiles(for: .init(gid: gid, token: "fixture", title: title, pages: 1))
            }
            if wideNeighbor { try? EhDatabase.shared.deleteDownload(gid: gid) }
            guard (try? EhDatabase.shared.getDownload(gid: gid)) == nil else { continue }
            let state = wide && item == 52 ? DownloadManager.stateDownload
                : wide && !reorder && item == 53 ? DownloadManager.stateNone : DownloadManager.stateFinish
            try? EhDatabase.shared.insertDownload(.init(
                gid: gid, token: "fixture", title: title,
                pages: 1, state: state, date: kept ?? seededDates[gid]!
            ))
        }
    }

    private static let downloadGroupMoveFixture =
        ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_GROUP_MOVE"] == "1"

    private static let downloadShareFixtureBase: Int64? = {
        let raw = ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_SHARE_ID"]
        guard let raw, UUID(uuidString: raw) != nil,
              let part = Int64(raw.prefix(8), radix: 16) else { return nil }
        return 910_000_000_000 + part * 2
    }()

    private static var downloadSortCompletedID: Int64 {
        downloadShareFixtureBase ?? (downloadGroupMoveFixture ? 900010055030 : 900010000025)
    }

    private static var downloadSortPausedID: Int64 {
        if let base = downloadShareFixtureBase { return base + 1 }
        return downloadGroupMoveFixture ? 900010055031 : 900010000026
    }

    private nonisolated static let downloadBatchDeleteID: UUID? = {
        let environment = ProcessInfo.processInfo.environment
        guard environment["EH_OFFLINE_UI_FIXTURE"] == "1",
              let value = environment["EH_FIXTURE_DOWNLOAD_BATCH_DELETE"] else { return nil }
        return UUID(uuidString: value)
    }()

    nonisolated static let downloadBatchDeleteRoot = downloadBatchDeleteID.map {
        URL.temporaryDirectory.appendingPathComponent("download-batch-delete-" + $0.uuidString, isDirectory: true)
    }

    private nonisolated static let batchDeleteBase: Int64? = downloadBatchDeleteID.flatMap {
        // Disjoint from the other fixture ID ranges, including the generated share seeds.
        Int64($0.uuidString.prefix(8), radix: 16).map { 950_000_000_000 + $0 * 3 }
    }

    nonisolated static var downloadBatchBlockedRemovalGID: Int64? {
        ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_BATCH_DELETE_FAIL"] == "1" ? batchDeleteBase : nil
    }

    private static var batchDeleteItems: [GalleryInfo]? {
        guard let base = batchDeleteBase else { return nil }
        return ["First", "Second", "Keep"].enumerated().map { index, name in
            GalleryInfo(gid: base + Int64(index), token: "fixture", title: "Batch deletion " + name, pages: 2)
        }
    }

    static var downloadSortIDs: Set<Int64>? {
        if let batchDeleteItems { return Set(batchDeleteItems.map(\.gid)) }
        guard enabled, ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_SORT"] == "1" else { return nil }
        return [downloadSortCompletedID, downloadSortPausedID]
    }

    static var downloadSortArchiveTitle: String? {
        guard downloadSortIDs != nil,
              let id = ProcessInfo.processInfo.environment["EH_FIXTURE_IMAGE_ARCHIVE"],
              UUID(uuidString: id) != nil else { return nil }
        return "image-fixture-" + id
    }

    private static let favoriteConflictEnabled =
        ProcessInfo.processInfo.environment["EH_FIXTURE_FAVORITE_DOWNLOAD_CONFLICT"] == "1"
    private static let retainedFavorite = GalleryInfo(gid: 900010000110, token: "fixture",
                                                      title: "Retained favorite fixture", pages: 1, favoriteSlot: 0)
    private static let cleanFavorite = GalleryInfo(gid: 900010000111, token: "fixture",
                                                   title: "Clean favorite fixture", pages: 1, favoriteSlot: 0)

    private static let fastLibraryFixture =
        ProcessInfo.processInfo.environment["EH_FIXTURE_FAST_LIBRARY"] == "1"
    private static let fastLibraryCount = 24

    private static func fastLibraryGallery(index: Int, source: String, base: Int64) -> GalleryInfo {
        .init(gid: base + Int64(index), token: "fixture", title: "\(source) route item \(index)",
              category: .manga, pages: 3)
    }

    /// The detail "network" answers for the fast-library galleries. Seeding them into the detail
    /// cache instead overfilled it (72 details, room for 50): evicted ones failed to load.
    private static func fastLibraryGallery(gid: Int64) -> GalleryInfo? {
        guard fastLibraryFixture else { return nil }
        for (source, base) in [("History", Int64(900010020000)), ("Local Favorite", 900010021000),
                               ("Cloud Favorite", 900010022000)] {
            let index = gid - base
            if (0..<Int64(fastLibraryCount)).contains(index) {
                return fastLibraryGallery(index: Int(index), source: source, base: base)
            }
        }
        return nil
    }

    private static let historyTagFixtureEnabled =
        ProcessInfo.processInfo.environment["EH_FIXTURE_HISTORY_TAG"] == "1"
    private static let historyTag = "route fixture"
    private static let historyGallery = GalleryInfo(
        gid: 900010000008, token: "fixture", title: "Synthetic tag history item"
    )
    private static let historyTagResult = GalleryInfo(
        gid: 900010000009, token: "fixture", title: "Synthetic history tag result"
    )

    static let detailCardWidthFixture =
        enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_DETAIL_CARD_WIDTH"] == "1"

    private static let galleryFilterMode = ProcessInfo.processInfo.environment["EH_FIXTURE_GALLERY_FILTER"]
    private static let filterFixtureRule = "artist:field map fixture"
    private static let filterFixtureGallery = GalleryInfo(
        gid: 900010026001, token: "fixture", title: "Filterable Atlas", pages: 3,
        simpleTags: [filterFixtureRule]
    )
    private static let filterFixtureOther = GalleryInfo(
        gid: 900010026002, token: "fixture", title: "Unrelated Trail Guide", pages: 3
    )

    private static func seedGalleryFilterFlow() {
        guard let galleryFilterMode else { return }
        let database = EhDatabase.shared
        let fixtureRules = (try? database.getAllFilters())?.filter { $0.text == filterFixtureRule } ?? []
        for id in fixtureRules.compactMap(\.id) { try? database.deleteFilter(id: id) }
        if galleryFilterMode == "paging" {
            try? database.insertFilter(.init(mode: 2, text: filterFixtureRule))
        }
        GalleryCache.shared.putDetail(.init(info: filterFixtureGallery,
            tags: [.init(groupName: "artist", tags: ["field map fixture"])]))
    }

    private static func seedAvatarInputs() {
        guard let id = avatarFileFixtureID,
              ProcessInfo.processInfo.environment["EH_FIXTURE_AVATAR_REOPEN"] != "1",
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }
        let folder = documents.appendingPathComponent("00-Avatar-QA-" + String(id.uuidString.prefix(8)), isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = CGSize(width: 640, height: 320)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let good = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor(red: 0.97, green: 0.16, blue: 0.32, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        try? good.write(to: folder.appendingPathComponent("avatar-01-valid.png"), options: .atomic)
        try? Data([0x89, 0x50, 0x4e, 0x47, 0x00])
            .write(to: folder.appendingPathComponent("avatar-02-broken.png"), options: .atomic)
    }

    static func seed() {
        EhFixtureAutoScroll.startIfAsked()
        EhFixtureAutoNavigate.startIfAsked()
        if placeholderCovers { URLCache.shared.removeAllCachedResponses() }
        seedAvatarInputs()
        if galleryInfoMode == "resource-torrent" { clearTorrentFolder() }
        CrashLogRecorder.apply(enabled: AppSettings.shared.saveCrashLog)
        // Every synthetic session starts unlocked so a failed rotation UI
        // assertion cannot leave the next test stuck in the previous lock.
        UserDefaults.standard.set(0, forKey: "screen_rotation")
        // A test passes a fresh EH_FIXTURE_READER_DEFAULTS token: its first launch starts from the
        // reader's defaults, and relaunches with the same token keep what the test changed.
        if let token = ProcessInfo.processInfo.environment["EH_FIXTURE_READER_DEFAULTS"],
           UserDefaults.standard.string(forKey: "eh_fixture_reader_defaults_token") != token {
            for key in ["reading_direction", "page_scaling", "start_position", "reading_fullscreen",
                        "gallery_show_clock", "gallery_show_progress", "gallery_show_battery",
                        "show_page_interval", "volume_page", "reverse_volume_page", "keep_screen_on",
                        "custom_screen_lightness", "screen_lightness", "color_filter", "auto_page_interval"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            UserDefaults.standard.set(token, forKey: "eh_fixture_reader_defaults_token")
        }
        // The library's first-run coach marks block every touch; only tests that ask see them.
        let showsGuides = ProcessInfo.processInfo.environment["EH_FIXTURE_LIBRARY_GUIDES"] == "1"
        for key in EhLibraryGuide.allCases.map(\.rawValue) {
            UserDefaults.standard.set(showsGuides, forKey: key)
        }
        // The gallery list's 书签栏 guide and the drawer's 读我 tip, likewise only on request.
        UserDefaults.standard.set(ProcessInfo.processInfo.environment["EH_FIXTURE_QUICK_SEARCH_GUIDE"] == "1",
                                  forKey: "guide_quick_search")
        UserDefaults.standard.set(ProcessInfo.processInfo.environment["EH_FIXTURE_QUICK_SEARCH_TIP"] == "1",
                                  forKey: "quick_search_tip")
        seedStartupSite()
        seedGalleryFilterFlow()
        seedImageSearchFlow()
        if reauthenticationFlow {
            AppSettings.shared.showWarning = false
            AppSettings.shared.enableSecurity = false
            AppSettings.shared.skipSignIn = false
            AppSettings.shared.hasSelectedSite = true
            AppSettings.shared.gallerySite = .exHentai
            drawerMember = "970021"
        }
        seedDrawerBackdropSample()
        if !keepsDisplayOrder {
            UserDefaults.standard.removeObject(forKey: DownloadCoverDrag.enabledKey)
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_THEME_LIGHT"] == "1" {
            AppSettings.shared.theme = 1
        }
        if detailCardWidthFixture {
            UserDefaults.standard.set(0, forKey: AppSettings.detailCardWidthKey)
        }
        if let value = ProcessInfo.processInfo.environment["EH_FIXTURE_PREVIEW_THUMB_SIZE"].flatMap(Int.init),
           (0...2).contains(value) {
            AppSettings.shared.thumbSize = value
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_DELETE_CONFIRMATION"] == "1" ||
            downloadGroupMoveFixture || downloadShareFixtureBase != nil || downloadBatchDeleteID != nil {
            AppSettings.shared.recentDownloadLabel = nil
        }
        if downloadGroupMoveFixture {
            try? DownloadLabelCatalog.shared.create("Batch move fixture group")
        }
        if downloadPaginationFixture { seedDownloadPagination() }
        if downloadCoverRouteFixture {
            let regular = GalleryInfo(gid: 900030000051, token: "fixture", title: "Pagination fixture 51", pages: 1)
            let local = GalleryInfo(gid: localDownloadCoverGID, token: "offline-import-v1",
                                    title: "Local cover fixture", pages: 1)
            seedRetainedDownloadFiles(for: local)
            try? EhDatabase.shared.insertDownload(.init(gid: local.gid, token: local.token, title: local.bestTitle,
                pages: 1, state: DownloadManager.stateFinish, date: Date(timeIntervalSince1970: 1_700_000_000 - 51)))
            GalleryCache.shared.putDetail(.init(info: regular))
        }
        if downloadPaginationFixture {
            switch ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_NOTIFICATION"] {
            case "cold":
                DownloadNotificationInbox.shared.receive(category: "DOWNLOADING", userInfo: ["gid": downloadNotificationGID])
            case "completed":
                DownloadNotificationInbox.shared.receive(category: "DOWNLOADED", userInfo: ["action": "open_downloads"])
            case "removed":
                DownloadNotificationInbox.shared.receive(category: "DOWNLOADING", userInfo: ["gid": Int64.max])
            default:
                break
            }
        }

        if downloadSearchIDs != nil {
            if orphanedDownloadLabel != nil {
                if ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_SEARCH_REOPEN"] != "1" {
                    AppSettings.shared.recentDownloadLabel = "Missing Legacy Selection"
                    AppSettings.shared.defaultDownloadLabel = "Missing Legacy Selection"
                    AppSettings.shared.hasDefaultDownloadLabel = true
                }
            } else {
                AppSettings.shared.recentDownloadLabel = nil
            }
            UserDefaults.standard.set([], forKey: "ehSearchHistory")
        }
        if advancedLinkFixture {
            GalleryCache.shared.putDetail(.init(info: .init(
                gid: 900010015101, token: "a1b2c3d4e5", title: "Direct link fixture", pages: 20
            )))
            GalleryCache.shared.putDetail(.init(info: .init(
                gid: 900010015102, token: "e5d4c3b2a1", title: "Resolved link fixture", pages: 20
            )))
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_ADVANCED_DRAFT"] == "1" {
            UserDefaults.standard.set(["draft-kept l:\"english$\"", "draft-remove", "unrelated-history", "l:\"english$\" ice"], forKey: "ehSearchHistory")
        }

        if ProcessInfo.processInfo.environment["EH_FIXTURE_QUICK_SEARCH_ORDER"] == "1" {
            let database = EhDatabase.shared
            let names = ["Order Fixture One", "Order Fixture Two", "Order Fixture Three"]
            let existing = (try? database.getAllQuickSearches()) ?? []
            try? database.deleteQuickSearches(ids: existing.filter { names.contains($0.name ?? "") }.compactMap(\.id))
            for (index, name) in names.enumerated() {
                var row = QuickSearchRecord(name: name, keyword: "neutral \(index)",
                                            date: Date(timeIntervalSince1970: Double(index)))
                // Fixtures only: put the three test rows above prior test saves.
                row.sortPosition = index - 3
                try? database.insertQuickSearch(row)
            }
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_READING_FILTER"] == "1" {
            AppSettings.shared.colorFilter = true
            AppSettings.shared.colorFilterColor = 0x80112233
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_SETTINGS_BACKUP"] == "1" {
            // Set a typed preference rather than a UserDefaults argument string.
            AppSettings.shared.historyInfoSize = 731
            AppSettings.shared.colorFilterColor = 0x80112233
        }
        if let id = ProcessInfo.processInfo.environment["EH_FIXTURE_SETTINGS_FILE"],
           UUID(uuidString: id) != nil,
           let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            AppSettings.shared.downloadListPagination = false
            AppSettings.shared.downloadPageSize = 50
            removeOldImageFixtures(in: documents, prefix: "settings-fixture-", extension: "json")
            let file = documents.appendingPathComponent("settings-fixture-" + id + ".json")
            try? Data(#"{"download_list_pagination":true,"download_page_size":100,"read_cache_size":40}"#.utf8)
                .write(to: file, options: .atomic)
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_READ_CACHE_CLEAR_FAILURE"] == "1" {
            seedBlockedReadingCache()
        } else if ProcessInfo.processInfo.environment["EH_FIXTURE_READ_CACHE_LIMIT"] == "1" {
            seedReadingCacheLimit()
        }
        seedColdReader()
        if downloadMaintenanceRoot != nil { seedRetainedDownloadFiles(for: maintenanceGallery(later: false)) }
        seedInvalidDownload()
        AppSettings.shared.recentFavCat = -1
        AppSettings.shared.defaultFavSlot = -1
        let fixturePage = ProcessInfo.processInfo.environment["EH_FIXTURE_LAUNCH_PAGE"].flatMap(Int.init) ?? 0
        AppSettings.shared.launchPage = (0...6).contains(fixturePage) ? fixturePage : 0
        try? EhDatabase.shared.deleteLocalFavorite(gid: synthetic.gid)
        // The comment blacklist outlives a launch; only a test that checks that keeps it.
        if ProcessInfo.processInfo.environment["EH_FIXTURE_KEEP_BLACKLIST"] != "1" {
            for record in (try? EhDatabase.shared.getAllBlackList()) ?? []
            where record.badgayname.hasPrefix("Fixture ") {
                if let id = record.id { try? EhDatabase.shared.deleteBlackList(id: id) }
            }
        }
        try? EhDatabase.shared.deleteLocalFavorite(gid: cloud.gid)
        if deepReaderDirectory {
            GalleryCache.shared.putDetail(.init(info: synthetic, previewPages: 5, previewSet: directoryPreviews(batch: 0)))
        } else if ProcessInfo.processInfo.environment["EH_FIXTURE_STATIC_PREVIEWS"] == "1" {
            let previews = (0..<3).map { position in
                LargePreview(position: position, imageUrl: previewFixtureURL(position).absoluteString)
            }
            GalleryCache.shared.putDetail(.init(info: synthetic, previewPages: 1, previewSet: .large(previews)))
        } else if ProcessInfo.processInfo.environment["EH_FIXTURE_RICH_DETAIL"] == "1" {
            GalleryCache.shared.putDetail(richDetail())
        } else if ProcessInfo.processInfo.environment["EH_FIXTURE_LONG_DETAIL_TAGS"] == "1" {
            let longTag = String(repeating: "fixture long tag ", count: 8) + "end"
            let tags = ["fixture before long tag", longTag, "fixture after long tag"]
                + (1...20).map { "fixture tag \($0)" }
            GalleryCache.shared.putDetail(.init(info: synthetic, tags: [.init(groupName: "artist", tags: tags)]))
        } else if commentsRefreshFixture(gid: synthetic.gid) {
            GalleryCache.shared.putDetail(.init(info: synthetic, comments: .init(
                comments: [allFixtureComments.comments[0]], hasMore: true
            )))
        } else {
            GalleryCache.shared.putDetail(.init(info: synthetic))
        }
        if let similarGalleryFixture { GalleryCache.shared.putDetail(similarGalleryFixture) }
        if let galleryInfoMode {
            seedCoverSearch()
            let parentLink = galleryInfoMode == "unsafe"
                ? "https://fixture.invalid/g/900010019002/112233aabb/"
                : "https://e-hentai.org/g/900010019002/112233aabb/"
            let authorized = ["rating-retry", "rating-wide", "rating-session", "resource-signed"].contains(galleryInfoMode)
            let noTorrents = galleryInfoMode == "resource-empty"
            GalleryCache.shared.putDetail(.init(info: galleryInfoChild,
                apiUid: authorized ? 12 : -1, apiKey: authorized ? "fixture" : "",
                torrentCount: noTorrents ? 0 : 2,
                torrentUrl: noTorrents ? nil : "https://e-hentai.org/gallerytorrents.php?gid=900010019001&token=aabbccddee",
                archiveUrl: galleryResourceFixture ? "https://fixture.invalid/archiver.php" : nil,
                parent: parentLink, visible: "Yes", language: "Japanese", size: "12.50 MB",
                favoriteCount: 6, isFavorited: true, ratingCount: 17,
                comments: detailSessionFixture ? .init(comments: [
                    .init(id: 708, user: "Old session fixture", comment: "Old comments only")
                ]) : .init(),
                newVersions: seedGalleryVersions()))
            GalleryCache.shared.putDetail(.init(info: galleryInfoParent))
        }
        GalleryCache.shared.putDetail(.init(info: cloud, isFavorited: true))
        if ProcessInfo.processInfo.environment["EH_FIXTURE_LIST_PRESENTATION"] == "1" {
            GalleryCache.shared.putDetail(.init(info: secondLayoutGallery))
        }
        for offset in 0..<12 {
            let gid = 900010019000 + Int64(offset)
            if ProcessInfo.processInfo.environment["EH_FIXTURE_HISTORY_WIDE"] == "1" {
                let record = HistoryRecord(gid: gid, token: "fixture",
                    title: "Wide history fixture \(offset)",
                    thumb: detailCardWidthFixture ? coverPreviewFixtureURL.absoluteString : nil,
                    category: EhCategory.manga.rawValue,
                    posted: "2026-12-01", uploader: "Neutral Uploader \(offset)", rating: 4,
                    simpleLanguage: "EN", pages: 3,
                    date: Date().addingTimeInterval(-Double(offset + 1)))
                try? EhDatabase.shared.insertHistory(record)
                GalleryCache.shared.putDetail(.init(info: record.toGalleryInfo()))
            } else {
                try? EhDatabase.shared.deleteHistory(gid: gid)
            }
        }
        let libraryMarker = "eh_offline_fast_library_seeded"
        if fastLibraryFixture || UserDefaults.standard.bool(forKey: libraryMarker) {
            for index in 0..<fastLibraryCount {
                let history = fastLibraryGallery(index: index, source: "History", base: 900010020000)
                let local = fastLibraryGallery(index: index, source: "Local Favorite", base: 900010021000)
                if fastLibraryFixture {
                    let date = Date().addingTimeInterval(-Double(index + 1))
                    try? EhDatabase.shared.insertHistory(.init(gid: history.gid, token: history.token,
                                                                title: history.bestTitle, pages: history.pages,
                                                                date: date))
                    try? EhDatabase.shared.insertLocalFavorite(.init(gid: local.gid, token: local.token,
                                                                      title: local.bestTitle, pages: local.pages,
                                                                      date: date))
                } else {
                    try? EhDatabase.shared.deleteHistory(gid: history.gid)
                    try? EhDatabase.shared.deleteLocalFavorite(gid: local.gid)
                }
            }
            UserDefaults.standard.set(fastLibraryFixture, forKey: libraryMarker)
        }
        let searchHistoryFixture = ProcessInfo.processInfo.environment["EH_FIXTURE_HISTORY_SEARCH"] == "1"
        let historySearchRecords = [
            HistoryRecord(gid: 900010055001, token: "fixture", title: "History search willow",
                          titleJpn: "Yanagi fixture", uploader: "Uploader cedar", pages: 3),
            HistoryRecord(gid: 900010055002, token: "fixture", title: "History search pine",
                          titleJpn: "Matsu fixture", uploader: "Uploader maple", pages: 3)
        ]
        for record in historySearchRecords {
            if searchHistoryFixture {
                try? EhDatabase.shared.insertHistory(record)
            } else {
                try? EhDatabase.shared.deleteHistory(gid: record.gid)
            }
        }
        let entryGroupFixture = ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_ENTRY_GROUP"] == "1"
        if entryGroupFixture {
            let catalog = DownloadLabelCatalog.shared
            catalog.setDefault(.ask)
            try? catalog.create("Fixture Download Group")
        }
        let entryHistoryFixture = ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_ENTRY_HISTORY"] == "1"
        if entryHistoryFixture { AppSettings.shared.defaultDownloadQuality = .auto }
        // Zero pages deliberately exercises the queue without launching image workers.
        for (offset, title) in ["Group fixture detail entry", "Group fixture history entry"].enumerated() {
            let gallery = GalleryInfo(gid: 900010055020 + Int64(offset), token: "fixture", title: title)
            try? EhDatabase.shared.deleteDownload(gid: gallery.gid)
            if entryHistoryFixture {
                try? EhDatabase.shared.insertHistory(.init(gid: gallery.gid, token: gallery.token,
                    title: title, date: Date().addingTimeInterval(TimeInterval(-offset))))
                GalleryCache.shared.putDetail(.init(info: gallery))
            } else {
                try? EhDatabase.shared.deleteHistory(gid: gallery.gid)
            }
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_NETWORK_TEST"] == "1" {
            for gallery in [historyGallery, historyTagResult] {
                try? EhDatabase.shared.deleteDownload(gid: gallery.gid)
            }
        }
        if historyTagFixtureEnabled {
            try? EhDatabase.shared.insertHistory(.init(gid: historyGallery.gid, token: historyGallery.token,
                                                       title: historyGallery.title ?? "", date: Date()))
            GalleryCache.shared.putDetail(.init(info: historyGallery,
                                                 tags: [.init(groupName: "artist", tags: [historyTag])]))
            var matching = HistoryRecord(gid: historyTagResult.gid, token: historyTagResult.token,
                                         title: historyTagResult.bestTitle, date: Date().addingTimeInterval(-60))
            matching.simpleTags = ["a:\(historyTag)"]
            try? EhDatabase.shared.insertHistory(matching)
            // A record older fixture runs left for the retired History-scoped tag search.
            try? EhDatabase.shared.deleteHistory(gid: 990001417)
            GalleryCache.shared.putDetail(.init(info: historyTagResult))
        } else {
            try? EhDatabase.shared.deleteHistory(gid: historyTagResult.gid)
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_RETAINED_DOWNLOAD"] == "1" {
            seedRetainedDownload()
        }
        for gallery in [retainedFavorite, cleanFavorite] {
            try? EhDatabase.shared.deleteLocalFavorite(gid: gallery.gid)
            if favoriteConflictEnabled {
                try? EhDatabase.shared.deleteDownload(gid: gallery.gid)
                try? EhDatabase.shared.insertLocalFavorite(
                    .init(gid: gallery.gid, token: gallery.token, title: gallery.bestTitle, pages: gallery.pages)
                )
            }
        }
        if favoriteConflictEnabled { seedRetainedDownloadFiles(for: retainedFavorite) }
        try? EhDatabase.shared.deleteLocalFavorite(gid: workspaceLocalGid)
        if workspaceFixture {
            var local = LocalFavoriteRecord(gid: workspaceLocalGid, token: "fixture", title: "Workspace local favorite")
            local.simpleTags = [workspaceA, workspaceB]
            try? EhDatabase.shared.insertLocalFavorite(local)
            // Android favorites cards carry no tags: a tag search starts from the gallery's detail.
            GalleryCache.shared.putDetail(.init(
                info: .init(gid: workspaceCloudGid, token: "fixture", title: "Workspace cloud origin",
                            simpleTags: [workspaceA, workspaceB], favoriteSlot: 0),
                tags: [.init(groupName: "artist", tags: ["fixture first"]),
                       .init(groupName: "group", tags: ["fixture second"])]))
        }
        if let identifier = ProcessInfo.processInfo.environment["EH_FIXTURE_IMAGE_FOLDER"],
           UUID(uuidString: identifier) != nil {
            seedImageFolder(identifier: identifier)
        }
        if let identifier = ProcessInfo.processInfo.environment["EH_FIXTURE_IMAGE_ARCHIVE"],
           UUID(uuidString: identifier) != nil {
            seedImageArchive(identifier: identifier)
            // `EH_FIXTURE_OPEN_ARCHIVE=1`: the seeded CBZ arrives as if another app opened it
            // in EhViewer (onOpenURL).
            if ProcessInfo.processInfo.environment["EH_FIXTURE_OPEN_ARCHIVE"] == "1",
               ProcessInfo.processInfo.environment["EH_FIXTURE_IMAGE_ARCHIVE_CHUNKS"] == nil,
               let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                IncomingArchiveInbox.shared.submit(documents.appendingPathComponent("image-fixture-" + identifier + ".cbz"))
            }
        }
        if let identifier = ProcessInfo.processInfo.environment["EH_FIXTURE_IMPORT"],
           UUID(uuidString: identifier) != nil {
            seedImportScenario(identifier: identifier)
        }
    }

    private static let blockedCacheMarker = Data("offline cache path obstruction".utf8)

    private static func seedBlockedReadingCache() {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("spider_image")
        do {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
            try blockedCacheMarker.write(to: directory)
            SpiderDen.initialize()
        } catch {
            print("[OfflineFixture] Failed to obstruct the reading cache: \(error)")
        }
    }

    private static func seedReadingCacheLimit() {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("spider_image", isDirectory: true)
        do {
            if (try? Data(contentsOf: directory)) == blockedCacheMarker {
                try FileManager.default.removeItem(at: directory)
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("fixture-live-cache-limit")
            try Data().write(to: file, options: .atomic)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 41 * 1024 * 1024)
            AppSettings.shared.readCacheSize = 80
            SpiderDen.initialize()
        } catch {
            print("[OfflineFixture] Failed to seed cache limit: \(error)")
        }
    }

    private nonisolated static let downloadMaintenanceID: UUID? = {
        let environment = ProcessInfo.processInfo.environment
        guard environment["EH_OFFLINE_UI_FIXTURE"] == "1", let value = environment["EH_FIXTURE_DOWNLOAD_MAINTENANCE"]
        else { return nil }
        return UUID(uuidString: value)
    }()

    nonisolated static let downloadMaintenanceRoot = downloadMaintenanceID.map {
        URL.temporaryDirectory.appendingPathComponent("download-maintenance-" + $0.uuidString, isDirectory: true)
    }

    private static func maintenanceGallery(later: Bool) -> GalleryInfo {
        let suffix = downloadMaintenanceID.map { String($0.uuidString.prefix(8)) } ?? "00000000"
        let offset = Int64(suffix, radix: 16) ?? 0
        return GalleryInfo(gid: 930000000000 + offset * 2 + (later ? 1 : 0), token: "fixture",
                           title: "\(later ? "Later" : "Earlier") maintenance fixture \(suffix)", pages: 1)
    }

    static func stageDownloadAfterMaintenancePreview() {
        guard downloadMaintenanceRoot != nil else { return }
        let gallery = maintenanceGallery(later: true)
        seedRetainedDownloadFiles(for: gallery)
        GalleryCache.shared.putDetail(.init(info: gallery))
    }

    private static func seedRetainedDownload() {
        let gallery = GalleryInfo(gid: 900010000109, token: "fixture", title: "Retained quality fixture", pages: 1)
        seedRetainedDownloadFiles(for: gallery)
        try? EhDatabase.shared.insertHistory(.init(gid: gallery.gid, token: gallery.token,
                                                   title: gallery.bestTitle, pages: gallery.pages, date: Date()))
        GalleryCache.shared.putDetail(.init(info: gallery))
    }

    private static func seedRetainedDownloadFiles(for gallery: GalleryInfo) {
        let directory = AppDownloadRuntime.manager.galleryDirectory(gid: gallery.gid, title: gallery.bestTitle)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 96)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 96))
        }
        try? EhDatabase.shared.deleteDownload(gid: gallery.gid)
        try? SpiderInfoFile.write(.init(gid: gallery.gid, token: gallery.token, pages: gallery.pages), to: directory)
        try? image.pngData()?.write(to: directory.appendingPathComponent("00000001.png"), options: .atomic)

    }

    /// EH_FIXTURE_INVALID_DOWNLOAD=<uuid>: a registered, "finished" two-page download with one
    /// page on disk, and an empty gallery folder, for 清空无效的下载项. Returns the title.
    @discardableResult
    static func seedInvalidDownload() -> String? {
        guard let value = ProcessInfo.processInfo.environment["EH_FIXTURE_INVALID_DOWNLOAD"] else { return nil }
        let suffix = String(value.prefix(8))
        let offset = Int64(suffix, radix: 16) ?? 0
        let gallery = GalleryInfo(gid: 940000000000 + offset * 2, token: "fixture",
                                  title: "Invalid download fixture \(suffix)", pages: 2)
        // The files first: that helper also drops any record of the gallery.
        seedRetainedDownloadFiles(for: gallery)
        try? EhDatabase.shared.insertDownload(.init(gid: gallery.gid, token: gallery.token, title: gallery.bestTitle,
                                                    pages: gallery.pages, state: 3))
        let empty = AppDownloadRuntime.manager.galleryDirectory(gid: gallery.gid + 1, title: "Empty fixture \(suffix)")
        try? FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        return gallery.bestTitle
    }

    private static let coverPreviewFixtureURL = URL(string: "https://eh-offline-fixture.invalid/portrait-cover.png")!

    static func coverImageData(for url: URL) -> Data? {
        if deepReaderDirectory,
           url.host == "reader-directory-fixture.invalid",
           let page = Int(url.lastPathComponent),
           (0..<40).contains(page) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            if ProcessInfo.processInfo.environment["EH_FIXTURE_PREVIEW_ASPECT"] == "1", page < 3 {
                let size = CGSize(width: [150, 55, 80][page], height: 100)
                let bounds = CGRect(origin: .zero, size: size)
                return UIGraphicsImageRenderer(size: size, format: format).pngData { ctx in
                    [UIColor.cyan, .green, .blue][page].setFill()
                    ctx.fill(bounds)
                    if page == 1 {
                        UIColor.red.setFill()
                        ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: 6))
                    }
                }
            }
            return UIGraphicsImageRenderer(size: CGSize(width: 120, height: 180), format: format).pngData { ctx in
                [UIColor.systemRed, .systemGreen, .systemBlue][page % 3].setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 180))
                String(page + 1).draw(at: CGPoint(x: 22, y: 52), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 48), .foregroundColor: UIColor.white
                ])
            }
        }
        if placeholderCovers, let placeholder = placeholderCoverPNG(for: url) { return placeholder }
        guard enabled, (galleryInfoMode == "cover-search-missing" && url == coverSearchFixtureURL)
                || (ProcessInfo.processInfo.environment["EH_FIXTURE_DETAIL_COVER"] == "1"
                    && url == coverPreviewFixtureURL) else { return nil }
        return coverSearchPNG(width: 120)
    }

    private static func imageWidth(_ data: Data) -> Int? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        return properties[kCGImagePropertyPixelWidth] as? Int
    }

    private static func coverSearchPNG(width: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: 200), format: format).pngData { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: 200))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 20, y: 25, width: 80, height: 150))
        }
    }

    // MARK: Image search (SearchLayout SEARCH_MODE_IMAGE)

    /// `EH_FIXTURE_IMAGE_SEARCH=1`: 选择图片 picks a synthetic JPEG instead of opening the system
    /// picker, and the upload answers from here.
    static let imageSearchFixture = enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_IMAGE_SEARCH"] == "1"

    static let imageSearchGID: Int64 = 900010031001

    /// The simulator keeps the database between launches: the result gallery starts with no
    /// download and no history row, so adding it always registers and records afresh.
    private static func seedImageSearchFlow() {
        guard imageSearchFixture else { return }
        let database = EhDatabase.shared
        try? database.deleteDownload(gid: imageSearchGID)
        try? database.removeDownloadDirname(gid: imageSearchGID)
        try? database.deleteHistory(gid: imageSearchGID)
    }

    static func imageSearchPick() -> PickedSearchImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 220), format: format).jpegData(
            withCompressionQuality: 0.9) { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 220))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 30, y: 40, width: 100, height: 140))
        }
        return PickedSearchImage.prepare(jpeg)
    }

    /// One synthetic match whose title spells out what was uploaded: the options sent and
    /// whether `sfile` was the picked JPEG under a .jpg name.
    static func imageSearchResponse(_ query: ImageSearchQuery) async throws -> GalleryListResult {
        try await Task.sleep(for: .milliseconds(300))
        let request = try EhRequestBuilder.imageSearch(
            imageData: query.imageData, filename: query.filename, useSimilarity: query.useSimilarity,
            onlyCovers: query.onlyCovers, searchExpunged: query.showExpunged, site: AppSettings.shared.gallerySite)
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        func flag(_ name: String) -> String { body.contains("name=\"\(name)\"") ? "1" : "0" }
        let jpeg = query.imageData.starts(with: [0xff, 0xd8, 0xff]) && body.contains("filename=\"image.jpg\"")
        let title = "Image match uss=\(flag("fs_similar")) osc=\(flag("fs_covers")) se=\(flag("fs_exp")) jpeg=\(jpeg ? 1 : 0)"
        return GalleryListResult(galleries: [GalleryInfo(gid: imageSearchGID, token: "fixture", title: title, pages: 12,
                                                          simpleTags: ["artist:image match artist"])],
                                 pages: -1)
    }

    // MARK: Top lists (EhTopListScene)

    /// A synthetic toplist.php overview: `.ido` holds the seven lists at odd children, each
    /// with its four period tables (all time, past year, past month, yesterday) after a title.
    /// The gallery list links its entries to galleries; the others name uploaders.
    static func topListDetail() async throws -> TopListDetail {
        try await Task.sleep(for: .milliseconds(200))
        let periods = ["All-Time", "Past Year", "Past Month", "Yesterday"]
        var html = "<div class=\"ido\"><h1>Toplists</h1>"
        for list in 0..<7 {
            html += "<div>"
            html += "<h2>List \(list)</h2>"
            for (column, period) in periods.enumerated() {
                html += "<div><table>"
                for row in 0..<3 {
                    let text = "L\(list) \(period) #\(row + 1)"
                    let href = list == 0
                        ? "https://e-hentai.org/g/\(900010040000 + list * 100 + column * 10 + row)/abcdef0123/"
                        : "https://e-hentai.org/uploader/fixture\(list)\(column)\(row)"
                    html += "<tr><td class=\"tun\"><a href=\"\(href)\">\(text)</a></td></tr>"
                }
                html += "</table></div>"
            }
            html += "</div><div></div>"
        }
        html += "</div>"
        return try GalleryListParser.parseTopList(html)
    }

    static func previewFixtureURL(_ index: Int) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("static-preview-fixture-\(index).png")
    }

    static func interceptPreview(_ url: URL) -> Bool {
        enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_STATIC_PREVIEWS"] == "1"
            && (0..<3).contains { previewFixtureURL($0) == url }
    }

    static func commentsFixture(gid: Int64) -> Bool {
        enabled && gid == synthetic.gid && ProcessInfo.processInfo.environment["EH_FIXTURE_COMMENTS"] == "1"
    }

    static func commentsRefreshFixture(gid: Int64) -> Bool {
        enabled && gid == synthetic.gid && ProcessInfo.processInfo.environment["EH_FIXTURE_COMMENTS"] == "refresh"
    }

    enum CommentFixtureError: Error { case rejected }

    /// `EH_FIXTURE_COMMENT_FAILURES=1`: loading all comments and fetching a comment's
    /// editable text both fail.
    static func commentFailure(gid: Int64) throws {
        guard enabled, gid == synthetic.gid,
              ProcessInfo.processInfo.environment["EH_FIXTURE_COMMENT_FAILURES"] == "1" else { return }
        throw CommentFixtureError.rejected
    }

    static let allFixtureComments = GalleryCommentList(comments: [
        GalleryComment(id: 601, voteUpAble: true, user: "Fixture vote author", comment: "Fixture votable comment"),
        GalleryComment(id: 602, user: "Fixture next author", comment: "Fixture newly loaded reply"),
        GalleryComment(id: 603, user: "Fixture third author", comment: "Fixture third reply"),
        GalleryComment(id: 604, user: "Fixture link author",
                       comment: #"<a href="https://e-hentai.org/g/900010019002/112233aabb/">Fixture gallery link</a>"#),
        GalleryComment(id: 605, user: "Fixture page link author",
                       comment: #"<a href="https://e-hentai.org/s/0a1b2c3d4e/900010019002-3">Fixture page link</a><br>Fixture &amp; more"#),
        // A gallery list link: /tag/ opens the list of "Drawer tag first page".
        GalleryComment(id: 606, user: "Fixture list link author",
                       comment: #"<a href="https://e-hentai.org/tag/artist:drawer+fixture">Fixture list link</a>"#)
    ])

    static func seedReaderFiles() async -> Bool {
        if let batchDeleteItems {
            if ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_BATCH_REOPEN"] == "1" { return true }
            let manager = AppDownloadRuntime.manager
            UserDefaults.standard.set(true, forKey: "reader_tutorial_shown")
            for gallery in batchDeleteItems {
                for (page, color) in [UIColor.systemRed, UIColor.systemBlue].enumerated() {
                    let size = CGSize(width: 120, height: 180)
                    let image = UIGraphicsImageRenderer(size: size).image { context in
                        color.setFill()
                        context.fill(CGRect(origin: .zero, size: size))
                    }
                    guard let bytes = image.pngData() else { return false }
                    await manager.saveWhileReading(gallery: gallery, pageIndex: page, data: bytes, extension: ".png")
                }
                guard await manager.getDownloadedPageCount(gid: gallery.gid) == 2 else { return false }
            }
            return true
        }
        if previewRouteProbe {
            UserDefaults.standard.set(true, forKey: "reader_tutorial_shown")
            UserDefaults.standard.set(28, forKey: "reading_progress_\(synthetic.gid)")
            // Pages come from the fixture site through the reader cache.
            SpiderDen.initialize()
            return true
        }
        if let mode = diskReaderMode {
            UserDefaults.standard.set(true, forKey: "reader_tutorial_shown")
            // Do not populate page tokens: the reader only receives previously
            // written encoded images, even after relaunch (the site rejects everything).
            if mode == "reuse" {
                SpiderDen.initialize()
                return true // No reseeding on cold reopen.
            }
            UserDefaults.standard.removeObject(forKey: "reading_progress_\(synthetic.gid)")
            // Remove only the known obstruction left by the failure fixture.
            let cacheRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("spider_image")
            if (try? Data(contentsOf: cacheRoot)) == blockedCacheMarker {
                try? FileManager.default.removeItem(at: cacheRoot)
            }
            SpiderDen.initialize()
            for page in 0..<synthetic.pages {
                let size = CGSize(width: 120, height: 180)
                let png = UIGraphicsImageRenderer(size: size).pngData { context in
                    [UIColor.systemBlue, .systemGreen, .systemPurple][page].setFill()
                    context.fill(CGRect(origin: .zero, size: size))
                }
                guard await SpiderDen.cacheReaderImageData(png, gid: synthetic.gid, page: page) else { return false }
            }
            return true
        }
        if downloadSearchIDs != nil {
            if ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_SEARCH_REOPEN"] == "1" { return true }
            return await seedDownloadSearch()
        }
        if largeReaderPages {
            AppSettings.shared.preloadImage = 5
            UserDefaults.standard.set(true, forKey: "reader_tutorial_shown")
            UserDefaults.standard.removeObject(forKey: "reading_progress_\(synthetic.gid)")
            guard let fixturePath = ProcessInfo.processInfo.environment["EH_FIXTURE_LARGE_READER_PATH"],
                  fixturePath.hasPrefix("/tmp/eh-reader-large-pages.") else { return false }
            let directory = URL(fileURLWithPath: fixturePath, isDirectory: true)
            let manager = AppDownloadRuntime.manager
            for page in 0..<synthetic.pages {
                let url = directory.appendingPathComponent(String(format: "%03d.png", page + 1))
                guard let data = try? Data(contentsOf: url) else { return false }
                await manager.saveWhileReading(gallery: synthetic, pageIndex: page, data: data, extension: ".png")
            }
            return await manager.getDownloadedPageCount(gid: synthetic.gid) == synthetic.pages
        }
        if encodedExportFixture || volumePagingFixture || readerGestureFixture || deepReaderDirectory { AppSettings.shared.volumePage = false }
        if volumePagingFixture {
            AppSettings.shared.reverseVolumePage = false
        }
        if readerPhaseFixture { AppSettings.shared.autoPageInterval = 3 }
        if autoPageFixture {
            if artworkPlacementFixture || fixedScaleFixture {
                AppSettings.shared.readingDirection = ReadingDirection.leftToRight.rawValue
                AppSettings.shared.pageScaling = ScaleMode.fit.rawValue
                AppSettings.shared.startPosition = StartPosition.topLeft.rawValue
            } else if autoPageScenario == "direction-owner" {
                AppSettings.shared.readingDirection = 3  // Legacy vertical preference.
            } else if autoPageScenario == "vertical-spacing" {
                AppSettings.shared.readingDirection = ReadingDirection.topToBottom.rawValue
                AppSettings.shared.showPageInterval = false
            } else {
                AppSettings.shared.readingDirection = autoPageScenario == "vertical-wide"
                    ? ReadingDirection.topToBottom.rawValue : ReadingDirection.rightToLeft.rawValue
            }
            AppSettings.shared.autoPageInterval = autoPageScenario == "legacy" ? 45 : 2
        }
        UserDefaults.standard.set(true, forKey: "reader_tutorial_shown")
        let progressKey = "reading_progress_\(synthetic.gid)"
        if deepReaderDirectory {
            UserDefaults.standard.set(28, forKey: progressKey)
        } else if ["seek-direction", "direction-owner", "vertical-spacing"].contains(autoPageScenario ?? "") {
            UserDefaults.standard.set(2, forKey: progressKey)
        } else if autoPageScenario == "end-single" {
            UserDefaults.standard.set(3, forKey: progressKey)
        } else if autoPageScenario == "end-spread" || autoPageScenario == "vertical-wide" {
            UserDefaults.standard.set(1, forKey: progressKey)
        } else if tallVolumeFixture {
            UserDefaults.standard.set(2, forKey: progressKey)
        } else if readerLoadingMode?.hasPrefix("spread") == true || mixedPageLayout || ProcessInfo.processInfo.environment["EH_FIXTURE_SAVED_READER_PAGE"] == "1" {
            UserDefaults.standard.set(1, forKey: progressKey)
        } else {
            UserDefaults.standard.removeObject(forKey: progressKey)
        }
        if downloadProgressReset {
            AppSettings.shared.recentDownloadLabel = nil
            try? await ReadingHistoryStore.noteReaderOpened(
                gid: synthetic.gid, token: synthetic.token, pages: synthetic.pages, browseHint: synthetic)
        }
        if readsLoadingGalleryOnline {
            // Not a download: the pages arrive from the fixture site, slowly, every launch.
            SpiderDen.initialize()
            SpiderDen.clearCache(forGid: synthetic.gid, pages: synthetic.pages)
            var images: [Int: Data] = [:]
            for page in 0..<synthetic.pages {
                let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 180)).image { ctx in
                    [UIColor.systemRed, .systemBlue, .systemGreen][page % 3].setFill()
                    ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 180))
                    String(page + 1).draw(at: CGPoint(x: 30, y: 50), withAttributes: [
                        .font: UIFont.systemFont(ofSize: 48), .foregroundColor: UIColor.white
                    ])
                }
                guard let bytes = image.pngData() else { return false }
                images[page] = bytes
            }
            await spiderSite?.setLoadingImages(images)
            return true
        }
        // A real download record and images enter through the usual persistence API.
        // Open the fixture UI only once all pages are available, so it cannot fall back to the network.
        let manager = AppDownloadRuntime.manager
        let clearFinished = ProcessInfo.processInfo.environment["EH_FIXTURE_CLEAR_FINISHED"] == "1"
        let sort = ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_SORT"] == "1"
        let completed = sort
            ? GalleryInfo(gid: downloadSortCompletedID,
                          token: "fixture", title: downloadGroupMoveFixture ? "Batch move first fixture" : "Sort Fixture Zebra",
                          category: .manga, rating: 2, pages: 3)
            : clearFinished
                ? GalleryInfo(gid: 900010000010, token: "fixture", title: "Synthetic cleared download", pages: 3)
                : synthetic
        let paused = sort
            ? GalleryInfo(gid: downloadSortPausedID,
                          token: "fixture", title: downloadGroupMoveFixture ? "Batch move second fixture" : "Sort Fixture Apple",
                          category: .misc, rating: 4, pages: 2)
            : GalleryInfo(gid: 900010000011, token: "fixture", title: "Synthetic preserved download", pages: 2)
        // An earlier test on this simulator may have removed the download from the list and
        // kept its folder (Android's default). The manager rightly never re-registers such a
        // folder, so the fixture clears it first instead of depending on which tests ran before.
        for gallery in [completed, paused] where await manager.localGalleryDirectory(gid: gallery.gid) == nil {
            try? FileManager.default.removeItem(at: manager.galleryDirectory(gid: gallery.gid, title: gallery.bestTitle))
        }
        for page in 0..<completed.pages where readerShotsFixture {
            let width: CGFloat = page == 5 || page == 10 ? 2400 : 1200
            let size = CGSize(width: width, height: 1700)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let hue = CGFloat(page) / 14
            let png = UIGraphicsImageRenderer(size: size, format: format).pngData { ctx in
                UIColor(hue: hue, saturation: 0.25, brightness: 1, alpha: 1).setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
                let text = String(page + 1) as NSString
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 600, weight: .bold),
                    .foregroundColor: UIColor(white: 0.15, alpha: 1)
                ]
                let textSize = text.size(withAttributes: attributes)
                text.draw(at: CGPoint(x: (width - textSize.width) / 2, y: (1700 - textSize.height) / 2),
                          withAttributes: attributes)
            }
            await manager.saveWhileReading(gallery: completed, pageIndex: page, data: png, extension: ".png")
        }
        for page in 0..<completed.pages where !readerShotsFixture {
            let color: UIColor = mixedPageLayout
                ? [.systemRed, .systemBlue, .systemGreen, .systemPurple, .systemOrange][page]
                : [.systemRed, .systemBlue, .systemGreen][page % 3]
            let placementSample = (artworkPlacementFixture && page == 0) || (fixedScaleFixture && page < 2)
            let height: CGFloat = (verticalGestureFixture || horizontalTallPanFixture) ? 520 : (tallVolumeFixture && page == 2 ? 1_440 : 180)
            let width: CGFloat = placementSample ? 540 : ((readerLoadingMode == "spread-wide-page" || mixedPageLayout) && page == 1 ? 280 : 120)
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
            let image = renderer.image { ctx in
                if placementSample {
                    if fixedScaleFixture && page == 1 {
                        UIColor(red: 1, green: 1, blue: 0, alpha: 1).setFill()
                        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                        return
                    }
                    UIColor(red: 1, green: 0, blue: 1, alpha: 1).setFill()
                    ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
                    UIColor(red: 0, green: 1, blue: 1, alpha: 1).setFill()
                    ctx.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
                    return
                }
                color.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                if height > 180 {
                    for band in 0..<Int(ceil(height / 180)) {
                        [UIColor.systemBlue, .systemGreen, .systemPurple][band % 3].setFill()
                        ctx.fill(CGRect(x: 0, y: CGFloat(band * 180), width: 120, height: 180))
                        String(band + 1).draw(at: CGPoint(x: 36, y: band * 180 + 66), withAttributes: [
                            .font: UIFont.systemFont(ofSize: 42), .foregroundColor: UIColor.white
                        ])
                    }
                }
                String(page + 1).draw(at: CGPoint(x: 30, y: 50), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 48), .foregroundColor: UIColor.white
                ])
            }
            let isEncodedExportPage = encodedExportFixture && page == 0
            let sample = isEncodedExportPage ? image.jpegData(compressionQuality: 0.71) : image.pngData()
            guard let bytes = sample else { return false }
            await manager.saveWhileReading(gallery: completed, pageIndex: page, data: bytes,
                                           extension: isEncodedExportPage ? ".jpg" : ".png")
            if isEncodedExportPage,
               let id = ProcessInfo.processInfo.environment["EH_FIXTURE_EXPORT_DESTINATION"],
               UUID(uuidString: id) != nil {
                // saveWhileReading keeps any previously downloaded original.
                // Compare Files output with that retained file, not this launch's render.
                guard let directory = await manager.localGalleryDirectory(gid: completed.gid),
                      let original = SpiderInfoFile.getLocalImageURL(in: directory, pageIndex: page)
                else { return false }
                do {
                    let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                                appropriateFor: nil, create: true)
                    try FileManager.default.createDirectory(
                        at: documents.appendingPathComponent("export-fixture-" + id, isDirectory: true),
                        withIntermediateDirectories: false
                    )
                    let reference = FileManager.default.temporaryDirectory
                        .appendingPathComponent("export-reference-" + id + ".jpg")
                    try FileManager.default.copyItem(at: original, to: reference)
                } catch { return false }
            }
            if (clearFinished || sort), page == 0 {
                await manager.saveWhileReading(gallery: paused, pageIndex: 0, data: bytes, extension: ".png")
            }
        }
        if downloadGroupMoveFixture {
            await manager.seedLegacyDownloadGroup(gid: completed.gid, label: nil)
            await manager.seedLegacyDownloadGroup(gid: paused.gid, label: nil)
        }
        let saved = await manager.getDownloadedPageCount(gid: completed.gid)
        let directory = await manager.localGalleryDirectory(gid: completed.gid)
        if sort, downloadShareFixtureBase != nil,
           ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_STORAGE_BYTES"] == "1",
           let directory {
            // This scenario asserts the idle summary, not the active queue
            // banner. Earlier offline workflows may leave synthetic tasks queued.
            await manager.pauseAllDownloads()
            // Enough bytes to change the rounded label on a reused simulator.
            let measurement = directory.appendingPathComponent("storage-fixture.bin")
            do { try Data(repeating: 37, count: 512 * 1024).write(to: measurement) }
            catch { return false }
        }
        return saved == completed.pages && directory != nil
    }

    static var injectedImportURL: URL? {
        let environment = ProcessInfo.processInfo.environment
        guard enabled, environment["EH_FIXTURE_NATIVE_FILE_PICKER"] != "1",
              let identifier = environment["EH_FIXTURE_IMPORT"],
              UUID(uuidString: identifier) != nil else { return nil }
        return importURL(identifier: identifier)
    }

    private static func importURL(identifier: String) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("offline-regression-\(identifier).db")
    }

    // Reused simulator fixtures can otherwise scroll the unique input out of
    // the Files provider's accessibility realization window on later runs.
    private static func removeOldImageFixtures(in documents: URL, prefix: String, extension suffix: String) {
        let manager = FileManager.default
        for item in (try? manager.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? [] {
            let name = item.deletingPathExtension().lastPathComponent
            guard item.pathExtension == suffix, name.hasPrefix(prefix),
                  UUID(uuidString: String(name.dropFirst(prefix.count))) != nil else { continue }
            try? manager.removeItem(at: item)
        }
    }

    private static func seedImageFolder(identifier: String) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        removeOldImageFixtures(in: documents, prefix: "folder-fixture-", extension: "")
        let folder = documents.appendingPathComponent("folder-fixture-" + identifier, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 1...2 {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 140)).image { ctx in
                (index == 1 ? UIColor.systemBlue : .systemGreen).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 90, height: 140))
                String(index).draw(at: CGPoint(x: 22, y: 35), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 43), .foregroundColor: UIColor.white
                ])
            }
            try? image.pngData()?.write(to: folder.appendingPathComponent("\(index).png"), options: .atomic)
        }
    }

    private static func seedImageArchive(identifier: String) {
        guard let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let archive: Data
        let destination: URL
        let environment = ProcessInfo.processInfo.environment
        if let chunks = environment["EH_FIXTURE_IMAGE_ARCHIVE_CHUNKS"].flatMap(Int.init) {
            guard (1...16).contains(chunks) else { return }
            let parts = (0..<chunks).compactMap { environment["EH_FIXTURE_IMAGE_ARCHIVE_PART_\($0)"] }
            // The sandboxed simulator receives neutral bytes from the test
            // runner; it never needs access to real host files.
            guard parts.count == chunks, parts.allSatisfy({ $0.count <= 16_000 }),
                  let data = Data(base64Encoded: parts.joined()) else { return }
            archive = data
            destination = directory.appendingPathComponent("00-Reader-QA-Offline", isDirectory: true)
            try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        } else {
            // Two tiny synthetic PNGs stored as normal ZIP DEFLATE members.
            guard let data = Data(base64Encoded: "UEsDBBQAAAAIAAAAIVgx0+jTUgAAAF8AAAAGAAAAMTAucG5n6wzwc+flkuJiYGDg9fRwCQLSEkCswsEEJGXW5lYCKTVPF8eQijnJDyZFO4geMci6sMJxMVuvlAkSw8OQg6Hh7WL5DKH0RUAdDJ6ufi7rnBKaAFBLAwQUAAAACAAAACFYdmUcWVMAAABfAAAABQAAADIucG5n6wzwc+flkuJiYGDg9fRwCQLSEkCswsEEJGXW5lYCKTVPF8eQijnJN9SXO4oeMci6sMJxMVuvlAkSw8OQg0F8Zu66Gc7RV4A6GDxd/VzWOSU0AQBQSwECFAMUAAAACAAAACFYMdPo01IAAABfAAAABgAAAAAAAAAAAAAAgAEAAAAAMTAucG5nUEsBAhQDFAAAAAgAAAAhWHZlHFlTAAAAXwAAAAUAAAAAAAAAAAAAAIABdgAAADIucG5nUEsFBgAAAAACAAIAZwAAAOwAAAAAAA==") else { return }
            archive = data
            destination = directory
        }
        removeOldImageFixtures(in: destination, prefix: "image-fixture-", extension: "cbz")
        try? archive.write(to: destination.appendingPathComponent("image-fixture-" + identifier + ".cbz"),
                           options: .atomic)
    }

    private static func seedImportScenario(identifier: String) {
        let prior: Int64 = 900010000003
        AppSettings.shared.historyInfoSize = 100
        UserDefaults.standard.set(prior, forKey: "eh_last_reading_gid")
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "eh_last_reading_time")
        UserDefaults.standard.set(4, forKey: "reading_progress_\(prior)")
        try? EhDatabase.shared.insertHistory(.init(gid: prior, token: "fixture", title: "Apple resume fixture",
                                                    pages: 20, date: Date(timeIntervalSince1970: 1)))
        for index in 0..<55 {
            try? EhDatabase.shared.deleteHistory(gid: Int64(900010000100 + index))
        }
        try? EhDatabase.shared.deleteLocalFavorite(gid: 900010000099)
        guard let url = importURL(identifier: identifier) else { return }
        // Earlier runs' exports would push this one out of the Files picker's visible rows.
        removeOldImageFixtures(in: url.deletingLastPathComponent(), prefix: "offline-regression-", extension: "db")
        // An export in Android's schema (EhDB.exportDB), as 导入数据 reads it.
        var data = AndroidData()
        data.localFavorites = [LocalFavoriteRecord(gid: 900010000099, token: "sample", title: "Imported favorite fixture",
                                                   category: 1, date: Date(timeIntervalSince1970: 1_700_000_000))]
        if ProcessInfo.processInfo.environment["EH_FIXTURE_REIMPORT_CLEARED_RESUME"] == "1" {
            data.history.append(HistoryRecord(gid: prior, token: "fixture", title: "Reimported previous reading",
                                              category: 1, date: Date(timeIntervalSince1970: 1_700_000_001)))
        }
        for index in 0..<55 {
            data.history.append(HistoryRecord(gid: Int64(900010000100 + index), token: "sample",
                                              title: "Imported reading \(index)", category: 1,
                                              date: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) / 1000)))
        }
        try? data.write(to: url)
    }

    private static let advancedLinkFixture = ProcessInfo.processInfo.environment["EH_FIXTURE_ADVANCED_LINK"] == "1"
    private static var pageLinkRequests = 0

    static func resolveSearchLink(gid: Int64, token: String, index: Int) throws -> String {
        // The image page link of comment 605 belongs to Original Atlas.
        if ProcessInfo.processInfo.environment["EH_FIXTURE_COMMENTS"] == "refresh",
           gid == galleryInfoParent.gid, token == "0a1b2c3d4e" {
            return galleryInfoParent.token
        }
        guard advancedLinkFixture else { throw URLError(.unsupportedURL) }
        pageLinkRequests += 1
        guard gid == 900010015102, token == "b2c3d4e5f6", index == 6, pageLinkRequests == 2 else {
            throw URLError(.cannotParseResponse)
        }
        return "e5d4c3b2a1"
    }

    private static var advancedDraftRequests = 0

    static func advancedDraftTagSuggestions(for keyword: String) -> [GalleryListViewModel.TagSuggestionItem]? {
        if downloadSearchIDs != nil {
            return keyword == "ice cr" ? [.init(chinese: "", english: "character:ice crown")] : []
        }
        guard ProcessInfo.processInfo.environment["EH_FIXTURE_ADVANCED_DRAFT"] == "1" else { return nil }
        return keyword == "ice cr" ? [.init(chinese: "", english: "character:ice crown")] : []
    }

    private static var homeReselectRequests = 0

    private static var shortWatchedRequests = 0
    static func shortWatchedResponse(_ url: String) async throws -> GalleryListResult? {
        guard let scenario = ProcessInfo.processInfo.environment["EH_FIXTURE_SHORT_WATCHED"],
              let request = URLComponents(string: url), request.path == "/watched",
              !((request.queryItems ?? []).contains { $0.name == "f_search" && $0.value?.isEmpty == false }) else { return nil }
        if scenario == "empty" { return GalleryListResult() }
        shortWatchedRequests += 1
        if scenario == "retry", shortWatchedRequests == 1 {
            try await Task.sleep(for: .seconds(12))
            throw URLError(.notConnectedToInternet)
        }
        return GalleryListResult(galleries: [
            .init(gid: 900010014001, token: "fixture", title: "Single watched result")
        ])
    }

    /// `EH_FIXTURE_PLACEHOLDER_COVERS=1`: list galleries without a thumb get a generated
    /// cover (a colour from the gid, the gid and title drawn on it, a thumb size for the
    /// aspect ratio), served here without the network. Off by default: tests that assert the
    /// missing-cover paths, pixel comparisons and cover search keep the coverless fixtures.
    static var placeholderCovers: Bool {
        enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_PLACEHOLDER_COVERS"] == "1"
    }
    nonisolated private static let placeholderCoverHost = "eh-placeholder-cover.invalid"

    static func isPlaceholderCover(_ url: URL) -> Bool { placeholderCovers && url.host == placeholderCoverHost }

    /// Serves the generated covers the way the site's covers arrive: through the thumbnail
    /// loader (its URL cache, memory cache and off-main decode), with the "download" drawn off
    /// the main thread. The URL cache is emptied at launch (`seed`), so every run starts cold.
    static let placeholderCoverLoader = ThumbnailImageLoader { request in
        let data = await Task.detached(priority: .userInitiated) {
            request.url.flatMap(placeholderCoverPNG(for:))
        }.value
        guard let data, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": "image/png"]) else {
            throw URLError(.fileDoesNotExist)
        }
        return (data, response)
    }

    /// EH_FIXTURE_FAV_ORDER=f|p: favorites pages report that order (FavoritesParser favOrder),
    /// so 排序 opens; a page asked with `inline_set=fs_<order>` switches it for the launch.
    private static var favoritesOrder = ProcessInfo.processInfo.environment["EH_FIXTURE_FAV_ORDER"]

    static func favoritesOrder(for url: String) -> String? {
        guard favoritesOrder != nil else { return nil }
        if url.contains("inline_set=fs_f") { favoritesOrder = "f" }
        if url.contains("inline_set=fs_p") { favoritesOrder = "p" }
        return favoritesOrder
    }

    static func listResponse(_ url: String = "") throws -> GalleryListResult {
        var result = try listResponseBody(url)
        // `EH_FIXTURE_LIST_PAGES=N`: a numbered list of N pages, for 跳页's page dialog.
        if result.pages == 0, let pages = Int(ProcessInfo.processInfo.environment["EH_FIXTURE_LIST_PAGES"] ?? ""),
           pages > 0 {
            result.pages = pages
        }
        guard placeholderCovers else { return result }
        result.galleries = result.galleries.map(withPlaceholderCover)
        return result
    }

    private static func withPlaceholderCover(_ gallery: GalleryInfo) -> GalleryInfo {
        guard gallery.thumb?.isEmpty ?? true else { return gallery }
        var gallery = gallery
        // E-Hentai list thumbs are 250 wide; heights vary from landscape to tall.
        let heights = [354, 320, 250, 400, 180, 340]
        let height = heights[Int(UInt64(bitPattern: gallery.gid) % UInt64(heights.count))]
        var components = URLComponents()
        components.scheme = "https"
        components.host = placeholderCoverHost
        components.path = "/\(gallery.gid)/250x\(height).png"
        components.queryItems = [URLQueryItem(name: "title", value: gallery.title ?? "")]
        gallery.thumb = components.string
        gallery.thumbWidth = 250
        gallery.thumbHeight = height
        return gallery
    }

    nonisolated private static func placeholderCoverPNG(for url: URL) -> Data? {
        guard url.host == placeholderCoverHost,
              let gid = Int64(url.pathComponents.dropFirst().first ?? ""),
              case let dims = url.deletingPathExtension().lastPathComponent.split(separator: "x").compactMap({ Int($0) }),
              dims.count == 2 else { return nil }
        let title = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "title" }?.value ?? ""
        let size = CGSize(width: dims[0], height: dims[1])
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let hue = CGFloat(UInt64(bitPattern: gid) % 360) / 360
        return UIGraphicsImageRenderer(size: size, format: format).pngData { ctx in
            UIColor(hue: hue, saturation: 0.45, brightness: 0.78, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(hue: hue, saturation: 0.55, brightness: 0.55, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: size.height * 0.62, width: size.width, height: size.height * 0.38))
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byWordWrapping
            String(gid).draw(in: CGRect(x: 8, y: 16, width: size.width - 16, height: 40), withAttributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 26, weight: .bold),
                .foregroundColor: UIColor.white, .paragraphStyle: paragraph,
            ])
            title.draw(in: CGRect(x: 12, y: size.height * 0.62 + 10, width: size.width - 24,
                                  height: size.height * 0.38 - 20), withAttributes: [
                .font: UIFont.systemFont(ofSize: 22, weight: .medium),
                .foregroundColor: UIColor.white, .paragraphStyle: paragraph,
            ])
        }
    }

    private static func listResponseBody(_ url: String) throws -> GalleryListResult {
        if ProcessInfo.processInfo.environment["EH_FIXTURE_LIST_JUMP"] == "1",
           let url = URLComponents(string: url) {
            func value(_ name: String) -> String? { url.queryItems?.first { $0.name == name }?.value }
            let searched = value("f_search")
            if value("next") == "jump-fixture-cursor" {
                let title = searched == "neutral route" ? "Same search next page" : "Lost query on next page"
                return .init(galleries: [.init(gid: 900010026019, token: "fixture", title: title)], pages: -1)
            }
            // The page before a jump's result: a pull at the top puts it above.
            if value("prev") == "jump-fixture-prev" {
                let title = searched == "neutral route" ? "Page before jump result" : "Lost query on previous page"
                return .init(galleries: [.init(gid: 900010026020, token: "fixture", title: title)], pages: -1,
                             nextHref: "https://e-hentai.org/?f_search=neutral%20route&next=jump-fixture-start")
            }
            if value("jump") == "1d" {
                let title = searched == "neutral route" ? "Manual jump result" : "Lost query on manual jump"
                return .init(galleries: [.init(gid: 900010026018, token: "fixture", title: title)], pages: -1,
                             prevHref: "https://e-hentai.org/?f_search=neutral%20route&prev=jump-fixture-prev",
                             nextHref: "https://e-hentai.org/?f_search=neutral%20route&next=jump-fixture-cursor")
            }
            if searched != nil {
                // A cursor-paged result (pages -1) with a next page, as Android's date jump needs;
                // a screenful of rows, so the next page waits for a scroll.
                let title = searched == "neutral route" ? "Search result before jump" : "Unexpected search"
                let rows = (0..<12).map { index in
                    GalleryInfo(gid: 900010026100 + Int64(index), token: "fixture",
                                title: index == 0 ? title : "Before jump row \(index)")
                }
                return .init(galleries: [.init(gid: 900010026017, token: "fixture", title: title)] + rows.dropFirst(),
                             pages: -1,
                             nextHref: "https://e-hentai.org/?f_search=neutral%20route&next=before-jump-cursor")
            }
            return .init(galleries: [synthetic])
        }
        if let galleryFilterMode {
            if galleryFilterMode == "paging" {
                let cursor = "https://e-hentai.org/?next=local-filter-fixture"
                return url == cursor
                    ? .init(galleries: [filterFixtureOther], pages: -1)
                    : .init(galleries: [filterFixtureGallery], pages: -1, nextHref: cursor)
            }
            return .init(galleries: [filterFixtureGallery, filterFixtureOther])
        }
        if galleryInfoMode != nil { return GalleryListResult(galleries: [galleryInfoChild]) }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_ADVANCED_DRAFT"] == "1",
           let request = URLComponents(string: url) {
            let values = request.queryItems ?? []
            func value(_ name: String) -> String? { values.first { $0.name == name }?.value }
            if let query = value("f_search"), query.hasPrefix("l:") || query.hasPrefix("draft-") {
                advancedDraftRequests += 1
                if query.hasPrefix("l:") {
                    let correct = advancedDraftRequests == 1 && query == #"l:"english$" ice cr  c:"ice crown$""# &&
                        request.path == "/"
                    return GalleryListResult(galleries: [.init(gid: 900010015002, token: "fixture",
                        title: correct ? "Confirmed ordinary draft request" : "Unexpected draft request")])
                }
                let correct = advancedDraftRequests == 1 && request.path == "/watched" &&
                    query == #"draft-kept l:"english$" ice  c:"ice crown$""# && value("advsearch") == "1" &&
                    value("f_sp") == "on" && value("f_spf") == "17"
                return GalleryListResult(galleries: [.init(
                    gid: 900010015001, token: "fixture",
                    title: correct ? "Only one watched draft request" : "Unexpected draft request"
                )])
            }
        }

        if let fixture = similarGalleryFixture, let parts = URLComponents(string: url) {
            let query = parts.queryItems?.first(where: { $0.name == "f_search" })?.value
            let result: (Int64, String)?
            switch (parts.path, query) {
            case ("/", "\"Atlas & Sky+\""): result = (900010018010, "Quoted title result")
            case ("/tag/artist:first artist", nil):
                return GalleryListResult(galleries: [
                    .init(gid: 900010018011, token: "fixture", title: "First artist result")
                ], pages: 2, nextPage: 1)
            case ("/tag/artist:first artist/1", nil): result = (900010018012, "First artist next page")
            case ("/uploader/Fallback Uploader", nil): result = (900010018013, "Uploader fallback result")
            case ("/", nil): return GalleryListResult(galleries: [fixture.info])
            default: result = nil
            }
            return GalleryListResult(galleries: result.map {
                [.init(gid: $0.0, token: "fixture", title: $0.1)]
            } ?? [])
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_DETAIL_LINKS"] == "1",
           let parts = URLComponents(string: url) {
            if parts.path == "/uploader/Fixture Artist" {
                return GalleryListResult(galleries: [
                    .init(gid: 900010012001, token: "fixture", title: "Uploader-only fixture")
                ], pages: 2, nextPage: 1)
            }
            if parts.path == "/uploader/Fixture Artist/1" {
                return GalleryListResult(galleries: [
                    .init(gid: 900010012002, token: "fixture", title: "Uploader next page fixture")
                ])
            }
            if parts.path == "/", parts.queryItems?.contains(where: { $0.name == "f_cats" && $0.value == "1022" }) == true,
               parts.queryItems?.contains(where: { $0.name == "f_search" }) != true {
                return GalleryListResult(galleries: [
                    .init(gid: 900010012003, token: "fixture", title: "Category-only fixture")
                ])
            }
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_WATERFALL"] == "1",
           let page = URLComponents(string: url), page.path.isEmpty || page.path == "/" {
            let isAppend = page.queryItems?.contains { $0.name == "next" && $0.value == "waterfall" } == true
            let covers = [(100, 200), (200, 100), (100, 1000), (0, 0), (100, 200), (100, 200)]
            let indices = isAppend ? 20..<32 : 0..<20
            let galleries = indices.map { index in
                let (width, height) = index < 6 ? covers[index] : (100, 200)
                return GalleryInfo(gid: 900010000250 + Int64(index), token: "fixture",
                    title: "Waterfall fixture \(index)", pages: 3, simpleLanguage: "EN",
                    thumbWidth: width, thumbHeight: height)
            }
            return GalleryListResult(galleries: galleries, pages: -1,
                nextHref: isAppend ? nil : "\(page.scheme ?? "https")://\(page.host ?? "e-hentai.org")/?next=waterfall")
        }
        if workspaceFixture, let components = URLComponents(string: url) {
            if components.path == "/favorites.php" {
                guard components.queryItems?.first(where: { $0.name == "favcat" })?.value == "0" else {
                    return GalleryListResult()
                }
                if favoriteConflictEnabled {
                    return GalleryListResult(galleries: [retainedFavorite, cleanFavorite])
                }
                return GalleryListResult(galleries: [
                    .init(gid: workspaceCloudGid, token: "fixture",
                          title: "Workspace cloud origin", simpleTags: [workspaceA, workspaceB], favoriteSlot: 0)
                ])
            }
            // A tag on the favorite's detail opens the regular gallery list for that tag.
            if components.path == "/tag/\(workspaceA)" {
                return GalleryListResult(galleries: [
                    .init(gid: workspaceCloudGid + 1, token: "fixture", title: "Workspace tag gallery list")
                ])
            }
        }
        if url.contains("favorites.php") {
            if fastLibraryFixture {
                return GalleryListResult(galleries: (0..<fastLibraryCount).map {
                    fastLibraryGallery(index: $0, source: "Cloud Favorite", base: 900010022000)
                })
            }
            switch ProcessInfo.processInfo.environment["EH_FIXTURE_CLOUD"] {
            case "one" where favoritesOrder != nil:
                // A full cursor-paged page, as the site serves favorites: 跳页 opens the date jump
                // while the next page is still far below.
                let rows = [cloud] + (1...30).map {
                    GalleryInfo(gid: 900010000200 + Int64($0), token: "fixture", title: "Synthetic Cloud Row \($0)",
                                favoriteSlot: 0)
                }
                return GalleryListResult(galleries: rows, pages: -1, nextHref: url + "&next=fixture-favorites")
            case "one": return GalleryListResult(galleries: [cloud])
            case "failure": throw URLError(.notConnectedToInternet)
            default: return GalleryListResult()
            }
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_ADVANCED_SEARCH"] == "1",
           let components = URLComponents(string: url) {
            let values = components.queryItems ?? []
            func value(_ name: String) -> String? { values.first { $0.name == name }?.value }
            if components.path == "/watched", value("f_search") == nil,
               value("advsearch") == "1", value("f_sp") == "on",
               value("f_spf") == "17", value("f_spt") == "" {
                return GalleryListResult(galleries: [
                    .init(gid: 900010001099, token: "fixture", title: "Watched open-ended page range")
                ])
            }
            if value("f_search") == nil, value("advsearch") == "1", value("f_sr") == "on",
               let rating = value("f_srdd"), ["4", "5"].contains(rating) {
                let gid: Int64 = rating == "4" ? 900010001064 : 900010001065
                if rating == "4", value("next") == "fixture-rating-four" {
                    return GalleryListResult(galleries: [.init(gid: gid + 10, token: "fixture", title: "Synthetic rating 4 cursor page")])
                }
                if rating == "5", value("page") == "1" {
                    return GalleryListResult(galleries: [.init(gid: gid + 10, token: "fixture", title: "Synthetic rating 5 numbered page")])
                }
                let item = GalleryInfo(gid: gid, token: "fixture", title: "Synthetic rating \(rating)")
                if rating == "4" {
                    var cursor = components
                    cursor.queryItems = values + [URLQueryItem(name: "next", value: "fixture-rating-four")]
                    return GalleryListResult(galleries: [item], pages: -1, nextHref: cursor.url?.absoluteString)
                }
                return GalleryListResult(galleries: [item], pages: 2, nextPage: 1)
            }
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_SUBSCRIPTION_FLOW"] == "1",
           let request = URLComponents(string: url) {
            let watched = request.path == "/watched"
            let values = request.queryItems ?? []
            func value(_ name: String) -> String? { values.first { $0.name == name }?.value }
            if value("f_search") == "fixtureflow" {
                if !watched {
                    return GalleryListResult(galleries: [
                        .init(gid: 900010011001, token: "fixture", title: "Unexpected global flow result")
                    ])
                }
                if value("advsearch") == "1", value("f_sr") == "on", value("f_srdd") == "4" {
                    return GalleryListResult()
                }
                if value("next") == "watched-fixture-cursor" {
                    return GalleryListResult(galleries: [
                        .init(gid: 900010011002, token: "fixture", title: "Watched flow cursor result")
                    ])
                }
                var cursor = request
                cursor.queryItems = values + [URLQueryItem(name: "next", value: "watched-fixture-cursor")]
                return GalleryListResult(galleries: [
                    .init(gid: 900010011003, token: "fixture", title: "Watched flow first result")
                ], pages: -1, nextHref: cursor.url?.absoluteString)
            }
            if watched, value("f_search") == nil {
                return GalleryListResult(galleries: (1...30).map { row in
                    .init(gid: 900010011100 + Int64(row), token: "fixture", title: "Watched origin row \(row)")
                })
            }
        }
        if ProcessInfo.processInfo.environment["EH_FIXTURE_SEARCH_SCOPE"] == "1",
           let request = URLComponents(string: url) {
            let watched = request.path == "/watched"
            let term = request.queryItems?.first { $0.name == "f_search" }?.value
            let savedTerm = ProcessInfo.processInfo.environment["EH_FIXTURE_SAVED_SEARCH_KEYWORD"]
            if term == "offlineparity" || (term != nil && term == savedTerm) {
                return GalleryListResult(galleries: [.init(gid: watched ? 900010009101 : 900010009102,
                    token: "fixture", title: watched ? "Scoped fixture result" : "Global fixture result")])
            }
            if watched {
                return GalleryListResult(galleries: [.init(gid: 900010009103,
                    token: "fixture", title: "Synthetic subscription origin")])
            }
        }
        // Assert the actual submitted request, not merely a selected tab label.
        if let term = URLComponents(string: url)?.queryItems?.first(where: { $0.name == "f_search" })?.value {
            if term == "offlineretap", ProcessInfo.processInfo.environment["EH_FIXTURE_HOME_RESELECT"] == "1" {
                homeReselectRequests += 1
                return GalleryListResult(galleries: (1...36).map { row in
                    GalleryInfo(gid: 900010000300 + Int64(row), token: "fixture",
                                title: "Reselect result \(row), request \(homeReselectRequests)")
                })
            }
            let results: (Int64, String)? = switch term {
            case "offlinehome": (900010000006, "Synthetic home search result")
            case "offlinepopular": (900010000007, "Synthetic popular search result")
            default: nil
            }
            if let (id, title) = results {
                return GalleryListResult(galleries: [GalleryInfo(gid: id, token: "fixture", title: title)])
            }
        }
        // Deliberately distinct responses prove the UI chose the expected request.
        // Keep the original home fixture and other paths stable.
        switch URLComponents(string: url)?.path {
        case "/tag/artist:drawer fixture":
            return GalleryListResult(galleries: [
                .init(gid: 900010000499, token: "fixture", title: "Drawer tag first page")
            ])
        case "/tag/artist:\(historyTag)" where historyTagFixtureEnabled:
            return GalleryListResult(galleries: [historyTagResult])
        case "/popular":
            return GalleryListResult(galleries: [
                GalleryInfo(gid: 900010000004, token: "fixture", title: "Synthetic popular launch")
            ])
        case "/toplist.php":
            return GalleryListResult(galleries: [
                GalleryInfo(gid: 900010000005, token: "fixture", title: "Synthetic ranking launch")
            ])
        case "/watched" where AppSettings.shared.launchPage == AppSettings.launchPageSubscription:
            return GalleryListResult(galleries: [
                GalleryInfo(gid: 900010000008, token: "fixture", title: "Synthetic subscription launch")
            ])
        default:
            let gallery = if coldReaderMode?.hasPrefix("missing-") == true {
                missingCountGallery
            } else {
                coldReaderMode == nil ? synthetic : coldGallery
            }
            if ProcessInfo.processInfo.environment["EH_FIXTURE_LIST_PRESENTATION"] == "1" {
                return GalleryListResult(galleries: [gallery, secondLayoutGallery])
            }
            if ProcessInfo.processInfo.environment["EH_FIXTURE_LIST_ROWS"] == "1" {
                // Every field a list card binds, across the category colours.
                let categories: [EhCategory] = [.doujinshi, .manga, .artistCG, .gameCG, .western,
                                                .nonH, .imageSet, .cosplay, .asianPorn, .misc]
                return GalleryListResult(galleries: categories.enumerated().map { index, category in
                    GalleryInfo(gid: 900010000400 + Int64(index), token: "fixture",
                                title: "List row fixture \(index) with a title long enough to wrap onto a second line",
                                thumb: coverPreviewFixtureURL.absoluteString, category: category,
                                posted: "2026-12-0\(index % 9 + 1) 12:3\(index)", uploader: "Fixture uploader \(index)",
                                rating: Float(index % 6) * 0.9, pages: 10 + index,
                                simpleTags: ["female:fixture tag", "language:english"],
                                simpleLanguage: index % 3 == 0 ? "EN" : nil,
                                favoriteSlot: index % 4 == 1 ? 0 : -2)
                })
            }
            // `EH_FIXTURE_LONG_LIST=N`: N more rows after the synthetic gallery on one page, a list
            // long enough to scroll through without loading another page.
            if let count = Int(ProcessInfo.processInfo.environment["EH_FIXTURE_LONG_LIST"] ?? ""), count > 0 {
                let categories: [EhCategory] = [.doujinshi, .manga, .artistCG, .gameCG, .western,
                                                .nonH, .imageSet, .cosplay, .asianPorn, .misc]
                return GalleryListResult(galleries: [gallery] + (1...count).map { index in
                    GalleryInfo(gid: 900010030000 + Int64(index), token: "fixture", title: "Long list row \(index)",
                                category: categories[index % categories.count],
                                posted: "2026-12-0\(index % 9 + 1) 12:00", uploader: "Fixture uploader",
                                rating: Float(index % 6) * 0.9, pages: 10 + index,
                                simpleTags: ["female:fixture tag", "language:english"])
                })
            }
            if coldReaderMode == "scrolled-reset" {
                let fillers = (0..<12).map { index in
                    GalleryInfo(gid: 900010000150 + Int64(index), token: "fixture",
                                title: "Resume list filler \(index)", pages: 3)
                }
                return GalleryListResult(galleries: Array(fillers.prefix(8)) + [gallery] + Array(fillers.dropFirst(8)))
            }
            return GalleryListResult(galleries: [gallery])
        }
    }
}

/// Only the synthetic reader launch needs asynchronous local data setup.
struct EhOfflineReaderFixtureHost: View {
    @State private var ready: Bool?
    var body: some View {
        Group {
            switch ready {
            case .some(true): MainTabView().ehToastHost()
            case .some(false): Text("Unable to seed offline reader fixture")
            case nil: ProgressView()
            }
        }
        .task { ready = await EhOfflineUIFixture.seedReaderFiles() }
    }
}
#endif

