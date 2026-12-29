import ServiceManagement
import XCTest
@testable import CleanerKit

final class PrivilegedHelperStateTests: XCTestCase {
    func testADaemonMacOSHasNoRecordOfYetIsOneToRegister() {
        XCTAssertEqual(PrivilegedHelperState(.notFound, isBundled: true), .notInstalled)
        XCTAssertEqual(PrivilegedHelperState(.notRegistered, isBundled: true), .notInstalled)
    }

    func testOnlyACopyBuiltWithoutTheHelperHasNone() {
        XCTAssertEqual(PrivilegedHelperState(.notFound, isBundled: false), .unavailable)
        XCTAssertEqual(PrivilegedHelperState(.notRegistered, isBundled: false), .unavailable)
    }

    func testARegisteredDaemonIsReadyOrWaitsForThePerson() {
        XCTAssertEqual(PrivilegedHelperState(.enabled, isBundled: true), .ready)
        XCTAssertEqual(PrivilegedHelperState(.requiresApproval, isBundled: true), .needsApproval)
    }
}
