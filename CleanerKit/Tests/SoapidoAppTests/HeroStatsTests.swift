import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class HeroStatsTests: XCTestCase {
    private func lines(
        scanStatus: ScanStatus,
        selected: Int64 = 1_000,
        unselected: Int64 = 2_000,
        unavailable: Int64 = 0,
        otherVolumes: Int64 = 0
    ) -> [HeroStat] {
        HeroStats.lines(
            scanStatus: scanStatus,
            selected: EstimateTotal(bytes: selected, isLowerBound: false),
            unselected: EstimateTotal(bytes: unselected, isLowerBound: false),
            unavailable: EstimateTotal(bytes: unavailable, isLowerBound: false),
            otherVolumes: EstimateTotal(bytes: otherVolumes, isLowerBound: false)
        )
    }

    func testTheSameLinesAreLaidOutBeforeDuringAndAfterAScan() {
        let states: [[HeroStat]] = [
            lines(scanStatus: .notScannedYet),
            lines(scanStatus: .scanning),
            lines(scanStatus: .complete),
            lines(scanStatus: .complete, unavailable: 5, otherVolumes: 7)
        ]

        for state in states {
            XCTAssertEqual(state.map(\.id), HeroStat.Kind.allCases)
        }
    }

    func testNothingIsStatedBeforeTheFirstScan() {
        XCTAssertEqual(lines(scanStatus: .notScannedYet).filter(\.isStated).count, 0)
    }

    func testNothingIsStatedWhileAScanHasMeasuredNothingYet() {
        let lines = lines(scanStatus: .scanning, selected: 0, unselected: 0)

        XCTAssertEqual(lines.filter(\.isStated).count, 0)
    }

    func testARunningScanStatesWhatItHasMeasuredSoFar() {
        let lines = lines(scanStatus: .scanning, selected: 1_000, unselected: 0)

        XCTAssertEqual(lines.filter(\.isStated).map(\.id), [.selected])
    }

    func testAFinishedScanStatesAZeroItActuallyMeasured() {
        let lines = lines(scanStatus: .complete, selected: 0, unselected: 0)

        XCTAssertEqual(lines.filter(\.isStated).map(\.id), [.selected, .unselected])
    }

    func testTheButtonCarriesNoFigureUntilTheScanHasFinished() {
        let selected = EstimateTotal(bytes: 0, isLowerBound: false)

        XCTAssertNil(HeroStats.cleanupFigure(scanStatus: .notScannedYet, selected: selected))
        XCTAssertNil(HeroStats.cleanupFigure(scanStatus: .scanning, selected: selected))
        XCTAssertEqual(
            HeroStats.cleanupFigure(scanStatus: .complete, selected: selected),
            selected
        )
    }

    func testAnExceptionIsStatedOnlyWhenThereIsOne() {
        let quiet = lines(scanStatus: .complete)
        XCTAssertEqual(quiet.filter(\.isStated).map(\.id), [.selected, .unselected])

        let loud = lines(scanStatus: .complete, unavailable: 5, otherVolumes: 7)
        XCTAssertEqual(loud.filter(\.isStated).count, 4)
    }
}

@MainActor
final class ScanFeedTests: XCTestCase {
    func testTheFeedKeepsItsRoomWhetherOrNotAScanIsRunning() {
        let running = ScanFeed(lines: [], isOpen: true)
        let stopped = ScanFeed(lines: [], isOpen: false)

        XCTAssertEqual(running.height, stopped.height)
        XCTAssertGreaterThan(stopped.height, 0)
    }
}
