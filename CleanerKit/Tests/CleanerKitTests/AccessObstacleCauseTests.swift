import Darwin
import XCTest
@testable import CleanerKit

final class AccessObstacleCauseTests: XCTestCase {
    private func obstacle(_ path: String, errnoValue: Int32?) -> AccessObstacle {
        AccessObstacle(
            url: URL(fileURLWithPath: path),
            root: nil,
            kind: .privacyControl,
            errnoValue: errnoValue
        )
    }

    func testAnErrnoIsReportedAsASentenceRatherThanANumber() throws {
        let reason = try XCTUnwrap(obstacle("/a", errnoValue: EPERM).systemReason)

        XCTAssertFalse(reason.contains("\(EPERM)"), reason)
        XCTAssertNotEqual(reason, "access.cause.denied")
    }

    func testAnUnexpectedCodeStillReadsAsWords() throws {
        let reason = try XCTUnwrap(obstacle("/a", errnoValue: EIO).systemReason)

        XCTAssertTrue(reason.contains(" "), reason)
        XCTAssertFalse(reason.hasSuffix("\(EIO)"), reason)
    }

    func testAPathWithNoCodeCarriesNoSentence() {
        XCTAssertNil(obstacle("/a", errnoValue: nil).systemReason)
    }

    func testOneSharedCauseIsNotWorthPrintingPerRow() {
        let rows = (0..<48).map { obstacle("/a/\($0)", errnoValue: EPERM) }

        XCTAssertFalse(AccessObstacle.causesDiffer(among: rows))
    }

    func testRowsThatFailedDifferentlyAreWorthTellingApart() {
        XCTAssertTrue(AccessObstacle.causesDiffer(among: [
            obstacle("/a", errnoValue: EPERM),
            obstacle("/b", errnoValue: EACCES),
        ]))
        XCTAssertTrue(AccessObstacle.causesDiffer(among: [
            obstacle("/a", errnoValue: EPERM),
            obstacle("/b", errnoValue: nil),
        ]))
    }

    func testASingleRowNeverDisagreesWithItself() {
        XCTAssertFalse(AccessObstacle.causesDiffer(among: [obstacle("/a", errnoValue: EPERM)]))
        XCTAssertFalse(AccessObstacle.causesDiffer(among: []))
    }
}
