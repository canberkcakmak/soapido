import CleanerKit
import XCTest
@testable import SoapidoApp

final class DiskRingTests: XCTestCase {
    func testAVolumeThatCouldNotBeReadShowsTheUnknownMarkerRatherThanZero() {
        let readout = DiskRing.Readout(usedBytes: nil, totalBytes: nil, reclaimable: .zero)

        XCTAssertEqual(readout.text, AppVersion.unknownMarker)
        XCTAssertFalse(readout.showsReclaimable)
        XCTAssertEqual(readout.usedFraction, 0)
    }

    func testATotalWithoutAFreeFigureIsStillUnknown() {
        let readout = DiskRing.Readout(usedBytes: nil, totalBytes: 1_000, reclaimable: .zero)

        XCTAssertEqual(readout.text, AppVersion.unknownMarker)
    }

    func testAMeasuredVolumeShowsWhatIsFree() {
        let readout = DiskRing.Readout(usedBytes: 600, totalBytes: 1_000, reclaimable: .zero)

        XCTAssertEqual(readout.text, Int64(400).formattedBytes)
        XCTAssertEqual(readout.usedFraction, 0.6, accuracy: 0.0001)
    }

    func testASelectionTakesOverTheCentreWithoutMovingTheRing() {
        let free = DiskRing.Readout(usedBytes: 200, totalBytes: 1_000, reclaimable: .zero)
        let selected = DiskRing.Readout(
            usedBytes: 200,
            totalBytes: 1_000,
            reclaimable: EstimateTotal(bytes: 500, isLowerBound: false)
        )

        XCTAssertFalse(free.showsReclaimable)
        XCTAssertTrue(selected.showsReclaimable)
        XCTAssertEqual(selected.usedFraction, free.usedFraction, accuracy: 0.0001)
    }
}
