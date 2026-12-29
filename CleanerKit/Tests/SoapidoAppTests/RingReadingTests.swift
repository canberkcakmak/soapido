import XCTest
@testable import SoapidoApp

@MainActor
final class RingReadingTests: XCTestCase {
    func testTheSoapRestsOnTheHeadOfTheArc() {
        let placement = RingCapsulePlacement.resting(head: 0.6)

        XCTAssertEqual(placement.start + placement.sweep, 0.6, accuracy: 1e-9)
    }

    func testTheSoapIsOneSizeWhereverItIs() {
        let restingSizes = [0.05, 0.3, 0.6, 1.0].map { RingCapsulePlacement.resting(head: $0).sweep }

        XCTAssertEqual(Set(restingSizes), [RingCapsulePlacement.travelling.sweep])
    }

    func testAStepTooShortToSeeIsNotAnimated() {
        XCTAssertFalse(RingReading.shows(0.0005, on: 220))
        XCTAssertFalse(RingReading.shows(-0.001, on: 220))
        XCTAssertTrue(RingReading.shows(0.01, on: 220))
        XCTAssertTrue(RingReading.shows(-0.75, on: 220))
    }

    func testAnUnreadVolumeLeavesNoSoapOnTheRing() {
        let placement = RingCapsulePlacement.resting(head: 0)

        XCTAssertEqual(placement.sweep, 0)
    }

    func testLandingAlwaysCarriesOnForwards() {
        for target in stride(from: 0.0, to: 1.0, by: 0.05) {
            let arrival = RingCapsulePlacement.arrival(from: 3.7, to: target)

            XCTAssertGreaterThanOrEqual(arrival, 3.7)
            XCTAssertLessThan(arrival, 4.7)
            XCTAssertEqual(arrival.truncatingRemainder(dividingBy: 1), target, accuracy: 1e-9)
        }
    }

    func testLandingCoversLessThanOneTurn() {
        XCTAssertEqual(RingCapsulePlacement.arrival(from: 3.9, to: 0.1), 4.1, accuracy: 1e-9)
        XCTAssertEqual(RingCapsulePlacement.arrival(from: 3.1, to: 0.9), 3.9, accuracy: 1e-9)
    }

    func testTheCountOfTurnsIsDroppedWhereItCannotBeSeen() {
        for turns in [0.0, 0.25, 3.25, 1000.25, -0.75, -12.5] {
            let normalised = RingCapsulePlacement.normalised(turns)

            XCTAssertGreaterThanOrEqual(normalised, 0, "\(turns)")
            XCTAssertLessThan(normalised, 1, "\(turns)")
            let dropped = turns - normalised
            XCTAssertEqual(dropped, dropped.rounded(), accuracy: 1e-9, "\(turns)")
        }
    }

    func testANudgeAtRestTakesTheShortWayRound() {
        XCTAssertEqual(RingCapsulePlacement.adjustment(from: 3.9, to: 0.85), 3.85, accuracy: 1e-9)
        XCTAssertEqual(RingCapsulePlacement.adjustment(from: 3.05, to: 0.95), 2.95, accuracy: 1e-9)
    }

    func testANudgeNeverTravelsMoreThanHalfATurn() {
        for target in stride(from: 0.0, to: 1.0, by: 0.05) {
            let adjustment = RingCapsulePlacement.adjustment(from: 3.7, to: target)

            XCTAssertLessThanOrEqual(abs(adjustment - 3.7), 0.5 + 1e-9)
            let landed = adjustment.truncatingRemainder(dividingBy: 1)
            XCTAssertEqual(landed < 0 ? landed + 1 : landed, target, accuracy: 1e-9)
        }
    }

    func testTheArcGathersOntoTheSoapItEndsUnder() {
        let resting = RingTrace.laidOut(to: 0.6)
        let gathered = RingTrace.gathered(at: 0.6)

        XCTAssertEqual(resting.end, gathered.end)
        XCTAssertEqual(gathered.start, resting.end)
        XCTAssertEqual(gathered.start, gathered.end)
    }

    func testNothingMeasuredDrawsNoArcAtAll() {
        XCTAssertFalse(RingTrace.blank.isOnRing)
        XCTAssertEqual(RingTrace.blank.start, RingTrace.blank.end)
    }

    func testTheGatheredArcLeavesTheRingWithTheCapsule() {
        let gathered = RingTrace.gathered(at: 0.6)

        XCTAssertTrue(gathered.isOnRing)
        XCTAssertEqual(gathered.start, gathered.end)
        XCTAssertFalse(RingTrace.departed.isOnRing)
    }

    func testTheArcArrivingIsOnTheRingFromItsFirstFrame() {
        let departure = SuspendingClock().now
        let layDown = RingLayDown.arriving(to: 0.6, over: 0.25, from: departure)

        XCTAssertTrue(layDown.trace(at: departure).isOnRing)
        XCTAssertTrue(
            layDown.trace(at: departure.advanced(by: .seconds(layDown.duration))).isOnRing
        )
    }

    func testTheArcIsLaidOutHeadFirstFromTwelveOClock() {
        let departure = SuspendingClock().now
        let layDown = RingLayDown.arriving(to: 0.6, over: 0.25, from: departure)

        var previous = -1.0
        for part in stride(from: 0.0, through: 1.0, by: 0.1) {
            let trace = layDown.trace(
                at: departure.advanced(by: .seconds(layDown.duration * part))
            )
            XCTAssertEqual(trace.start, 0, "\(part) through")
            XCTAssertGreaterThan(trace.end, previous, "\(part) through")
            previous = trace.end
        }
        XCTAssertEqual(layDown.trace(at: departure).end, 0, accuracy: 1e-9)
        XCTAssertEqual(
            layDown.trace(at: departure.advanced(by: .seconds(layDown.duration))).end,
            0.6,
            accuracy: 1e-9
        )
    }

    func testTheArcStopsWhereTheSoapIs() {
        let departure = SuspendingClock().now
        let layDown = RingLayDown.arriving(to: 0.6, over: 0.25, from: departure)

        let late = layDown.trace(at: departure.advanced(by: .seconds(layDown.duration * 4)))

        XCTAssertEqual(late.end, 0.6, accuracy: 1e-9)
    }

    func testTheArcIsTimedByTheCapsulesOwnLanding() {
        let departure = SuspendingClock().now

        for distance in [0.05, 0.25, 0.5, 0.95] {
            let layDown = RingLayDown.arriving(to: 0.4, over: distance, from: departure)

            XCTAssertEqual(layDown.duration, Brand.landingDuration(turns: distance), accuracy: 1e-9)
        }
    }
}
