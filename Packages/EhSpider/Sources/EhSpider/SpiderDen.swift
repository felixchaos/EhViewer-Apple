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

public final class SpiderDen: @unchecked Sendable {

    // MARK: - 常量

    /// 支持的图片扩展名
    public static let supportedExtensions = [".jpg", ".png", ".gif", ".webp", ".jpeg"]

    // MARK: - 属性

    private let gid: Int64
    private let readCacheOverride: SimpleDiskCache?
    // Android SpiderDen.mMode / mDownloadDir: the queen switches both while
    // workers read them, so they sit behind one lock.
    private let lock = NSLock()
    private var _mode: SpiderMode
    private var _downloadDir: URL
    /// Page writes that found download mode and are still writing into the download folder.
    private var downloadWrites = 0
    private var downloadWritesWaiters: [CheckedContinuation<Void, Never>] = []

    private var mode: SpiderMode { lock.withLock { _mode } }
    private var downloadDir: URL { lock.withLock { _downloadDir } }
    private var cache: SimpleDiskCache? { readCacheOverride ?? Self.readCache }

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

        let cache = SimpleDiskCache(directory: cacheDir, capacity: {
            AppSettings.shared.readCacheSize * 1024 * 1024
        })
        _readCacheLock.lock()
        _readCache = cache
        _readCacheLock.unlock()
    }

    // MARK: - 阅读缓存的公开读写
    //
    // The queen reads and writes reader pages itself (`SpiderDen.read` / `write`, key
    // `image_<gid>_<page>`); these give the app the cache's size controls and let it put
    // encoded pages there.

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

    public convenience init(galleryInfo: GalleryInfo, mode: SpiderMode = .read) {
        self.init(galleryID: galleryInfo.gid, mode: mode, downloadDirectory: Self.getGalleryDownloadDir(galleryInfo: galleryInfo))
    }

    init(galleryID: Int64, mode: SpiderMode, downloadDirectory: URL, readerCache: SimpleDiskCache? = nil) {
        self.gid = galleryID
        self._mode = mode
        self._downloadDir = downloadDirectory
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
        lock.withLock { _mode = mode }

        if mode == .download {
            ensureDownloadDir()
        }
    }

    /// The download record names the folder (Android getGalleryDownloadDir from the
    /// DOWNLOAD_DIRNAME table); a queen obtained for download adopts that folder.
    public func setDownloadDirectory(_ directory: URL) {
        lock.withLock { _downloadDir = directory }
    }

    public func getMode() -> SpiderMode {
        mode
    }

    /// 确保下载目录存在
    @discardableResult
    private func ensureDownloadDir() -> Bool {
        let downloadDir = self.downloadDir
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
            return cache != nil
        case .download:
            let downloadDir = self.downloadDir
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: downloadDir.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    /// 获取下载目录
    public func getDownloadDir() -> URL? {
        let downloadDir = self.downloadDir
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
    public static func findImageFile(in dir: URL, index: Int, verifiesExistingPage: Bool = false,
                                     prefersValidAlternate: Bool = false) -> URL? {
        var candidates: [(url: URL, size: Int)] = []
        for ext in supportedExtensions {
            let filename = generateImageFilename(index: index, extension: ext)
            let file = dir.appendingPathComponent(filename)
            guard let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  attributes.isRegularFile == true,
                  let byteCount = attributes.fileSize, byteCount > 0 else { continue }
            if verifiesExistingPage {
                if DownloadedImageIntegrity.acceptsFile(file, count: byteCount) { return file }
            } else {
                if !prefersValidAlternate { return file }
                candidates.append((file, byteCount))
            }
        }

        // A repaired page can have a different extension. Prefer a usable
        // alternate without deleting old files or decoding every listed page.
        if candidates.count > 1,
           let complete = candidates.first(where: { DownloadedImageIntegrity.acceptsFile($0.url, count: $0.size) }) {
            return complete.url
        }
        return candidates.first?.url
    }

    // MARK: - 缓存键

    /// 生成缓存键 (对应 Android EhCacheKeyFactory.getImageKey)
    private func cacheKey(for index: Int) -> String {
        "image_\(gid)_\(index)"
    }

    // MARK: - 检查图片是否存在

    /// 检查缓存中是否包含图片
    private func containInCache(index: Int) -> Bool {
        guard let cache else { return false }
        return cache.contains(key: cacheKey(for: index))
    }

    /// 检查下载目录中是否包含图片
    private func containInDownloadDir(index: Int, verifiesExistingPage: Bool = false) -> Bool {
        guard let dir = getDownloadDir() else { return false }
        return Self.findImageFile(in: dir, index: index, verifiesExistingPage: verifiesExistingPage) != nil
    }

    /// 检查是否包含图片 (对应 Android contain)
    public func contain(index: Int, allowReaderCache: Bool = true, verifiesExistingPage: Bool = false) -> Bool {
        switch mode {
        case .read:
            return containInCache(index: index) || containInDownloadDir(index: index)
        case .download:
            return containInDownloadDir(index: index, verifiesExistingPage: verifiesExistingPage)
                || (allowReaderCache && copyFromCacheToDownloadDir(index: index))
        }
    }

    // MARK: - 缓存到下载目录复制

    /// 从缓存复制到下载目录 (对应 Android copyFromCacheToDownloadDir)
    @discardableResult
    private func copyFromCacheToDownloadDir(index: Int) -> Bool {
        guard let cache, let dir = getDownloadDir() else { return false }

        let key = cacheKey(for: index)
        guard let data = cache.getData(forKey: key) else { return false }

        // 检测图片格式
        let ext = detectImageExtension(data: data) ?? ".jpg"

        // 写入下载目录
        let filename = Self.generateImageFilename(index: index, extension: ext)
        let destFile = dir.appendingPathComponent(filename)

        do {
            try data.write(to: destFile, options: .atomic)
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
        cache?.remove(key: cacheKey(for: index)) ?? false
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

        // A write that finds download mode is counted until it ends, so that whoever leaves
        // download mode can wait for it (`downloadWritesFinished`) before deleting the folder.
        let downloading: Bool = lock.withLock {
            guard _mode == .download else { return false }
            downloadWrites += 1
            return true
        }
        if downloading {
            defer { endDownloadWrite() }
            return writeToDownloadDir(data: data, index: index, extension: actualExt, createsFolder: true)
        }
        // 优先写入下载目录（如果已下载），否则写入缓存. Read mode never creates the folder.
        if containInDownloadDir(index: index) {
            return writeToDownloadDir(data: data, index: index, extension: actualExt, createsFolder: false)
        } else {
            return writeToCache(data: data, index: index)
        }
    }

    private func endDownloadWrite() {
        let waiters: [CheckedContinuation<Void, Never>] = lock.withLock {
            downloadWrites -= 1
            guard downloadWrites == 0 else { return [] }
            defer { downloadWritesWaiters.removeAll() }
            return downloadWritesWaiters
        }
        for waiter in waiters { waiter.resume() }
    }

    /// Returns once no write that found download mode is still running. Called after the mode
    /// left download, it means no page write can reach the download folder's creation any more.
    public func downloadWritesFinished() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let idle: Bool = lock.withLock {
                guard downloadWrites > 0 else { return true }
                downloadWritesWaiters.append(continuation)
                return false
            }
            if idle { continuation.resume() }
        }
    }

    private func writeToCache(data: Data, index: Int) -> Bool {
        cache?.set(data, forKey: cacheKey(for: index)) ?? false
    }

    private func writeToDownloadDir(data: Data, index: Int, extension ext: String, createsFolder: Bool) -> Bool {
        if createsFolder {
            guard ensureDownloadDir() else { return false }
        }
        let downloadDir = self.downloadDir

        // 磁盘空间预检查: 至少需要 数据大小 + 10MB 余量
        let requiredBytes = Int64(data.count) + 10 * 1024 * 1024
        if !Self.hasSufficientDiskSpace(bytes: requiredBytes) {
            print("[SpiderDen] ⚠️ 磁盘空间不足，需要 \(requiredBytes / 1024 / 1024)MB，跳过写入")
            return false
        }

        let filename = Self.generateImageFilename(index: index, extension: ext)
        let file = downloadDir.appendingPathComponent(filename)

        do {
            try data.write(to: file, options: .atomic)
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
        cache?.getData(forKey: cacheKey(for: index))
    }

    private func readFromDownloadDir(index: Int) -> Data? {
        guard let dir = getDownloadDir(),
              let file = Self.findImageFile(in: dir, index: index, prefersValidAlternate: true) else {
            return nil
        }
        return try? Data(contentsOf: file)
    }

    /// 获取图片文件URL (用于显示)
    public func getImageFileURL(index: Int) -> URL? {
        if let dir = getDownloadDir(),
           let file = Self.findImageFile(in: dir, index: index, prefersValidAlternate: true) {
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
