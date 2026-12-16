import Foundation
import Testing
@testable import EhSpider

/// A scripted loader registered in the session configuration: no network.
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    enum Script: Sendable {
        case chunks(count: Int, total: Int)
        case failAfterFirstChunk(total: Int)
        case hangAfterFirstChunk(total: Int)
        case text(String)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var scripts: [String: Script] = [:]
    nonisolated(unsafe) private static var stoppedPaths: Set<String> = []

    static func script(_ path: String, _ script: Script) { lock.withLock { scripts[path] = script } }
    static func wasStopped(_ path: String) -> Bool { lock.withLock { stoppedPaths.contains(path) } }

    static func body(_ total: Int) -> Data { Data((0..<total).map { UInt8(truncatingIfNeeded: $0 * 7 + 1) }) }

    private final class Cursor: @unchecked Sendable {
        var sent = 0
        var chunk = 0
    }

    private var timer: Timer?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        guard let script = Self.lock.withLock({ Self.scripts[url.path] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
            return
        }
        func respond(length: Int, type: String) {
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": type, "Content-Length": String(length)])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        switch script {
        case .text(let text):
            let data = Data(text.utf8)
            respond(length: data.count, type: "text/html")
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .chunks(let count, let total):
            let body = Self.body(total)
            respond(length: total, type: "image/png")
            let cursor = Cursor()
            // One chunk per run-loop tick on the loading thread, so each arrives separately.
            schedule { timer in
                cursor.chunk += 1
                let end = cursor.chunk == count ? total : total * cursor.chunk / count
                self.client?.urlProtocol(self, didLoad: body.subdata(in: cursor.sent..<end))
                cursor.sent = end
                if cursor.chunk == count {
                    timer.invalidate()
                    self.client?.urlProtocolDidFinishLoading(self)
                }
            }
        case .failAfterFirstChunk(let total), .hangAfterFirstChunk(let total):
            let body = Self.body(total)
            respond(length: total, type: "image/png")
            client?.urlProtocol(self, didLoad: body.prefix(total / 4))
            if case .failAfterFirstChunk = script {
                schedule { timer in
                    timer.invalidate()
                    self.client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                }
            }
        }
    }

    private func schedule(_ tick: @escaping @Sendable (Timer) -> Void) {
        let timer = Timer(timeInterval: 0.03, repeats: true, block: tick)
        RunLoop.current.add(timer, forMode: .common)
        self.timer = timer
    }

    override func stopLoading() {
        timer?.invalidate()
        let path = request.url!.path
        Self.lock.withLock { _ = Self.stoppedPaths.insert(path) }
    }
}

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(length: Int64, received: Int64, read: Int)] = []
    func append(_ length: Int64, _ received: Int64, _ read: Int) { lock.withLock { entries.append((length, received, read)) } }
    var all: [(length: Int64, received: Int64, read: Int)] { lock.withLock { entries } }
}

@Suite(.timeLimit(.minutes(1))) struct IncrementalReceiverTests {
    private func makeReceiver() -> IncrementalReceiver {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return IncrementalReceiver(configuration: configuration)
    }

    private func request(_ path: String) -> URLRequest {
        URLRequest(url: URL(string: "https://img.fixture.invalid\(path)")!)
    }

    @Test func chunkedBodyReportsProgressAndReturnsTheWholeBody() async throws {
        let path = "/chunks-\(UUID().uuidString)"
        StubProtocol.script(path, .chunks(count: 4, total: 40_000))
        let receiver = makeReceiver()
        defer { receiver.invalidate() }
        let progress = ProgressLog()
        let (data, response) = try await receiver.receive(request(path)) { progress.append($0, $1, $2) }
        #expect(data == StubProtocol.body(40_000))
        #expect(response.expectedContentLength == 40_000)
        let entries = progress.all
        #expect(entries.count >= 2)
        #expect(entries.allSatisfy { $0.length == 40_000 })
        #expect(entries.last?.received == 40_000)
        #expect(entries.reduce(0) { $0 + $1.read } == 40_000)
        #expect(zip(entries, entries.dropFirst()).allSatisfy { $0.received < $1.received })
    }

    @Test func errorMidBodyThrows() async throws {
        let path = "/fail-\(UUID().uuidString)"
        StubProtocol.script(path, .failAfterFirstChunk(total: 4_000))
        let receiver = makeReceiver()
        defer { receiver.invalidate() }
        let progress = ProgressLog()
        await #expect(throws: URLError.self) {
            _ = try await receiver.receive(request(path)) { progress.append($0, $1, $2) }
        }
        #expect(progress.all.first?.received == 1_000)
    }

    @Test func cancellingTheCallerCancelsTheTransferPromptly() async throws {
        let path = "/hang-\(UUID().uuidString)"
        StubProtocol.script(path, .hangAfterFirstChunk(total: 4_000))
        let receiver = makeReceiver()
        defer { receiver.invalidate() }
        let progress = ProgressLog()
        let transfer = Task { try await receiver.receive(request(path)) { progress.append($0, $1, $2) } }
        #expect(await eventually { !progress.all.isEmpty })
        let cancelledAt = ContinuousClock.now
        transfer.cancel()
        do {
            _ = try await transfer.value
            Issue.record("A cancelled transfer returned a body")
        } catch {
            #expect((error as? URLError)?.code == .cancelled)
        }
        #expect(ContinuousClock.now - cancelledAt < .seconds(2))
        #expect(await eventually { StubProtocol.wasStopped(path) })
    }

    @Test func pageRequestsShareTheSession() async throws {
        let page = "/s/page-\(UUID().uuidString)"
        let image = "/image-\(UUID().uuidString)"
        StubProtocol.script(page, .text("<img id=\"img\" src=\"x\">"))
        StubProtocol.script(image, .chunks(count: 2, total: 2_000))
        let receiver = makeReceiver()
        defer { receiver.invalidate() }
        let (text, response) = try await receiver.data(for: request(page))
        #expect(String(data: text, encoding: .utf8) == "<img id=\"img\" src=\"x\">")
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        let (body, _) = try await receiver.receive(request(image)) { _, _, _ in }
        #expect(body == StubProtocol.body(2_000))
        let (again, _) = try await receiver.data(for: request(page))
        #expect(again == text)
    }
}
