import CleanerKit
import XCTest
@testable import SoapidoApp

final class ScanDurationTests: XCTestCase {
    func testUnderAMinuteIsSaidInSeconds() {
        XCTAssertEqual(ScanDuration.formatted(45), L("ui.duration.seconds", 45))
        XCTAssertEqual(ScanDuration.formatted(1), L("ui.duration.seconds", 1))
    }

    func testAMinuteOrMoreIsSaidInMinutesAndSeconds() {
        XCTAssertEqual(ScanDuration.formatted(87), L("ui.duration.minutes", 1, 27))
        XCTAssertEqual(ScanDuration.formatted(600), L("ui.duration.minutes", 10, 0))
    }

    func testAnythingShorterThanASecondStillCounts() {
        XCTAssertEqual(ScanDuration.formatted(0.3), L("ui.duration.seconds", 1))
        XCTAssertEqual(ScanDuration.formatted(0), L("ui.duration.seconds", 0))
    }
}
