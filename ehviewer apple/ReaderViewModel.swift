//
//  ReaderViewModel.swift
//  ehviewer apple
//
//  阅读器 ViewModel — 管理页面加载、双页逻辑、预加载策略、内存优化
//  从 ImageReaderView.swift 分离，对齐 Android GalleryActivity ViewModel
//

import SwiftUI
import EhModels
import EhParser
import EhSpider
import EhSettings
import EhDownload
import EhAPI

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import ImageIO

// MARK: - Reading Direction

enum ReadingDirection: Int, CaseIterable {
    case leftToRight = 0
    case rightToLeft = 1
    case topToBottom = 2

    init(persistedRawValue: Int) {
        // Older settings exposed 3 as “滚动模式”; it already read as vertical.
        self = Self(rawValue: persistedRawValue) ?? .topToBottom
    }

    /// Opening the picker or reselecting the current direction must not rewrite a legacy value.
    func persistedUpdate(from storedValue: Int) -> Int? {
        self == Self(persistedRawValue: storedValue) ? nil : rawValue
    }

    @MainActor static var preferred: Self {
        .init(persistedRawValue: AppSettings.shared.readingDirection)
    }

    @MainActor func saveAsDefault() {
        guard let update = persistedUpdate(from: AppSettings.shared.readingDirection) else { return }
        AppSettings.shared.readingDirection = update
    }

    var label: String {
        switch self {
        case .leftToRight: return "从左至右"
        case .rightToLeft: return "从右至左"
        case .topToBottom: return "从上至下"
        }
    }

    var icon: String {
        switch self {
        case .leftToRight: return "arrow.right"
        case .rightToLeft: return "arrow.left"
        case .topToBottom: return "arrow.down"
        }
    }
}

// MARK: - Page Spread (双页模式数据模型)

/// 一个"展页"— 单页或双页并排
struct PageSpread: Identifiable, Equatable {
    let id: Int
    let primaryPage: Int
    let secondaryPage: Int?

    var pages: [Int] {
        if let s = secondaryPage { return [primaryPage, s] } else { return [primaryPage] }
    }

    var isSingle: Bool { secondaryPage == nil }
}

// MARK: - ReaderViewModel

@MainActor
@Observable
class ReaderViewModel {

    #if DEBUG
    /// Test-only boundaries for running the real response pipeline without any shared disk or service.
    struct DirectResponseFixture {
        let session: URLSession
        let retryURL: URL
        let beforeDecode: (URL) async -> Void
        let cacheWriter: (Data, Int64, Int) async -> Void
        var persistentWriter: ((Data, Int64, Int) async -> Void)? = nil
        var fallbackData: ((URL) async -> Data?)? = nil
        var fallbackCacheWriter: ((Data, Int64, Int) async -> Void)? = nil
    }

    @ObservationIgnored var directResponseFixture: DirectResponseFixture?
    #endif

    // MARK: - Page State

    private(set) var currentPage: Int = 0 {
        didSet {
            if currentPage != oldValue { pageSelectionGeneration &+= 1 }
        }
    }
    @ObservationIgnored private var pageSelectionGeneration: UInt64 = 0
    @ObservationIgnored private var pageMaintenanceGeneration: UInt64 = 0
    var totalPages: Int = 0
    var gid: Int64 = 0
    var token: String = ""
    /// Visible index reported by the continuous vertical viewport.
    var verticalScrollPage: Int? = 0

    enum PageCommand {
        case step(forward: Bool, automatic: Bool)
        case jump(Int)
        case seek(Int)
        case horizontalViewport(Int)
        case verticalViewport(Int)
        /// The iOS reader's pager or strip now shows this page.
        case viewport(Int)
    }

    struct PageTurn {
        let page: Int
        let hidesChrome: Bool
    }

    struct VerticalPositionRequest: Equatable {
        let page: Int
        let waitsForLayout: Bool
        let id = UUID()
    }

    private(set) var verticalPositionRequest: VerticalPositionRequest?
    @ObservationIgnored private var acceptsPageInput = false
    @ObservationIgnored private var pageTurnTask: Task<Void, Never>?
    @ObservationIgnored private var horizontalPaging = ReaderPagingCommit()
    @ObservationIgnored private var viewportRevision: UInt64 = 0
    @ObservationIgnored private var viewportSize: CGSize?
    @ObservationIgnored private var horizontalMagnificationRevision: UInt64 = 0
    private(set) var fixedHorizontalScale: CGFloat = 1

    struct HorizontalMagnificationOrigin: Equatable {
        let surface: ReaderPagingCommit.Surface
        let anchor: Int
        let reader: UInt64
        let selection: UInt64
        let layout: UInt64
        let spread: UInt64
    }

    func horizontalMagnificationOrigin(_ surface: ReaderPagingCommit.Surface, anchor: Int) -> HorizontalMagnificationOrigin? {
        guard acceptsHorizontalPaging(surface), horizontalAnchor(for: surface) == anchor else { return nil }
        return .init(surface: surface, anchor: anchor, reader: readerImageSession, selection: pageSelectionGeneration,
                     layout: horizontalMagnificationRevision, spread: surface == .spread ? spreadLayoutRevision : 0)
    }

    func commitHorizontalMagnification(_ scale: CGFloat, from origin: HorizontalMagnificationOrigin) {
        guard horizontalMagnificationOrigin(origin.surface, anchor: origin.anchor) == origin,
              scale.isFinite, scale > 0 else { return }
        let bounded = min(10, max(0.1, scale))
        if abs(fixedHorizontalScale - bounded) > 0.0001 { fixedHorizontalScale = bounded }
    }
    #if os(iOS)
    @ObservationIgnored private var verticalViewportNeedsInput = true

    /// ScrollView can publish a different top ID while preserving the same
    /// artwork offset through a resize, pinch, or explicit page placement.
    func requireFreshVerticalViewportInput() {
        verticalViewportNeedsInput = true
    }

    /// Only a fresh native drag or an explicit viewport step releases the
    /// layout hold. Programmatic repositioning is not a reading action.
    func beginVerticalViewportInput() {
        guard acceptsPageInput, readingDirection == .topToBottom else { return }
        verticalViewportNeedsInput = false
    }
    #endif


    private func pagingOrigin(_ surface: ReaderPagingCommit.Surface) -> ReaderPagingCommit.Origin {
        .init(surface: surface, page: currentPage, selection: pageSelectionGeneration,
              viewport: viewportRevision, spreadLayout: surface == .spread ? spreadLayoutRevision : 0)
    }

    private func acceptsHorizontalPaging(_ surface: ReaderPagingCommit.Surface) -> Bool {
        acceptsPageInput && totalPages > 0 && readingDirection != .topToBottom &&
            (surface == .spread) == isDoublePageEnabled
    }

    func beginHorizontalPaging(_ surface: ReaderPagingCommit.Surface) {
        guard acceptsHorizontalPaging(surface) else { return }
        horizontalPaging.begin(pagingOrigin(surface))
    }

    func cancelHorizontalPaging(_ surface: ReaderPagingCommit.Surface) {
        horizontalPaging.cancel(surface)
    }

    func invalidateHorizontalPaging() {
        viewportRevision &+= 1
    }

    func settleHorizontalPaging(_ surface: ReaderPagingCommit.Surface, anchor: Int?) -> ReaderPagingCommit.Outcome {
        guard acceptsHorizontalPaging(surface) else {
            horizontalPaging.cancel(surface)
            return .unchanged
        }
        let candidate = surface == .spread ? pageTurnTarget(forSpreadID: anchor) : anchor
        return horizontalPaging.settle(at: pagingOrigin(surface), candidate: candidate, totalPages: totalPages)
    }

    func startPageInput() {
        acceptsPageInput = true
        readerSurfaceRetired = false
    }

    func stopPageInput() {
        acceptsPageInput = false
        #if os(iOS)
        requireFreshVerticalViewportInput()
        #endif
        horizontalPaging = ReaderPagingCommit()
        readerSurfaceRetired = true
        retireImageWork()
    }

    /// The reader session is the only writer of logical page and reading progress.
    /// Page controls send intents; viewport bindings never persist their positions.
    @discardableResult
    func navigate(_ command: PageCommand, progress: ReaderProgressStore = .init()) -> PageTurn? {
        guard acceptsPageInput, totalPages > 0 else { return nil }
        let target: Int
        let viewportIsVertical: Bool
        let keepsChrome: Bool
        switch command {
        case let .step(forward, automatic):
            if isDoublePageEnabled {
                let next = spreadIndex(for: currentPage) + (forward ? 1 : -1)
                guard spreads.indices.contains(next) else { return nil }
                target = spreads[next].primaryPage
            } else {
                target = currentPage + (forward ? 1 : -1)
            }
            viewportIsVertical = false
            keepsChrome = automatic
        case let .jump(page):
            target = max(0, min(totalPages - 1, page))
            viewportIsVertical = false
            keepsChrome = false
        case let .seek(page):
            target = page
            viewportIsVertical = false
            keepsChrome = true
        case let .horizontalViewport(page):
            guard readingDirection != .topToBottom else { return nil }
            target = page
            viewportIsVertical = false
            keepsChrome = false
        case let .viewport(page):
            target = page
            viewportIsVertical = readingDirection == .topToBottom
            keepsChrome = true
        case let .verticalViewport(page):
            guard readingDirection == .topToBottom else { return nil }
            #if os(iOS)
            guard !verticalViewportNeedsInput else { return nil }
            #endif
            target = page
            viewportIsVertical = true
            keepsChrome = false
        }
        guard (0..<totalPages).contains(target), currentPage != target else { return nil }

        let previous = currentPage
        currentPage = target
        verticalScrollPage = target
        cancelDistantDownloads(from: target)
        syncSpreadIndex()
        if !viewportIsVertical && readingDirection == .topToBottom {
            #if os(iOS)
            requireFreshVerticalViewportInput()
            #endif
            verticalPositionRequest = .init(page: target, waitsForLayout: false)
        }
        persistPageSelection(in: progress)
        pageTurnTask?.cancel()
        preloadTask?.cancel()
        let selection = pageSelectionGeneration
        let session = readerImageSession
        pageTurnTask = Task { [weak self] in
            if viewportIsVertical {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard let self, !Task.isCancelled, self.acceptsPageInput,
                  self.readerImageSession == session, self.pageSelectionGeneration == selection else { return }
            await self.onPageChange(target)
        }
        return PageTurn(page: target, hidesChrome: !keepsChrome && target > previous)
    }

    // MARK: - Double Page

    /// Whether the current reading direction and window use two-page spreads.
    var isDoublePageEnabled: Bool = false
    /// 页面展页列表 (单页模式下每个 spread 只有一页)
    var spreads: [PageSpread] = []
    /// Page shapes belong to this gallery, not to the evictable pixel cache.
    @ObservationIgnored private var landscapePages: Set<Int> = []
    private(set) var spreadLayoutRevision: UInt64 = 0
    /// 当前展页索引 (Perf P0-1: Optional for scrollPosition binding)
    var currentSpreadIndex: Int? = 0

    // MARK: - Image Loading

    var imageURLs: [Int: String] = [:]
    /// 已解码的图片 (Observable 层，触发 SwiftUI 刷新)
    var cachedImages: [Int: PlatformImage] = [:]
    var errorPages: Set<Int> = []
    var errorMessages: [Int: String] = [:]
    var retryingPages: [Int: Int] = [:]
    var downloadProgress: [Int: Double] = [:]
    var retryGeneration: [Int: Int] = [:]

    // MARK: - Visual

    // dominantColors 已移除 — 节省 OLED 电量，使用纯黑背景

    // MARK: - Private (不驱动 UI，无需触发 SwiftUI 刷新)

    /// Perf: 以下属性仅用于内部状态管理，不被任何 View 读取，
    /// 标记 @ObservationIgnored 避免写入时触发冗余 body 重绘
    private struct PreviewToken {
        let value: String
        var gridBatch: Int? = nil // Unverified until its page request resolves.
    }
    @ObservationIgnored private var pTokens: [Int: PreviewToken] = [:]
    @ObservationIgnored private var previewTokenContext: CloudFavoriteContext?
    @ObservationIgnored private var previewLayout: PreviewBatchLayout?
    @ObservationIgnored private var previewRequests = PreviewBatchRequests<PreviewRequest>()
    @ObservationIgnored private var showKeys: [Int: String] = [:]
    /// 每页最近一次页面返回的 nl key — 用于跳过挂掉的 H@H 节点 (对齐 Android skipHathKey)
    @ObservationIgnored private var skipHathKeys: [Int: String] = [:]
    /// 已经用过的 nl key — 服务器重复返回同一个 key 说明没有别的节点了，不再重试
    @ObservationIgnored private var usedSkipHathKeys: [Int: Set<String>] = [:]
    @ObservationIgnored private var loadingPages: [Int: UUID] = [:]
    @ObservationIgnored private var pageRetryOwners: [Int: UUID] = [:]
    @ObservationIgnored private var downloadingImages: Set<Int> = []
    /// 正在进行的单页下载。由 ViewModel 持有，不随视图或预加载任务被取消。
    @ObservationIgnored private var downloadTasks: [Int: (id: UUID, task: Task<Void, Never>)] = [:]
    /// 后台预加载任务 —— 翻页时取消上一轮，避免快速翻页堆积并发请求
    @ObservationIgnored private var preloadTask: Task<Void, Never>?
    /// 上一次预加载的锚点页 —— 用来推断翻页方向
    @ObservationIgnored private var lastPreloadAnchor: Int?
    @ObservationIgnored private var downloadDir: URL?
    var pagePreviewDirectory: URL? { downloadDir }
    @ObservationIgnored private var openingGalleryHint: GalleryInfo?
    @ObservationIgnored let decodeReaderID = UUID()
    @ObservationIgnored private let decodeAdmission: BitmapDecodeAdmission<PlatformImage>
    @ObservationIgnored private var readerImageSession: UInt64 = 0
    @ObservationIgnored private var readerSurfaceRetired = false

    init(readingDirection: ReadingDirection = .leftToRight,
         saveReadingDirection: @escaping (ReadingDirection) -> Void = { _ in },
         decodeAdmission: BitmapDecodeAdmission<PlatformImage>? = nil) {
        self.readingDirection = readingDirection
        self.saveReadingDirection = saveReadingDirection
        self.decodeAdmission = decodeAdmission ?? Self.sharedDecodeAdmission
    }

    private static let sharedDecodeAdmission = BitmapDecodeAdmission<PlatformImage>(
        capacity: readerMemoryBytes <= 4 * 1024 * 1024 * 1024 ? 1 : 2
    )

    private func decodePage(
        _ page: Int, _ operation: @escaping @Sendable () -> PlatformImage?
    ) async -> PlatformImage? {
        await decodeAdmission.decode(owner: decodeReaderID, item: page,
                                     preferred: protectedVisiblePages(at: currentPage).contains(page),
                                     operation: operation)
    }

    private var canStartImageWork: Bool { !Task.isCancelled && !readerSurfaceRetired }

    /// Page cells may disappear during a turn without cancelling their bytes.
    /// Only the owning reader's retirement or gallery replacement ends all work.
    private func retireImageWork() {
        readerImageSession &+= 1
        pageMaintenanceGeneration &+= 1
        let previousPreviews = previewRequests
        previewRequests = .init()
        Task { await previousPreviews.retire() }
        pageTurnTask?.cancel()
        pageTurnTask = nil
        preloadTask?.cancel()
        preloadTask = nil
        for page in activeDownloadPages() { cancelDownload(page) }
        loadingPages.removeAll()
        pageRetryOwners.removeAll()
        downloadingImages.removeAll()
        retryingPages.removeAll()
        downloadProgress.removeAll()
    }

    @ObservationIgnored private var localPageRevisions: [Int: String] = [:]

    private enum DecodedPageSource {
        case local(URL)
        case web
    }

    /// Shared memory has one budget, but only readers of the same rendition
    /// can reuse a decoded page. Resolve the local-file preference before
    /// looking in the web cache for a partially downloaded gallery.
    private func decodedCacheKey(for page: Int) -> NSString? {
        if let source = imageURLs[page].flatMap(URL.init(string:)), source.isFileURL {
            return decodedCacheKey(for: page, source: .local(source))
        }
        guard imageURLs[page] != nil ||
                (downloadDir == nil && !OfflineGallery.isImported(gid: gid, token: token)) else { return nil }
        return decodedCacheKey(for: page, source: .web)
    }

    private func decodedCacheKey(for page: Int, source: DecodedPageSource) -> NSString {
        let identity = "\(gid):\(page):\(token.utf8.count):\(token)"
        switch source {
        case let .local(url):
            let revision = localPageRevisions[page, default: ""]
            return "file:\(identity):\(revision):\(url.standardizedFileURL.path)" as NSString
        case .web: return "web:\(identity)" as NSString
        }
    }

    private func sharedDecodedPage(at index: Int) -> PlatformImage? {
        guard let key = decodedCacheKey(for: index) else { return nil }
        return Self.imageCache.object(forKey: key)
    }

    /// 最大解码像素尺寸 (屏幕长边 × 3 倍，限制超大图解码内存)
    /// 15000×20000 的长条漫会被降采样到合理尺寸，避免 OOM
    /// 使用固定保守值避免在非主线程访问 UIApplication (MainActor-isolated)
    /// CGFloat 是 Sendable 的，nonisolated let 可安全跨隔离域访问
    nonisolated private static let maxDecodePixelSize: CGFloat = {
        #if os(iOS)
        // iPhone Pro Max @3x ≈ 2868px (当前最大 iPhone 屏幕像素)
        let screenMax: CGFloat = 2868
        #else
        // Mac Retina 5K 显示器
        let screenMax: CGFloat = 5120
        #endif
        return max(screenMax * 3, 4096) // 至少 4096px，最大约 3× 屏幕
    }()

    private static var readerMemoryBytes: UInt64 {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.largeReaderPages
            || (EhOfflineUIFixture.enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_LOW_MEMORY_PRELOAD"] == "1") {
            return 3_750 * 1024 * 1024
        }
        #endif
        return ProcessInfo.processInfo.physicalMemory
    }

    // The first tuning pass is deliberately confined to decoded, locally
    // available pages on older iOS hardware; network caching remains unchanged.
    private var restrictsLargeLocalPages: Bool {
        #if os(iOS)
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.largeReaderPages,
           ProcessInfo.processInfo.environment["EH_FIXTURE_READER_CACHE_VARIANT"] == "baseline" { return false }
        #endif
        return Self.readerMemoryBytes <= 4 * 1024 * 1024 * 1024 && downloadDir != nil
        #else
        return false
        #endif
    }

    private static let largePageCost = 32 * 1024 * 1024
    private static let retainedDecodedLimit = 384 * 1024 * 1024

    /// NSCache 后端: 根据设备物理内存动态调整
    /// 审计修复 M-1: iPhone SE (3GB) → 80MB; iPhone 15 Pro (6GB) → 200MB; Mac → 400MB
    /// cost 使用解码后像素字节数而非压缩数据大小
    private static let imageCache: NSCache<NSString, PlatformImage> = {
        let cache = NSCache<NSString, PlatformImage>()
        let physicalMemory = readerMemoryBytes // bytes
        let memoryGB = Double(physicalMemory) / (1024 * 1024 * 1024)
        
        let cacheLimitMB: Int
        if memoryGB < 4 {
            cacheLimitMB = 80   // iPhone SE, 低端设备
        } else if memoryGB < 6 {
            cacheLimitMB = 150  // iPhone 15 等中端
        } else if memoryGB < 8 {
            cacheLimitMB = 250  // iPhone 15 Pro, iPad
        } else {
            cacheLimitMB = 400  // Mac, 高端 iPad
        }
        
        cache.totalCostLimit = cacheLimitMB * 1024 * 1024
        cache.countLimit = min(40, cacheLimitMB / 5) // 每张约 5MB 估算
        return cache
    }()

    /// 降采样解码: 用 ImageIO 在解码阶段限制像素尺寸，而非先全量解码再缩放
    /// 一张 15000×20000 JPEG 全量解码 = 1.2GB; 降采样到 4096px 宽 ≈ 40MB
    /// 对于 GIF 动画: 直接使用 PlatformImage(data:) 保留所有帧，不做降采样
    nonisolated private static func downsampledImage(data: Data) -> PlatformImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary) else { return nil }
        return downsampledImage(source: source) { PlatformImage(data: data) }
    }

    nonisolated private static func downsampledImage(
        source: CGImageSource, fallback: () -> PlatformImage?
    ) -> PlatformImage? {
        // GIF 动画检测: 多帧图片直接解码，保留动画帧
        // CGImageSourceCreateThumbnailAtIndex 只提取第一帧, 会丢失动画
        let frameCount = CGImageSourceGetCount(source)
        if frameCount > 1 {
            return fallback()
        }

        // 获取原图尺寸
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let pixelWidth = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let pixelHeight = properties[kCGImagePropertyPixelHeight] as? CGFloat else {
            // 无法读取尺寸，退回普通解码但仍有 NSCache 保护
            return fallback()
        }

        let maxDimension = max(pixelWidth, pixelHeight)

        // 如果图片在安全范围内，直接解码
        if maxDimension <= maxDecodePixelSize {
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDimension,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
                return fallback()
            }
            #if os(iOS)
            return UIImage(cgImage: cgImage)
            #else
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            #endif
        }

        // 超大图: 降采样到 maxDecodePixelSize
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDecodePixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            return fallback()
        }
        #if os(iOS)
        return UIImage(cgImage: cgImage)
        #else
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #endif
    }

    /// 计算解码后图片的实际像素内存占用 (bytes)
    nonisolated private static func decodedCost(of image: PlatformImage) -> Int {
        #if os(iOS)
        guard let cg = image.cgImage else { return 1024 * 1024 } // 1MB fallback
        return cg.bytesPerRow * cg.height
        #else
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return 1024 * 1024 }
        return rep.bytesPerRow * rep.pixelsHigh
        #endif
    }

    /// 共享 URLSession (保持 cookies)
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.waitsForConnectivity = true
        config.httpMaximumConnectionsPerHost = 6
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            config.protocolClasses = [EhOfflineReaderMetadataProtocol.self]
        }
        #endif
        return URLSession(configuration: config)
    }()

    private static let pagesPattern = try! NSRegularExpression(
        pattern: #"(\d+)\s*pages?"#, options: .caseInsensitive
    )

    // MARK: - Double Page Logic

    @ObservationIgnored private var userDoublePageOverride: Bool?
    @ObservationIgnored private var windowDefaultsToSpreads = false
    /// The mode of this reader, not an observation of the default for new readers.
    private(set) var readingDirection: ReadingDirection
    @ObservationIgnored private let saveReadingDirection: (ReadingDirection) -> Void

    func toggleDoublePage() {
        guard readingDirection != .topToBottom else { return }
        setDoublePagePreference(!isDoublePageEnabled)
    }

    func setDoublePagePreference(_ enabled: Bool) {
        userDoublePageOverride = enabled
        resolveDoublePageMode()
    }

    func updateLayout(screenWidth: CGFloat, screenHeight: CGFloat) {
        let size = CGSize(width: screenWidth, height: screenHeight)
        if size != viewportSize {
            viewportSize = size
            horizontalMagnificationRevision &+= 1
            invalidateHorizontalPaging()
            #if os(iOS)
            requireFreshVerticalViewportInput()
            #endif
        }
        windowDefaultsToSpreads = screenWidth > screenHeight && screenWidth > 700
        resolveDoublePageMode()
    }

    func toggleHorizontalReadingDirection() {
        selectReadingDirection(readingDirection == .rightToLeft ? .leftToRight : .rightToLeft)
    }

    /// Commit layout and input mode together; only an explicit change updates the default.
    func selectReadingDirection(_ direction: ReadingDirection) {
        guard readingDirection != direction else { return }
        readingDirection = direction
        horizontalMagnificationRevision &+= 1
        invalidateHorizontalPaging()
        if direction == .topToBottom {
            #if os(iOS)
            requireFreshVerticalViewportInput()
            #endif
            verticalScrollPage = currentPage
            verticalPositionRequest = currentPage > 0 ? .init(page: currentPage, waitsForLayout: true) : nil
        } else {
            verticalPositionRequest = nil
        }
        resolveDoublePageMode()
        if totalPages > 0 { restoreCachedImages(around: currentPage) }
        saveReadingDirection(direction)
    }

    private func resolveDoublePageMode() {
        // Preserve the horizontal preference, but never use its spreads for
        // vertical page stepping, preload partners, or progress labels.
        applyDoublePageMode(readingDirection != .topToBottom &&
                            (userDoublePageOverride ?? windowDefaultsToSpreads))
    }

    private func applyDoublePageMode(_ enabled: Bool) {
        guard enabled != isDoublePageEnabled else { return }
        isDoublePageEnabled = enabled
        horizontalMagnificationRevision &+= 1
        invalidateHorizontalPaging()
        computeSpreads()
        syncSpreadIndex()
    }

    /// Project the committed logical page onto the requested layout.
    func horizontalAnchor(for surface: ReaderPagingCommit.Surface) -> Int? {
        guard totalPages > 0 else { return nil }
        return surface == .spread ? spreadIndex(for: currentPage) : currentPage
    }

    /// A different spread ID containing the current page is not a page turn.
    func pageTurnTarget(forSpreadID id: Int?) -> Int? {
        guard let id, spreads.indices.contains(id) else { return nil }
        let spread = spreads[id]
        return spread.pages.contains(currentPage) ? nil : spread.primaryPage
    }

    /// Publish every decoded source through the same path; ImageIO already
    /// applies the file's orientation, so this measures the displayed image.
    func publishDecodedPage(_ image: PlatformImage, at page: Int) {
        if recordPageShape(image, at: page) { reflowSpreads() }
        cachedImages[page] = image
    }

    /// A second reader window can already have these images in the shared
    /// cache. Learn their shape on the spread's loading task, not in its body.
    func learnCachedSpreadShapes(for pages: [Int]) {
        var changed = false
        for page in pages {
            if let image = image(at: page), recordPageShape(image, at: page) {
                changed = true
            }
        }
        if changed { reflowSpreads() }
    }

    private static func isLandscapePageImage(_ image: PlatformImage) -> Bool {
        let size = image.size
        return size.height > 0 && size.width > size.height
    }

    private func recordPageShape(_ image: PlatformImage, at page: Int) -> Bool {
        guard page > 0, page < totalPages else { return false }
        if Self.isLandscapePageImage(image) {
            return landscapePages.insert(page).inserted
        }
        return landscapePages.remove(page) != nil
    }

    private func reflowSpreads() {
        guard isDoublePageEnabled else { return }
        computeSpreads()
        syncSpreadIndex()
    }

    /// Cover and known wide images stay on their own. Only pair adjacent
    /// portrait/unknown pages; never pair across a wide image.
    func computeSpreads() {
        guard totalPages > 0 else { setSpreads([]); return }

        if !isDoublePageEnabled {
            setSpreads((0..<totalPages).map {
                PageSpread(id: $0, primaryPage: $0, secondaryPage: nil)
            })
            return
        }

        var result: [PageSpread] = []
        // 封面始终独占
        result.append(PageSpread(id: 0, primaryPage: 0, secondaryPage: nil))
        var i = 1
        var spreadIdx = 1
        while i < totalPages {
            if i + 1 < totalPages, !landscapePages.contains(i), !landscapePages.contains(i + 1) {
                result.append(PageSpread(id: spreadIdx, primaryPage: i, secondaryPage: i + 1))
                i += 2
            } else {
                result.append(PageSpread(id: spreadIdx, primaryPage: i, secondaryPage: nil))
                i += 1
            }
            spreadIdx += 1
        }
        setSpreads(result)
    }

    private func setSpreads(_ updated: [PageSpread]) {
        guard spreads != updated else { return }
        spreads = updated
        spreadLayoutRevision &+= 1
        updateDecodeVisibility()
    }

    /// 根据 currentPage 同步 currentSpreadIndex
    func syncSpreadIndex() {
        currentSpreadIndex = spreadIndex(for: currentPage)
        updateDecodeVisibility()
    }

    private func updateDecodeVisibility() {
        decodeAdmission.prioritize(protectedVisiblePages(at: currentPage), owner: decodeReaderID)
    }

    /// 查找某页所在的 spread 索引
    func spreadIndex(for page: Int) -> Int {
        spreads.firstIndex(where: { $0.pages.contains(page) }) ?? 0
    }

    // MARK: - Spread canvas

    struct SpreadPresentation {
        let canvas: ReaderImageCanvas
        var displayedPage: Int? = nil

        func page(at unitPoint: CGPoint) -> Int? {
            guard let layer = canvas.layers.first(where: { $0.unitRect.contains(unitPoint) }) else { return nil }
            return displayedPage ?? layer.page
        }
    }

    func spreadPresentation(at index: Int) -> SpreadPresentation? {
        guard index >= 0 && index < spreads.count else { return nil }
        let spread = spreads[index]

        // Use the same shared-memory fallback as a single page: during
        // a rapid return the observable window may not be restored yet.
        let primary = errorPages.contains(spread.primaryPage) ? nil : image(at: spread.primaryPage)
        let secondary = spread.secondaryPage.flatMap { errorPages.contains($0) ? nil : image(at: $0) }
        guard let primary, let secondary, let secondaryPage = spread.secondaryPage else {
            if let primary {
                return SpreadPresentation(canvas: .single(primary), displayedPage: spread.primaryPage)
            }
            if let secondary, let page = spread.secondaryPage {
                return SpreadPresentation(canvas: .single(secondary), displayedPage: page)
            }
            return nil
        }

        // A shared-cache hit can be visible just before its loading task
        // registers the dimensions. Never build a transient wrong composite.
        if Self.isLandscapePageImage(primary) || Self.isLandscapePageImage(secondary) {
            if currentPage == spread.secondaryPage, let page = spread.secondaryPage {
                return SpreadPresentation(canvas: .single(secondary), displayedPage: page)
            }
            return SpreadPresentation(canvas: .single(primary), displayedPage: spread.primaryPage)
        }

        let rtl = readingDirection == .rightToLeft
        let left = rtl ? (secondary, secondaryPage) : (primary, spread.primaryPage)
        let right = rtl ? (primary, spread.primaryPage) : (secondary, secondaryPage)
        return SpreadPresentation(canvas: .pair(left: left, right: right))
    }

    // MARK: - Dominant Color (已移除)
    // 平均色计算已移除 — 节省 OLED 电量，使用纯黑背景

    // MARK: - Memory Management

    /// 主动释放距当前页过远的图片，防止 OOM
    /// Perf: 批量移除 — 构建新字典后一次性赋值，避免 N 次 Observable 通知
    func evictDistantPages(from page: Int) {
        // 保留范围跟随预加载窗口，避免刚预取的页被立刻淘汰
        let radius = retentionRadius
        let lo = max(0, page - radius)
        let hi = min(max(0, totalPages - 1), page + radius)
        let keepRange = lo...hi

        trimLocalPixelRetention(around: page, within: keepRange)
        cancelDistantDownloads(from: page)
    }

    private func cancelDistantDownloads(from page: Int) {
        let radius = retentionRadius
        // 真正离得远的页，把还在跑的下载停掉。
        //
        // 下载任务已经不随视图/预加载被取消了（见 downloadImageData），
        // 所以「不再需要的页别再占带宽」这件事得在这里显式做一次。
        // 用比保留半径更宽的窗口：刚滑过去一两页就掐掉，用户一回头
        // 又得从头下，那正是要避免的浪费。
        let cancelLo = max(0, page - radius * 2)
        let cancelHi = min(max(0, totalPages - 1), page + radius * 2)
        for p in activeDownloadPages() where p < cancelLo || p > cancelHi {
            cancelDownload(p)
        }
    }

    private func trimLocalPixelRetention(around page: Int, within keepRange: ClosedRange<Int>) {
        let limitsDecodedBytes = restrictsLargeLocalPages
        guard limitsDecodedBytes || cachedImages.keys.contains(where: { !keepRange.contains($0) }) else { return }
        var kept = cachedImages.filter { keepRange.contains($0.key) }
        if limitsDecodedBytes {
            let costs = kept.mapValues(Self.decodedCost(of:))
            var remaining = Self.retainedDecodedLimit
            // Visible pages are never reduced or discarded to satisfy the budget.
            let active = protectedVisiblePages(at: page)
            for p in active { remaining = max(0, remaining - (costs[p] ?? 0)) }
            // The neighbor we just left wins ties; a rapid reversal can reuse it.
            let forward = lastPreloadAnchor.map { page >= $0 } ?? true
            for p in kept.keys.filter({ !active.contains($0) }).sorted(by: {
                let lhs = abs($0 - page), rhs = abs($1 - page)
                return lhs == rhs ? (forward ? $0 < $1 : $0 > $1) : lhs < rhs
            }) {
                let cost = costs[p] ?? 0
                if cost <= remaining { remaining -= cost }
                else { kept.removeValue(forKey: p) }
            }
        }
        // Publish one observation for the whole eviction, and none if unchanged.
        if kept.count != cachedImages.count { cachedImages = kept }
    }

    private func protectedVisiblePages(at page: Int) -> Set<Int> {
        let index = spreadIndex(for: page)
        if isDoublePageEnabled && spreads.indices.contains(index) {
            return Set(spreads[index].pages)
        }
        return [page]
    }

    private func restrictsSpeculativeLocalDecodes(at page: Int) -> Bool {
        guard restrictsLargeLocalPages else { return false }
        return protectedVisiblePages(at: page).contains { index in
            guard let image = image(at: index) else { return false }
            return Self.decodedCost(of: image) >= Self.largePageCost
        }
    }

    /// 当前有下载在跑的页
    func activeDownloadPages() -> [Int] {
        Array(downloadTasks.keys)
    }

    /// 从 NSCache 恢复当前页附近的图片到 Observable 层
    /// 切换阅读模式 (水平 ↔ 垂直) 时调用，避免已下载的图片因 eviction 被移出
    /// cachedImages 后需要重新网络下载
    /// 同步取图：Observable 层没有就直接问 NSCache。
    ///
    /// 视图此前只读 cachedImages，而 evictDistantPages 会把远处的图从
    /// 那一层移走（NSCache 里其实还在）。于是快速翻回去时，明明内存里有图，
    /// 界面却落回「正在下载」那个转圈——而且它连进度都没有，因为根本没有
    /// 下载在跑。NSCache 查一次是常数时间，直接在 body 里问它就行。
    func image(at index: Int) -> PlatformImage? {
        if let img = cachedImages[index] { return img }
        return sharedDecodedPage(at: index)
    }

    private func restoreCachedImages(around page: Int) {
        let radius = retentionRadius
        let lo = max(0, page - radius)
        let hi = min(max(0, totalPages - 1), page + radius)
        var restored = false
        for p in lo...hi {
            if cachedImages[p] == nil {
                if let img = sharedDecodedPage(at: p) {
                    publishDecodedPage(img, at: p)
                    restored = true
                }
            }
        }
        if restored {
            trimLocalPixelRetention(around: page, within: lo...hi)
            debugLog("[Reader] Restored cached images around page \(page)")
        }
    }

    // MARK: - Reader Session

    private struct OpeningRequest: Equatable {
        let page: Int?
    }
    @ObservationIgnored private var appliedOpeningRequest: OpeningRequest?

    /// Opens (or re-enters) a gallery independently of the reader's layout.
    /// Check local storage before exposing the page count to the UI: rendering
    /// can start per-page loading as soon as pages become available.
    func openGallery(
        gid: Int64, token: String, pageCount: Int,
        previewSet: PreviewSet?, previewHandoff: ReaderPreviewHandoff? = nil,
        initialPage: Int?, galleryHint: GalleryInfo? = nil
    ) async {
        guard canStartImageWork else { return }
        let needsLoad = prepareForGallery(targetGid: gid, targetToken: token)
        let session = readerImageSession
        if let galleryHint, galleryHint.gid == gid, galleryHint.token == token {
            openingGalleryHint = galleryHint
        }
        if needsLoad {
            await setupLocalGallery()
            guard canStartImageWork, readerImageSession == session else { return }
            if pageCount > 0 {
                totalPages = pageCount
            }
            if previewHandoff.map({ $0.scope == currentPreviewScope && $0.selectedPosition == initialPage }) != false {
                if let previewSet { extractPTokens(from: previewSet) }
                if let previewHandoff { acceptPreviewHandoff(previewHandoff) }
            }
            if totalPages == 0, !OfflineGallery.isImported(gid: gid, token: token) {
                await fetchGalleryInfo()
            }
            guard canStartImageWork, readerImageSession == session, totalPages > 0 else { return }
            computeSpreads()
        }

        // A cached gallery may still open at a different thumbnail or at the
        // saved resume page. Cache identity is not a navigation policy.
        guard canStartImageWork, readerImageSession == session else { return }
        resolveOpeningPage(initialPage)
        if needsLoad {
            await loadCurrentPage()
        } else {
            await onPageChange(currentPage)
        }
    }

    /// Resolves launch intent once per gallery and distinct thumbnail choice.
    /// Reappearing in the same session must not reapply a launch-time selection.
    func resolveOpeningPage(_ requested: Int?, progress: ReaderProgressStore = .init()) {
        let request = OpeningRequest(page: requested)
        guard totalPages > 0, appliedOpeningRequest != request else { return }
        appliedOpeningRequest = request
        applyOpeningPage(requested, galleryID: gid, progress: progress)
        // Passive resume only reads progress, including if the saved page
        // must be clamped to this session's available pages.
        if let requested, (0..<totalPages).contains(requested) {
            persistPageSelection(in: progress)
        }
    }

    func applyOpeningPage(_ requested: Int?, galleryID: Int64, progress: ReaderProgressStore = .init()) {
        if let page = progress.openingPage(for: galleryID, requested: requested, pageCount: totalPages) {
            currentPage = page
        } else if requested == nil, totalPages > 0 {
            currentPage = 0
        }
        // SwiftUI's onChange does not apply initial scroll values. Keep the
        // presentation anchors coherent even when the logical page stays put.
        verticalScrollPage = currentPage
        if readingDirection == .topToBottom {
            #if os(iOS)
            requireFreshVerticalViewportInput()
            #endif
            verticalPositionRequest = currentPage > 0 ? .init(page: currentPage, waitsForLayout: true) : nil
        }
        if isDoublePageEnabled {
            syncSpreadIndex()
        } else {
            updateDecodeVisibility()
        }
    }

    private func persistPageSelection(in progress: ReaderProgressStore) {
        progress.save(currentPage, for: gid)
    }

    // MARK: - Context Switch (画廊切换身份守卫)

    /// 身份核对守卫 — 检测是否需要切换画廊上下文
    /// - Hit Cache: `gid` 未变且已有数据 → 跳过重新加载
    /// - Context Switch: `gid` 变更 → 重置全部状态后加载新画廊
    /// - Returns: `true` = 需要重新加载; `false` = 命中缓存可跳过
    func prepareForGallery(targetGid: Int64, targetToken: String) -> Bool {
        let sameGallery = self.gid == targetGid && self.token == targetToken
        if sameGallery && self.totalPages > 0 {
            // Hit Cache: 同一画廊且数据已就绪 → 不重新加载
            return false
        }

        if !sameGallery {
            // Context Switch: 换书了 → 先清空旧状态
            resetState()
        }

        // 设置新身份
        self.gid = targetGid
        self.token = targetToken
        return true
    }

    /// 彻底重置所有状态 — 在加载新画廊前调用
    /// UI 会因 totalPages == 0 立即切入 Loading 状态
    private func resetState() {
        appliedOpeningRequest = nil
        fixedHorizontalScale = 1
        retireImageWork()
        horizontalPaging = ReaderPagingCommit()
        verticalPositionRequest = nil
        // 页面状态
        currentPage = 0
        totalPages = 0
        verticalScrollPage = 0

        // 双页模式
        setSpreads([])
        landscapePages.removeAll()
        currentSpreadIndex = 0

        // 图片数据
        imageURLs.removeAll()
        localPageRevisions.removeAll()
        cachedImages.removeAll()
        errorPages.removeAll()
        errorMessages.removeAll()
        retryGeneration.removeAll()

        // 私有状态
        pTokens.removeAll()
        previewTokenContext = nil
        previewLayout = nil
        showKeys.removeAll()
        skipHathKeys.removeAll()
        usedSkipHathKeys.removeAll()
        lastPreloadAnchor = nil
        downloadDir = nil
        openingGalleryHint = nil
    }

    // MARK: - Setup (Fix D-1, B-1: 从 DownloadManager 查询真实下载状态，不再信任调用方传入的 Bool)

    /// Read available numbered files first; a directory does not mean the gallery is complete.
    func setupLocalGallery() async {
        guard canStartImageWork else { return }
        let gallery = gid
        let session = readerImageSession
        let galleryToken = token
        let dir = await AppDownloadRuntime.manager.readerLocalGalleryDirectory(gid: gallery, token: galleryToken)
        guard canStartImageWork, gid == gallery, readerImageSession == session else { return }
        downloadDir = dir
    }

    private var currentPreviewContext: CloudFavoriteContext {
        GalleryActionService.shared.cloudFavoriteContext
    }

    private var currentPreviewScope: GalleryDetailScope {
        GalleryDetailScope(gid: gid, token: token, session: currentPreviewContext)
    }

    @discardableResult
    private func synchronizePreviewTokens() -> CloudFavoriteContext {
        let context = currentPreviewContext
        if let previous = previewTokenContext, previous != context {
            pTokens.removeAll()
            previewLayout = nil
        }
        previewTokenContext = context
        return context
    }

    private func previewTokens(in previews: PreviewSet) -> [Int: String] {
        let urls = (0..<previews.count).compactMap { previews.pageUrl(at: $0) }
        return GalleryPageUrlParser.previewTokens(in: urls.joined(separator: " "), gallery: gid, pageCount: totalPages)
    }

    func extractPTokens(from previewSet: PreviewSet) {
        synchronizePreviewTokens()
        let tokens = previewTokens(in: previewSet)
        pTokens.merge(tokens.mapValues { PreviewToken(value: $0) }) { _, incoming in incoming }
        if tokens.count == previewSet.count, let layout = PreviewBatchLayout(firstBatch: tokens.keys) {
            previewLayout = layout
        }
    }

    func acceptPreviewHandoff(_ handoff: ReaderPreviewHandoff) {
        synchronizePreviewTokens()
        guard handoff.scope == currentPreviewScope, let batch = handoff.batch else { return }
        guard batch.index > 0 else { return }
        let previews = batch.previews
        let positions = Set((0..<previews.count).compactMap { previews.position(at: $0) })
        let tokens = previewTokens(in: previews).filter { positions.contains($0.key) }
        guard tokens[handoff.selectedPosition] != nil else { return }
        pTokens.merge(tokens.mapValues { PreviewToken(value: $0, gridBatch: batch.index) }) { current, _ in current }
    }

    // MARK: - Network: Gallery Info

    func fetchGalleryInfo() async {
        guard canStartImageWork else { return }
        let session = readerImageSession
        let source = synchronizePreviewTokens()
        let site = GalleryActionService.siteBaseURL
        let urlStr = "\(site)g/\(gid)/\(token)/"
        guard let url = URL(string: urlStr) else { return }

        do {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36",
                             forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 15

            let requestedGID = gid
            let requestedToken = token
            let (data, response) = try await Self.session.data(for: request)
            guard canStartImageWork, readerImageSession == session, source == currentPreviewContext,
                  gid == requestedGID, token == requestedToken,
                  let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
                  let html = String(data: data, encoding: .utf8) else { return }
            let range = NSRange(html.startIndex..., in: html)
            guard let match = Self.pagesPattern.firstMatch(in: html, range: range),
                  let countRange = Range(match.range(at: 1), in: html),
                  let count = Int(html[countRange]), count > 0 else { return }
            totalPages = count

            let tokens = GalleryPageUrlParser.previewTokens(in: html, gallery: gid, pageCount: count)
            pTokens.merge(tokens.mapValues { PreviewToken(value: $0) }) { _, incoming in incoming }
            if let layout = PreviewBatchLayout(firstBatch: tokens.keys) {
                previewLayout = layout
            }
        } catch {}
    }

    // MARK: - Page Loading

    private struct PageMaintenanceOwner {
        let page: Int
        let session: UInt64
        let selection: UInt64
        let generation: UInt64
    }

    private func claimPageMaintenance(_ page: Int) -> PageMaintenanceOwner? {
        // A queued callback must not reclaim work for a page that is no longer selected.
        guard page == currentPage, canStartImageWork else { return nil }
        pageMaintenanceGeneration &+= 1
        return PageMaintenanceOwner(
            page: page, session: readerImageSession, selection: pageSelectionGeneration,
            generation: pageMaintenanceGeneration
        )
    }

    private func canLoadForPageSelection(_ owner: PageMaintenanceOwner) -> Bool {
        canStartImageWork && owner.page == currentPage && owner.session == readerImageSession
            && owner.selection == pageSelectionGeneration
    }

    private func ownsPageMaintenance(_ owner: PageMaintenanceOwner) -> Bool {
        canLoadForPageSelection(owner) && owner.generation == pageMaintenanceGeneration
    }

    private func loadPageForSelection(
        _ page: Int, owner: PageMaintenanceOwner,
        resolve: ((Int) async -> Void)? = nil, load: ((Int) async -> Void)? = nil
    ) async {
        if let resolve { await resolve(page) }
        guard canLoadForPageSelection(owner) else { return }
        if let load { await load(page) }
        else { await downloadImageData(page, metadata: resolve == nil ? .once : .alreadyResolved) }
    }

    func loadCurrentPage() async {
        guard let owner = claimPageMaintenance(currentPage) else { return }
        await loadPageForSelection(owner.page, owner: owner)
        guard ownsPageMaintenance(owner) else { return }
        schedulePagePreload(owner)
    }

    func onPageChange(
        _ page: Int, resolve: ((Int) async -> Void)? = nil,
        load: ((Int) async -> Void)? = nil, prefetch: ((Int) async -> Void)? = nil
    ) async {
        guard let owner = claimPageMaintenance(page) else { return }
        let spreadIdx = spreadIndex(for: page)
        if spreadIdx != currentSpreadIndex { currentSpreadIndex = spreadIdx }

        await loadPageForSelection(page, owner: owner, resolve: resolve, load: load)
        guard canLoadForPageSelection(owner) else { return }

        // 双页模式下同时加载副页
        // Loading the selected image can split its provisional spread.
        let refreshedSpreadIdx = spreadIndex(for: page)
        if isDoublePageEnabled, refreshedSpreadIdx < spreads.count {
            let spread = spreads[refreshedSpreadIdx]
            for p in spread.pages where p != page {
                await loadPageForSelection(p, owner: owner, resolve: resolve, load: load)
                guard canLoadForPageSelection(owner) else { return }
            }
        }

        guard ownsPageMaintenance(owner) else { return }
        evictDistantPages(from: page)
        schedulePagePreload(owner, prefetch: prefetch)
    }

    private func schedulePagePreload(_ owner: PageMaintenanceOwner, prefetch: ((Int) async -> Void)? = nil) {
        preloadTask?.cancel()
        preloadTask = Task { [weak self] in
            guard let self, self.ownsPageMaintenance(owner) else { return }
            if let prefetch { await prefetch(owner.page) }
            else { await self.preload(around: owner.page) }
        }
    }

    #if DEBUG
    func waitForScheduledPrefetchInTests() async {
        await preloadTask?.value
    }
    #endif

    /// 下载图片数据到 NSCache，带进度追踪
    /// 下载某一页。**同一页同时只会有一个真正的下载在跑**，重复调用是等它。
    ///
    /// 下载任务由 ViewModel 持有，不挂在调用方的 Task 上。这一点很重要：
    /// 之前它是被视图的 `.task` 和预加载任务共同持有的，于是
    ///
    ///   - 用户滑过某一页 → 视图消失 → `.task` 取消 → 下到 99% 的字节全扔掉
    ///   - 滑回来 → 占位符重建 → 从头再下一遍
    ///   - 翻页触发 `preloadTask?.cancel()` → 同样把进行中的下载腰斩
    ///
    /// 表现就是「明明加载到 100% 了又重新开始」，流量翻倍。图片下到一半的
    /// 字节没有任何复用价值，取消它省不下什么，重下却要付全额。
    enum PageMetadataPolicy { case alreadyResolved, once, retry }

    /// One task owns local selection, cache admission and any subsequent
    /// metadata/image request. A visible page can join speculative work.
    func downloadImageData(
        _ index: Int, cacheLookup: (@Sendable (Int64, Int) async -> Data?)? = nil,
        metadata: PageMetadataPolicy = .alreadyResolved, resolver: PageResolver? = nil
    ) async {
        guard canStartImageWork, (0..<totalPages).contains(index) else { return }
        if let inFlight = downloadTasks[index] {
            // 已经有人在下这一页，等它就行，不要再发一个请求
            await inFlight.task.value
            return
        }
        // The reader owns this task; page-cell and prefetch cancellation
        // must not reset bytes while the same reader is still visible.
        let identity = UUID()
        let owner = ImageDownloadOwner(
            gallery: gid, session: readerImageSession, retry: retryGeneration[index, default: 0], slot: identity
        )
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performImageDownload(index, owner: owner, cacheLookup: cacheLookup,
                                            metadata: metadata, resolver: resolver)
        }
        downloadTasks[index] = (identity, task)
        await task.value
        if downloadTasks[index]?.id == identity {
            downloadTasks[index] = nil
        }
    }

    /// 显式取消某一页的下载。只在这一页确实不再需要时调
    /// （evictDistantPages 判定它已经离得太远）。
    func cancelDownload(_ index: Int) {
        guard let active = downloadTasks.removeValue(forKey: index) else { return }
        active.task.cancel()
        downloadingImages.remove(index)
        downloadProgress.removeValue(forKey: index)
    }

    struct ImageDownloadOwner: Sendable {
        let gallery: Int64
        let session: UInt64
        let retry: Int
        let slot: UUID
    }

    func imageDownloadOwner(for index: Int) -> ImageDownloadOwner? {
        guard let slot = downloadTasks[index]?.id else { return nil }
        return ImageDownloadOwner(
            gallery: gid, session: readerImageSession, retry: retryGeneration[index, default: 0],
            slot: slot
        )
    }

    private func ownsDownload(_ index: Int, _ owner: ImageDownloadOwner) -> Bool {
        ownsImageRead(index, gallery: owner.gallery, session: owner.session, retry: owner.retry)
            && downloadTasks[index]?.id == owner.slot
    }

    private func performImageDownload(
        _ index: Int, owner: ImageDownloadOwner, cacheLookup: (@Sendable (Int64, Int) async -> Data?)?,
        metadata: PageMetadataPolicy, resolver: PageResolver?
    ) async {
        guard ownsDownload(index, owner) else { return }
        let started = CFAbsoluteTimeGetCurrent()
        let local = settleLocalPageSource(index)
        if local, imageURLs[index] == nil { return } // An imported page is never a network/cache fallback.
        // A large current bitmap can outlive its entry in the shared NSCache.
        // Its session-owned strong reference is enough; don't decode it again.
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        let usesOldCacheLookup = EhOfflineUIFixture.largeReaderPages
            && ProcessInfo.processInfo.environment["EH_FIXTURE_READER_CACHE_VARIANT"] == "baseline"
        #else
        let usesOldCacheLookup = false
        #endif
        if !usesOldCacheLookup && cachedImages[index] != nil {
            clearPageFailure(index)
            return
        }
        if let cached = sharedDecodedPage(at: index) {
            if cachedImages[index] == nil { publishDecodedPage(cached, at: index) }
            clearPageFailure(index)
            return
        }

        // An available download is authoritative, including its selected
        // quality. Neither an online bitmap nor encoded cache may replace it.
        if let source = imageURLs[index], let url = URL(string: source), url.isFileURL {
            await loadDownloadedPage(index, from: url, source: source)
            return
        }

        #if DEBUG
        let diskLookup = directResponseFixture == nil ? cacheLookup : { @Sendable _, _ in nil }
        #else
        let diskLookup = cacheLookup
        #endif
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        let geometryProbe = EhOfflineUIFixture.previewRouteProbe && gid == EhOfflineUIFixture.synthetic.gid
        let admittedDiskLookup = geometryProbe ? { @Sendable (_: Int64, _: Int) async -> Data? in nil } : diskLookup
        #else
        let admittedDiskLookup = diskLookup
        #endif
        guard await readPageFromDiskCache(index, lookup: admittedDiskLookup) == .missing,
              ownsDownload(index, owner) else { return }
        let lookedUp = CFAbsoluteTimeGetCurrent()
        if imageURLs[index] == nil {
            switch metadata {
            case .alreadyResolved: break
            case .once: await loadPage(index, resolver: resolver)
            case .retry: await loadPageWithRetry(index, resolver: resolver)
            }
        }
        let resolved = CFAbsoluteTimeGetCurrent()
        guard ownsDownload(index, owner),
              let urlString = imageURLs[index], let initialURL = URL(string: urlString) else { return }
        if initialURL.isFileURL {
            // A managed download can finish during cache admission.
            await loadDownloadedPage(index, from: initialURL, source: urlString)
            return
        }

        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if geometryProbe {
            guard let bytes = EhOfflineUIFixture.coverImageData(for: initialURL) else { return }
            await completeNetworkImage(index, data: bytes, url: initialURL, owner: owner,
                                       cacheWriter: { _, _, _ in }, persistentWriter: { _, _, _ in })
            return
        }
        #endif
        guard !downloadingImages.contains(index) else { return }
        // 可变: 换 H@H 节点后 URL 会变 (对齐 Android SpiderQueen 的 nl= 重试)
        var url = initialURL
        downloadingImages.insert(index)
        defer {
            if downloadTasks[index]?.id == owner.slot { downloadingImages.remove(index) }
        }

        // 立即设置初始进度 0，让 UI 渲染圆形进度条而非纯 spinner
        if downloadProgress[index] == nil { downloadProgress[index] = 0.0 }

        let maxAttempts = 4
        for attempt in 0..<maxAttempts {
            guard ownsDownload(index, owner) else { return }
            do {
                var request = URLRequest(url: url)
                request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
                                 forHTTPHeaderField: "User-Agent")
                request.setValue(GalleryActionService.siteBaseURL, forHTTPHeaderField: "Referer")
                request.timeoutInterval = 60

                // 使用 bytes(for:) 流式读取 + 手动进度追踪
                // ⚠️ download(for:delegate:) 的 async 包装不转发 URLSessionDownloadDelegate 的
                //    didWriteData 回调，导致进度始终为 0 → 直接跳到 100%
                // bytes(for:) 虽逐字节迭代，但配合 16KB 缓冲区按 chunk 更新进度，开销可控
                #if DEBUG
                let imageSession = directResponseFixture?.session ?? Self.session
                #else
                let imageSession = Self.session
                #endif
                let sent = CFAbsoluteTimeGetCurrent()
                let active = downloadingImages.count
                let data = try await Self.receivePageBytes(from: imageSession, request: request) { [weak self] progress in
                    guard let self, self.ownsDownload(index, owner) else { return false }
                    self.downloadProgress[index] = progress
                    return true
                }
                guard ownsDownload(index, owner) else { return }
                // Where a page's time went, for the device log: the encoded-cache lookup, the
                // page's address (with any wait for a request slot), and the image's bytes, with
                // how many images were downloading when this one started.
                let received = CFAbsoluteTimeGetCurrent()
                EhDiagnostics.log(String(
                    format: "reader page %d net: disk=%.0fms resolve=%.0fms bytes=%.0fms size=%dKB attempt=%d active=%d current=%d total=%.0fms",
                    index, (lookedUp - started) * 1000, (resolved - lookedUp) * 1000, (received - sent) * 1000,
                    data.count / 1024, attempt + 1, active, currentPage, (received - started) * 1000))

                // 下载完成 → 标记 100%，让用户看到从进度到解码的过渡
                downloadProgress[index] = 1.0

                #if DEBUG
                if let fixture = directResponseFixture {
                    await fixture.beforeDecode(url)
                    await completeNetworkImage(
                        index, data: data, url: url, owner: owner,
                        cacheWriter: fixture.cacheWriter, persistentWriter: fixture.persistentWriter
                    )
                    return
                }
                #endif
                await completeNetworkImage(index, data: data, url: url, owner: owner)
                return
            } catch {
                guard ownsDownload(index, owner) else { return }
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    downloadProgress.removeValue(forKey: index)
                    return
                }
                #if DEBUG
                // Never leave an isolated fixture for an online fallback.
                if let fixture = directResponseFixture, fixture.fallbackData == nil {
                    errorPages.insert(index)
                    downloadProgress.removeValue(forKey: index)
                    return
                }
                #endif
                debugLog("[Reader] Image download error page \(index) attempt \(attempt + 1): \(error.localizedDescription)")

                // ★ 兜底 1: 改走 EhAPI 的域名前置直连回退
                //   TLS 握手失败 / DNS 解析失败时裸 session 永远失败 (issue #6)
                if Self.shouldFallbackToEhAPI(error) {
                    if let data = await fetchFallbackImage(url), !data.isEmpty,
                       ownsDownload(index, owner),
                       let img = await decodePage(index, { Self.downsampledImage(data: data) }) {
                        guard ownsDownload(index, owner) else { return }
                        #if DEBUG
                        if let fixture = directResponseFixture {
                            await completeNetworkImage(
                                index, data: data, url: url, owner: owner, decode: { img },
                                cacheWriter: fixture.fallbackCacheWriter ?? { _, _, _ in },
                                persistentWriter: fixture.persistentWriter
                            )
                            return
                        }
                        #endif
                        await completeNetworkImage(index, data: data, url: url, owner: owner, decode: { img })
                        return
                    }
                }

                guard ownsDownload(index, owner) else { return }
                #if DEBUG
                if directResponseFixture != nil {
                    errorPages.insert(index)
                    downloadProgress.removeValue(forKey: index)
                    return
                }
                #endif

                // ★ 兜底 2: 换一个 H@H 节点 (对齐 Android SpiderQueen 的 nl= 重试)
                //   节点掉线 / 证书异常时，同一个 URL 重试多少次都没用，必须换节点
                if attempt >= 1, let newURL = await switchHathNode(index, owner: owner) {
                    url = newURL
                    continue
                }

                guard ownsDownload(index, owner) else { return }
                if attempt < maxAttempts - 1 {
                    try? await Task.sleep(nanoseconds: UInt64(pow(2.0, Double(attempt))) * 1_000_000_000)
                    guard ownsDownload(index, owner) else { return }
                    continue
                }
                errorPages.insert(index)
                errorMessages[index] = "下载失败: \(error.localizedDescription)"
                downloadProgress.removeValue(forKey: index)
            }
        }
    }

    /// URLSession yields individual bytes. Keep their iteration and buffering
    /// off the UI executor; only progress changes return to the main actor.
    @concurrent
    private static func receivePageBytes(
        from session: URLSession, request: URLRequest,
        reportProgress: @MainActor @Sendable (Double) -> Bool
    ) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request)
        try Task.checkCancellation()
        let expected = response.expectedContentLength > 0
            ? response.expectedContentLength : 2_000_000
        let chunkSize = 16_384
        var data = Data(capacity: Int(min(expected, 10_000_000)))
        var buffer: [UInt8] = []
        buffer.reserveCapacity(chunkSize)
        var lastReported = 0.0

        for try await byte in bytes {
            buffer.append(byte)
            guard buffer.count == chunkSize else { continue }
            try Task.checkCancellation()
            data.append(contentsOf: buffer)
            buffer.removeAll(keepingCapacity: true)
            let progress = min(0.95, Double(data.count) / Double(expected))
            if progress - lastReported >= 0.05 {
                guard await reportProgress(progress) else { throw CancellationError() }
                lastReported = progress
            }
        }
        try Task.checkCancellation()
        data.append(contentsOf: buffer)
        return data
    }

    private func fetchFallbackImage(_ url: URL) async -> Data? {
        #if DEBUG
        if let fixture = directResponseFixture { return await fixture.fallbackData?(url) }
        #endif
        return try? await EhAPI.shared.fetchImageData(
            url: url.absoluteString, referer: GalleryActionService.siteBaseURL
        )
    }

    // Recheck the response owner at each suspension before page publication.
    func completeNetworkImage(
        _ index: Int, data: Data, url: URL, owner: ImageDownloadOwner,
        decode: (() async -> PlatformImage?)? = nil,
        cacheWriter: ((Data, Int64, Int) async -> Void)? = nil,
        persistentWriter: ((Data, Int64, Int) async -> Void)? = nil
    ) async {
        guard ownsDownload(index, owner) else { return }
        let arrived = CFAbsoluteTimeGetCurrent()
        let image: PlatformImage?
        if let decode {
            image = await decode()
        } else {
            image = await decodePage(index) { Self.downsampledImage(data: data) }
        }
        let decoded = CFAbsoluteTimeGetCurrent()
        guard ownsDownload(index, owner) else { return }
        guard let image else {
            errorPages.insert(index)
            errorMessages[index] = "图片数据无效"
            downloadProgress.removeValue(forKey: index)
            return
        }

        // Preserve the encoded page before optional permanent storage and publication.
        if let cacheWriter {
            await cacheWriter(data, owner.gallery, index)
        } else {
            await SpiderDen.cacheReaderImageData(data, gid: owner.gallery, page: index)
        }
        guard ownsDownload(index, owner) else { return }
        if let persistentWriter {
            await persistentWriter(data, owner.gallery, index)
        } else {
            await syncDownloadIfEnabled(index: index, data: data, url: url, gallery: owner.gallery)
        }
        guard ownsDownload(index, owner) else { return }

        // `decode` includes the wait for a decode slot; `store` is the two writes.
        EhDiagnostics.log(String(format: "reader page %d shown: decode=%.0fms store=%.0fms", index,
                                 (decoded - arrived) * 1000, (CFAbsoluteTimeGetCurrent() - decoded) * 1000))
        Self.imageCache.setObject(image, forKey: decodedCacheKey(for: index, source: .web), cost: Self.decodedCost(of: image))
        publishDecodedPage(image, at: index)
        clearPageFailure(index)
        downloadProgress.removeValue(forKey: index)
        evictDistantPages(from: currentPage)
    }

    enum ReaderDiskCacheResult: Equatable {
        case loaded
        case missing
        case stale
    }

    /// A stale miss must not drive a second load using another gallery's URL.
    func readPageFromDiskCache(
        _ index: Int, lookup: (@Sendable (Int64, Int) async -> Data?)? = nil
    ) async -> ReaderDiskCacheResult {
        guard canStartImageWork else { return .stale }
        let gallery = gid
        let session = readerImageSession
        let retry = retryGeneration[index, default: 0]
        let key = decodedCacheKey(for: index, source: .web)

        let bytes: Data?
        if let lookup {
            bytes = await lookup(gallery, index)
        } else {
            bytes = await SpiderDen.cachedReaderImageData(gid: gallery, page: index)
        }
        guard ownsImageRead(index, gallery: gallery, session: session, retry: retry) else { return .stale }
        guard let bytes else { return .missing }

        // A decoded disk-cache result can also arrive after a retry or switch.
        let image = await decodePage(index) { Self.downsampledImage(data: bytes) }
        guard ownsImageRead(index, gallery: gallery, session: session, retry: retry) else { return .stale }
        guard let image else { return .missing }

        Self.imageCache.setObject(image, forKey: key, cost: Self.decodedCost(of: image))
        publishDecodedPage(image, at: index)
        clearPageFailure(index)
        return .loaded
    }

    private func clearPageFailure(_ index: Int) {
        errorPages.remove(index)
        errorMessages.removeValue(forKey: index)
    }

    /// Export only encoded bytes already held by the app. Do not resolve a
    /// remote URL or use the decoded, possibly downsampled display image.
    func pageExport(
        _ index: Int,
        cacheLookup: (@Sendable (Int64, Int) async -> Data?)? = nil
    ) async -> ReaderPageExport? {
        guard canStartImageWork, index >= 0, index < totalPages else { return nil }
        let gallery = gid
        let session = readerImageSession
        let retry = retryGeneration[index, default: 0]
        if let localDirectory = downloadDir,
           let file = localPageURL(at: index) {
            let bytes = await ReaderPageExport.readLocalPage(in: localDirectory) { _ in file }
            guard ownsImageRead(index, gallery: gallery, session: session, retry: retry),
                  let bytes else { return nil }
            return ReaderPageExport(bytes: bytes, gid: gallery, page: index)
        }
        guard !OfflineGallery.isImported(gid: gallery, token: token) else { return nil }
        let cached: Data?
        if let cacheLookup {
            cached = await cacheLookup(gallery, index)
        } else {
            cached = await SpiderDen.cachedReaderImageData(gid: gallery, page: index)
        }
        guard ownsImageRead(index, gallery: gallery, session: session, retry: retry),
              let cached else { return nil }
        return ReaderPageExport(bytes: cached, gid: gallery, page: index)
    }

    private func ownsImageRead(_ index: Int, gallery: Int64, session: UInt64, retry: Int) -> Bool {
        canStartImageWork && gid == gallery && readerImageSession == session
            && retryGeneration[index, default: 0] == retry
    }

    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    private func traceFixtureDecode(_ page: Int, phase: String, duration: TimeInterval? = nil) {
        guard EhOfflineUIFixture.largeReaderPages else { return }
        var vmInfo = task_vm_info_data_t()
        let countCapacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(countCapacity)
        let kr = withUnsafeMutablePointer(to: &vmInfo) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: countCapacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) +
            Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        let footprint = kr == KERN_SUCCESS ? vmInfo.phys_footprint : 0
        let peak = kr == KERN_SUCCESS ? vmInfo.ledger_phys_footprint_peak : 0
        let retained = cachedImages.values.reduce(0) { $0 + Self.decodedCost(of: $1) }
        NSLog("EHReaderBudget %@ page=%d duration=%.4f cpu=%.4f physical=%llu peak=%lld retained=%lld",
              phase, page + 1, duration ?? 0, cpu, footprint, peak, Int64(retained))
    }
    #endif

    /// A read from a known downloaded page does not occupy the main actor.
    /// Keep ownership checks around publication because reading/decoding can
    /// outlive an explicit cancellation, a retry, or a gallery replacement.
    func loadDownloadedPage(
        _ index: Int, from url: URL, source: String,
        decode: (@Sendable (URL) -> PlatformImage?)? = nil
    ) async {
        guard canStartImageWork else { return }
        let gallery = gid
        let session = readerImageSession
        let retry = retryGeneration[index, default: 0]
        let key = decodedCacheKey(for: index, source: .local(url))

        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if let mode = EhOfflineUIFixture.readerLoadingMode, mode != "spread-wide-page", !EhOfflineUIFixture.mixedPageLayout,
           gallery == EhOfflineUIFixture.synthetic.gid {
            // Deliberately hold a real local image read at two repeatable phases.
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard ownsImageRead(index, gallery: gallery, session: session, retry: retry) else { return }
            downloadProgress[index] = index == 2 ? 0.8 : 0.2
            let reversed = EhOfflineUIFixture.readerLoadingMode != "spread"
                && EhOfflineUIFixture.readerLoadingMode?.hasPrefix("spread") == true
            let slowerPage = reversed ? 1 : 2
            let delay = retry == 0 && slowerPage == index ? 12 : 6
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard ownsImageRead(index, gallery: gallery, session: session, retry: retry) else { return }
            if retry == 0, (mode == "spread-error" && index == 1)
                || (mode == "spread-error-both" && (index == 1 || index == 2)) {
                downloadProgress.removeValue(forKey: index)
                errorPages.insert(index)
                errorMessages[index] = "合成测试图片读取失败"
                return
            }
        }
        #endif

        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        let start = ProcessInfo.processInfo.systemUptime
        traceFixtureDecode(index, phase: "queued")
        #endif
        let image = await decodePage(index) {
            if let decode { return decode(url) }
            return Self.readAndDecodeDownloadedPage(url)
        }
        guard ownsImageRead(index, gallery: gallery, session: session, retry: retry),
              imageURLs[index] == source else { return }

        if let image {
            Self.imageCache.setObject(image, forKey: key, cost: Self.decodedCost(of: image))
            publishDecodedPage(image, at: index)
            downloadProgress.removeValue(forKey: index)
            clearPageFailure(index)
        } else {
            errorPages.insert(index)
            errorMessages[index] = "本地文件读取失败"
        }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        traceFixtureDecode(index, phase: "done", duration: ProcessInfo.processInfo.systemUptime - start)
        #endif
    }

    nonisolated private static func readAndDecodeDownloadedPage(_ url: URL) -> PlatformImage? {
        // Let ImageIO read the file directly for ordinary pages. Do not
        // allocate a second full encoded copy before constructing its image source.
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary) else { return nil }
        return downsampledImage(source: source) {
            // Keep the existing multi-frame and unsupported-metadata path.
            guard !Task.isCancelled, let data = try? Data(contentsOf: url) else { return nil }
            return PlatformImage(data: data)
        }
    }

    /// Only network responses reach here. DownloadManager checks the individual page
    /// and protects imports and explicitly set download quality.
    private func syncDownloadIfEnabled(index: Int, data: Data, url: URL, gallery: Int64) async {
        guard AppSettings.shared.syncDownloadWhileReading, !url.isFileURL else { return }
        guard gallery == gid, totalPages > 0 else { return }
        let cached = GalleryCache.shared.getDetail(gid: gallery)?.info
        guard var info = [cached, openingGalleryHint].compactMap({ $0 }).first(where: {
            $0.gid == gallery && $0.token == token &&
            [$0.titleJpn, $0.title].compactMap { $0 }.contains {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }) else { return }
        // Some gallery list results omit the page count; by the time a page
        // is displayed the reader already resolved it.
        if info.pages <= 0 { info.pages = totalPages }
        if info.titleJpn?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
            info.titleJpn = nil
        }

        // 扩展名优先用图片 URL 上的，拿不到就按数据头猜
        var ext = "." + url.pathExtension.lowercased()
        if url.pathExtension.isEmpty { ext = Self.imageExtension(for: data) }

        await AppDownloadRuntime.manager.saveWhileReading(
            gallery: info, pageIndex: index, data: data, extension: ext
        )
    }

    /// 按文件头判断图片扩展名 (对齐 SpiderDen.detectImageExtension)
    private static func imageExtension(for data: Data) -> String {
        guard data.count >= 12 else { return ".jpg" }
        let b = [UInt8](data.prefix(12))
        if b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return ".jpg" }
        if b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return ".png" }
        if b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 { return ".gif" }
        if b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return ".webp" }
        return ".jpg"
    }

    /// 换一个 H@H 节点重新获取图片 URL — 对齐 Android SpiderQueen 的 `?nl=<skipHathKey>` 重试
    ///
    /// E-Hentai 把图片分发到用户自建的 H@H 节点上，某个节点掉线 / 证书过期 / 被墙时，
    /// 该页会一直下载失败。带上 nl= 参数重新请求页面，服务器就会换一个节点。
    /// 这是"检索和预览都正常、点进阅读加载不出图片"最常见的原因之一 (issue #6)。
    private func switchHathNode(_ index: Int, owner: ImageDownloadOwner) async -> URL? {
        guard let key = skipHathKeys[index], !key.isEmpty else { return nil }
        var used = usedSkipHathKeys[index] ?? []
        // 同一个 key 再次出现 → 服务器已经没有别的节点可分配 (对齐 Android leakSkipHathKey)
        guard !used.contains(key), used.count < 3 else { return nil }
        used.insert(key)
        usedSkipHathKeys[index] = used

        let source = synchronizePreviewTokens()
        guard let pToken = pTokens[index]?.value else { return nil }
        let site = GalleryActionService.siteBaseURL
        var pageUrl = "\(site)s/\(pToken)/\(gid)-\(index + 1)"
        pageUrl += pageUrl.contains("?") ? "&nl=\(key)" : "?nl=\(key)"

        guard let result = try? await EhAPI.shared.getGalleryPage(url: pageUrl),
              ownsDownload(index, owner), source == currentPreviewContext,
              !result.imageUrl.isEmpty,
              let newURL = URL(string: result.imageUrl) else { return nil }

        skipHathKeys[index] = result.skipHathKey
        if let showKey = result.showKey { showKeys[index] = showKey }
        GalleryCache.shared.putImageURL(result.imageUrl, gid: gid, page: index)
        imageURLs[index] = result.imageUrl
        debugLog("[Reader] Page \(index): switched H@H node → \(newURL.host ?? "?")")
        return newURL
    }

    /// 是否值得改走 EhAPI 的域名前置回退 (对应 EhAPI.shouldTryDirectFallback)
    private static func shouldFallbackToEhAPI(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .secureConnectionFailed, .cannotConnectToHost, .cannotFindHost,
             .dnsLookupFailed, .timedOut, .networkConnectionLost,
             .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return true
        default:
            return false
        }
    }

    /// Per-call inputs for exercising the real resolver without online access.
    struct PageResolver {
        fileprivate let id = UUID()
        let html: @MainActor @Sendable (String) async throws -> String
        let page: (String) async throws -> GalleryPageResult
        let sleep: (UInt64) async throws -> Void

        init(html: @escaping @MainActor @Sendable (String) async throws -> String,
             page: @escaping (String) async throws -> GalleryPageResult,
             sleep: @escaping (UInt64) async throws -> Void) {
            self.html = html
            self.page = page
            self.sleep = sleep
        }
    }

    nonisolated private struct PreviewRequest: Hashable, Sendable {
        let url: URL
        let source: CloudFavoriteContext
        let fixture: UUID?
        let revisions: [Int: Int]
    }

    private struct PageResolutionContext {
        let gid: Int64
        let session: UInt64
        let retry: Int
    }

    private func resolutionContext(_ index: Int) -> PageResolutionContext {
        PageResolutionContext(gid: gid, session: readerImageSession, retry: retryGeneration[index, default: 0])
    }

    private func ownsResolution(_ index: Int, _ context: PageResolutionContext) -> Bool {
        ownsImageRead(index, gallery: context.gid, session: context.session, retry: context.retry)
    }

    /// 带重试的页面 URL 获取 (最多 5 次)
    func loadPageWithRetry(_ index: Int, resolver: PageResolver? = nil) async {
        guard canStartImageWork, pageRetryOwners[index] == nil else { return }
        let context = resolutionContext(index)
        let owner = UUID()
        pageRetryOwners[index] = owner
        defer {
            if pageRetryOwners[index] == owner {
                pageRetryOwners[index] = nil
                retryingPages.removeValue(forKey: index)
            }
        }

        for attempt in 0..<5 {
            guard ownsResolution(index, context), pageRetryOwners[index] == owner else { return }
            retryingPages[index] = attempt
            await loadPage(index, resolver: resolver)
            guard ownsResolution(index, context), pageRetryOwners[index] == owner else { return }
            if imageURLs[index] != nil || errorPages.contains(index) { return }

            let delay: UInt64 = (1 << attempt) * 1_000_000_000
            do {
                if let resolver { try await resolver.sleep(delay) }
                else { try await Task.sleep(nanoseconds: delay) }
            } catch { return }
        }
        guard ownsResolution(index, context), pageRetryOwners[index] == owner else { return }
        errorPages.insert(index)
        errorMessages[index] = "加载超时，请点击重试"
    }

    private func localPageURL(at index: Int) -> URL? {
        downloadDir.flatMap { SpiderInfoFile.getLocalImageURL(in: $0, pageIndex: index) }
    }

    /// Returns true when managed storage owns this page, including a
    /// missing file in an explicitly imported gallery.
    @discardableResult
    private func settleLocalPageSource(_ index: Int) -> Bool {
        if imageURLs[index].flatMap(URL.init(string:))?.isFileURL == true { return true }
        if let localURL = localPageURL(at: index) {
            // Version decoded local data separately from any earlier web image.
            let attributes = try? localURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            if let modified = attributes?.contentModificationDate, let size = attributes?.fileSize {
                localPageRevisions[index] = "\(modified.timeIntervalSinceReferenceDate):\(size)"
            } else {
                localPageRevisions[index] = UUID().uuidString
            }
            cachedImages.removeValue(forKey: index)
            imageURLs[index] = localURL.absoluteString
            clearPageFailure(index)
            return true
        }
        if OfflineGallery.isImported(gid: gid, token: token) {
            cachedImages.removeValue(forKey: index)
            imageURLs.removeValue(forKey: index)
            errorPages.insert(index)
            errorMessages[index] = "未找到本地图片。检查下载库中的画廊文件。"
            return true
        }
        return false
    }

    func loadPage(_ index: Int, resolver suppliedResolver: PageResolver? = nil) async {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        let fixtureResolver = EhOfflineUIFixture.previewRouteProbe && gid == EhOfflineUIFixture.synthetic.gid
            ? EhOfflineUIFixture.previewRouteResolver : nil
        let resolver = suppliedResolver ?? fixtureResolver ?? (EhOfflineUIFixture.diskReaderMode == nil ? nil : PageResolver(
            html: { _ in try EhOfflineUIFixture.diskReaderTrace.rejectMetadata() },
            page: { _ in try EhOfflineUIFixture.diskReaderTrace.rejectMetadata() },
            sleep: { _ in throw CancellationError() }
        ))
        #else
        let resolver = suppliedResolver
        #endif
        guard canStartImageWork, index >= 0, index < totalPages else { return }
        guard imageURLs[index] == nil, loadingPages[index] == nil else { return }

        guard !settleLocalPageSource(index) else { return }
        let context = resolutionContext(index)
        if let cached = GalleryCache.shared.getImageURL(gid: context.gid, page: index) {
            imageURLs[index] = cached
            errorPages.remove(index)
            return
        }

        let owner = UUID()
        loadingPages[index] = owner
        defer {
            if loadingPages[index] == owner { loadingPages[index] = nil }
        }

        do {
            let source = synchronizePreviewTokens()
            let site = GalleryActionService.siteBaseURL
            if pTokens[index] == nil {
                let lackedLayout = previewLayout == nil
                if lackedLayout {
                    try await resolvePreviewBatch(0, for: index, site: site,
                                                  context: context, source: source, owner: owner, resolver: resolver)
                }
                if pTokens[index] == nil, let batch = previewLayout?.batch(containing: index),
                   !lackedLayout || batch != 0 {
                    try await resolvePreviewBatch(batch, for: index, site: site,
                                                  context: context, source: source, owner: owner, resolver: resolver)
                }
            }
            func requireToken() throws -> PreviewToken {
                guard let candidate = pTokens[index] else {
                    throw NSError(domain: "", code: -1, userInfo: [NSLocalizedDescriptionKey: "pToken not found"])
                }
                return candidate
            }
            func fetchPage(_ candidate: PreviewToken) async throws -> (String, GalleryPageResult) {
                let address = "\(site)s/\(candidate.value)/\(context.gid)-\(index + 1)"
                // EhAPI still handles cookies, rate limit, retries and image selection.
                if let resolver { return (address, try await resolver.page(address)) }
                return (address, try await EhAPI.shared.getGalleryPage(url: address))
            }

            var candidate = try requireToken()
            var reused: (String, GalleryPageResult)? = nil
            if let batch = candidate.gridBatch {
                do {
                    let reply = try await fetchPage(candidate)
                    if !reply.1.imageUrl.isEmpty { reused = reply }
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as URLError where error.code == .cancelled {
                    throw error
                } catch {
                    // An older grid may have a stale page link; confirm once from its batch.
                }
                guard ownsResolution(index, context), loadingPages[index] == owner,
                      source == currentPreviewContext else { throw CancellationError() }
                if reused != nil {
                    if pTokens[index]?.value == candidate.value { pTokens[index]?.gridBatch = nil }
                } else if let newer = pTokens[index], newer.gridBatch == nil {
                    candidate = newer
                } else {
                    pTokens.removeValue(forKey: index)
                    try await resolvePreviewBatch(batch, for: index, site: site,
                                                  context: context, source: source, owner: owner, resolver: resolver)
                    candidate = try requireToken()
                }
            }
            let (pageURL, result): (String, GalleryPageResult)
            if let reused { (pageURL, result) = reused }
            else { (pageURL, result) = try await fetchPage(candidate) }
            guard ownsResolution(index, context), loadingPages[index] == owner,
                  source == currentPreviewContext else { return }
            let imageURL = result.imageUrl
            guard !imageURL.isEmpty else {
                debugLog("[Reader] Failed to extract image URL from page HTML for page \(index)")
                let html: String?
                if let resolver { html = try? await resolver.html(pageURL) }
                else { html = try? await EhAPI.shared.fetchHTML(url: pageURL) }
                guard ownsResolution(index, context), loadingPages[index] == owner,
                      source == currentPreviewContext else { return }
                if resolver == nil, let html {
                    LogManager.shared.saveParseErrorBody(html, context: "gallery-page-\(context.gid)-\(index + 1)")
                }
                errorPages.insert(index)
                return
            }
            GalleryCache.shared.putImageURL(imageURL, gid: context.gid, page: index)
            imageURLs[index] = imageURL
            errorPages.remove(index)
            if let key = result.showKey { showKeys[index] = key }
            skipHathKeys[index] = result.skipHathKey
        } catch is CancellationError {
            return
        } catch let urlError as URLError where urlError.code == .cancelled {
            return
        } catch {
            if ownsResolution(index, context), loadingPages[index] == owner {
                debugLog("[Reader] Page \(index) load error: \(error.localizedDescription)")
            }
        }
    }

    func retryLoadPage(_ index: Int) async {
        guard canStartImageWork else { return }
        cancelDownload(index)
        if let key = decodedCacheKey(for: index) { Self.imageCache.removeObject(forKey: key) }
        imageURLs[index] = nil
        localPageRevisions.removeValue(forKey: index)
        cachedImages.removeValue(forKey: index)
        errorPages.remove(index)
        errorMessages.removeValue(forKey: index)
        retryingPages.removeValue(forKey: index)
        pageRetryOwners[index] = nil
        downloadProgress.removeValue(forKey: index)
        retryGeneration[index, default: 0] += 1
        pTokens.removeValue(forKey: index)
        usedSkipHathKeys.removeValue(forKey: index)
        GalleryCache.shared.removeImageURL(gid: gid, page: index)
        loadingPages[index] = nil
        #if DEBUG
        if let fixture = directResponseFixture { imageURLs[index] = fixture.retryURL.absoluteString }
        #endif
        await downloadImageData(index, metadata: .retry)
    }

    /// 预加载 — 前 1 页 + 后 preloadImage 页 (并行)
    // MARK: - 动态预加载

    /// 设备档位决定预加载窗口 —— Mac / iPad 内存和带宽都更宽裕，
    /// iPhone 上激进预加载反而会挤掉当前页的解码时机
    static var platformPreloadBudget: Int {
        #if os(macOS)
        return 12
        #else
        let memoryGB = Double(readerMemoryBytes) / (1024 * 1024 * 1024)
        if UIDevice.current.userInterfaceIdiom == .pad { return memoryGB >= 8 ? 10 : 7 }
        return memoryGB >= 6 ? 6 : 4
        #endif
    }

    /// 实际生效的预加载页数 = 用户设置与设备预算取较小值
    private var effectivePreloadCount: Int {
        ReaderPreloadPolicy.effectiveCount(requested: AppSettings.shared.preloadImage,
                                           deviceLimit: Self.platformPreloadBudget)
    }

    /// 需要常驻 Observable 层的页数 —— 必须 ≥ 预加载窗口，
    /// 否则刚预加载好的页会被 evictDistantPages 立刻扔掉，来回空转
    var retentionRadius: Int {
        // 比预加载窗口宽出一截。窗口贴太紧时，快速翻页会把刚划过的几页
        // 立刻淘汰，回头一看又是转圈。图片本体仍在 NSCache 里，
        // 这里放宽的只是 Observable 层的常驻量。
        max(12, effectivePreloadCount * 2 + 4)
    }

    /// 这一页卡死了吗 —— 没图、没报错、也没有任何人在为它干活。
    ///
    /// 这个状态是真实存在的，不是理论上的：`downloadImageData` 开头有
    /// `guard !downloadingImages.contains(index) else { return }`，而下载任务
    /// 被取消时（翻页会 `preloadTask?.cancel()`）走的是 CancellationError 分支，
    /// 那里只清掉 downloadProgress，`defer` 再把 index 从 downloadingImages 摘掉。
    /// 于是出现这样一串：
    ///
    ///   1. 预加载正在下第 N 页，进度已经到 100%
    ///   2. 用户翻页 → preloadTask 取消
    ///   3. onPageChange(N) 调 downloadImageData(N)，但此刻 N 还在
    ///      downloadingImages 里 → 直接 return
    ///   4. 被取消的那个任务收尾：清进度、从 downloadingImages 移除
    ///
    /// 最后没有任何任务在跑，进度是 nil，图也没有——视图落到
    /// 「下载图片中…」那个无限转圈的分支，而且永远不会自己好。
    func isStalled(_ index: Int) -> Bool {
        !isImageReady(index)
            && !errorPages.contains(index)
            && !downloadingImages.contains(index)
            && loadingPages[index] == nil
            && downloadTasks[index] == nil
    }

    /// 盯着某一页，直到它出图或出错。
    ///
    /// 由占位视图的 `.task` 驱动：占位符在屏幕上就一直看着，视图消失时
    /// SwiftUI 取消这个 Task，看护自然结束。用轮询而不是一次性重试，是因为
    /// 卡死可以发生在任意时刻（取消随时可能来），一次性的 `.task` 只在
    /// 出现时跑一次，之后再卡就没人管了。
    func superviseLoading(of index: Int) async {
        let session = readerImageSession
        while canStartImageWork && readerImageSession == session {
            if isImageReady(index) || errorPages.contains(index) { return }
            if isStalled(index) {
                await downloadImageData(index, metadata: .retry)
            }
            // 只在占位符还挂着时轮询，间隔取得比人眼察觉卡顿的阈值大一点
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// 这一页的图片已经在手上了吗（Observable 层或 NSCache 里）。
    /// 预加载的取舍全看它——问「URL 有没有」是问错了问题。
    func isImageReady(_ index: Int) -> Bool {
        if cachedImages[index] != nil { return true }
        return sharedDecodedPage(at: index) != nil
    }

    /// 预加载 —— 方向感知 + 由近及远
    ///
    /// 相比原来的固定窗口有三点改进:
    ///   1. 按翻页方向倾斜: 往后翻就多备后面的页，回头页只留 1~2 页兜底
    ///   2. 按距离排序后分批发出，保证「下一页」永远排在「下五页」前面拿到带宽
    ///   3. 每批之间检查取消，快速连翻时上一轮会被立刻中止
    func preload(around page: Int) async {
        guard canStartImageWork else { return }
        let budget = effectivePreloadCount
        let restrictLocalDecodes = restrictsSpeculativeLocalDecodes(at: page)
        let visible = restrictLocalDecodes ? protectedVisiblePages(at: page) : []
        let forward = lastPreloadAnchor.map { page >= $0 } ?? true
        lastPreloadAnchor = page

        guard let window = ReaderPreloadPolicy.window(page: page, totalPages: totalPages,
                                                      forward: forward, count: budget) else { return }

        // 判据是「图片数据到没到」，不是「URL 解析没解析」。
        //
        // 这里原本写的是 `imageURLs[$0] == nil`：一旦某页的 URL 解析过，
        // 它就永远进不了候选，于是 downloadImageData 再也不会为它跑。
        // 结果就是翻到那一页才开始现场下载——左右翻页模式下每翻一页都要等，
        // 预加载看起来完全没生效。
        let candidates = window
            .filter { p in
                p != page
                    && !isImageReady(p)
                    && loadingPages[p] == nil
                    && downloadTasks[p] == nil
                    && !downloadingImages.contains(p)
            }
            // 距离近的先来；同距离时优先阅读方向那一侧
            .sorted {
                let d0 = abs($0 - page), d1 = abs($1 - page)
                if d0 != d1 { return d0 < d1 }
                return forward ? ($0 > $1) : ($0 < $1)
            }
        guard !candidates.isEmpty else { return }

        // 分批而不是一次性全丢进 TaskGroup:
        // 全量并发时第 6 页可能比第 1 页先回来，用户等的恰恰是第 1 页
        let batchSize = 3
        for chunk in stride(from: 0, to: candidates.count, by: batchSize) {
            if Task.isCancelled { return }
            let batch = candidates[chunk..<min(chunk + batchSize, candidates.count)]
            await withTaskGroup(of: Void.self) { group in
                for p in batch {
                    group.addTask { [weak self] in
                        guard let self, !Task.isCancelled else { return }
                        if restrictLocalDecodes, visible.allSatisfy({ abs($0 - p) > 1 }),
                           await self.localPageURL(at: p) != nil {
                            return
                        }
                        await self.downloadImageData(p, metadata: .once)
                    }
                }
            }
        }
    }

    private func resolvePreviewBatch(
        _ batch: Int, for index: Int, site: String,
        context: PageResolutionContext, source: CloudFavoriteContext, owner: UUID, resolver: PageResolver?
    ) async throws {
        let galleryToken = token
        let address = "\(site)g/\(context.gid)/\(galleryToken)/\(batch > 0 ? "?p=\(batch)" : "")"
        guard ownsResolution(index, context), loadingPages[index] == owner,
              site == GalleryActionService.siteBaseURL, source == currentPreviewContext else { throw CancellationError() }
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        let request = PreviewRequest(url: url, source: source, fixture: resolver?.id,
                                     revisions: retryGeneration)
        let override = resolver?.html
        let total = totalPages
        let gallery = context.gid
        let tokens = try await previewRequests.load(key: request) {
            let html: String
            if let override { html = try await override(request.url.absoluteString) }
            else { html = try await EhAPI.shared.fetchHTML(url: request.url.absoluteString) }
            return GalleryPageUrlParser.previewTokens(in: html, gallery: gallery, pageCount: total)
        }
        guard ownsResolution(index, context), loadingPages[index] == owner,
              token == galleryToken, site == GalleryActionService.siteBaseURL,
              source == currentPreviewContext else { throw CancellationError() }

        if batch == 0, let layout = PreviewBatchLayout(firstBatch: tokens.keys) {
            previewLayout = layout
        }
        for (page, value) in tokens where request.revisions[page, default: 0] == retryGeneration[page, default: 0] {
            if pTokens[page] == nil || pTokens[page]?.gridBatch != nil {
                pTokens[page] = PreviewToken(value: value)
            }
        }
    }
}
