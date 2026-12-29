import CleanerKit
import XCTest
@testable import SoapidoApp

final class FoldedRowsTests: XCTestCase {
    private func row(
        _ id: String, megabytes: Int64?, risk: RiskTier = .on, isPartial: Bool = false, warning: String? = nil
    ) -> CleanupItem {
        CleanupItem(
            id: id, groupID: nil, title: id, path: URL(fileURLWithPath: "/tmp/\(id)"), dimension: .disk,
            logicalBytes: 0, reclaimableBytes: megabytes.map { $0 * 1_000_000 }, evidence: .certain, risk: risk,
            method: .trash, reversibility: .trash, warning: warning, preconditions: [], isPartialMeasurement: isPartial
        )
    }

    private func small(_ count: Int) -> [CleanupItem] {
        (0..<count).map { row("small-\($0)", megabytes: 2) }
    }

    func testManySmallRowsAreFoldedAwayFromTheLargeOnes() {
        let rows = FoldedRows([row("large", megabytes: 9_000)] + small(149), folds: true)

        XCTAssertEqual(rows.listed.map(\.id), ["large"])
        XCTAssertEqual(rows.small.count, 149)
    }

    func testAListThatIsShortOrHoldsNothingElseIsLeftAsItIs() {
        XCTAssertEqual(FoldedRows([row("large", megabytes: 9_000)] + small(3), folds: true).listed.count, 4)
        XCTAssertEqual(FoldedRows(small(20), folds: true).listed.count, 20)
        XCTAssertEqual(FoldedRows([row("large", megabytes: 9_000)] + small(20), folds: false).listed.count, 21)
    }

    func testRowsThatNeedReadingAreNeverFolded() {
        let kept = [
            row("locked", megabytes: 1, risk: .locked), row("explains", megabytes: 1, risk: .info),
            row("unmeasured", megabytes: nil), row("partly", megabytes: 1, isPartial: true),
        ]

        let rows = FoldedRows(kept + small(10), folds: true)

        XCTAssertEqual(rows.listed.map(\.id), kept.map(\.id))
        XCTAssertEqual(rows.small.count, 10)
    }

    func testASentenceMostRowsShareIsSaidOnce() {
        func rows(_ count: Int, _ risk: RiskTier, _ warning: String) -> [CleanupItem] {
            (0..<count).map { row("\(warning)-\($0)", megabytes: 100, risk: risk, warning: warning) }
        }

        XCTAssertEqual(SharedWarning.text(of: rows(6, .off, "in use") + rows(4, .off, "downloads again")), "in use")
        XCTAssertNil(SharedWarning.text(of: rows(3, .off, "in use")), "three rows keep their own")
        XCTAssertNil(SharedWarning.text(of: rows(9, .locked, "your own")), "a lock is opened after its own sentence")
        XCTAssertNil(SharedWarning.text(of: rows(9, .on, "fetched again")), "a safe row's sentence is asked for")
    }
}
