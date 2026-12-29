import XCTest
@testable import CleanerKit

final class WatchDecisionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_760_000_000)

    func testAWatchThatIsOffIsNeverDue() {
        XCTAssertFalse(WatchDecision.isDue(interval: .off, lastLookedAt: nil, now: now))
        XCTAssertFalse(
            WatchDecision.isDue(
                interval: .off,
                lastLookedAt: now.addingTimeInterval(-100 * 86_400),
                now: now
            )
        )
    }

    func testTheFirstLookIsDueImmediately() {
        XCTAssertTrue(WatchDecision.isDue(interval: .daily, lastLookedAt: nil, now: now))
    }

    func testItIsDueOnceTheIntervalHasPassedAndNotBefore() {
        let yesterday = now.addingTimeInterval(-86_400)
        let anHourAgo = now.addingTimeInterval(-3_600)

        XCTAssertTrue(WatchDecision.isDue(interval: .daily, lastLookedAt: yesterday, now: now))
        XCTAssertFalse(WatchDecision.isDue(interval: .daily, lastLookedAt: anHourAgo, now: now))
        XCTAssertFalse(WatchDecision.isDue(interval: .weekly, lastLookedAt: yesterday, now: now))
        XCTAssertTrue(
            WatchDecision.isDue(
                interval: .weekly,
                lastLookedAt: now.addingTimeInterval(-8 * 86_400),
                now: now
            )
        )
    }

    func testNothingIsSaidBelowTheThreshold() {
        XCTAssertFalse(
            WatchDecision.isWorthSaying(
                reclaimableBytes: 4_000_000_000,
                alreadyReportedBytes: 0,
                threshold: .fiveGigabytes
            )
        )
        XCTAssertTrue(
            WatchDecision.isWorthSaying(
                reclaimableBytes: 5_000_000_000,
                alreadyReportedBytes: 0,
                threshold: .fiveGigabytes
            )
        )
    }

    func testTheSamePileIsNotReportedTwice() {
        XCTAssertFalse(
            WatchDecision.isWorthSaying(
                reclaimableBytes: 6_000_000_000,
                alreadyReportedBytes: 6_000_000_000,
                threshold: .oneGigabyte
            )
        )
        XCTAssertTrue(
            WatchDecision.isWorthSaying(
                reclaimableBytes: 7_500_000_000,
                alreadyReportedBytes: 6_000_000_000,
                threshold: .oneGigabyte
            )
        )
    }

    func testAShrunkenPileSaysNothing() {
        XCTAssertFalse(
            WatchDecision.isWorthSaying(
                reclaimableBytes: 100,
                alreadyReportedBytes: 6_000_000_000,
                threshold: .oneGigabyte
            )
        )
    }
}

extension WatchDecisionTests {
    func testWhatWasSaidComesDownWithAPileSomebodyCleaned() {
        XCTAssertEqual(
            WatchDecision.reportedAfterLooking(
                reclaimableBytes: 200_000_000,
                alreadyReportedBytes: 6_000_000_000,
                didSay: false
            ),
            200_000_000
        )
    }

    func testWhatWasSaidIsWhatWasFoundWhenItSpoke() {
        XCTAssertEqual(
            WatchDecision.reportedAfterLooking(
                reclaimableBytes: 7_000_000_000,
                alreadyReportedBytes: 1_000_000_000,
                didSay: true
            ),
            7_000_000_000
        )
    }

    func testAPileThatGrewQuietlyDoesNotRaiseTheMark() {
        XCTAssertEqual(
            WatchDecision.reportedAfterLooking(
                reclaimableBytes: 6_200_000_000,
                alreadyReportedBytes: 6_000_000_000,
                didSay: false
            ),
            6_000_000_000
        )
    }
}
