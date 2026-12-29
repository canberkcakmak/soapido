import CoreServices
import XCTest
@testable import CleanerKit

final class FinderAutomationTests: XCTestCase {
    func testEachAnswerFromMacOSMapsToItsStatus() {
        XCTAssertEqual(FinderAutomation.status(of: noErr), .granted)
        XCTAssertEqual(FinderAutomation.status(of: OSStatus(errAEEventNotPermitted)), .denied)
        XCTAssertEqual(FinderAutomation.status(of: OSStatus(errAEEventWouldRequireUserConsent)), .notAsked)
        XCTAssertEqual(FinderAutomation.status(of: OSStatus(procNotFound)), .undetermined)
    }

    func testOnlyTheRequestAsksThePerson() {
        let asked = LockedFlags()
        let automation = FinderAutomation { askUserIfNeeded in
            asked.append(askUserIfNeeded)
            return noErr
        }

        _ = automation.status()
        _ = automation.request()

        XCTAssertEqual(asked.values, [false, true])
    }
}

private final class LockedFlags: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Bool] = []

    func append(_ value: Bool) {
        lock.withLock { stored.append(value) }
    }

    var values: [Bool] { lock.withLock { stored } }
}
