import Foundation
import EhModels
import EhSettings

/// The queen's network seam. `receive` carries the gallery, `/s/` and `api.php` requests;
/// `receiveImage` carries image bodies and reports each received chunk (Android's 4 KB read
/// loop in `SpiderWorker.downloadImage`). Tests substitute both closures.
struct SpiderTransport: Sendable {
    /// `contentLength` is -1 when unknown, as on Android.
    typealias Progress = @Sendable (_ contentLength: Int64, _ receivedSize: Int64, _ bytesRead: Int) -> Void

    var receive: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    var receiveImage: @Sendable (URLRequest, @escaping Progress) async throws -> (Data, URLResponse)
    var imageRequestTimeout: TimeInterval
    /// Android `callTimeout(downloadTimeout)`: a whole-transfer limit, download mode only.
    var imageTransferDeadline: TimeInterval?
    var invalidate: @Sendable () -> Void = {}

    init(
        imageRequestTimeout: TimeInterval, imageTransferDeadline: TimeInterval? = nil,
        receive: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse),
        receiveImage: (@Sendable (URLRequest, @escaping Progress) async throws -> (Data, URLResponse))? = nil,
        invalidate: @escaping @Sendable () -> Void = {}
    ) {
        self.receive = receive
        // A transport without incremental receipt reports the whole body as one chunk.
        self.receiveImage = receiveImage ?? { request, progress in
            let (data, response) = try await receive(request)
            progress(response.expectedContentLength, Int64(data.count), data.count)
            return (data, response)
        }
        self.imageRequestTimeout = imageRequestTimeout
        self.imageTransferDeadline = imageTransferDeadline
        self.invalidate = invalidate
    }

    /// One URLSession per queen and mode, configured from the current settings.
    static func live(mode: SpiderQueen.Mode, downloadQuality: DownloadQuality?) -> SpiderTransport {
        let settings = AppSettings.shared
        let policy = SpiderQueen.imageTransferPolicy(mode: mode, selectedTimeout: settings.downloadTimeout)
        let configuration = SpiderQueen.sessionConfiguration(
            inactivity: policy.inactivity, proxy: settings.appliedProxy, downloadQuality: downloadQuality,
            useSystemResourceWindow: policy.useSystemResourceWindow)
        let receiver = IncrementalReceiver(configuration: configuration)
        return SpiderTransport(
            imageRequestTimeout: policy.inactivity, imageTransferDeadline: policy.deadline,
            receive: { try await receiver.data(for: $0) },
            receiveImage: { try await receiver.receive($0, progress: $1) },
            invalidate: { receiver.invalidate() })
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
    static func imageTransferPolicy(mode: Mode, selectedTimeout: Int)
        -> (inactivity: TimeInterval, deadline: TimeInterval?, useSystemResourceWindow: Bool) {
        let unrestrictedDownload = mode == .download && selectedTimeout == 0
        let inactivity = TimeInterval(unrestrictedDownload ? 60 : max(10, min(120, selectedTimeout)))
        let deadline = mode == .download && selectedTimeout > 0 ? TimeInterval(selectedTimeout) : nil
        return (inactivity, deadline, unrestrictedDownload)
    }

    static func sessionConfiguration(inactivity: TimeInterval, proxy: ProxySettings,
                                     downloadQuality: DownloadQuality? = nil,
                                     sourceCookies: HTTPCookieStorage = .shared,
                                     useSystemResourceWindow: Bool = false) -> URLSessionConfiguration {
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
        configuration.timeoutIntervalForRequest = inactivity
        if !useSystemResourceWindow { configuration.timeoutIntervalForResource = inactivity * 4 }
        return configuration
    }
}

/// Receives image bodies chunk by chunk through `URLSessionDataDelegate`, the equivalent of
/// Android's `InputStream.read(byte[4096])` loop, so the queen can report page progress.
private final class IncrementalReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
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
