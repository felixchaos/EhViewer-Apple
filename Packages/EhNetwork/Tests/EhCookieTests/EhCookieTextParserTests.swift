import EhCookie
import XCTest

final class EhCookieTextParserTests: XCTestCase {
    func testBrowserExportArrayWithFieldsBetweenNameAndValue() {
        let json = """
        [
          {"domain":".exhentai.org","expirationDate":2000000000.125,"hostOnly":false,"httpOnly":false,"name":"igneous","path":"/","sameSite":null,"secure":false,"session":false,"storeId":null,"value":"fake-igneous"},
          {"domain":".exhentai.org","expirationDate":2000000000.25,"hostOnly":false,"httpOnly":false,"name":"ipb_member_id","path":"/","sameSite":null,"secure":false,"session":false,"storeId":null,"value":"123"},
          {"domain":".exhentai.org","expirationDate":2000000000.5,"hostOnly":false,"httpOnly":false,"name":"sk","path":"/","sameSite":null,"secure":false,"session":false,"storeId":null,"value":"fake-ignored-key"},
          {"domain":".exhentai.org","expirationDate":2000000000.75,"hostOnly":false,"httpOnly":false,"name":"ipb_pass_hash","path":"/","sameSite":null,"secure":false,"session":false,"storeId":null,"value":"fake-pass"}
        ]
        """

        let result = EhCookieTextParser.parse(json)
        XCTAssertEqual(result, .init(memberId: "123", passHash: "fake-pass", igneous: "fake-igneous"))
        XCTAssertTrue(result.isUsable)
    }

    func testSingleRecordAndEscapedValueWithReversedPropertyOrder() {
        let result = EhCookieTextParser.parse(#"{"value":"fake\u002dpass","name":"ipb_pass_hash"}"#)
        XCTAssertEqual(result, .init(passHash: "fake-pass"))
        XCTAssertFalse(result.isUsable)
    }

    func testUnsupportedAndInvalidJSONEntriesDoNotSupplyCredentials() {
        let result = EhCookieTextParser.parse("""
        [
          {"name":"sk","value":"ipb_pass_hash=fake-pass"},
          {"name":"ipb_member_id","value":123},
          {"name":"igneous","value":"mystery"},
          {"name":"ipb_pass_hash","value":""},
          null
        ]
        """)
        XCTAssertEqual(result, .init())
        XCTAssertFalse(result.isUsable)
    }

    func testCompactJSONObjectRetainsDirectCookieKeys() {
        let result = EhCookieTextParser.parse(#"{"ipb_member_id":" 123 ","ipb_pass_hash":"fake-pass","sk":"ignored"}"#)
        XCTAssertEqual(result, .init(memberId: "123", passHash: "fake-pass"))
    }

    func testPlainTextFormatsRemainSupported() {
        for paste in [
            "Cookie: ipb_member_id=123; ipb_pass_hash=fake-pass; igneous=mystery",
            "IPB_MEMBER_ID: '123'\nipb_pass_hash: \"fake-pass\"",
        ] {
            XCTAssertEqual(EhCookieTextParser.parse(paste), .init(memberId: "123", passHash: "fake-pass"))
        }
    }
}
