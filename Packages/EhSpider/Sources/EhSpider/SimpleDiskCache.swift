import Foundation
import Darwin

enum ReaderDiskCacheError: Error {
    case unavailable
    case invalidDirectory
}

/// The serial queue owns both page I/O and the last reconciled byte total.
/// The total is an eviction hint, not a second index of page paths or recency.
final class SimpleDiskCache: @unchecked Sendable {
    private let directory: URL
    private let capacity: @Sendable () -> Int
    private let queue: DispatchQueue
    private let files: FileManager
    private var usage: ObservedUsage?
    private var trimPending = false

    convenience init(
        directory: URL, maxSize: Int,
        queue: DispatchQueue = DispatchQueue(label: "com.ehviewer.spider.cache", qos: .utility),
        fileManager: FileManager = .default
    ) {
        self.init(directory: directory, capacity: { maxSize }, queue: queue, fileManager: fileManager)
    }

    init(
        directory: URL, capacity: @escaping @Sendable () -> Int,
        queue: DispatchQueue = DispatchQueue(label: "com.ehviewer.spider.cache", qos: .utility),
        fileManager: FileManager = .default
    ) {
        self.directory = directory
        self.capacity = capacity
        self.queue = queue
        self.files = fileManager

        queue.async { [weak self] in _ = self?.trimToSize() }
    }

    func contains(key: String) -> Bool {
        queue.sync { readableFile(for: key) != nil }
    }

    func getData(forKey key: String) -> Data? {
        queue.sync { readOnCacheQueue(key: key) }
    }

    func getDataAsync(forKey key: String) async -> Data? {
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.readOnCacheQueue(key: key)) }
        }
    }

    private func readableFile(for key: String) -> URL? {
        let file = fileURL(for: key)
        guard (try? directoryRevision()) != nil,
              let attributes = try? Self.fileStatus(file),
              attributes.st_mode & S_IFMT == S_IFREG else { return nil }
        return file
    }

    private func readOnCacheQueue(key: String) -> Data? {
        guard let file = readableFile(for: key), let data = try? Data(contentsOf: file) else { return nil }
        // Only a successful read makes the encoded page recent.
        try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return data
    }

    @discardableResult
    func set(_ data: Data, forKey key: String) -> Bool {
        queue.sync { writeOnCacheQueue(data, key: key) }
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
                    // Once started, this write remains ordered ahead of later I/O.
                    continuation.resume(returning: self.writeOnCacheQueue(data, key: key))
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    private func writeOnCacheQueue(_ data: Data, key: String) -> Bool {
        do {
            let before = try requireDirectory()
            let file = fileURL(for: key)
            let previous = try Self.fileStatus(file)
            // Refuse an unrelated directory, symlink or special file at the cache key.
            if let previous, previous.st_mode & S_IFMT != S_IFREG { return false }
            try data.write(to: file, options: .atomic)
            let after = try? directoryRevision()
            if let usage, usage.revision == before, let after, before.sameDirectory(as: after),
               let count = usage.replacing(Int64(previous?.st_size ?? 0), with: Int64(data.count)) {
                self.usage = ObservedUsage(revision: after, bytes: count)
            } else {
                usage = nil
            }
            if usage.map({ $0.bytes > currentLimit }) ?? true { scheduleTrim() }
            return after.map { before.sameDirectory(as: $0) } ?? false
        } catch {
            // Do not trust bookkeeping from before an uncertain write.
            usage = nil
            return false
        }
    }

    private func scheduleTrim() {
        guard !trimPending else { return }
        trimPending = true
        queue.async { [weak self] in
            guard let self else { return }
            self.trimPending = false
            _ = self.trimToSize()
        }
    }

    @discardableResult
    func remove(key: String) -> Bool {
        queue.sync {
            // The next write/measurement will reconcile the changed directory.
            usage = nil
            guard let file = readableFile(for: key) else { return false }
            do {
                try files.removeItem(at: file)
                return true
            } catch {
                return false
            }
        }
    }

    private func fileURL(for key: String) -> URL {
        // Keep existing on-disk keys so previously cached pages remain readable.
        let name = key.data(using: .utf8)?.base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .prefix(32) ?? key.prefix(32)
        return directory.appendingPathComponent(String(name))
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
        usage = nil  // Partial clears must never leave a trusted total.
        let before = try requireDirectory()
        for item in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try files.removeItem(at: item)
        }
        if let after = try directoryRevision(), before.sameDirectory(as: after) {
            usage = ObservedUsage(revision: after, bytes: 0)
        }
    }

    func trimForCurrentCapacity() async -> Int64? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.trimToSize()) }
        }
    }

    func measureUsage() async -> Int64? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: try? self.scan().bytes) }
        }
    }

    private struct CacheFile {
        let url: URL
        let size: Int64
        let date: Date
    }

    private struct DirectoryRevision: Equatable {
        let device: dev_t
        let inode: ino_t
        let mtime: Int
        let mtimeNanos: Int
        let ctime: Int
        let ctimeNanos: Int

        init(_ status: stat) {
            device = status.st_dev
            inode = status.st_ino
            mtime = status.st_mtimespec.tv_sec
            mtimeNanos = status.st_mtimespec.tv_nsec
            ctime = status.st_ctimespec.tv_sec
            ctimeNanos = status.st_ctimespec.tv_nsec
        }

        func sameDirectory(as other: Self) -> Bool {
            device == other.device && inode == other.inode
        }
    }

    private struct ObservedUsage {
        let revision: DirectoryRevision
        let bytes: Int64

        func replacing(_ previous: Int64, with new: Int64) -> Int64? {
            guard previous <= bytes else { return nil }
            let (total, overflow) = (bytes - previous).addingReportingOverflow(new)
            return overflow ? nil : total
        }
    }

    private static func fileStatus(_ url: URL) throws -> stat? {
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            var status = stat()
            if lstat(path, &status) == 0 { return status }
            let code = errno
            if code == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    private func directoryRevision() throws -> DirectoryRevision? {
        guard let root = try Self.fileStatus(directory) else { return nil }
        // lstat does not follow a replacement symlink to another directory.
        guard root.st_mode & S_IFMT == S_IFDIR else { throw ReaderDiskCacheError.invalidDirectory }
        return DirectoryRevision(root)
    }

    private func requireDirectory() throws -> DirectoryRevision {
        if let existing = try directoryRevision() { return existing }
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let created = try directoryRevision() else { throw ReaderDiskCacheError.invalidDirectory }
        return created
    }

    private struct Scan {
        let entries: [CacheFile]
        let bytes: Int64
        let revision: DirectoryRevision?
    }

    /// Authoritative usage and eviction share one scan. Don't reuse the hint
    /// for Settings or LRU: the OS can purge entries and reads update recency.
    private func scan() throws -> Scan {
        usage = nil
        guard let before = try directoryRevision() else { return Scan(entries: [], bytes: 0, revision: nil) }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        let entries: [CacheFile] = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
            .compactMap { file in
                guard let values = try? file.resourceValues(forKeys: keys),
                      values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
                return CacheFile(url: file, size: Int64(values.fileSize ?? 0),
                                 date: values.contentModificationDate ?? .distantPast)
            }
        let bytes = entries.reduce(Int64(0)) { $0 + $1.size }
        let after = try directoryRevision()
        let revision = after == before ? before : nil
        if let revision { usage = ObservedUsage(revision: revision, bytes: bytes) }
        return Scan(entries: entries, bytes: bytes, revision: revision)
    }

    private var currentLimit: Int64 { Int64(max(0, capacity())) }

    private func trimToSize() -> Int64? {
        do {
            let limit = currentLimit
            let snapshot = try scan()
            var bytes = snapshot.bytes
            guard bytes > limit else { return bytes }
            // Don't evict paths from a listing taken during external replacement.
            guard let before = snapshot.revision else { return nil }
            usage = nil
            let target = (limit / 4) * 3 + (limit % 4) * 3 / 4
            var deletionFailed = false
            for info in snapshot.entries.sorted(by: { $0.date < $1.date }) {
                if bytes <= target { break }
                do {
                    try files.removeItem(at: info.url)
                    bytes -= info.size
                } catch {
                    deletionFailed = true
                }
            }
            // Reconcile an uncertain partial trim instead of reporting a byte
            // total based on paths that might already have vanished.
            guard let after = try directoryRevision(), before.sameDirectory(as: after),
                  !deletionFailed else { return try scan().bytes }
            usage = ObservedUsage(revision: after, bytes: bytes)
            return bytes
        } catch {
            print("[SimpleDiskCache] Failed to trim cache: \(error)")
            return nil
        }
    }
}
