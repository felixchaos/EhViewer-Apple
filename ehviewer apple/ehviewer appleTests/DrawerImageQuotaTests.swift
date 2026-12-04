import EhModels
import EhParser
import Foundation
import Testing
@testable import ehviewer_apple

struct DrawerImageQuotaTests {
    @Test func parsesWhitespaceVariantsAndDoesNotConfuseZeroWithMissing() throws {
        let used = "<p>You are currently at <strong>1,200</strong> towards your account limit of <strong>5,000</strong>.</p>"
        let cost = "<p>You can reset your image quota by spending <strong>25</strong> GP.</p>"
        for separator in ["\n", "\r\n", "\n   ", ""] {
            let parsed = try #require(HomeParser.parse(used + separator + cost))
            #expect(parsed.currentUsed == 1_200)
            #expect(parsed.totalLimit == 5_000)
            #expect(parsed.resetCost == 25)
        }
        let zero = "<p>You are currently at <strong>0</strong> towards a limit of <strong>5000</strong>.</p><p>Reset Cost: <strong>0</strong> GP</p>"
        #expect(HomeParser.parse(zero)?.currentUsed == 0)
        #expect(HomeParser.parse(zero)?.resetCost == 0)
        #expect(HomeParser.parse(used) == nil)
        #expect(HomeParser.parse("<p>Please log in.</p>") == nil)
        #expect(HomeParser.parse(used.replacingOccurrences(of: "5,000", with: "0") + cost) == nil)
        #expect(HomeParser.parse(used.replacingOccurrences(of: "1,200", with: "1,20") + cost) == nil)
        #expect(HomeParser.parse(used + cost + cost) == nil)
    }

    @MainActor @Test func accountChangeRejectsStaleResponseAndDeduplicates() async throws {
        let model = DrawerImageQuota()
        var member: String? = nil
        var requests = 0
        model.refresh(member: nil, currentMember: { member }, fetch: { requests += 1; return nil })
        #expect(!model.loading)
        member = "old"
        var pending: CheckedContinuation<HomeDetail?, Never>?
        model.refresh(member: member, currentMember: { member }, fetch: {
            requests += 1
            return await withCheckedContinuation { pending = $0 }
        })
        model.refresh(member: member, force: true, currentMember: { member }, fetch: { requests += 1; return nil })
        for _ in 0..<100 where pending == nil { try await Task.sleep(for: .milliseconds(10)) }
        let old = try #require(pending)
        #expect(requests == 1)
        member = "new"
        model.refresh(member: member, currentMember: { member }, fetch: {
            requests += 1
            return HomeDetail(currentUsed: 31, totalLimit: 5000)
        })
        for _ in 0..<100 where model.loading { try await Task.sleep(for: .milliseconds(10)) }
        old.resume(returning: HomeDetail(currentUsed: 1, totalLimit: 2000))
        try await Task.sleep(for: .milliseconds(30))
        #expect(model.snapshot?.currentUsed == 31)
        model.refresh(member: member, currentMember: { member }, fetch: { requests += 1; return nil })
        await Task.yield()
        #expect(requests == 2)
        #expect(!model.loading)
    }
}
