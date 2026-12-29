import XCTest
@testable import CleanerKit

private func makeItem(
    dimension: ResourceDimension = .disk,
    logicalBytes: Int64 = 1000,
    reclaimableBytes: Int64? = nil,
    risk: RiskTier = .on,
    warning: String? = nil
) -> CleanupItem {
    CleanupItem(
        id: "x",
        groupID: nil,
        title: "Test",
        path: URL(fileURLWithPath: "/tmp/x"),
        dimension: dimension,
        logicalBytes: logicalBytes,
        reclaimableBytes: reclaimableBytes,
        evidence: .certain,
        risk: risk,
        method: .trash,
        reversibility: .trash,
        warning: warning,
        preconditions: []
    )
}

final class CleanupItemTests: XCTestCase {
    func testReclaimableIsUnknownWhenNotMeasured() {
        let item = makeItem()
        XCTAssertNil(item.reclaimableBytes)
        XCTAssertEqual(item.displayedEstimateBytes, nil)
    }

    func testLogicalSizeIsNeverReportedAsTheEstimate() {
        let item = makeItem(logicalBytes: 900_000_000_000, reclaimableBytes: 31_000_000_000)
        XCTAssertEqual(item.displayedEstimateBytes, 31_000_000_000)
    }

    func testAnUnknownRowMakesTheSumALowerBound() {
        let measured = CleanupItem(
            id: "measured",
            groupID: "g",
            title: "measured",
            path: nil,
            dimension: .disk,
            logicalBytes: 1_000,
            reclaimableBytes: 1_000,
            evidence: .certain,
            risk: .on,
            method: .trash,
            reversibility: .trash,
            warning: nil,
            preconditions: []
        )
        let unknown = CleanupItem(
            id: "unknown",
            groupID: "g",
            title: "unknown",
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .on,
            method: .trash,
            reversibility: .trash,
            warning: nil,
            preconditions: []
        )

        XCTAssertEqual([measured].estimateTotal, EstimateTotal(bytes: 1_000, isLowerBound: false))
        XCTAssertEqual(
            [measured, unknown].estimateTotal,
            EstimateTotal(bytes: 1_000, isLowerBound: true)
        )
    }

    func testLockedItemRequiresWarningText() {
        XCTAssertTrue(RiskTier.locked.requiresWarning)
        XCTAssertTrue(RiskTier.off.requiresWarning)
        XCTAssertFalse(RiskTier.on.requiresWarning)
        XCTAssertFalse(RiskTier.info.requiresWarning)
    }

    func testWarningOfARequiringTierReachesTheScreen() {
        for tier in RiskTier.allCases where tier.requiresWarning {
            let item = makeItem(risk: tier, warning: "You lose unsaved work.")
            XCTAssertEqual(item.displayedWarning, "You lose unsaved work.",
                           "\(tier.rawValue) must show its warning")
        }
    }

    func testInformationalNoteStillReachesTheScreen() {
        let item = makeItem(risk: .info, warning: "This is a note.")
        XCTAssertEqual(item.displayedWarning, "This is a note.")
    }

    func testItemsCarryTheDimensionTheirBytesWereMeasuredIn() {
        XCTAssertEqual(makeItem(dimension: .disk).dimension, .disk)
        XCTAssertEqual(makeItem(dimension: .memory).dimension, .memory)
        XCTAssertNotEqual(ResourceDimension.disk, ResourceDimension.memory)
    }
}
