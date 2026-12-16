import Foundation
import Testing
@testable import EhSpider

@Suite struct SpiderTransferPolicyTests {
    @Test func downloadTimeoutChoicesAllowLongTransfersAndKeepConnectionDetection() {
        let long = SpiderQueen.imageTransferPolicy(mode: .download, selectedTimeout: 200)
        #expect(long.deadline == 200)
        #expect(long.inactivity == 120)
        #expect(!long.useSystemResourceWindow)
        let off = SpiderQueen.imageTransferPolicy(mode: .download, selectedTimeout: 0)
        #expect(off.deadline == nil)
        #expect(off.inactivity == 60)
        #expect(off.useSystemResourceWindow)
        let read = SpiderQueen.imageTransferPolicy(mode: .read, selectedTimeout: 60)
        #expect(read.deadline == nil)
        #expect(read.inactivity == 60)
        #expect(!read.useSystemResourceWindow)
    }
}
