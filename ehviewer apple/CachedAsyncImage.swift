//
//  CachedAsyncImage.swift
//  ehviewer apple
//
//  带磁盘缓存的异步图片视图 — AsyncImage 不总是正确使用 URLCache
//  对标 Android Conaco 图片加载库的内存+磁盘双缓存
//

import SwiftUI
import ImageIO
import CryptoKit
import EhAPI
import EhModels
import EhSettings
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 内存图片缓存 — 避免重复解码已下载的图片
private final class ThumbnailMemoryCache: @unchecked Sendable {
    static let shared = ThumbnailMemoryCache()
    private final class Box: NSObject {
        let value: LoadedThumbnail
        init(_ value: LoadedThumbnail) { self.value = value }
    }
    private nonisolated final class Key: NSObject {
        let request: URLRequest
        let context: CloudFavoriteContext?

        init(_ request: URLRequest, context: CloudFavoriteContext?) {
            self.request = request
            self.context = context
        }

        override var hash: Int {
            var hash = Hasher()
            hash.combine(request.url)
            hash.combine(request.value(forHTTPHeaderField: "Referer"))
            hash.combine(context)
            return hash.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? Key else { return false }
            return request.url == other.request.url
                && request.value(forHTTPHeaderField: "Referer") == other.request.value(forHTTPHeaderField: "Referer")
                && context == other.context
        }
    }

    private let cache = NSCache<Key, Box>()
    private init() {
        cache.countLimit = 200
        cache.totalCostLimit = 50 * 1024 * 1024  // 50MB
    }
    func get(_ request: URLRequest, context: CloudFavoriteContext?) -> LoadedThumbnail? {
        cache.object(forKey: Key(request, context: context))?.value
    }

    func set(_ loaded: LoadedThumbnail, for request: URLRequest, context: CloudFavoriteContext?) {
        let size = loaded.image.size
        cache.setObject(Box(loaded), forKey: Key(request, context: context), cost: Int(size.width * size.height * 4))
    }
}

/// A small receipt for the exact encoded image that produced a displayed bitmap.
nonisolated struct ThumbnailReceipt: Hashable, Sendable {
    let request: URLRequest
    let digest: Data

    init(request: URLRequest, encoded: Data) {
        self.request = request
        self.digest = Data(SHA256.hash(data: encoded))
    }
}

nonisolated struct LoadedThumbnail: Sendable {
    let image: PlatformImage
    let receipt: ThumbnailReceipt
}

/// 离主线程的降采样解码
///
/// `CachedAsyncImage` 是 View，`load()` 自然跑在 MainActor 上，
/// 原先三处 `PlatformImage(data:)` 都在主线程做全尺寸解码 ——
/// 网格里几十张图一起滚动时必然掉帧。
/// 这里改为在 detached 任务里用 ImageIO 直接解出目标尺寸的缩略图：
/// 既不占主线程，也不会把整张原图的位图留在内存里。
enum ThumbnailDecoder {
    /// 缩略图长边上限。列表缩略图、预览格子、封面都远小于此，
    /// 取一个宽松值保证清晰度，同时避免把 4000px 原图整张解进内存。
    static let defaultMaxPixel: CGFloat = 1200

    private static let admission = BitmapDecodeAdmission<LoadedThumbnail>(
        capacity: ProcessInfo.processInfo.physicalMemory <= 4 * 1024 * 1024 * 1024 ? 1 : 2
    )

    static func decode(
        _ data: Data, for request: URLRequest, maxPixel: CGFloat = defaultMaxPixel,
        admission: BitmapDecodeAdmission<LoadedThumbnail>? = nil
    ) async -> LoadedThumbnail? {
        await (admission ?? Self.admission).decode {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                return nil
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
                source, 0, options as CFDictionary
            ) else {
                // GIF 等 ImageIO 缩略图失败的格式回退到整图解码
                return PlatformImage(data: data).map {
                    LoadedThumbnail(image: $0, receipt: ThumbnailReceipt(request: request, encoded: data))
                }
            }
            #if os(macOS)
            let image = NSImage(cgImage: cgImage,
                           size: NSSize(width: cgImage.width, height: cgImage.height))
            #else
            let image = UIImage(cgImage: cgImage)
            #endif
            return LoadedThumbnail(image: image, receipt: ThumbnailReceipt(request: request, encoded: data))
        }
    }
}

/// 缓存友好的异步图片加载器
/// AsyncImage 内部使用的 URLSession 可能不尊重 URLCache，
/// 本组件使用共享的 URLSession 确保缓存命中
struct CachedAsyncImage<Content: View, Placeholder: View>: View {
    let url: URL?
    let showProgress: Bool
    let fixCoverLink: Bool
    let animatedContentMode: ContentMode
    let intrinsicContentMode: ((CGSize) -> ContentMode)?
    let failureMessage: String?
    let onAccepted: ((ThumbnailReceipt) -> Void)?
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    init(
        url: URL?,
        showProgress: Bool = true,
        fixCoverLink: Bool = false,
        animatedContentMode: ContentMode = .fill,
        intrinsicContentMode: ((CGSize) -> ContentMode)? = nil,
        failureMessage: String? = nil,
        onAccepted: ((ThumbnailReceipt) -> Void)? = nil,
        @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.showProgress = showProgress
        self.fixCoverLink = fixCoverLink
        self.animatedContentMode = animatedContentMode
        self.intrinsicContentMode = intrinsicContentMode
        self.failureMessage = failureMessage
        self.onAccepted = onAccepted
        self.content = content
        self.placeholder = placeholder
    }

    var body: some View {
        let site = GallerySiteSession.effectiveSite
        let context = GalleryActionService.shared.cloudFavoriteContext
        imageContent(site: site, context: context)
            .id(ImageRequestIdentity(url: url, site: site, fixCoverLink: fixCoverLink, context: context))
    }

    private struct ImageRequestIdentity: Hashable {
        let url: URL?
        let site: EhSite
        let fixCoverLink: Bool
        let context: CloudFavoriteContext
    }

    // Reset the image/retry state itself when the request changes, not just the placeholder task.
    private func imageContent(site: EhSite, context: CloudFavoriteContext) -> some View {
        ThumbnailImageContent(
            url: url, site: site, context: context, fixCoverLink: fixCoverLink, showProgress: showProgress,
            animatedContentMode: animatedContentMode, intrinsicContentMode: intrinsicContentMode,
            failureMessage: failureMessage, onAccepted: onAccepted,
            content: content, placeholder: placeholder
        )
    }
}

private struct ThumbnailImageContent<Content: View, Placeholder: View>: View {
    let url: URL?
    let site: EhSite
    let context: CloudFavoriteContext
    let fixCoverLink: Bool
    let showProgress: Bool
    let animatedContentMode: ContentMode
    let intrinsicContentMode: ((CGSize) -> ContentMode)?
    let failureMessage: String?
    let onAccepted: ((ThumbnailReceipt) -> Void)?
    let content: (Image) -> Content
    let placeholder: () -> Placeholder
    @State private var image: PlatformImage?
    @State private var activeLoad: UUID?
    @State private var hasFailed = false
    @State private var retry = 0

    var body: some View {
        Group {
            if let image {
                let resolvedMode = intrinsicContentMode?(image.size)
                if image.isAnimated {
                    // GIF 动画: 使用原生 ImageView 播放，SwiftUI Image 不支持动画
                    #if os(macOS)
                    AnimatedImageView(image: image, contentMode: .scaleProportionallyUpOrDown)
                    #else
                    AnimatedImageView(image: image, contentMode: (resolvedMode ?? animatedContentMode) == .fit ? .scaleAspectFit : .scaleAspectFill)
                    #endif
                } else {
                    #if os(macOS)
                    let swiftUIImage = Image(nsImage: image)
                    #else
                    let swiftUIImage = Image(uiImage: image)
                    #endif
                    if let resolvedMode {
                        content(swiftUIImage).aspectRatio(contentMode: resolvedMode)
                    } else {
                        content(swiftUIImage)
                    }
                }
            } else if hasFailed, let failureMessage {
                placeholder()
                    .overlay { Text(failureMessage).foregroundStyle(.white) }
            } else if hasFailed {
                // 加载失败: 点击重试
                placeholder()
                    .overlay {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .shadow(radius: 2)
                    }
                    .onTapGesture {
                        hasFailed = false
                        retry += 1
                    }
            } else if showProgress {
                ZStack {
                    placeholder()
                    if activeLoad != nil {
                        ProgressView()
                            .frame(width: 24, height: 24)
                    }
                }
            } else {
                // Without a progress indicator the load's state is not read here, so starting
                // and ending a load does not evaluate the view again (a list card's cover).
                placeholder()
            }
        }
        .task(id: retry) { await load() }
    }

    private func load() async {
        guard let url else { return }
        guard image == nil, !Task.isCancelled else { return }
        // SwiftUI can remount before a canceled load returns. The new task
        // must subscribe, and only its own completion may update the cell.
        let id = UUID()
        activeLoad = id
        defer { if activeLoad == id { activeLoad = nil } }

        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.isPlaceholderCover(url) {
            accept(await EhOfflineUIFixture.placeholderCoverLoader.load(
                url: url, site: site, fixCoverLink: fixCoverLink, context: context), id: id)
            return
        }
        if let fixture = EhOfflineUIFixture.coverImageData(for: url) {
            let request = ThumbnailImageLoader.request(for: url, site: site)
            accept(await ThumbnailDecoder.decode(fixture, for: request), id: id)
            return
        }
        if EhOfflineUIFixture.isCoverSearchFixture(url) {
            accept(await ThumbnailImageLoader.offline.load(
                url: url, site: site, fixCoverLink: fixCoverLink, context: context), id: id)
            return
        }
        if EhOfflineUIFixture.interceptPreview(url) {
            try? await Task.sleep(for: .seconds(20))
            return
        }
        #endif

        accept(await ThumbnailImageLoader.shared.load(url: url, site: site, fixCoverLink: fixCoverLink, context: context), id: id)
    }

    private func accept(_ loaded: LoadedThumbnail?, id: UUID) {
        guard !Task.isCancelled, activeLoad == id, context == GalleryActionService.shared.cloudFavoriteContext else { return }
        image = loaded?.image
        hasFailed = loaded == nil
        if let receipt = loaded?.receipt { onAccepted?(receipt) }
    }
}

@MainActor
final class ThumbnailImageLoader {
    typealias Fetch = (URLRequest) async throws -> (Data, URLResponse)

    static let shared = ThumbnailImageLoader { try await EhAPI.shared.thumbnailData(for: $0) }
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    static let offline = ThumbnailImageLoader { _ in throw CancellationError() }
    #endif

    private nonisolated struct Key: Hashable, Sendable {
        // Share only an equivalent ordered request plan and current account/site.
        let requests: [URLRequest]
        let site: EhSite
        let context: CloudFavoriteContext?
    }

    private struct Flight {
        let id: UUID
        let work: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<LoadedThumbnail?, Never>]
    }

    private let fetch: Fetch
    private var flights: [Key: Flight] = [:]

    init(fetch: @escaping Fetch) { self.fetch = fetch }

    func load(
        url: URL, site: EhSite, fixCoverLink: Bool, context: CloudFavoriteContext? = nil
    ) async -> LoadedThumbnail? {
        let requests = ThumbnailRequestPolicy.candidates(for: url, site: site, fixLink: fixCoverLink)
            .map { Self.request(for: $0, site: site) }
        let key = Key(requests: requests, site: site, context: context)
        let consumer = UUID()
        let loaded: LoadedThumbnail? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                if flights[key] != nil {
                    flights[key]?.waiters[consumer] = continuation
                    return
                }
                let flightID = UUID()
                let work = Task {
                    let result = await self.resolve(key)
                    self.finish(key, flightID: flightID, result: result)
                }
                flights[key] = Flight(id: flightID, work: work, waiters: [consumer: continuation])
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(key, consumer: consumer) }
        }
        return Task.isCancelled ? nil : loaded
    }

    private func finish(_ key: Key, flightID: UUID, result: LoadedThumbnail?) {
        guard let flight = flights[key], flight.id == flightID else { return }
        flights.removeValue(forKey: key)
        for waiter in flight.waiters.values { waiter.resume(returning: result) }
    }

    private func cancel(_ key: Key, consumer: UUID) {
        guard let waiter = flights[key]?.waiters.removeValue(forKey: consumer) else { return }
        if flights[key]?.waiters.isEmpty == true {
            let abandoned = flights.removeValue(forKey: key)
            abandoned?.work.cancel()
        }
        waiter.resume(returning: nil)
    }

    var activeConsumers: Int { flights.values.reduce(0) { $0 + $1.waiters.count } }

    private func resolve(_ key: Key) async -> LoadedThumbnail? {
        let requests = key.requests
        let context = key.context
        for request in requests {
            guard !Task.isCancelled else { return nil }
            if let cached = ThumbnailMemoryCache.shared.get(request, context: context) { return cached }
            if let data = await Self.cachedDataOffMain(for: request),
               let loaded = await ThumbnailDecoder.decode(data, for: request) {
                guard !Task.isCancelled else { return nil }
                ThumbnailMemoryCache.shared.set(loaded, for: request, context: context)
                return loaded
            }
        }

        for request in requests {
            guard !Task.isCancelled else { return nil }
            if let loaded = await downloadImage(request: request) {
                guard !Task.isCancelled else { return nil }
                ThumbnailMemoryCache.shared.set(loaded, for: request, context: context)
                return loaded
            }
        }
        return nil
    }

    /// The selected entry can be evicted or replaced while a decoded bitmap
    /// remains mounted. Neither case authorizes using another image.
    nonisolated static func cachedCoverData(for receipt: ThumbnailReceipt) -> Data? {
        guard let bytes = cachedData(for: receipt.request), bytes.count <= 12 * 1024 * 1024,
              Data(SHA256.hash(data: bytes)) == receipt.digest else { return nil }
        return bytes
    }

    /// URLCache keeps its entries in a database and files on disk: looking one up or storing one
    /// is file work, done off the main thread, which builds the list's rows meanwhile.
    private nonisolated static func cachedDataOffMain(for request: URLRequest) async -> Data? {
        await Task.detached(priority: .userInitiated) { cachedData(for: request) }.value
    }

    private nonisolated static func storeOffMain(_ data: Data, response: URLResponse, for request: URLRequest) async {
        await Task.detached(priority: .utility) {
            URLCache.shared.storeCachedResponse(CachedURLResponse(response: response, data: data), for: request)
        }.value
    }

    private nonisolated static func cachedData(for request: URLRequest) -> Data? {
        guard let response = URLCache.shared.cachedResponse(for: request),
              let http = response.response as? HTTPURLResponse,
              (200...299).contains(http.statusCode), !response.data.isEmpty else { return nil }
        return response.data
    }

    static func request(for target: URL, site: EhSite) -> URLRequest {
        var request = URLRequest(url: target, cachePolicy: .useProtocolCachePolicy)
        request.setValue(EhURL.host(for: site), forHTTPHeaderField: "Referer")
        return request
    }

    /// 网络下载单个 URL — 带重试
    private func downloadImage(request: URLRequest) async -> LoadedThumbnail? {
        let maxRetries = 3
        for attempt in 0..<maxRetries {
            guard !Task.isCancelled else { return nil }
            do {
                let (data, response) = try await fetch(request)

                // 验证 HTTP 状态码
                guard let httpResponse = response as? HTTPURLResponse,
                      (200...299).contains(httpResponse.statusCode) else {
                    // 非 2xx 响应 — 不重试此 URL，由调用方尝试备选
                    return nil
                }

                guard let img = await ThumbnailDecoder.decode(data, for: request), !Task.isCancelled else { return nil }
                await Self.storeOffMain(data, response: response, for: request)
                return img
            } catch is CancellationError {
                return nil
            } catch let urlError as URLError where urlError.code == .cancelled {
                return nil
            } catch {
                // 真实网络错误 — 延迟后重试
                if attempt < maxRetries - 1 {
                    try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000)
                }
            }
        }
        return nil
    }
}

#if os(macOS)
typealias PlatformImage = NSImage
#else
typealias PlatformImage = UIImage
#endif
