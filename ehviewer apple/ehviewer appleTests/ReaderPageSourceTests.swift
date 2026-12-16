//
//  ReaderPageSourceTests.swift
//  ehviewer appleTests
//
//  The reader on its page source, the gallery's queen (Android EhGalleryProvider over
//  SpiderQueen), driven by a scripted site through the engine's transport seam.
//

import Foundation
import ImageIO
import Observation
import Testing
import UniformTypeIdentifiers
import EhModels
import EhSettings
import EhSpider
@testable import ehviewer_apple

/// A scripted e-hentai site: gallery pages with preview links, `/s/` pages, `showpage` and
/// images. It records requests and can hold, fail or slow down single images.
private actor ReaderTestSite {
    let pages: Int
    private(set) var detailRequests = 0
    private(set) var imageRequests: [Int] = []
    private(set) var progressReports = 0
    var brokenGalleries: Set<Int64> = []
    var imageFailures: [Int: Int] = [:]
    var imageGates: [Int: ReaderTestGate] = [:]
    var images: [Int: Data] = [:]
    var chunks = 1

    init(pages: Int) { self.pages = pages }

    func configure(_ change: @Sendable (isolated ReaderTestSite) -> Void) { change(self) }

    static func token(_ index: Int) -> String { String(format: "%010x", 0xbee00 + index) }

    static func pageURL(gid: Int64, _ index: Int) -> String {
        "https://e-hentai.org/s/\(token(index))/\(gid)-\(index + 1)"
    }

    nonisolated func transport(_ mode: SpiderQueen.Mode) -> SpiderTransport {
        SpiderTransport(receive: { try await self.serve($0) },
                        receiveImage: { try await self.serveImage($0, progress: $1) })
    }

    private func response(_ url: URL, status: Int = 200, type: String, length: Int? = nil) -> HTTPURLResponse {
        var headers = ["Content-Type": type]
        if let length { headers["Content-Length"] = String(length) }
        return HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    private func serve(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let parts = url.path.split(separator: "/").map(String.init)
        if parts.first == "g", parts.count >= 2, let gid = Int64(parts[1]) {
            detailRequests += 1
            if brokenGalleries.contains(gid) {
                return (Data("busy".utf8), response(url, status: 503, type: "text/html"))
            }
            var html = "<table><tr><td class=\"gdt1\">Length:</td><td class=\"gdt2\">\(pages) pages</td></tr></table>"
            for index in 0..<pages {
                html += "<a href=\"\(Self.pageURL(gid: gid, index))\"><div title=\"Page \(index + 1):\"></div></a>"
            }
            return (Data(html.utf8), response(url, type: "text/html"))
        }
        if parts.first == "s", parts.count == 3, let number = Int(parts[2].split(separator: "-").last ?? "") {
            let html = "<img alt=\"\" id=\"img\" src=\"https://img.reader.invalid/\(number - 1).png\" style=\"\">"
                + "<script>var showkey=\"k1\";</script>"
            return (Data(html.utf8), response(url, type: "text/html"))
        }
        if url.path == "/api.php", let body = request.httpBody,
           let json = try JSONSerialization.jsonObject(with: body) as? [String: Any], let page = json["page"] as? Int {
            let reply: [String: Any] = [
                "i3": "<a href=\"#\"><img id=\"img\" src=\"https://img.reader.invalid/\(page - 1).png\" style=\"\" /></a>",
                "s": "k1",
            ]
            return (try JSONSerialization.data(withJSONObject: reply), response(url, type: "application/json"))
        }
        throw URLError(.unsupportedURL)
    }

    private func serveImage(_ request: URLRequest,
                            progress: @escaping SpiderTransport.Progress) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let index = try #require(Int(url.deletingPathExtension().lastPathComponent))
        imageRequests.append(index)
        if let gate = imageGates[index] { await gate.wait() }
        if let failures = imageFailures[index], failures > 0 {
            imageFailures[index] = failures - 1
            return (Data("<html>missing</html>".utf8), response(url, status: 404, type: "text/html"))
        }
        let data = images[index] ?? readerTestPNG(width: 2, height: 3)
        let length = Int64(data.count)
        for chunk in 1...max(1, chunks) {
            progress(length, length * Int64(chunk) / Int64(max(1, chunks)), data.count / max(1, chunks))
            progressReports += 1
            if chunks > 1 { try await Task.sleep(for: .milliseconds(120)) }
        }
        return (data, response(url, type: "image/png", length: data.count))
    }
}

private actor ReaderTestGate {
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

private func readerTestPNG(width: Int, height: Int) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

@MainActor
private func eventually(_ timeout: Duration = .seconds(10), _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

/// One reader on its own registry, storage and site.
@MainActor
private final class ReaderHarness {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("reader-source-\(UUID())")
    let site: ReaderTestSite
    let registry: SpiderQueenRegistry
    let gid = Int64.random(in: 900_020_000_000...900_029_999_999)
    let token = "0123456789"
    let pages: Int

    init(pages: Int = 12, workers: Int = 1, preload: Int = 2) {
        self.pages = pages
        let site = ReaderTestSite(pages: pages)
        self.site = site
        // A closed reader's queen goes at once here; the 3 s delay has its own tests in EhSpider.
        registry = SpiderQueenRegistry(directory: root, workers: workers, preload: preload,
                                       readReleaseDelay: .zero) { site.transport($0) }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var gallery: GalleryInfo { GalleryInfo(gid: gid, token: token, title: "Reader source fixture", pages: pages) }

    /// The first preview page of the detail page, as the detail screen hands it over.
    var previews: PreviewSet {
        .large((0..<pages).map { LargePreview(position: $0, pageUrl: ReaderTestSite.pageURL(gid: gid, $0)) })
    }

    func reader(direction: ReadingDirection = .leftToRight, decodeAdmission: BitmapDecodeAdmission<PlatformImage>? = nil,
                pageSaver: ReaderViewModel.PageSaver? = nil) -> ReaderViewModel {
        let vm = ReaderViewModel(readingDirection: direction, decodeAdmission: decodeAdmission,
                                 spiderRegistry: registry, pageSaver: pageSaver)
        vm.startPageInput()
        return vm
    }

    func open(_ vm: ReaderViewModel, at page: Int, seeded: Bool = true, hint: GalleryInfo? = nil) async {
        await vm.openGallery(gid: gid, token: token, pageCount: seeded ? pages : 0,
                             previewSet: seeded ? previews : nil, initialPage: page, galleryHint: hint)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReaderPageSourceTests {
    /// Android's pager binds the current page, then the previous, then the next; the last
    /// request decides the preload window. The detail page's tokens spare the gallery page.
    @Test func openingRequestsCurrentThenNeighboursAndSeedSparesTheGalleryPage() async {
        let harness = ReaderHarness(pages: 12, workers: 1, preload: 2)
        let vm = harness.reader()
        await harness.open(vm, at: 5)
        #expect(vm.totalPages == 12)
        #expect(vm.requestedPagesForTests == [4, 5, 6])
        #expect(await eventually { await harness.site.imageRequests.count == 5 })
        #expect(await harness.site.imageRequests == [5, 4, 6, 7, 8])
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await harness.site.imageRequests.count == 5, "Nothing beyond the preload window.")
        #expect(await harness.site.detailRequests == 0)
        #expect(await eventually { vm.image(at: 5) != nil && vm.image(at: 4) != nil && vm.image(at: 6) != nil })
        vm.stopPageInput()
    }

    @Test func scrollModeBindsTheCurrentPageThenUpwardsThenDownwards() async {
        let harness = ReaderHarness(pages: 20, workers: 1, preload: 0)
        let gate = ReaderTestGate()
        await harness.site.configure { $0.imageGates[10] = gate }
        let vm = harness.reader(direction: .topToBottom)
        await harness.open(vm, at: 10)
        #expect(vm.requestedPagesForTests == Set(6...14))
        await gate.open()
        #expect(await eventually { await harness.site.imageRequests.count == 9 })
        #expect(await harness.site.imageRequests == [10, 9, 8, 7, 6, 11, 12, 13, 14])
        vm.stopPageInput()
    }

    @Test func pagesLeavingTheWindowAreCancelledAndEnteringPagesRequested() async {
        let harness = ReaderHarness(pages: 12, workers: 1, preload: 0)
        let gate = ReaderTestGate()
        await harness.site.configure { $0.imageGates[5] = gate }
        let vm = harness.reader()
        await harness.open(vm, at: 5)
        #expect(await eventually { await harness.site.imageRequests == [5] })
        #expect(vm.navigate(.jump(10))?.page == 10)
        #expect(await eventually { vm.requestedPagesForTests == [9, 10, 11] })
        await gate.open()
        #expect(await eventually { await harness.site.imageRequests.count == 4 })
        try? await Task.sleep(for: .milliseconds(300))
        // 4 and 6 left the window while queued; 5 was already loading and finishes.
        #expect(await harness.site.imageRequests == [5, 10, 9, 11])
        vm.stopPageInput()
    }

    /// A finished page is decoded through the shared decode admission (off the main actor)
    /// and published; nothing is decoded while the slot is held by another page.
    @Test func finishedPageDecodesThroughTheDecodeSlotThenShows() async {
        let harness = ReaderHarness(pages: 3, workers: 1, preload: 0)
        let admission = BitmapDecodeAdmission<PlatformImage>(capacity: 1)
        let hold = DispatchSemaphore(value: 0)
        let occupied = Task { await admission.decode { hold.wait(); return nil } }
        #expect(await eventually { admission.inFlightCount == 1 })
        let vm = harness.reader(decodeAdmission: admission)
        let revision = vm.displayRevision
        await harness.open(vm, at: 0)
        #expect(await eventually { admission.pendingCount >= 1 })
        #expect(vm.image(at: 0) == nil)
        hold.signal()
        await occupied.value
        #expect(await eventually { vm.image(at: 0) != nil })
        #expect(vm.displayRevision != revision)
        #expect(vm.errorPages.isEmpty && vm.downloadProgress.isEmpty)
        vm.stopPageInput()
    }

    @Test func failedPageShowsTheEngineErrorAndRetryForcesANewDownload() async {
        let harness = ReaderHarness(pages: 3, workers: 1, preload: 0)
        await harness.site.configure { $0.imageFailures[1] = 1 }
        let vm = harness.reader()
        await harness.open(vm, at: 1)
        #expect(await eventually { vm.errorPages.contains(1) })
        #expect(vm.errorMessages[1] == "Bad code: 404")
        #expect(vm.image(at: 1) == nil)
        let before = await harness.site.imageRequests.filter { $0 == 1 }.count

        vm.retryLoadPage(1)
        #expect(vm.errorPages.isEmpty && vm.errorMessages.isEmpty)
        #expect(await eventually { vm.image(at: 1) != nil })
        #expect(await harness.site.imageRequests.filter { $0 == 1 }.count == before + 1)
        vm.stopPageInput()
    }

    /// A download of the same gallery shares the queen and resets its pages; a page that
    /// shows a bitmap keeps it (no flicker, no second decode).
    @Test func attachingDownloadKeepsTheShownBitmap() async throws {
        let harness = ReaderHarness(pages: 4, workers: 1, preload: 0)
        let vm = harness.reader()
        await harness.open(vm, at: 1)
        #expect(await eventually { vm.image(at: 1) != nil })
        let shown = try #require(vm.image(at: 1))
        let revision = vm.displayRevision

        let download = harness.registry.obtain(harness.gallery, mode: .download,
                                               downloadDirectory: harness.root.appendingPathComponent("download"))
        #expect(vm.image(at: 1) === shown)
        var finished = false
        for await event in download.events {
            if case let .finish(_, downloaded, total) = event, total > 0, downloaded == total {
                finished = true
                break
            }
        }
        #expect(finished)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(vm.image(at: 1) === shown)
        #expect(vm.displayRevision == revision)
        await harness.registry.releaseAndDrain(download)
        vm.stopPageInput()
    }

    /// Closing keeps the reading position in SpiderInfo and gives the queen back.
    @Test func closingPutsTheStartPageAndReleasesTheQueen() async throws {
        let harness = ReaderHarness(pages: 8, workers: 1, preload: 0)
        let starts = ReaderLines()
        harness.registry.setLogHandler { if $0.contains("] start: ") { starts.append($0) } }
        let vm = harness.reader()
        await harness.open(vm, at: 6)
        #expect(vm.hasPageSourceForTests)
        vm.stopPageInput()
        #expect(!vm.hasPageSourceForTests)

        // A queen obtained after the close is a new one (the reader's was released), and it
        // finds the reading position in the persisted SpiderInfo.
        #expect(await eventually {
            let lease = harness.registry.obtain(harness.gallery, mode: .read)
            let startPage = lease.queen.startPage()
            harness.registry.release(lease)
            return startPage == 6 && starts.all.count >= 2
        })
    }

    @Test func startUpFailureShowsTheErrorAndOpeningAgainObtainsANewQueen() async {
        let harness = ReaderHarness(pages: 5, workers: 1, preload: 0)
        let gid = harness.gid
        await harness.site.configure { $0.brokenGalleries = [gid] }
        let vm = harness.reader()
        await harness.open(vm, at: 0, seeded: false)
        #expect(vm.totalPages == 0)
        #expect(await harness.site.detailRequests == 1)

        await harness.site.configure { $0.brokenGalleries = [] }
        await harness.open(vm, at: 0, seeded: false)
        #expect(vm.totalPages == 5)
        #expect(await harness.site.detailRequests == 2)
        #expect(await eventually { vm.image(at: 0) != nil })
        vm.stopPageInput()
    }

    /// Progress of pages that are not bound (the preload window) writes nothing a view
    /// observes; they are decoded ahead, so turning to them shows them at once.
    @Test func offScreenProgressIsUnobservedAndDecodedAheadPagesShowAtOnce() async throws {
        let harness = ReaderHarness(pages: 12, workers: 3, preload: 2)
        let gate = ReaderTestGate()
        await harness.site.configure {
            $0.chunks = 3
            $0.imageGates[2] = gate
            $0.imageGates[3] = gate
        }
        let vm = harness.reader()
        await harness.open(vm, at: 0)
        #expect(await eventually { vm.image(at: 0) != nil && vm.image(at: 1) != nil })
        try? await Task.sleep(for: .milliseconds(200))
        let reportsBefore = await harness.site.progressReports

        let changed = ReaderLines()
        withObservationTracking {
            _ = vm.downloadProgress
            _ = vm.errorPages
            _ = vm.errorMessages
            _ = vm.displayRevision
            _ = vm.totalPages
            _ = vm.currentPage
        } onChange: { changed.append("changed") }
        await gate.open()
        #expect(await eventually { vm.cachedImages[2] != nil && vm.cachedImages[3] != nil })
        #expect(await harness.site.progressReports >= reportsBefore + 6)
        #expect(changed.all.isEmpty)

        #expect(vm.navigate(.step(forward: true, automatic: false))?.page == 1)
        #expect(await eventually { vm.requestedPagesForTests == [0, 1, 2] })
        #expect(vm.image(at: 2) != nil, "A page decoded ahead shows as soon as it is bound.")
        vm.stopPageInput()
    }

    /// Saving a page into the download happens after it is shown, never before.
    @Test func syncWhileReadingSavesTheShownPageWithoutDelayingIt() async throws {
        let original = AppSettings.shared.syncDownloadWhileReading
        AppSettings.shared.syncDownloadWhileReading = true
        defer { AppSettings.shared.syncDownloadWhileReading = original }
        let harness = ReaderHarness(pages: 3, workers: 1, preload: 0)
        let saves = ReaderSaves()
        let vm = harness.reader(pageSaver: { gallery, page, data, ext in
            await saves.receive(gallery: gallery.gid, page: page, data: data, ext: ext)
        })
        await harness.open(vm, at: 0, hint: harness.gallery)
        #expect(await eventually { vm.image(at: 0) != nil })
        #expect(await eventually { await saves.count >= 1 })
        // The saver is still held: publication did not wait for it.
        let first = try #require(await saves.first)
        #expect(first.gallery == harness.gid)
        #expect(first.page == 0)
        #expect(first.ext == ".png")
        #expect(first.data == (await vm.pageExport(0))?.bytes)
        await saves.release()
        vm.stopPageInput()
    }

    @Test func lateResultsOfAPreviousGalleryAreDropped() async {
        let harness = ReaderHarness(pages: 3, workers: 1, preload: 0)
        let gate = ReaderTestGate()
        await harness.site.configure { $0.imageGates[0] = gate }
        let vm = harness.reader()
        await harness.open(vm, at: 0)
        #expect(await eventually { await harness.site.imageRequests == [0] })

        // Another gallery replaces it; that one cannot start.
        let other = harness.gid + 1
        await harness.site.configure { $0.brokenGalleries = [other] }
        await vm.openGallery(gid: other, token: harness.token, pageCount: 0, previewSet: nil, initialPage: 0)
        #expect(vm.totalPages == 0)
        await gate.open()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(vm.cachedImages.isEmpty)
        #expect(vm.errorPages.isEmpty)
        #expect(vm.downloadProgress.isEmpty)
        vm.stopPageInput()
    }

    @Test func exportReadsTheQueensBytesOfAFinishedPageOnly() async {
        let harness = ReaderHarness(pages: 6, workers: 1, preload: 0)
        let vm = harness.reader()
        await harness.open(vm, at: 2)
        #expect(await eventually { vm.image(at: 2) != nil })
        #expect(await vm.pageExport(2)?.bytes == readerTestPNG(width: 2, height: 3))
        #expect(await vm.pageExport(5) == nil, "An unrequested page has no bytes to export.")
        #expect(await vm.pageExport(6) == nil)
        vm.stopPageInput()
    }

    /// Another reader window of the same gallery learns a page's shape from the shared decode.
    @Test func sharedDecodeTeachesAnotherReaderThePageShape() async throws {
        let harness = ReaderHarness(pages: 9, workers: 1, preload: 0)
        await harness.site.configure { $0.images[4] = readerTestPNG(width: 48, height: 24) }
        let owner = harness.reader()
        await harness.open(owner, at: 4)
        #expect(await eventually { owner.image(at: 4) != nil })

        let viewer = ReaderViewModel()
        _ = viewer.prepareForGallery(targetGid: harness.gid, targetToken: harness.token)
        viewer.totalPages = 9
        viewer.applyOpeningPage(4, galleryID: harness.gid)
        viewer.updateLayout(screenWidth: 1024, screenHeight: 680)
        viewer.computeSpreads()
        viewer.learnCachedSpreadShapes(for: [3, 4])
        #expect(viewer.spreads[viewer.spreadIndex(for: 4)].pages == [4])
        #expect(viewer.cachedImages.isEmpty)
        owner.stopPageInput()
    }
}

private final class ReaderLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
}

private actor ReaderSaves {
    struct Save: Sendable { let gallery: Int64; let page: Int; let data: Data; let ext: String }
    private var saves: [Save] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var released = false

    func receive(gallery: Int64, page: Int, data: Data, ext: String) async {
        saves.append(Save(gallery: gallery, page: page, data: data, ext: ext))
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    var count: Int { saves.count }
    var first: Save? { saves.first }

    func release() {
        released = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}
