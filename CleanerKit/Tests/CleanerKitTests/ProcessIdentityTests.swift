import Darwin
import XCTest
@testable import CleanerKit

final class ProcessIdentityTests: XCTestCase {
    func testAProcessWithoutAControllingTerminalIsMarkedAsHavingNone() {
        XCTAssertFalse(ProcessList.hasTerminal(deviceID: -1))
        XCTAssertTrue(ProcessList.hasTerminal(deviceID: 0x1000007))
    }

    func testTheCommandLineOfThisProcessIsReadable() {
        let arguments = ProcessList.launch(for: getpid()).arguments

        XCTAssertFalse(arguments.isEmpty)
        XCTAssertTrue(
            arguments.contains { $0.contains("xctest") || $0.contains("CleanerKit") },
            "read back: \(arguments)"
        )
    }

    func testACommandLineThisAppMayNotReadComesBackEmpty() {
        XCTAssertTrue(ProcessList.launch(for: 1).arguments.isEmpty)
    }
}
