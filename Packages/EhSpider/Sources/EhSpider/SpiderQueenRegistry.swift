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

    init(environment: SpiderEnvironment) {
        self.environment = environment
    }

    /// - Parameters:
    ///   - downloadDirectory: the gallery's download folder. A download passes its record's folder;
    ///     a reader may pass the folder it found, otherwise the default folder name is used.
    ///   - downloadQuality: the download's image size (download mode only).
    public func obtain(_ galleryInfo: GalleryInfo, mode: SpiderQueen.Mode, downloadDirectory: URL? = nil,
                       downloadQuality: DownloadQuality? = nil) -> SpiderLease {
        let (events, continuation) = AsyncStream<SpiderEvent>.makeStream(bufferingPolicy: .unbounded)
        let listener = UUID()
        return lock.withLock {
            let queen: SpiderQueen
            let isNew: Bool
            if let existing = queens[galleryInfo.gid] {
                queen = existing
                isNew = false
            } else {
                queen = SpiderQueen(galleryInfo: galleryInfo, environment: environment,
                                    downloadDirectory: downloadDirectory
                                        ?? SpiderDen.getGalleryDownloadDir(galleryInfo: galleryInfo))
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
