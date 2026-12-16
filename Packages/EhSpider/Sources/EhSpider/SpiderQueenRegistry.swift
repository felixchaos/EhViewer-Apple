import Foundation
import EhModels
import EhSettings

/// One reference to a gallery's queen in one mode, with its own listener
/// (Android `obtainSpiderQueen` + `addOnSpiderListener`). Give it back with
/// `SpiderQueenRegistry.release(_:)`, or a reader's with `releaseReader(_:)`.
public struct SpiderLease: Sendable {
    public let queen: SpiderQueen
    public let mode: SpiderQueen.Mode
    /// The queen's events from the moment of obtaining; ends when the lease is released (for
    /// `releaseReader`, at the call, before the reference itself goes).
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
    /// Read leases whose listener is gone and whose reference is given back when
    /// `readReleaseDelay` has passed (Android's pending `ReleaseTask`s), by listener id.
    private var delayedReleases: [UUID: SpiderLease] = [:]
    // Guarded by `lock`; read when a queen is created.
    private var transportOverride: (@Sendable (SpiderQueen.Mode) -> SpiderTransport)?
    private var preloadLimit: Int?

    init(environment: SpiderEnvironment) {
        self.environment = environment
    }

    /// A registry with its own reader cache and spider-info cache under `directory` and the
    /// given transport, independent of the app's storage, settings and network (tests, tools).
    public convenience init(directory: URL, workers: Int = 3, preload: Int = 5,
                            readReleaseDelay: Duration = .seconds(3),
                            transport: @escaping @Sendable (SpiderQueen.Mode) -> SpiderTransport) {
        let readerDirectory = directory.appendingPathComponent("spider_image", isDirectory: true)
        try? FileManager.default.createDirectory(at: readerDirectory, withIntermediateDirectories: true)
        let configuration = SpiderConfiguration(workers: workers, preload: preload)
        self.init(environment: SpiderEnvironment(
            configuration: { configuration },
            makeTransport: { mode, _ in transport(mode) },
            spiderInfoCache: SpiderInfoCache(directory: directory.appendingPathComponent("spider_info")),
            readerCache: SimpleDiskCache(directory: readerDirectory, maxSize: 256 * 1024 * 1024),
            readReleaseDelay: readReleaseDelay))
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
            if let existing = queens[galleryInfo.gid], !existing.isRunning,
               existing.references.isSubset(of: delayedReleases.keys) {
                // A queen whose start-up failed and that only closed readers still hold can never
                // load a page: their delayed references are given back now, so this obtains a new
                // queen as an immediate release would have let it.
                for (id, lease) in delayedReleases where lease.queen === existing {
                    delayedReleases.removeValue(forKey: id)
                    _ = clearReferenceLocked(lease)
                }
            }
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

    /// Android `EhGalleryProvider.stop`: the listener goes at once and the read reference
    /// `readReleaseDelay` later (`ReleaseTask`, 3000 ms). A reader of the gallery obtained in
    /// between gets the same queen with its pages in flight; if none is, the reference is the
    /// last one and the queen stops as with `release(_:)`.
    public func releaseReader(_ lease: SpiderLease) {
        let delay = environment.readReleaseDelay
        let pending: Bool = lock.withLock {
            guard lease.queen.removeListener(lease.listener) else { return false }
            delayedReleases[lease.listener] = lease
            return true
        }
        guard pending else { return }
        Task.detached(priority: .utility) { [self] in
            try? await Task.sleep(for: delay)
            lock.withLock {
                guard let lease = delayedReleases.removeValue(forKey: lease.listener) else { return }
                _ = clearReferenceLocked(lease)
            }
        }
    }

    /// `release(_:)`, then wait until no page write can reach the download folder any more,
    /// so the caller may delete it without a late write recreating it: for a stopped queen,
    /// until its workers have returned; for a download whose queen keeps running for a reader
    /// (an open one, or one closed less than `readReleaseDelay` ago), until the page writes
    /// that began in download mode have ended (read mode never creates the folder).
    public func releaseAndDrain(_ lease: SpiderLease) async {
        if let stopped = releaseReference(lease) {
            await stopped.drain()
        } else if lease.mode == .download {
            await lease.queen.den.downloadWritesFinished()
        }
    }

    private func releaseReference(_ lease: SpiderLease) -> SpiderQueen? {
        lock.withLock {
            delayedReleases.removeValue(forKey: lease.listener)
            return clearReferenceLocked(lease)
        }
    }

    /// Android `releaseSpiderQueen`: the last reference stops the queen and removes it.
    /// Returns the stopped queen.
    private func clearReferenceLocked(_ lease: SpiderLease) -> SpiderQueen? {
        guard lease.queen.clearReference(lease.listener) else { return nil }
        if queens[lease.queen.galleryInfo.gid] === lease.queen {
            queens.removeValue(forKey: lease.queen.galleryInfo.gid)
        }
        lease.queen.stop()
        return lease.queen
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
