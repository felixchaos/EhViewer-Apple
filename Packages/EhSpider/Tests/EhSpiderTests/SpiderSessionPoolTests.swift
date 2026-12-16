import Foundation
import Testing
import EhSettings
@testable import EhSpider

/// Holds every request until the test lets it finish: no network.
private final class HoldingProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var started: Set<String> = []
    nonisolated(unsafe) private static var stopped: Set<String> = []
    nonisolated(unsafe) private static var released: Set<String> = []

    static let body = Data((0..<2_000).map { UInt8(truncatingIfNeeded: $0 * 3 + 1) })

    static func hasStarted(_ path: String) -> Bool { lock.withLock { started.contains(path) } }
    static func wasStopped(_ path: String) -> Bool { lock.withLock { stopped.contains(path) } }
    static func release(_ path: String) { lock.withLock { _ = released.insert(path) } }

    private var timer: Timer?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        Self.lock.withLock { _ = Self.started.insert(url.path) }
        // Checked on the loading thread's run loop, where the client must be called.
        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] timer in
            guard let self, Self.lock.withLock({ Self.released.contains(url.path) }) else { return }
            timer.invalidate()
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "image/png",
                                                          "Content-Length": String(Self.body.count)])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.body)
            client?.urlProtocolDidFinishLoading(self)
        }
        RunLoop.current.add(timer, forMode: .common)
        self.timer = timer
    }

    override func stopLoading() {
        timer?.invalidate()
        let path = request.url!.path
        Self.lock.withLock { _ = Self.stopped.insert(path) }
    }
}

/// Android shares `EhApplication.getOkHttpClient` across every SpiderQueen: `SpiderSessionPool`.
@Suite(.timeLimit(.minutes(1))) struct SpiderSessionPoolTests {
    private func configuration(proxy: ProxySettings = .init(mode: ProxySettings.modeSystem),
                               quality: DownloadQuality? = nil) -> URLSessionConfiguration {
        let configuration = SpiderQueen.sessionConfiguration(inactivity: SpiderQueen.readTimeout, proxy: proxy,
                                                             downloadQuality: quality)
        configuration.protocolClasses = [HoldingProtocol.self]
        return configuration
    }

    private func request(_ path: String) -> URLRequest {
        URLRequest(url: URL(string: "https://img.fixture.invalid\(path)")!)
    }

    @Test func queensMadeOneAfterTheOtherShareTheSession() {
        let pool = SpiderSessionPool()
        let first = pool.checkOut(configuration())
        let concurrent = pool.checkOut(configuration())
        #expect(concurrent.receiver === first.receiver)
        first.close()
        concurrent.close()
        // Nobody holds it now: the next queen still gets the same, warm session.
        let next = pool.checkOut(configuration())
        #expect(next.receiver === first.receiver)
        next.close()
    }

    @Test func aChangedConfigurationGetsAnotherSession() {
        let pool = SpiderSessionPool()
        let direct = pool.checkOut(configuration())
        let proxied = pool.checkOut(configuration(proxy: .init(mode: ProxySettings.modeHTTP,
                                                               host: "proxy.fixture.invalid", port: 8080)))
        #expect(proxied.receiver !== direct.receiver)
        let download = pool.checkOut(configuration(quality: .original))
        #expect(download.receiver !== direct.receiver)
        #expect(download.receiver !== proxied.receiver)
        let other = pool.checkOut(configuration(quality: .x1280))
        #expect(other.receiver !== download.receiver)
        for checkout in [direct, proxied, download, other] { checkout.close() }
        // The idle session of a replaced configuration is not handed out again.
        let again = pool.checkOut(configuration())
        #expect(again.receiver !== direct.receiver)
        again.close()
    }

    @Test func stoppingOneQueenCancelsOnlyItsOwnRequest() async throws {
        let pool = SpiderSessionPool()
        let first = pool.checkOut(configuration())
        let second = pool.checkOut(configuration())
        #expect(first.receiver === second.receiver)
        let firstTransport = SpiderTransport(checkout: first, readTimeout: 10, imageTransferDeadline: nil)
        let secondTransport = SpiderTransport(checkout: second, readTimeout: 10, imageTransferDeadline: nil)
        let firstPath = "/first-\(UUID().uuidString)"
        let secondPath = "/second-\(UUID().uuidString)"
        let firstRequest = request(firstPath)
        let secondRequest = request(secondPath)
        let firstWorker = Task { try await firstTransport.receiveImage(firstRequest) { _, _, _ in } }
        let secondWorker = Task { try await secondTransport.receiveImage(secondRequest) { _, _, _ in } }
        #expect(await eventually { HoldingProtocol.hasStarted(firstPath) && HoldingProtocol.hasStarted(secondPath) })

        // SpiderQueen.stop: its workers are cancelled and its transports closed.
        firstWorker.cancel()
        firstTransport.close()
        do {
            _ = try await firstWorker.value
            Issue.record("A stopped queen's request returned a body")
        } catch {
            #expect((error as? URLError)?.code == .cancelled)
        }
        #expect(await eventually { HoldingProtocol.wasStopped(firstPath) })
        #expect(!HoldingProtocol.wasStopped(secondPath))

        HoldingProtocol.release(secondPath)
        let (data, _) = try await secondWorker.value
        #expect(data == HoldingProtocol.body)
        secondTransport.close()
    }
}
