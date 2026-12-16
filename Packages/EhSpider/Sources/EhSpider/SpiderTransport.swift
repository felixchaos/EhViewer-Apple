import Foundation
import EhModels
import EhSettings

/// The queen's network seam. `receive` carries the gallery, `/s/` and `api.php` requests;
/// `receiveImage` carries image bodies and reports each received chunk (Android's 4 KB read
/// loop in `SpiderWorker.downloadImage`). Tests and offline tools substitute both closures
/// (`SpiderQueenRegistry.setTransport(_:)`, `SpiderQueenRegistry.init(directory:…)`).
public struct SpiderTransport: Sendable {
    /// `contentLength` is -1 when unknown, as on Android.
    public typealias Progress = @Sendable (_ contentLength: Int64, _ receivedSize: Int64, _ bytesRead: Int) -> Void

    var receive: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    var receiveImage: @Sendable (URLRequest, @escaping Progress) async throws -> (Data, URLResponse)
    /// Android's OkHttp read timeout: the longest silence any request may have.
    var readTimeout: TimeInterval
    /// Android `callTimeout(downloadTimeout)`: a whole-image limit, nil when the setting is 0.
    var imageTransferDeadline: TimeInterval?
    /// The queen no longer uses this transport (it stopped, or its download quality changed).
    /// Requests still running are left to finish; a queen cancels its own through its workers.
    var close: @Sendable () -> Void = {}

    public init(
        readTimeout: TimeInterval = SpiderQueen.readTimeout, imageTransferDeadline: TimeInterval? = nil,
        receive: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse),
        receiveImage: (@Sendable (URLRequest, @escaping Progress) async throws -> (Data, URLResponse))? = nil,
        close: @escaping @Sendable () -> Void = {}
    ) {
        self.receive = receive
        // A transport without incremental receipt reports the whole body as one chunk.
        self.receiveImage = receiveImage ?? { request, progress in
            let (data, response) = try await receive(request)
            progress(response.expectedContentLength, Int64(data.count), data.count)
            return (data, response)
        }
        self.readTimeout = readTimeout
        self.imageTransferDeadline = imageTransferDeadline
        self.close = close
    }

    /// The engine's pooled session for the current settings (Android `getOkHttpClient`, shared
    /// by every queen): a queen made after another reuses its connections.
    static func live(mode: SpiderQueen.Mode, downloadQuality: DownloadQuality?) -> SpiderTransport {
        let settings = AppSettings.shared
        let configuration = SpiderQueen.sessionConfiguration(
            inactivity: SpiderQueen.readTimeout, proxy: settings.appliedProxy, downloadQuality: downloadQuality)
        return SpiderTransport(
            checkout: SpiderSessionPool.shared.checkOut(configuration), readTimeout: SpiderQueen.readTimeout,
            imageTransferDeadline: SpiderQueen.imageTransferDeadline(downloadTimeout: settings.downloadTimeout))
    }

    /// Requests through a pooled session; `close` hands the session back.
    init(checkout: SpiderSessionPool.Checkout, readTimeout: TimeInterval, imageTransferDeadline: TimeInterval?) {
        let receiver = checkout.receiver
        self.init(readTimeout: readTimeout, imageTransferDeadline: imageTransferDeadline,
                  receive: { try await receiver.data(for: $0) },
                  receiveImage: { try await receiver.receive($0, progress: $1) },
                  close: { checkout.close() })
    }

    /// Race only the image transfer against the deadline. A timed-out transfer gives up
    /// its network task and goes through the page retry loop like any other socket error.
    func transferImage(_ request: URLRequest, deadline: TimeInterval?,
                       progress: @escaping Progress) async throws -> (Data, URLResponse) {
        guard let deadline else { return try await receiveImage(request, progress) }
        let receiveImage = self.receiveImage
        return try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
            group.addTask { try await receiveImage(request, progress) }
            group.addTask {
                try await Task.sleep(for: .seconds(deadline))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }
}

extension SpiderQueen {
    /// Android EhApplication.getOkHttpClient: connect, read and write timeouts of 10 s. Every
    /// queen request (gallery page, `/s/`, `api.php`, image) goes through that client.
    public static let readTimeout: TimeInterval = 10

    /// Android SpiderWorker: `callTimeout(Settings.getDownloadTimeout())` on the image request,
    /// in reading and in downloading alike; 0 (the default) means no limit.
    static func imageTransferDeadline(downloadTimeout: Int) -> TimeInterval? {
        downloadTimeout > 0 ? TimeInterval(downloadTimeout) : nil
    }

    static func sessionConfiguration(inactivity: TimeInterval, proxy: ProxySettings,
                                     downloadQuality: DownloadQuality? = nil,
                                     sourceCookies: HTTPCookieStorage = .shared) -> URLSessionConfiguration {
        let configuration = downloadQuality == nil ? URLSessionConfiguration.default : URLSessionConfiguration.ephemeral
        if let downloadQuality, let storage = configuration.httpCookieStorage {
            // Use Foundation's domain-matched cookie handling, including on redirects.
            // A task-specific image preference never mutates the reader's session.
            let sites = [EhURL.domainE, EhURL.domainEX]
            for cookie in sourceCookies.cookies ?? [] where cookie.name != "uconfig" {
                let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if sites.contains(where: { domain == $0 || domain.hasSuffix("." + $0) }) {
                    storage.setCookie(cookie)
                }
            }
            for site in [EhSite.eHentai, .exHentai] {
                guard let url = URL(string: EhURL.host(for: site)), let host = url.host else { continue }
                let current = sourceCookies.cookies(for: url)?.first { $0.name == "uconfig" }?.value
                if let cookie = HTTPCookie(properties: [
                    .name: "uconfig", .value: downloadQuality.siteConfiguration(overriding: current),
                    .domain: "." + host, .path: "/", .secure: "TRUE",
                ]) {
                    storage.setCookie(cookie)
                }
            }
        } else {
            configuration.httpCookieStorage = sourceCookies
        }
        configuration.connectionProxyDictionary = proxy.connectionProxyDictionary
        // OkHttp's read timeout is a silence limit, like timeoutIntervalForRequest. A whole-call
        // limit exists only per image (imageTransferDeadline), so the resource timeout stays
        // at the system's.
        configuration.timeoutIntervalForRequest = inactivity
        // Android's workers call OkHttp synchronously, which has no per-host limit: each worker
        // gets its own connection. URLSession needs a number, and a request waiting for a
        // connection has its read timeout already running, so the limit covers every worker
        // that can use one pooled session at once: an open reader's, those of a reader closed
        // less than `readReleaseDelay` ago, and a download's (up to 10 each).
        configuration.httpMaximumConnectionsPerHost = 3 * SpiderConfiguration.maximumWorkers
        return configuration
    }
}

/// Android `EhApplication.getOkHttpClient`: one HTTP client for the whole app, whose connection
/// pool every SpiderQueen's requests (gallery page, `/s/`, `api.php`, image body) go through, so
/// a queen created after another starts on the connections the first one opened. Here: one
/// URLSession per distinct session configuration (proxy, timeouts, connection limit, cookie
/// storage — a download quality's private `uconfig` cookies included), kept across queens.
/// A queen checks a session out for each mode it runs in and hands it back when it stops;
/// cancelling a queen's requests is its own (its workers' tasks), never the session's.
/// A session nobody holds stays warm until a session of the same kind is made for another
/// configuration (a changed setting): then it is invalidated, letting its requests finish.
final class SpiderSessionPool: @unchecked Sendable {
    static let shared = SpiderSessionPool()

    /// What makes two configurations need different sessions.
    struct Key: Hashable {
        /// nil for the app's shared cookie storage; otherwise the cookies of the configuration's
        /// own storage (a download quality's copy, made from the shared one when it was built).
        let cookies: [String]?
        let proxy: [String]
        let requestTimeout: TimeInterval
        let resourceTimeout: TimeInterval
        let maximumConnectionsPerHost: Int

        init(_ configuration: URLSessionConfiguration) {
            if let storage = configuration.httpCookieStorage, storage !== HTTPCookieStorage.shared {
                cookies = (storage.cookies ?? [])
                    .map { "\($0.domain)\t\($0.path)\t\($0.name)=\($0.value)\t\($0.isSecure)" }.sorted()
            } else {
                cookies = nil
            }
            proxy = (configuration.connectionProxyDictionary ?? [:]).map { "\($0.key)=\($0.value)" }.sorted()
            requestTimeout = configuration.timeoutIntervalForRequest
            resourceTimeout = configuration.timeoutIntervalForResource
            maximumConnectionsPerHost = configuration.httpMaximumConnectionsPerHost
        }

        /// Reader sessions (shared cookies) and download sessions (own cookies) replace only
        /// their own kind.
        var usesSharedCookies: Bool { cookies == nil }
    }

    /// One queen's hold on a pooled session, for one mode.
    final class Checkout: @unchecked Sendable {
        let receiver: IncrementalReceiver
        private let pool: SpiderSessionPool
        private let key: Key
        private let lock = NSLock()
        private var closed = false

        fileprivate init(receiver: IncrementalReceiver, pool: SpiderSessionPool, key: Key) {
            self.receiver = receiver
            self.pool = pool
            self.key = key
        }

        /// Hands the session back; once. Requests still running are left to finish.
        func close() {
            let first: Bool = lock.withLock {
                defer { closed = true }
                return !closed
            }
            if first { pool.checkIn(key) }
        }
    }

    private struct Entry {
        let receiver: IncrementalReceiver
        var holders: Int
    }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    /// The newest configuration of each kind (`Key.usesSharedCookies`).
    private var newest: [Bool: Key] = [:]

    init() {}

    func checkOut(_ configuration: URLSessionConfiguration) -> Checkout {
        let key = Key(configuration)
        let (receiver, retired): (IncrementalReceiver, [IncrementalReceiver]) = lock.withLock {
            newest[key.usesSharedCookies] = key
            if var entry = entries[key] {
                entry.holders += 1
                entries[key] = entry
                return (entry.receiver, [])
            }
            let receiver = IncrementalReceiver(configuration: configuration)
            entries[key] = Entry(receiver: receiver, holders: 1)
            return (receiver, retireIdleLocked())
        }
        for old in retired { old.invalidate() }
        return Checkout(receiver: receiver, pool: self, key: key)
    }

    private func checkIn(_ key: Key) {
        let retired: [IncrementalReceiver] = lock.withLock {
            entries[key]?.holders -= 1
            return retireIdleLocked()
        }
        for old in retired { old.invalidate() }
    }

    /// Removes the sessions nobody holds whose configuration is no longer the newest of its kind.
    private func retireIdleLocked() -> [IncrementalReceiver] {
        let stale = entries.filter { key, entry in entry.holders <= 0 && newest[key.usesSharedCookies] != key }
        for key in stale.keys { entries.removeValue(forKey: key) }
        return stale.values.map(\.receiver)
    }
}

/// Receives image bodies chunk by chunk through `URLSessionDataDelegate`, the equivalent of
/// Android's `InputStream.read(byte[4096])` loop, so the queen can report page progress.
final class IncrementalReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class Transfer {
        let progress: SpiderTransport.Progress
        let continuation: CheckedContinuation<(Data, URLResponse), Error>
        var data = Data()
        var response: URLResponse?
        var contentLength: Int64 = -1

        init(progress: @escaping SpiderTransport.Progress,
             continuation: CheckedContinuation<(Data, URLResponse), Error>) {
            self.progress = progress
            self.continuation = continuation
        }
    }

    private let lock = NSLock()
    private var transfers: [Int: Transfer] = [:]
    private var session: URLSession!

    init(configuration: URLSessionConfiguration) {
        super.init()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }

    func receive(_ request: URLRequest, progress: @escaping SpiderTransport.Progress) async throws -> (Data, URLResponse) {
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { transfers[task.taskIdentifier] = Transfer(progress: progress, continuation: continuation) }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func invalidate() {
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.withLock {
            if let transfer = transfers[dataTask.taskIdentifier] {
                transfer.response = response
                transfer.contentLength = response.expectedContentLength
                if transfer.contentLength > 0 { transfer.data.reserveCapacity(Int(transfer.contentLength)) }
            }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let report: (SpiderTransport.Progress, Int64, Int64)? = lock.withLock {
            guard let transfer = transfers[dataTask.taskIdentifier] else { return nil }
            transfer.data.append(data)
            return (transfer.progress, transfer.contentLength, Int64(transfer.data.count))
        }
        if let report { report.0(report.1, report.2, data.count) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let transfer = lock.withLock({ transfers.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let error {
            transfer.continuation.resume(throwing: error)
        } else if let response = transfer.response ?? task.response {
            transfer.continuation.resume(returning: (transfer.data, response))
        } else {
            transfer.continuation.resume(throwing: URLError(.badServerResponse))
        }
    }
}
