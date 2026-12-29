import XCTest
@testable import SoapidoApp

final class FirstRunGateTests: XCTestCase {
    private let defaults = InMemoryDefaults()

    func testExplanationIsShownOnceAndRememberedAcrossInstances() {
        let gate = FirstRunGate(defaults: defaults)
        XCTAssertTrue(gate.shouldShow)

        gate.acknowledge()

        XCTAssertFalse(FirstRunGate(defaults: defaults).shouldShow)
    }

    func testARaisedVersionShowsTheExplanationAgain() {
        defaults.set(FirstRunGate.currentVersion - 1, forKey: FirstRunGate.defaultsKey)

        XCTAssertTrue(FirstRunGate(defaults: defaults).shouldShow)
    }

    func testAcknowledgingWritesTheVersionRatherThanAFlag() {
        FirstRunGate(defaults: defaults).acknowledge()

        XCTAssertEqual(
            defaults.integer(forKey: FirstRunGate.defaultsKey),
            FirstRunGate.currentVersion
        )
    }
}
