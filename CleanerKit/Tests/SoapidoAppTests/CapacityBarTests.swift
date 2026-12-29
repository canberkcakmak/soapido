import XCTest
@testable import SoapidoApp

final class CapacityBarTests: XCTestCase {
    func testAShareThatExistsIsNeverDrawnAsNothing() {
        XCTAssertGreaterThan(CapacityBar.length(0.0005, in: 400), 0)
    }

    func testNothingIsDrawnAsNothing() {
        XCTAssertEqual(CapacityBar.length(0, in: 400), 0)
    }

    func testALengthNeverOverrunsTheBar() {
        XCTAssertEqual(CapacityBar.length(1, in: 400), 400)
        XCTAssertEqual(CapacityBar.length(4, in: 400), 400)
    }

    func testTheAccentEndsWhereTheUsedLengthEnds() {
        let width: CGFloat = 400
        let used = 0.5, reclaimable = 0.2
        let offset = CapacityBar.reclaimableOffset(
            used: used, reclaimable: reclaimable, in: width
        )
        XCTAssertEqual(
            offset + CapacityBar.length(reclaimable, in: width),
            CapacityBar.length(used, in: width),
            accuracy: 0.0001
        )
    }

    func testTheAccentNeverStartsLeftOfTheBar() {
        XCTAssertGreaterThanOrEqual(
            CapacityBar.reclaimableOffset(used: 0.0001, reclaimable: 0.0001, in: 400), 0
        )
    }
}
