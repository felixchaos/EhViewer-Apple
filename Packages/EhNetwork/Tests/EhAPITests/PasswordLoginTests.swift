import Foundation
import Testing
@testable import EhAPI

struct PasswordLoginTests {
    private let forums = URL(string: "https://forums.e-hentai.org/")!
    private let success = Data("<p>You are now logged in as: Neutral fixture</p>".utf8)

    private func response(_ code: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: forums, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
    }

    private func cookie(_ name: String, _ value: String, domain: String = "forums.e-hentai.org") -> HTTPCookie {
        HTTPCookie(properties: [.name: name, .value: value, .domain: domain, .path: "/"])!
    }

    @Test func passwordAttemptsUseDistinctUncachedCookieStores() throws {
        let first = EhAPI.passwordLoginConfiguration(proxy: nil)
        let second = EhAPI.passwordLoginConfiguration(proxy: [:], direct: true)
        let one = try #require(first.httpCookieStorage)
        let two = try #require(second.httpCookieStorage)
        #expect(one !== two)
        #expect(one !== HTTPCookieStorage.shared)
        #expect(two !== HTTPCookieStorage.shared)
        #expect(first.urlCache == nil)
        #expect(second.urlCache == nil)
        #expect(first.requestCachePolicy == .reloadIgnoringLocalCacheData)
        let sample = cookie("ipb_member_id", "83011")
        one.setCookie(sample)
        #expect(one.cookies(for: forums)?.contains(where: { $0.name == sample.name }) == true)
        #expect(two.cookies(for: forums)?.isEmpty != false)
    }

    @Test func responseCannotBorrowAnAbsentOrCrossDomainCredential() {
        let member = cookie("ipb_member_id", "83011")
        let other = cookie("ipb_pass_hash", "synthetic-hash", domain: ".e-hentai.org")
        for incomplete in [[], [member], [member, other]] {
            #expect {
                try EhAPI.parsePasswordLogin(success, response: response(200), cookies: incomplete)
            } throws: { error in
                guard case .loginSessionUnavailable = error as? EhError else { return false }
                return true
            }
        }
    }

    @Test func expiredCredentialIsNotAValidPair() {
        let expired = HTTPCookie(properties: [
            .name: "ipb_pass_hash", .value: "expired", .domain: "forums.e-hentai.org",
            .path: "/", .expires: Date(timeIntervalSince1970: 1000)
        ])!
        #expect {
            try EhAPI.parsePasswordLogin(success, response: response(200), cookies: [
                cookie("ipb_member_id", "83011"), expired
            ])
        } throws: { error in
            guard case .loginSessionUnavailable = error as? EhError else { return false }
            return true
        }
    }

    @Test func challengeAndRejectedHTMLNeverUseEvenACompletePair() {
        let pair = [cookie("ipb_member_id", "83011"), cookie("ipb_pass_hash", "synthetic-hash")]
        #expect {
            try EhAPI.parsePasswordLogin(Data("<p>Cloudflare</p>".utf8), response: response(403), cookies: pair)
        } throws: { error in
            guard case .cloudflare403 = error as? EhError else { return false }
            return true
        }
        #expect(throws: (any Error).self) {
            try EhAPI.parsePasswordLogin(Data("<h4>The error returned was:</h4><p>Rejected</p>".utf8),
                                         response: response(200), cookies: pair)
        }
    }

    @Test func acceptedResponseReturnsOnlyTheFreshPairAndName() throws {
        let accepted = try EhAPI.parsePasswordLogin(success, response: response(200), cookies: [
            cookie("ipb_member_id", "other-fixture", domain: "unrelated.invalid"),
            cookie("ipb_member_id", "83011"), cookie("ipb_pass_hash", "synthetic-hash")
        ])
        #expect(accepted.name == "Neutral fixture")
        #expect(accepted.credentials.memberId == "83011")
        #expect(accepted.credentials.passHash == "synthetic-hash")
    }
}
