import Foundation
import EhModels
import EhSettings

/// One reference to a gallery's queen in one mode, with its own listener
/// (Android `obtainSpiderQueen` + `addOnSpiderListener`). Give it back with
/// `SpiderQueenRegistry.release(_:)`.
public struct SpiderLease: Sendable {
    public let queen: SpiderQueen
    public let mode: SpiderQueen.Mode
    /// The queen's events from the moment of obtaining; ends when the lease is released.
    public let events: AsyncStream<SpiderEvent>
    fileprivate let listener: UUID
}

/// Android `SpiderQueen.sQueenMap`: one queen per gid, kept while any read or download
/// reference exists. A reader and a download of the same gallery share one queen; it is in
/// download mode while a download reference exists.
public final class SpiderQueenRegistry: @unchecked Sendable {
    public static let shared = SpiderQueenRegistry(environment: .live)

    private let environment: SpiderEnvironment
    private let lock = NSLock()
    private var queens: [Int64: SpiderQueen] = [:]
    // Guarded by `lock`; read when a queen is created.
    private var transportOverride: (@Sendable (SpiderQueen.Mode) -> SpiderTransport)?
    private var preloadLimit: Int?

    init(environment: SpiderEnvironment) {
        self.environment = environment
    }

    /// A registry with its own reader cache and spider-info cache under `directory` and the
    /// given transport, independent of the app's storage, settings and network (tests, tools).
    public convenience init(directory: URL, workers: Int = 3, preload: Int = 5,
                            transport: @escaping @Sendable (SpiderQueen.Mode) -> SpiderTransport) {
        let readerDirectory = directory.appendingPathComponent("spider_image", isDirectory: true)
        try? FileManager.default.createDirectory(at: readerDirectory, withIntermediateDirectories: true)
        let configuration = SpiderConfiguration(workers: workers, preload: preload)
        self.init(environment: SpiderEnvironment(
            configuration: { configuration },
            makeTransport: { mode, _ in transport(mode) },
            spiderInfoCache: SpiderInfoCache(directory: directory.appendingPathComponent("spider_info")),
            readerCache: SimpleDiskCache(directory: readerDirectory, maxSize: 256 * 1024 * 1024)))
    }

    /// Replaces the network of every queen created from now on; nil restores the live one.
    /// Queens that exist keep theirs.
    public func setTransport(_ transport: (@Sendable (SpiderQueen.Mode) -> SpiderTransport)?) {
        lock.withLock { transportOverride = transport }
    }

    /// Caps the preload window of every queen created from now on below the preload setting
    /// (the device's memory budget); nil removes the cap.
    public func setPreloadLimit(_ limit: Int?) {
        lock.withLock { preloadLimit = limit }
    }

    /// The environment a new queen gets: the registry's, with the current overrides.
    private func queenEnvironmentLocked() -> SpiderEnvironment {
        var queenEnvironment = environment
        if let transportOverride {
            queenEnvironment.makeTransport = { mode, _ in transportOverride(mode) }
        }
        if let preloadLimit {
            let base = environment.configuration
            queenEnvironment.configuration = {
                var configuration = base()
                configuration.preload = min(configuration.preload, max(0, preloadLimit))
                return configuration
            }
        }
        return queenEnvironment
    }

    /// - Parameters:
    ///   - downloadDirectory: the gallery's download folder. A download passes its record's folder;
    ///     a reader may pass the folder it found, otherwise the default folder name is used.
    ///   - downloadQuality: the download's image size (download mode only).
    ///   - seed: what the caller already knows of the gallery (page count, preview tokens). A
    ///     queen created by this call starts from it when it has no local SpiderInfo, instead of
    ///     reading the gallery page; it must be valid (same gid and token, pages > 0).
    public func obtain(_ galleryInfo: GalleryInfo, mode: SpiderQueen.Mode, downloadDirectory: URL? = nil,
                       downloadQuality: DownloadQuality? = nil, seed: SpiderInfo? = nil) -> SpiderLease {
        let (events, continuation) = AsyncStream<SpiderEvent>.makeStream(bufferingPolicy: .unbounded)
        let listener = UUID()
        return lock.withLock {
            let queen: SpiderQueen
            let isNew: Bool
            if let existing = queens[galleryInfo.gid] {
                queen = existing
                isNew = false
            } else {
                queen = SpiderQueen(galleryInfo: galleryInfo, environment: queenEnvironmentLocked(),
                                    downloadDirectory: downloadDirectory
                                        ?? SpiderDen.getGalleryDownloadDir(galleryInfo: galleryInfo),
                                    seed: seed)
                queens[galleryInfo.gid] = queen
                isNew = true
            }
            // The listener is in place before the mode can start any worker.
            queen.attach(mode: mode, listener: listener, continuation: continuation,
                         downloadDirectory: downloadDirectory, downloadQuality: downloadQuality)
            if isNew { queen.start() }
            return SpiderLease(queen: queen, mode: mode, events: events, listener: listener)
        }
    }

    /// Android `removeOnSpiderListener` + `releaseSpiderQueen`. The last reference stops the
    /// queen and removes it; in-flight page work of a queen that keeps running is not cancelled.
    public func release(_ lease: SpiderLease) {
        _ = releaseReference(lease)
    }

    /// `release(_:)`, then wait until a stopped queen's workers have returned, so the caller
    /// may delete the download folder without a late page write recreating it.
    public func releaseAndDrain(_ lease: SpiderLease) async {
        if let stopped = releaseReference(lease) { await stopped.drain() }
    }

    private func releaseReference(_ lease: SpiderLease) -> SpiderQueen? {
        lock.withLock {
            guard lease.queen.detach(mode: lease.mode, listener: lease.listener) else { return nil }
            if queens[lease.queen.galleryInfo.gid] === lease.queen {
                queens.removeValue(forKey: lease.queen.galleryInfo.gid)
            }
            lease.queen.stop()
            return lease.queen
        }
    }

    /// Diagnostics: one line when a queen starts (where SpiderInfo came from, start-up time)
    /// and one per page that went to the network (queue, waits, URL source and time, transfer
    /// time, bytes, attempts, outcome). Nil (the default) turns logging off.
    public func setLogHandler(_ handler: (@Sendable (String) -> Void)?) {
        environment.log.handler = handler
    }

    /// The queen currently registered for a gid (tests and diagnostics).
    func queen(for gid: Int64) -> SpiderQueen? {
        lock.withLock { queens[gid] }
    }
}
