import XCTest
@testable import CleanerKit

final class TemporaryThresholdsTests: XCTestCase {
    func testDefaultIsAWeekAndAnHour() {
        XCTAssertEqual(TemporaryThresholds.default.staleAge, 7 * 24 * 60 * 60)
        XCTAssertEqual(TemporaryThresholds.default.activeAge, 60 * 60)
    }

    func testStaleWindowIsNeverNarrowerThanTheActiveOne() {
        let thresholds = TemporaryThresholds(staleAge: 60, activeAge: 3_600)

        XCTAssertEqual(thresholds.activeAge, 3_600)
        XCTAssertEqual(thresholds.staleAge, 3_600)
    }

    func testNegativeAgesAreClampedToZero() {
        let thresholds = TemporaryThresholds(staleAge: -10, activeAge: -20)

        XCTAssertEqual(thresholds.activeAge, 0)
        XCTAssertEqual(thresholds.staleAge, 0)
    }
}
