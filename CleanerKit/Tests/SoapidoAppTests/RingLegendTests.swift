import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class RingLegendTests: XCTestCase {
    private func rows(
        usedBytes: Int64? = 600,
        totalBytes: Int64? = 1_000,
        isScanning: Bool = false
    ) -> [RingLegend.Row] {
        RingLegend.rows(usedBytes: usedBytes, totalBytes: totalBytes, isScanning: isScanning)
    }

    func testTheSameThreeRowsAreLaidOutReadOrUnread() {
        for rows in [rows(), rows(usedBytes: nil, totalBytes: nil), rows(isScanning: true)] {
            XCTAssertEqual(rows.map(\.id), RingLegend.Layer.allCases)
        }
    }

    func testAnUnreadVolumeStatesNothing() {
        XCTAssertEqual(rows(usedBytes: nil, totalBytes: nil).filter(\.isStated).map(\.id), [])
    }

    func testAReadVolumeStatesEveryRow() {
        XCTAssertEqual(rows().filter(\.isStated).map(\.id), RingLegend.Layer.allCases)
    }

    func testTheSoapSaysNothingWhileItIsTravelling() {
        let scanning = rows(isScanning: true)

        XCTAssertEqual(scanning.filter(\.isStated).map(\.id), [.free, .used])
    }

    func testTheFillIsTheFractionTheRingIsDrawnFrom() {
        for (used, total) in [(0, 1_000), (1, 1_000), (600, 1_000), (1_000, 1_000)] {
            let readout = DiskRing.Readout(
                usedBytes: Int64(used),
                totalBytes: Int64(total),
                reclaimable: .zero
            )

            XCTAssertEqual(
                RingLegend.fillPercentage(used: Int64(used), total: Int64(total)),
                Int((readout.usedFraction * 100).rounded()),
                "\(used) of \(total)"
            )
        }
    }

    func testAVolumeWithNoCapacityIsNotDividedBy() {
        XCTAssertEqual(RingLegend.fillPercentage(used: 5, total: 0), 0)
    }
}
