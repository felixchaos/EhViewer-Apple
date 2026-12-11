import XCTest

/// The UI test bundle's principal class (`INFOPLIST_KEY_NSPrincipalClass`); XCTest creates it
/// once, before any test runs.
///
/// Tests share a simulator, and many rotate it mid-test. A test that fails while in landscape
/// never reaches its own restore, so every test starts from portrait here instead.
@objc(UITestPrincipal)
final class UITestPrincipal: NSObject, XCTestObservation {
    override init() {
        super.init()
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        #if os(iOS)
        MainActor.assumeIsolated {
            if XCUIDevice.shared.orientation != .portrait {
                XCUIDevice.shared.orientation = .portrait
            }
        }
        #endif
    }
}
