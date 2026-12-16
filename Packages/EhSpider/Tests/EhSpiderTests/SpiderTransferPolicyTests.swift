import Foundation
import Testing
import EhSettings
@testable import EhSpider

/// Android's OkHttp timeouts: a 10 s read timeout on every request, and the "download timeout"
/// setting as a whole-image call timeout that is off (0) by default, in both modes.
@Suite struct SpiderTransferPolicyTests {
    @Test func downloadTimeoutIsAWholeImageLimitOnlyWhenSet() {
        #expect(SpiderQueen.imageTransferDeadline(downloadTimeout: 0) == nil)
        #expect(SpiderQueen.imageTransferDeadline(downloadTimeout: 10) == 10)
        #expect(SpiderQueen.imageTransferDeadline(downloadTimeout: 300) == 300)
    }

    @Test(arguments: [nil, DownloadQuality.x780])
    func sessionsUseAndroidsReadTimeoutAndNoDerivedResourceLimit(quality: DownloadQuality?) {
        let configuration = SpiderQueen.sessionConfiguration(inactivity: SpiderQueen.readTimeout, proxy: .init(),
                                                             downloadQuality: quality)
        #expect(SpiderQueen.readTimeout == 10)
        #expect(configuration.timeoutIntervalForRequest == 10)
        #expect(configuration.timeoutIntervalForResource == URLSessionConfiguration.default.timeoutIntervalForResource)
    }
}
