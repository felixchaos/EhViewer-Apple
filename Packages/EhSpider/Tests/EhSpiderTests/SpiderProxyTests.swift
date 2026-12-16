import Foundation
import Testing
@testable import EhSpider

struct SpiderProxyTests {
    @Test func newSessionUsesAppliedManualProxyAndAndroidsReadTimeout() {
        let configuration = SpiderQueen.sessionConfiguration(
            inactivity: SpiderQueen.readTimeout, proxy: .init(mode: 1, host: "fixture.invalid", port: 8080)
        )
        #expect(configuration.connectionProxyDictionary?["HTTPProxy"] as? String == "fixture.invalid")
        #expect(configuration.connectionProxyDictionary?["HTTPSPort"] as? Int == 8080)
        #expect(configuration.timeoutIntervalForRequest == 10)
        // No resource limit derived from the read timeout (Android has none on this client).
        #expect(configuration.timeoutIntervalForResource == URLSessionConfiguration.default.timeoutIntervalForResource)
        let system = SpiderQueen.sessionConfiguration(
            inactivity: 60, proxy: .init(mode: 0, host: "fixture.invalid", port: 8080)
        )
        #expect(system.connectionProxyDictionary == nil)
    }
}
