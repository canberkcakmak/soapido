import XCTest
@testable import SoapidoApp

@MainActor
final class RingOrbitTests: XCTestCase {
    private static let lap = 0.08

    func testTheCapsuleIsWhereTheClockSaysItIs() {
        let departure = SuspendingClock().now
        let orbit = RingOrbit(origin: 2.25, departure: departure, turnDuration: Self.lap)

        XCTAssertEqual(orbit.turns(at: departure), 2.25, accuracy: 1e-9)
        XCTAssertEqual(
            orbit.turns(at: departure.advanced(by: .seconds(Self.lap * 3))),
            5.25,
            accuracy: 1e-6
        )
    }

    func testTheTravelRunsAtOneLapPerTurnDurationEverywhere() {
        let departure = SuspendingClock().now
        let orbit = RingOrbit(origin: -0.4, departure: departure, turnDuration: Self.lap)

        for part in stride(from: 0.0, through: 6.0, by: 0.25) {
            let instant = departure.advanced(by: .seconds(Self.lap * part))
            XCTAssertEqual(orbit.turns(at: instant), -0.4 + part, accuracy: 1e-6, "\(part) laps in")
        }
    }
}
