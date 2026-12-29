import XCTest
@testable import SoapidoApp

final class TwoStepPressTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    func testOnlyTheSecondPressActs() {
        var presses = TwoStepPress(settle: 0.5)

        XCTAssertFalse(presses.press(at: start))
        XCTAssertTrue(presses.isArmed)
        XCTAssertTrue(presses.press(at: start.addingTimeInterval(1)))
        XCTAssertFalse(presses.isArmed)
        XCTAssertFalse(presses.press(at: start.addingTimeInterval(2)))
    }

    func testADoubleClickDoesNotAct() {
        var presses = TwoStepPress(settle: 0.5)

        XCTAssertFalse(presses.press(at: start))
        XCTAssertFalse(presses.press(at: start.addingTimeInterval(0.2)))
        XCTAssertTrue(presses.isArmed)
    }

    func testADisarmedButtonStartsOver() {
        var presses = TwoStepPress(settle: 0.5)

        _ = presses.press(at: start)
        presses.disarm()

        XCTAssertFalse(presses.press(at: start.addingTimeInterval(1)))
    }
}
