//
//  SpiderDen.swift
//  EhSpider
//
//  对应 Android SpiderDen.java
//  负责画廊图片的磁盘缓存和下载目录管理
//

import Foundation
import EhModels
import EhSettings

// MARK: - SpiderDen (画廊图片存储管理)

public actor SpiderDen {

    // MARK: - 常量

    /// 支持的图片扩展名
    public static let supportedExtensions = [".jpg", ".png", ".gif", ".webp", ".jpeg"]

    // MARK: - 属性

    private let gid: Int64
    private let downloadDir: URL
    private let readCacheOverride: SimpleDiskCache?
    private var mode: SpiderMode

    /// 简单的文件缓存（用于阅读模式）
    /// 审计修复 C-2: 使用 OSAllocatedUnfairLock 替代 nonisolated(unsafe)，消除数据竞争
    private static let _readCacheLock = NSLock()
    private static nonisolated(unsafe) var _readCache: SimpleDiskCache?
    private static nonisolated(unsafe) var _cacheInitialized = false

    /// 线程安全的 readCache 访问器
    static var readCache: SimpleDiskCache? {
        _readCacheLock.lock()
        defer { _readCacheLock.unlock() }
        return _readCache
    }

    // MARK: - 初始化

    /// 初始化缓存系统 (应在 App 启动时调用)
    public static func initialize() {
        _readCacheLock.lock()
        guard !_cacheInitialized else {
            _readCacheLock.unlock()
            return
        }
        _cacheInitialized = true
        _readCacheLock.unlock()

        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("spider_image")

        // 创建缓存目录
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let cache = SimpleDiskCache(directory: cacheDir, capacity: {
            AppSettings.shared.readCacheSize * 1024 * 1024
        })
        _readCacheLock.lock()
        _readCache = cache
        _readCacheLock.unlock()
    }

    // MARK: - 阅读缓存的公开读写
    //
    // 阅读器自己下图（它要进度、要 H@H 换节点重试），但此前下完只放进内存
    // NSCache，退出阅读器就没了——同一本看第二遍要把所有图重新下一次。
    // 而「阅读时同步下载」开着的时候，图又被写进 Documents/download，
    // 那是永久下载区、不受任何容量上限约束，也会出现在下载列表里。
    //
    // 两件事都不是「缓存」。这里给阅读器一个真正的缓存出口：写进 Caches/
    // 下这块受 readCacheSize（设置里可调，40–640MB）约束的空间，
    // 超了自动淘汰，系统也能在空间紧张时整体回收。
    //
    // key 与 SpiderDen 内部一致，因此和已下载画廊的缓存、
    // clearCache(forGid:pages:) 都能对上。

    /// 读一页的缓存数据。命中就不必再走网络。
    public static func cachedImageData(gid: Int64, page: Int) -> Data? {
        readCache?.getData(forKey: "image_\(gid)_\(page)")
    }

    /// Wait for the existing cache queue without blocking the reader's actor.
    public static func cachedReaderImageData(gid: Int64, page: Int) async -> Data? {
        guard let cache = readCache, !Task.isCancelled else { return nil }
        return await cache.getDataAsync(forKey: "image_\(gid)_\(page)")
    }

    /// 把一页写进阅读缓存。超出上限时由 SimpleDiskCache 自行淘汰。
    @discardableResult
    public static func cacheImageData(_ data: Data, gid: Int64, page: Int) -> Bool {
        guard !data.isEmpty, let cache = readCache else { return false }
        return cache.set(data, forKey: "image_\(gid)_\(page)")
    }

    /// Reader completion preserves the original bytes without blocking the UI actor.
    @discardableResult
    public static func cacheReaderImageData(_ data: Data, gid: Int64, page: Int) async -> Bool {
        guard !data.isEmpty, let cache = readCache, !Task.isCancelled else { return false }
        return await cache.setAsync(data, forKey: "image_\(gid)_\(page)")
    }

    /// Measure the same files used for eviction, in order with reader IO.
    public static func readCacheUsage() async -> Int64? {
        await readCache?.measureUsage()
    }

    /// Apply the current preference on the cache queue; callers can refresh
    /// the displayed usage once trimming has finished.
    public static func applyReadCacheLimit() async -> Int64? {
        await readCache?.trimForCurrentCapacity()
    }

    /// Empty only the reader disk cache, ordered with reader IO and trimming.
    public static func clearReadCache() async throws {
        guard let cache = readCache else { throw ReaderDiskCacheError.unavailable }
        try await cache.removeAll()
    }

    /// 清除指定画廊的所有缓存图片 (删除画廊时调用, 避免缓存泄漏)
    public static func clearCache(forGid gid: Int64, pages: Int) {
        guard let cache = readCache else { return }
        for i in 0..<pages {
            cache.remove(key: "image_\(gid)_\(i)")
        }
    }

    public init(galleryInfo: GalleryInfo, mode: SpiderMode = .read) {
        self.init(galleryID: galleryInfo.gid, mode: mode, downloadDirectory: Self.getGalleryDownloadDir(galleryInfo: galleryInfo))
    }

    init(galleryID: Int64, mode: SpiderMode, downloadDirectory: URL, readerCache: SimpleDiskCache? = nil) {
        self.gid = galleryID
        self.mode = mode
        self.downloadDir = downloadDirectory
        self.readCacheOverride = readerCache
    }

    // MARK: - 下载目录管理

    /// 获取画廊下载目录 (对应 Android getGalleryDownloadDir)
    public static func getGalleryDownloadDir(galleryInfo: GalleryInfo) -> URL {
        let baseDir = getDownloadLocation()
        let dirname = sanitizeFilename("\(galleryInfo.gid)-\(galleryInfo.bestTitle)")
        return baseDir.appendingPathComponent(dirname)
    }

    /// 获取下载根目录
    public static func getDownloadLocation() -> URL {
        #if os(macOS)
        // macOS: 支持用户自定义路径
        if let customPath = UserDefaults.standard.string(forKey: "downloadPath"),
           !customPath.isEmpty {
            return URL(fileURLWithPath: customPath)
        }
        #endif
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("download")
    }

    // MARK: - 模式设置

    public func setMode(_ mode: SpiderMode) {
        self.mode = mode

        if mode == .download {
            ensureDownloadDir()
        }
    }

    public func getMode() -> SpiderMode {
        mode
    }

    /// 确保下载目录存在
    @discardableResult
    private func ensureDownloadDir() -> Bool {
        do {
            try FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)
            return true
        } catch {
            print("[SpiderDen] Failed to create download dir: \(error)")
            return false
        }
    }

    /// 检查是否就绪
    public func isReady() -> Bool {
        switch mode {
        case .read:
            return Self.readCache != nil
        case .download:
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: downloadDir.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    /// 获取下载目录
    public func getDownloadDir() -> URL? {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: downloadDir.path, isDirectory: &isDir) && isDir.boolValue {
            return downloadDir
        }
        return nil
    }

    // MARK: - 图片文件名

    /// 生成图片文件名 (对应 Android generateImageFilename)
    /// 格式: 00000001.jpg (8位数字 + 扩展名)
    public static func generateImageFilename(index: Int, extension ext: String) -> String {
        String(format: "%08d%@", index + 1, ext)
    }

    /// 在目录中查找图片文件 (对应 Android findImageFile)
    public static func findImageFile(in dir: URL, index: Int) -> URL? {
        for ext in supportedExtensions {
            let filename = generateImageFilename(index: index, extension: ext)
            let file = dir.appendingPathComponent(filename)
            // A truncated write or a directory with a page filename is
            // missing for both Reader and download-resume purposes. Keep
            // looking for another supported extension without decoding files.
            if let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               attributes.isRegularFile == true,
               let byteCount = attributes.fileSize, byteCount > 0 {
                return file
            }
        }
        return nil
    }

    // MARK: - 缓存键

    /// 生成缓存键 (对应 Android EhCacheKeyFactory.getImageKey)
    private func cacheKey(for index: Int) -> String {
        "image_\(gid)_\(index)"
    }

    // MARK: - 检查图片是否存在

    /// 检查缓存中是否包含图片
    private func containInCache(index: Int) -> Bool {
        guard let cache = readCacheOverride ?? Self.readCache else { return false }
        return cache.contains(key: cacheKey(for: index))
    }

    /// 检查下载目录中是否包含图片
    private func containInDownloadDir(index: Int) -> Bool {
        guard let dir = getDownloadDir() else { return false }
        return Self.findImageFile(in: dir, index: index) != nil
    }

    /// 检查是否包含图片 (对应 Android contain)
    public func contain(index: Int, allowReaderCache: Bool = true) -> Bool {
        switch mode {
        case .read:
            return containInCache(index: index) || containInDownloadDir(index: index)
        case .download:
            return containInDownloadDir(index: index) || (allowReaderCache && copyFromCacheToDownloadDir(index: index))
        }
    }

    // MARK: - 缓存到下载目录复制

    /// 从缓存复制到下载目录 (对应 Android copyFromCacheToDownloadDir)
    @discardableResult
    private func copyFromCacheToDownloadDir(index: Int) -> Bool {
        guard let cache = readCacheOverride ?? Self.readCache,
              let dir = getDownloadDir() else { return false }

        let key = cacheKey(for: index)
        guard let data = cache.getData(forKey: key) else { return false }

        // 检测图片格式
        let ext = detectImageExtension(data: data) ?? ".jpg"

        // 写入下载目录
        let filename = Self.generateImageFilename(index: index, extension: ext)
        let destFile = dir.appendingPathComponent(filename)

        do {
            try data.write(to: destFile)
            return true
        } catch {
            print("[SpiderDen] Failed to copy from cache: \(error)")
            return false
        }
    }

    /// 检测图片格式
    private func detectImageExtension(data: Data) -> String? {
        guard data.count >= 4 else { return nil }

        let bytes = [UInt8](data.prefix(4))

        // JPEG: FF D8 FF
        if bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
            return ".jpg"
        }
        // PNG: 89 50 4E 47
        if bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 {
            return ".png"
        }
        // GIF: 47 49 46 38
        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38 {
            return ".gif"
        }
        // WebP: 52 49 46 46 (RIFF)
        if bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 {
            return ".webp"
        }

        return nil
    }

    // MARK: - 删除图片

    /// 从缓存中删除
    @discardableResult
    private func removeFromCache(index: Int) -> Bool {
        Self.readCache?.remove(key: cacheKey(for: index)) ?? false
    }

    /// 从下载目录删除
    @discardableResult
    private func removeFromDownloadDir(index: Int) -> Bool {
        guard let dir = getDownloadDir() else { return false }

        var result = false
        for ext in Self.supportedExtensions {
            let filename = Self.generateImageFilename(index: index, extension: ext)
            let file = dir.appendingPathComponent(filename)
            do {
                try FileManager.default.removeItem(at: file)
                result = true
            } catch {
                // 文件可能不存在，忽略错误
            }
        }
        return result
    }

    /// 删除图片 (对应 Android remove)
    @discardableResult
    public func remove(index: Int) -> Bool {
        var result = removeFromCache(index: index)
        result = removeFromDownloadDir(index: index) || result
        return result
    }

    // MARK: - 写入图片

    /// 写入图片数据 (对应 Android openOutputStreamPipe)
    @discardableResult
    public func write(data: Data, index: Int, extension ext: String? = nil) -> Bool {
        let actualExt = fixExtension(ext ?? ".jpg")

        switch mode {
        case .read:
            // 优先写入下载目录（如果已下载），否则写入缓存
            if containInDownloadDir(index: index) {
                return writeToDownloadDir(data: data, index: index, extension: actualExt)
            } else {
                return writeToCache(data: data, index: index)
            }
        case .download:
            return writeToDownloadDir(data: data, index: index, extension: actualExt)
        }
    }

    private func writeToCache(data: Data, index: Int) -> Bool {
        Self.readCache?.set(data, forKey: cacheKey(for: index)) ?? false
    }

    private func writeToDownloadDir(data: Data, index: Int, extension ext: String) -> Bool {
        guard ensureDownloadDir() else { return false }

        // 磁盘空间预检查: 至少需要 数据大小 + 10MB 余量
        let requiredBytes = Int64(data.count) + 10 * 1024 * 1024
        if !Self.hasSufficientDiskSpace(bytes: requiredBytes) {
            print("[SpiderDen] ⚠️ 磁盘空间不足，需要 \(requiredBytes / 1024 / 1024)MB，跳过写入")
            return false
        }

        let filename = Self.generateImageFilename(index: index, extension: ext)
        let file = downloadDir.appendingPathComponent(filename)

        do {
            try data.write(to: file)
            return true
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError {
            print("[SpiderDen] ❌ 磁盘已满，无法写入页面 \(index)")
            return false
        } catch {
            print("[SpiderDen] Failed to write to download dir: \(error)")
            return false
        }
    }

    /// 检查磁盘可用空间是否足够
    public static func hasSufficientDiskSpace(bytes: Int64 = 50 * 1024 * 1024) -> Bool {
        do {
            let attrs = try FileManager.default.attributesOfFileSystem(
                forPath: NSHomeDirectory()
            )
            if let freeSize = attrs[.systemFreeSize] as? Int64 {
                return freeSize >= bytes
            }
        } catch {}
        return true // 无法检查时乐观处理
    }

    /// 获取磁盘可用空间 (bytes)
    public static func availableDiskSpace() -> Int64? {
        do {
            let attrs = try FileManager.default.attributesOfFileSystem(
                forPath: NSHomeDirectory()
            )
            return attrs[.systemFreeSize] as? Int64
        } catch {
            return nil
        }
    }

    /// 修正扩展名
    private func fixExtension(_ ext: String) -> String {
        if Self.supportedExtensions.contains(ext) {
            return ext
        }
        return Self.supportedExtensions[0] // 默认 .jpg
    }

    // MARK: - 读取图片

    /// 读取图片数据 (对应 Android openInputStreamPipe)
    public func read(index: Int) -> Data? {
        switch mode {
        case .read:
            // 优先从下载目录读取，然后从缓存
            if let data = readFromDownloadDir(index: index) {
                return data
            }
            return readFromCache(index: index)
        case .download:
            return readFromDownloadDir(index: index)
        }
    }

    private func readFromCache(index: Int) -> Data? {
        Self.readCache?.getData(forKey: cacheKey(for: index))
    }

    private func readFromDownloadDir(index: Int) -> Data? {
        guard let dir = getDownloadDir(),
              let file = Self.findImageFile(in: dir, index: index) else {
            return nil
        }
        return try? Data(contentsOf: file)
    }

    /// 获取图片文件URL (用于显示)
    public func getImageFileURL(index: Int) -> URL? {
        if let dir = getDownloadDir(),
           let file = Self.findImageFile(in: dir, index: index) {
            return file
        }
        return nil
    }

    // MARK: - 工具方法

    /// 文件名清理
    private static func sanitizeFilename(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let sanitized = name.components(separatedBy: illegal).joined(separator: "_")
        let trimmed = sanitized.prefix(128)
        return String(trimmed).trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - SpiderMode

public enum SpiderMode: Sendable {
    case read      // 阅读模式 - 使用缓存
    case download  // 下载模式 - 写入文件
}

// MARK: - SimpleDiskCache (简单磁盘缓存)

enum ReaderDiskCacheError: Error {
    case unavailable
    case invalidDirectory
}

/// 简单的LRU磁盘缓存
/// 对应 Android SimpleDiskCache
/// 审计修复 C-1: 所有文件系统操作统一在 queue 上执行，消除数据竞争
final class SimpleDiskCache: @unchecked Sendable {
    private let directory: URL
    private let capacity: @Sendable () -> Int
    private let queue: DispatchQueue

    convenience init(
        directory: URL, maxSize: Int,
        queue: DispatchQueue = DispatchQueue(label: "com.ehviewer.spider.cache", qos: .utility)
    ) {
        self.init(directory: directory, capacity: { maxSize }, queue: queue)
    }

    init(
        directory: URL, capacity: @escaping @Sendable () -> Int,
        queue: DispatchQueue = DispatchQueue(label: "com.ehviewer.spider.cache", qos: .utility)
    ) {
        self.directory = directory
        self.capacity = capacity
        self.queue = queue

        // 异步清理过大的缓存
        queue.async { [weak self] in
            self?.trimToSize()
        }
    }

    func contains(key: String) -> Bool {
        queue.sync {
            let file = fileURL(for: key)
            return FileManager.default.fileExists(atPath: file.path)
        }
    }

    func getData(forKey key: String) -> Data? {
        queue.sync { readOnCacheQueue(key: key) }
    }

    func getDataAsync(forKey key: String) async -> Data? {
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.readOnCacheQueue(key: key))
            }
        }
    }

    /// The read and LRU timestamp update remain ordered with writers and trim.
    private func readOnCacheQueue(key: String) -> Data? {
        let file = fileURL(for: key)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }

        try? FileManager.default.setAttributes(
            [.modificationDate: Date()],
            ofItemAtPath: file.path
        )
        return try? Data(contentsOf: file)
    }

    @discardableResult
    func set(_ data: Data, forKey key: String) -> Bool {
        let success = queue.sync { writeOnCacheQueue(data, key: key) }
        if success { scheduleTrim() }
        return success
    }

    private final class WriteCancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.withLock { cancelled = true } }
        var isCancelled: Bool { lock.withLock { cancelled } }
    }

    func setAsync(_ data: Data, forKey key: String) async -> Bool {
        let cancellation = WriteCancellation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    guard !cancellation.isCancelled else {
                        continuation.resume(returning: false)
                        return
                    }
                    // Once started, this write stays ahead of later requests
                    // on the same serial queue, even if its reader has gone.
                    let success = self.writeOnCacheQueue(data, key: key)
                    if success { self.scheduleTrim() }
                    continuation.resume(returning: success)
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    private func writeOnCacheQueue(_ data: Data, key: String) -> Bool {
        do {
            try data.write(to: fileURL(for: key))
            return true
        } catch {
            return false
        }
    }

    private func scheduleTrim() {
        queue.async { [weak self] in self?.trimToSize() }
    }

    @discardableResult
    func remove(key: String) -> Bool {
        queue.sync {
            let file = fileURL(for: key)
            do {
                try FileManager.default.removeItem(at: file)
                return true
            } catch {
                return false
            }
        }
    }

    private func fileURL(for key: String) -> URL {
        // 使用MD5哈希作为文件名以避免特殊字符问题
        let hash = key.data(using: .utf8)?.base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .prefix(32) ?? key.prefix(32)
        return directory.appendingPathComponent(String(hash))
    }

    func removeAll() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                do {
                    try self.removeAllOnCacheQueue()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func removeAllOnCacheQueue() throws {
        let files = FileManager.default
        // The system can purge Caches while the app is running. Recreate a
        // missing directory without exposing an empty-root gap to other IO.
        if !files.fileExists(atPath: directory.path) {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let attributes = try files.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            throw ReaderDiskCacheError.invalidDirectory
        }
        // A cache-path symlink must never turn this into a purge of its target.
        for item in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try files.removeItem(at: item)
        }
    }

    func trimForCurrentCapacity() async -> Int64? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.trimToSize()) }
        }
    }

    func measureUsage() async -> Int64? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: try? self.cacheFiles().reduce(Int64(0)) { $0 + Int64($1.size) })
            }
        }
    }

    private struct CacheFile {
        let url: URL
        let size: Int
        let date: Date
    }

    /// Shared file definition for both display and eviction. A symlinked root
    /// is not a cache directory, and entries outside it are never counted.
    private func cacheFiles() throws -> [CacheFile] {
        let fm = FileManager.default
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fm.attributesOfItem(atPath: directory.path)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            return []
        }
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            throw ReaderDiskCacheError.invalidDirectory
        }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        return try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)).compactMap { file in
            guard let attrs = try? file.resourceValues(forKeys: keys),
                  attrs.isRegularFile == true, attrs.isSymbolicLink != true else { return nil }
            return CacheFile(url: file, size: attrs.fileSize ?? 0, date: attrs.contentModificationDate ?? .distantPast)
        }
    }

    /// 清理缓存至目标大小
    @discardableResult
    private func trimToSize() -> Int64? {
        do {
            // The preference is read on the queue, not captured by a Settings
            // task, so delayed work cannot restore an obsolete limit.
            let maxSize = max(0, capacity())
            var fileInfos = try cacheFiles()
            var totalSize = fileInfos.reduce(0) { $0 + $1.size }

            // 如果超过最大大小，删除最旧的文件
            if totalSize > maxSize {
                // 按修改时间排序（最旧的在前）
                fileInfos.sort { $0.date < $1.date }

                let targetSize = maxSize * 3 / 4  // 清理到 75%
                for info in fileInfos {
                    if totalSize <= targetSize { break }
                    do {
                        try FileManager.default.removeItem(at: info.url)
                        totalSize -= info.size
                    } catch {
                        // A blocked entry must not make the reported usage
                        // look lower than it is.
                        continue
                    }
                }
            }
            return Int64(totalSize)
        } catch {
            print("[SimpleDiskCache] Failed to trim cache: \(error)")
            return nil
        }
    }
}
