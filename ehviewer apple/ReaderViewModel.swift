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

    // MARK: - Page State

    private(set) var currentPage: Int = 0 {
        didSet {
            if currentPage != oldValue { pageSelectionGeneration &+= 1 }
        }
    }
    @ObservationIgnored private var pageSelectionGeneration: UInt64 = 0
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
        syncSpreadIndex()
        if !viewportIsVertical && readingDirection == .topToBottom {
            #if os(iOS)
            requireFreshVerticalViewportInput()
            #endif
            verticalPositionRequest = .init(page: target, waitsForLayout: false)
        }
        persistPageSelection(in: progress)
        pageTurnTask?.cancel()
        let selection = pageSelectionGeneration
        let session = readerImageSession
        pageTurnTask = Task { [weak self] in
            if viewportIsVertical {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard let self, !Task.isCancelled, self.acceptsPageInput,
                  self.readerImageSession == session, self.pageSelectionGeneration == selection else { return }
            self.onPageChange(target)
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

    /// Decoded pages kept for the retention window. Not observed: a page decoded ahead must
    /// not invalidate any view. `displayRevision` changes when a bound page's picture does,
    /// and `image(at:)` reads it, so every view that shows a page follows it.
    @ObservationIgnored var cachedImages: [Int: PlatformImage] = [:]
    private(set) var displayRevision: UInt64 = 0
    var errorPages: Set<Int> = []
    var errorMessages: [Int: String] = [:]
    /// Download progress of bound pages only.
    var downloadProgress: [Int: Double] = [:]
    var retryGeneration: [Int: Int] = [:]

    // MARK: - Visual

    // dominantColors 已移除 — 节省 OLED 电量，使用纯黑背景

    // MARK: - Page source state (不驱动 UI)

    /// The gallery's queen, shared with a download of the same gallery (Android EhGalleryProvider).
    @ObservationIgnored private let spiderRegistry: SpiderQueenRegistry
    @ObservationIgnored private var lease: SpiderLease?
    @ObservationIgnored private var leaseEvents: Task<Void, Never>?
    @ObservationIgnored private var pagesWaiter: CheckedContinuation<Void, Never>?
    /// An imported folder is read directly (Android DirGalleryProvider), never by a queen.
    @ObservationIgnored private var readsLocalFolder = false
    /// Pages bound to the viewport: requested from the queen until they leave the window.
    @ObservationIgnored private var requestedPages: Set<Int> = []
    /// Pages decoded ahead of the reading position when their bytes are there.
    @ObservationIgnored private var decodeWindow: ClosedRange<Int>?
    @ObservationIgnored private var decodeTasks: [Int: (id: UUID, task: Task<Void, Never>)] = [:]
    /// Pages whose bytes came over the network (for sync-download-while-reading).
    @ObservationIgnored private var networkPages: Set<Int> = []
    @ObservationIgnored private var wantedSince: [Int: CFAbsoluteTime] = [:]
    @ObservationIgnored private var localPageFiles: [Int: URL] = [:]
    /// 上一次预加载的锚点页 —— 用来推断翻页方向
    @ObservationIgnored private var lastPreloadAnchor: Int?
    @ObservationIgnored private var downloadDir: URL?
    var pagePreviewDirectory: URL? { downloadDir }
    @ObservationIgnored private var openingGalleryHint: GalleryInfo?
    @ObservationIgnored let decodeReaderID = UUID()
    @ObservationIgnored private let decodeAdmission: BitmapDecodeAdmission<PlatformImage>
    /// The reader session: bumped when the reader closes or switches gallery, so late work of
    /// an older session is dropped (with `retryGeneration` per page).
    @ObservationIgnored private var readerImageSession: UInt64 = 0
    @ObservationIgnored private var readerSurfaceRetired = false

    init(readingDirection: ReadingDirection = .leftToRight,
         saveReadingDirection: @escaping (ReadingDirection) -> Void = { _ in },
         decodeAdmission: BitmapDecodeAdmission<PlatformImage>? = nil,
         spiderRegistry: SpiderQueenRegistry = .shared,
         pageSaver: PageSaver? = nil) {
        self.readingDirection = readingDirection
        self.saveReadingDirection = saveReadingDirection
        self.decodeAdmission = decodeAdmission ?? Self.sharedDecodeAdmission
        self.spiderRegistry = spiderRegistry
        self.pageSaver = pageSaver
    }

    /// Where sync-download-while-reading puts a page (gallery, page, bytes, extension);
    /// nil is the download manager.
    typealias PageSaver = @Sendable (GalleryInfo, Int, Data, String) async -> Void
    @ObservationIgnored private let pageSaver: PageSaver?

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

    /// The reader closed or switches gallery: its queen is given back and late work dropped.
    private func retireImageWork() {
        readerImageSession &+= 1
        pageTurnTask?.cancel()
        pageTurnTask = nil
        for entry in decodeTasks.values { entry.task.cancel() }
        decodeTasks.removeAll()
        releaseSpider()
        requestedPages.removeAll()
        decodeWindow = nil
        networkPages.removeAll()
        wantedSince.removeAll()
        if !downloadProgress.isEmpty { downloadProgress.removeAll() }
    }

    @ObservationIgnored private var localPageRevisions: [Int: String] = [:]

    private enum DecodedPageSource {
        case local(URL)
        case web
    }

    /// Shared memory has one budget, but only readers of the same rendition can reuse a
    /// decoded page: an imported folder's file (with its revision) or the queen's bytes.
    private func decodedCacheKey(for page: Int) -> NSString? {
        if let file = localPageFiles[page] { return decodedCacheKey(for: page, source: .local(file)) }
        return readsLocalFolder ? nil : decodedCacheKey(for: page, source: .web)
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
        if totalPages > 0 {
            restoreCachedImages(around: currentPage)
            bindPages()
        }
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
        bindPages()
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
        if requestedPages.contains(page) { displayRevision &+= 1 }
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
        bindPages()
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
        guard kept.count != cachedImages.count else { return }
        // A bound page that lost its pixels must leave its view too, or the view keeps them alive.
        let droppedBoundPage = requestedPages.contains { cachedImages[$0] != nil && kept[$0] == nil }
        cachedImages = kept
        if droppedBoundPage { displayRevision &+= 1 }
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
        _ = displayRevision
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
    /// The page count is exposed to the UI only once the gallery's page source knows it:
    /// binding starts per-page requests as soon as pages become available.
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
            if OfflineGallery.isImported(gid: gid, token: token) {
                // Android DirGalleryProvider: an imported folder is read directly, never by a queen.
                readsLocalFolder = true
                if pageCount > 0 { totalPages = pageCount }
            } else {
                await openSpider(seed: spiderSeed(pageCount: pageCount, previewSet: previewSet,
                                                  previewHandoff: previewHandoff, initialPage: initialPage))
            }
            guard canStartImageWork, readerImageSession == session, totalPages > 0 else { return }
            computeSpreads()
        } else if lease == nil, !readsLocalFolder {
            // The same reader shows again after `stopPageInput` gave its queen back.
            await openSpider(seed: nil)
            guard canStartImageWork, readerImageSession == session, totalPages > 0 else { return }
        }

        // A cached gallery may still open at a different thumbnail or at the
        // saved resume page. Cache identity is not a navigation policy.
        guard canStartImageWork, readerImageSession == session else { return }
        resolveOpeningPage(initialPage)
        onPageChange(currentPage)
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
        localPageFiles.removeAll()
        localPageRevisions.removeAll()
        cachedImages.removeAll()
        displayRevision &+= 1
        errorPages.removeAll()
        errorMessages.removeAll()
        retryGeneration.removeAll()

        // 私有状态
        readsLocalFolder = false
        lastPreloadAnchor = nil
        downloadDir = nil
        openingGalleryHint = nil
    }

    // MARK: - Setup (Fix D-1, B-1: 从 DownloadManager 查询真实下载状态，不再信任调用方传入的 Bool)

    /// The download folder of a gallery in the download list (or an imported folder), if any.
    func setupLocalGallery() async {
        guard canStartImageWork else { return }
        let gallery = gid
        let session = readerImageSession
        let galleryToken = token
        let dir = await AppDownloadRuntime.manager.readerLocalGalleryDirectory(gid: gallery, token: galleryToken)
        guard canStartImageWork, gid == gallery, readerImageSession == session else { return }
        downloadDir = dir
    }

    private var currentPreviewScope: GalleryDetailScope {
        GalleryDetailScope(gid: gid, token: token, session: GalleryActionService.shared.cloudFavoriteContext)
    }

    // MARK: - Page source: the gallery's queen (Android EhGalleryProvider)

    /// What the detail page already knows: the page count, the first preview page's tokens and
    /// the grid batch the reader was opened from. Android re-reads the gallery page when the
    /// reader starts; seeding the queen with this avoids that request (see `SpiderQueen`).
    func spiderSeed(pageCount: Int, previewSet: PreviewSet?, previewHandoff: ReaderPreviewHandoff?,
                    initialPage: Int?) -> SpiderInfo? {
        guard pageCount > 0 else { return nil }
        var info = SpiderInfo(gid: gid, token: token, pages: pageCount)
        info.previewPages = GalleryCache.shared.getDetail(gid: gid)?.previewPages ?? 0
        // A handoff from another account's grid, or for another position, is not this launch's.
        guard previewHandoff.map({ $0.scope == currentPreviewScope && $0.selectedPosition == initialPage }) != false
        else { return info }
        if let previewSet {
            let tokens = previewTokens(in: previewSet, pageCount: pageCount)
            info.pTokenMap.merge(tokens) { _, incoming in incoming }
            if tokens.count == previewSet.count, let layout = PreviewBatchLayout(firstBatch: tokens.keys) {
                info.previewPerPage = layout.width
            }
        }
        if let handoff = previewHandoff, let batch = handoff.batch, batch.index > 0 {
            let previews = batch.previews
            let positions = Set((0..<previews.count).compactMap { previews.position(at: $0) })
            let tokens = previewTokens(in: previews, pageCount: pageCount).filter { positions.contains($0.key) }
            if tokens[handoff.selectedPosition] != nil {
                info.pTokenMap.merge(tokens) { current, _ in current }
            }
        }
        return info
    }

    private func previewTokens(in previews: PreviewSet, pageCount: Int) -> [Int: String] {
        let urls = (0..<previews.count).compactMap { previews.pageUrl(at: $0) }
        return GalleryPageUrlParser.previewTokens(in: urls.joined(separator: " "), gallery: gid, pageCount: pageCount)
    }

    /// Android `EhGalleryProvider.start`: obtain the gallery's queen in read mode and listen to
    /// it. Returns once the page count is known or the queen failed to start.
    private func openSpider(seed: SpiderInfo?) async {
        // A queen that failed to start is given back first, so this obtains a new one (the
        // registry does not hand out a failed queen that only closed readers hold).
        let previous = detachLease()
        let session = readerImageSession
        let gallery = spiderGalleryInfo
        let registry = spiderRegistry
        let directory = downloadDir
        let lease = await Task.detached(priority: .userInitiated) {
            if let previous { Self.giveBack(previous, to: registry) }
            return registry.obtain(gallery, mode: .read, downloadDirectory: directory, seed: seed)
        }.value
        guard canStartImageWork, readerImageSession == session, gid == gallery.gid, token == gallery.token else {
            Task.detached(priority: .utility) { registry.releaseReader(lease) }
            return
        }
        self.lease = lease
        leaseEvents = Task { [weak self] in
            for await event in lease.events {
                guard let self else { return }
                self.handle(event, session: session)
            }
        }
        switch lease.queen.size() {
        case .pages(let pages): applyPageCount(pages)
        case .failed: failOpening()
        case .waiting: await withCheckedContinuation { pagesWaiter = $0 }
        }
    }

    private var spiderGalleryInfo: GalleryInfo {
        if let hint = openingGalleryHint, hint.gid == gid, hint.token == token { return hint }
        return GalleryInfo(gid: gid, token: token, pages: totalPages)
    }

    /// Android `EhGalleryProvider.stop`: keep the reading position in SpiderInfo and give the
    /// queen back; the registry keeps the read reference 3 s longer, so a reader opened again
    /// meanwhile continues with the same queen. Every listener and task of this reader ends now.
    private func releaseSpider() {
        guard let previous = detachLease() else { return }
        let registry = spiderRegistry
        Task.detached(priority: .utility) { Self.giveBack(previous, to: registry) }
    }

    /// Ends this reader's listening and hands its lease, with the page to keep, to the caller.
    private func detachLease() -> (lease: SpiderLease, page: Int)? {
        leaseEvents?.cancel()
        leaseEvents = nil
        pagesWaiter?.resume()
        pagesWaiter = nil
        guard let lease else { return nil }
        self.lease = nil
        return (lease, currentPage)
    }

    /// Off the main thread: `putStartPage` and `releaseReader` write SpiderInfo and take locks.
    nonisolated private static func giveBack(_ held: (lease: SpiderLease, page: Int), to registry: SpiderQueenRegistry) {
        held.lease.queen.putStartPage(held.page)
        registry.releaseReader(held.lease)
    }

    private func applyPageCount(_ pages: Int) {
        pagesWaiter?.resume()
        pagesWaiter = nil
        guard pages > 0, pages != totalPages else { return }
        let opened = totalPages > 0
        totalPages = pages
        if opened {
            if currentPage >= pages { currentPage = pages - 1 }
            computeSpreads()
            syncSpreadIndex()
            bindPages()
        }
    }

    /// Start-up failed (`size() == .failed`, `finish(total: -1)`): the reader shows its error.
    private func failOpening() {
        pagesWaiter?.resume()
        pagesWaiter = nil
        guard totalPages > 0 else { return }
        totalPages = 0
        setSpreads([])
    }

    /// Android `OnSpiderListener`, for this reader session only.
    private func handle(_ event: SpiderEvent, session: UInt64) {
        guard readerImageSession == session, canStartImageWork else { return }
        switch event {
        case .getPages(let pages):
            applyPageCount(pages)
        case let .finish(_, _, total):
            if total < 0 { failOpening() }
        case .get509:
            break // Android leaves it to the page's failure ("509").
        case let .pageDownload(index, contentLength, receivedSize, _):
            networkPages.insert(index)
            // Only a bound page's ring shows progress; other pages write nothing observable.
            guard requestedPages.contains(index), contentLength > 0, cachedImages[index] == nil else { return }
            downloadProgress[index] = min(1, Double(receivedSize) / Double(contentLength))
        case let .pageSuccess(index, _, _, _):
            if wantsDecode(index) {
                decodeSpiderPage(index)
            }
        case let .pageFailure(index, error, _, _, _):
            networkPages.remove(index)
            guard requestedPages.contains(index) else { return }
            if downloadProgress[index] != nil { downloadProgress.removeValue(forKey: index) }
            errorPages.insert(index)
            errorMessages[index] = error.localizedDescription
        }
    }

    // MARK: - Binding (Android GalleryView adapter bind / unbind)

    /// The pages the viewport keeps bound around a page: Android's pager binds the previous,
    /// current and next page; the scroll strip the pages around the current one; a spread
    /// reader the spreads before and after the current one.
    func bindingWindow(at page: Int) -> ClosedRange<Int> {
        guard totalPages > 0 else { return 0...0 }
        if readingDirection != .topToBottom, isDoublePageEnabled, !spreads.isEmpty {
            let index = spreadIndex(for: page)
            let lower = spreads[max(0, index - 1)].primaryPage
            let upper = spreads[min(spreads.count - 1, index + 1)].pages.last ?? lower
            return min(lower, page)...max(upper, page)
        }
        let radius = readingDirection == .topToBottom ? 4 : 1
        let lower = max(0, page - radius)
        let upper = max(lower, min(totalPages - 1, page + radius))
        return lower...upper
    }

    /// Requests the pages entering the window and cancels those leaving it. The current page
    /// enters the request queue first, then the pages before it nearest first, then the pages
    /// after it: Android's layout managers bind in that order, and the last `request` decides
    /// the queen's preload window.
    private func bindPages() {
        guard canStartImageWork, totalPages > 0, lease != nil || readsLocalFolder else { return }
        let window = bindingWindow(at: currentPage)
        for page in requestedPages.sorted() where !window.contains(page) { unbind(page) }
        let order = [currentPage] + Array((window.lowerBound..<currentPage).reversed())
            + Array(stride(from: currentPage + 1, through: window.upperBound, by: 1))
        var shownAlready = false
        for page in order where window.contains(page) {
            if requestedPages.insert(page).inserted {
                if image(at: page) != nil { shownAlready = true }
                bind(page)
            } else if image(at: page) == nil, !errorPages.contains(page) {
                loadIfAvailable(page)
            }
        }
        // A page decoded ahead of time becomes part of the display.
        if shownAlready { displayRevision &+= 1 }
    }

    private func bind(_ page: Int) {
        wantedSince[page] = CFAbsoluteTimeGetCurrent()
        if readsLocalFolder {
            if image(at: page) == nil { loadLocalPage(page) }
            return
        }
        guard let queen = lease?.queen else { return }
        apply(queen.request(page), to: page)
    }

    private func unbind(_ page: Int) {
        requestedPages.remove(page)
        wantedSince.removeValue(forKey: page)
        if !readsLocalFolder { lease?.queen.cancelRequest(page) }
        if downloadProgress[page] != nil { downloadProgress.removeValue(forKey: page) }
        clearPageFailure(page)
    }

    /// Android `EhGalleryProvider.onRequest`: what the queen answered for a page.
    private func apply(_ state: SpiderQueen.PageState, to page: Int) {
        switch state {
        case .finished:
            if image(at: page) == nil { decodeSpiderPage(page) }
        case .loading(let progress):
            if let progress, progress > 0, cachedImages[page] == nil { downloadProgress[page] = Double(progress) }
        case .waiting:
            break // A bitmap that is already shown stays (a download may have reset the page).
        case .failed(let error):
            errorPages.insert(page)
            errorMessages[page] = error.localizedDescription
        }
    }

    private func loadIfAvailable(_ page: Int) {
        if readsLocalFolder { loadLocalPage(page) } else { decodeSpiderPage(page) }
    }

    /// Bound pages and the decode-ahead window around the current page.
    private func wantsDecode(_ page: Int) -> Bool {
        if requestedPages.contains(page) { return true }
        guard let window = decodeWindow, window.contains(page) else { return false }
        if restrictsSpeculativeLocalDecodes(at: currentPage) {
            return !protectedVisiblePages(at: currentPage).allSatisfy { abs($0 - page) > 1 }
        }
        return true
    }

    /// Decode-ahead: neighbours in the reading direction are decoded once their bytes are
    /// there, so a page turn shows a decoded page at once.
    private func decodeAhead(around page: Int) {
        let forward = lastPreloadAnchor.map { page >= $0 } ?? true
        lastPreloadAnchor = page
        decodeWindow = ReaderPreloadPolicy.window(page: page, totalPages: totalPages,
                                                  forward: forward, count: effectivePreloadCount)
        guard let window = decodeWindow else { return }
        let candidates = window
            .filter { !requestedPages.contains($0) && image(at: $0) == nil && wantsDecode($0) }
            // 距离近的先来；同距离时优先阅读方向那一侧
            .sorted {
                let d0 = abs($0 - page), d1 = abs($1 - page)
                if d0 != d1 { return d0 < d1 }
                return forward ? ($0 > $1) : ($0 < $1)
            }
        for candidate in candidates { loadIfAvailable(candidate) }
    }

    // MARK: - Decoding

    /// Records, off the main thread, whether a decode found the page's bytes.
    private nonisolated final class PageBytesProbe: @unchecked Sendable {
        private let lock = NSLock()
        private var found = false
        func markFound() { lock.withLock { found = true } }
        var foundBytes: Bool { lock.withLock { found } }
    }

    /// Reads a finished page from the queen and decodes it off the main thread, then publishes
    /// it. A page the queen has not finished decodes nothing; its `pageSuccess` comes later.
    private func decodeSpiderPage(_ page: Int) {
        guard decodeTasks[page] == nil, let queen = lease?.queen, cachedImages[page] == nil,
              !publishShared(page) else { return }
        let gallery = gid
        let session = readerImageSession
        let retry = retryGeneration[page, default: 0]
        let probe = PageBytesProbe()
        let id = UUID()
        decodeTasks[page] = (id, Task { [weak self] in
            guard let self else { return }
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            self.traceFixtureDecode(page, phase: "queued")
            #endif
            let started = CFAbsoluteTimeGetCurrent()
            let image = await self.decodePage(page) { Self.readAndDecode(queen, page: page, probe: probe) }
            if self.decodeTasks[page]?.id == id { self.decodeTasks[page] = nil }
            guard self.ownsImageRead(page, gallery: gallery, session: session, retry: retry) else { return }
            guard let image else {
                if probe.foundBytes, self.requestedPages.contains(page) {
                    self.errorPages.insert(page)
                    self.errorMessages[page] = "图片数据无效"
                }
                return
            }
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            self.traceFixtureDecode(page, phase: "done", duration: CFAbsoluteTimeGetCurrent() - started)
            #endif
            self.publishSpiderPage(image, at: page, decode: CFAbsoluteTimeGetCurrent() - started)
        })
    }

    /// A page another reader window decoded is published without decoding it again.
    private func publishShared(_ page: Int) -> Bool {
        guard let shared = sharedDecodedPage(at: page) else { return false }
        publishDecodedPage(shared, at: page)
        clearPageFailure(page)
        return true
    }

    nonisolated private static func readAndDecode(_ queen: SpiderQueen, page: Int,
                                                  probe: PageBytesProbe) -> PlatformImage? {
        // A page in the download folder is decoded from its file, without a second copy.
        if let file = queen.imageFileURL(page) {
            probe.markFound()
            return readAndDecodeDownloadedPage(file)
        }
        guard !Task.isCancelled, let data = queen.imageData(page) else { return nil }
        probe.markFound()
        return downsampledImage(data: data)
    }

    private func publishSpiderPage(_ image: PlatformImage, at page: Int, decode: CFAbsoluteTime) {
        Self.imageCache.setObject(image, forKey: decodedCacheKey(for: page, source: .web), cost: Self.decodedCost(of: image))
        publishDecodedPage(image, at: page)
        clearPageFailure(page)
        if downloadProgress[page] != nil { downloadProgress.removeValue(forKey: page) }
        // The time from the reader wanting the page to it being on screen.
        if let wanted = wantedSince.removeValue(forKey: page) {
            // Page numbers count from 1, as in the engine's line for the same page.
            EhDiagnostics.log(String(format: "reader page %d shown: %.0fms after wanted, decode=%.0fms", page + 1,
                                     (CFAbsoluteTimeGetCurrent() - wanted) * 1000, decode * 1000))
        }
        evictDistantPages(from: currentPage)
        if networkPages.remove(page) != nil { syncDownloadIfEnabled(page) }
    }

    private func clearPageFailure(_ index: Int) {
        if errorPages.contains(index) { errorPages.remove(index) }
        if errorMessages[index] != nil { errorMessages.removeValue(forKey: index) }
    }

    /// Export only encoded bytes already held by the app. Do not resolve a
    /// remote URL or use the decoded, possibly downsampled display image.
    func pageExport(_ index: Int) async -> ReaderPageExport? {
        guard canStartImageWork, index >= 0, index < totalPages else { return nil }
        let gallery = gid
        let session = readerImageSession
        let retry = retryGeneration[index, default: 0]
        let bytes: Data?
        if readsLocalFolder {
            guard let localDirectory = downloadDir, let file = localPageURL(at: index) else { return nil }
            bytes = await ReaderPageExport.readLocalPage(in: localDirectory) { _ in file }
        } else {
            guard let queen = lease?.queen else { return nil }
            bytes = await Task.detached(priority: .userInitiated) { queen.imageData(index) }.value
        }
        guard ownsImageRead(index, gallery: gallery, session: session, retry: retry), let bytes else { return nil }
        return ReaderPageExport(bytes: bytes, gid: gallery, page: index)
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

    // MARK: - Page source: an imported folder (Android DirGalleryProvider)

    private func localPageURL(at index: Int) -> URL? {
        downloadDir.flatMap { SpiderInfoFile.getLocalImageURL(in: $0, pageIndex: index) }
    }

    /// Finds a page's file in the imported folder, remembering its revision so a replaced file
    /// is never served from an older decode.
    private func settleLocalPage(_ index: Int) -> URL? {
        if let known = localPageFiles[index] { return known }
        guard let localURL = localPageURL(at: index) else { return nil }
        let attributes = try? localURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        if let modified = attributes?.contentModificationDate, let size = attributes?.fileSize {
            localPageRevisions[index] = "\(modified.timeIntervalSinceReferenceDate):\(size)"
        } else {
            localPageRevisions[index] = UUID().uuidString
        }
        localPageFiles[index] = localURL
        return localURL
    }

    private func loadLocalPage(_ index: Int) {
        guard decodeTasks[index] == nil, image(at: index) == nil else { return }
        guard let file = settleLocalPage(index) else {
            if requestedPages.contains(index) {
                errorPages.insert(index)
                errorMessages[index] = "未找到本地图片。检查下载库中的画廊文件。"
            }
            return
        }
        let id = UUID()
        decodeTasks[index] = (id, Task { [weak self] in
            await self?.decodeLocalPage(index, from: file)
            if self?.decodeTasks[index]?.id == id { self?.decodeTasks[index] = nil }
        })
    }

    /// A read from a known local page does not occupy the main actor.
    /// Keep ownership checks around publication because reading/decoding can
    /// outlive a retry or a gallery replacement.
    func decodeLocalPage(
        _ index: Int, from url: URL, decode: (@Sendable (URL) -> PlatformImage?)? = nil
    ) async {
        guard canStartImageWork else { return }
        let gallery = gid
        let session = readerImageSession
        let retry = retryGeneration[index, default: 0]
        let key = decodedCacheKey(for: index, source: .local(url))
        let image = await decodePage(index) {
            if let decode { return decode(url) }
            return Self.readAndDecodeDownloadedPage(url)
        }
        guard ownsImageRead(index, gallery: gallery, session: session, retry: retry) else { return }

        if let image {
            localPageFiles[index] = url
            Self.imageCache.setObject(image, forKey: key, cost: Self.decodedCost(of: image))
            publishDecodedPage(image, at: index)
            clearPageFailure(index)
        } else if requestedPages.contains(index) {
            errorPages.insert(index)
            errorMessages[index] = "本地文件读取失败"
        }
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

    // MARK: - Sync download while reading

    /// A page that came over the network is also saved into the gallery's download, after it
    /// is on screen and off the display path. DownloadManager checks the individual page and
    /// protects imports and explicitly set download quality.
    private func syncDownloadIfEnabled(_ index: Int) {
        guard AppSettings.shared.syncDownloadWhileReading, totalPages > 0, let queen = lease?.queen else { return }
        let gallery = gid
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
        let manager = AppDownloadRuntime.manager
        let save: PageSaver = pageSaver ?? { gallery, page, data, ext in
            _ = await manager.saveWhileReading(gallery: gallery, pageIndex: page, data: data, extension: ext)
        }
        let target = info
        Task.detached(priority: .utility) {
            guard let data = queen.imageData(index) else { return }
            await save(target, index, data, Self.imageExtension(for: data))
        }
    }

    /// 按文件头判断图片扩展名 (对齐 SpiderDen.detectImageExtension)
    nonisolated private static func imageExtension(for data: Data) -> String {
        guard data.count >= 12 else { return ".jpg" }
        let b = [UInt8](data.prefix(12))
        if b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return ".jpg" }
        if b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return ".png" }
        if b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 { return ".gif" }
        if b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return ".webp" }
        return ".jpg"
    }

    // MARK: - Page changes and retry

    /// The reader's page selection changed: bind the new window, trim retained pixels and
    /// decode ahead.
    func onPageChange(_ page: Int) {
        guard page == currentPage, canStartImageWork, totalPages > 0 else { return }
        let spreadIdx = spreadIndex(for: page)
        if spreadIdx != currentSpreadIndex { currentSpreadIndex = spreadIdx }
        bindPages()
        evictDistantPages(from: page)
        decodeAhead(around: page)
    }

    /// The user's retry of a page (its error text or 刷新): Android `forceRequest`.
    func retryLoadPage(_ index: Int) {
        guard canStartImageWork, (0..<totalPages).contains(index) else { return }
        if let key = decodedCacheKey(for: index) { Self.imageCache.removeObject(forKey: key) }
        decodeTasks.removeValue(forKey: index)?.task.cancel()
        cachedImages.removeValue(forKey: index)
        localPageFiles.removeValue(forKey: index)
        localPageRevisions.removeValue(forKey: index)
        clearPageFailure(index)
        if downloadProgress[index] != nil { downloadProgress.removeValue(forKey: index) }
        retryGeneration[index, default: 0] += 1
        displayRevision &+= 1
        wantedSince[index] = CFAbsoluteTimeGetCurrent()
        if readsLocalFolder {
            loadLocalPage(index)
            return
        }
        guard let queen = lease?.queen else { return }
        apply(queen.forceRequest(index), to: index)
    }

    // MARK: - 动态预加载

    /// 设备档位决定预加载窗口 —— Mac / iPad 内存和带宽都更宽裕，
    /// iPhone 上激进预加载反而会挤掉当前页的解码时机。The queen's preload window is capped
    /// at this too (`SpiderQueenRegistry.setPreloadLimit`, set at app start).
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
        // 这里放宽的只是常驻量。
        max(12, effectivePreloadCount * 2 + 4)
    }

    /// 这一页的图片已经在手上了吗（常驻层或 NSCache 里）。
    func isImageReady(_ index: Int) -> Bool {
        image(at: index) != nil
    }

    #if DEBUG
    /// Test inspection: the pages this reader has asked its page source for.
    var requestedPagesForTests: Set<Int> { requestedPages }
    var hasPageSourceForTests: Bool { lease != nil }
    func waitForDecodesInTests() async {
        while let task = decodeTasks.values.first?.task { await task.value }
    }
    #endif
}
