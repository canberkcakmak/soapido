import CleanerKit
import XCTest
@testable import SoapidoApp

final class StartupRowFactsTests: XCTestCase {
    private static let details = [
        CleanupDetail(id: "state", label: "State", value: "On"),
        CleanupDetail(id: "runs", label: "Runs", value: "/usr/local/bin/thing --flag"),
        CleanupDetail(id: "when", label: "When", value: "At login"),
        CleanupDetail(id: "first-seen", label: "First seen", value: "12 Jun 2026"),
        CleanupDetail(id: "signature", label: "Signature", value: "Someone"),
        CleanupDetail(id: "registration", label: "System Settings", value: "Listed there"),
    ]

    func testWhatItRunsIsLiftedOutOfTheList() {
        let facts = StartupRowFacts.of(Self.details, hasSwitch: true)

        XCTAssertEqual(facts.runs?.value, "/usr/local/bin/thing --flag")
        XCTAssertFalse(facts.rest.contains { $0.id == "runs" })
        XCTAssertFalse(facts.strip.contains { $0.id == "runs" })
    }

    func testTheStripIsWhenItRunsAndWhenItTurnedUp() {
        let facts = StartupRowFacts.of(Self.details, hasSwitch: true)

        XCTAssertEqual(facts.strip.map(\.id), ["when", "first-seen"])
        XCTAssertFalse(facts.rest.contains { facts.strip.map(\.id).contains($0.id) })
    }

    func testTheTriggerStandsWithoutALabelAndTheDateKeepsOne() {
        let facts = StartupRowFacts.of(Self.details, hasSwitch: true)

        XCTAssertNil(facts.strip.first { $0.id == "when" }?.label)
        XCTAssertEqual(facts.strip.first { $0.id == "first-seen" }?.label, "First seen")
        XCTAssertEqual(facts.strip.first { $0.id == "when" }?.value, "At login")
    }

    func testTheStateIsDroppedWhereTheSwitchCarriesIt() {
        let withSwitch = StartupRowFacts.of(Self.details, hasSwitch: true)
        let without = StartupRowFacts.of(Self.details, hasSwitch: false)

        XCTAssertFalse(withSwitch.rest.contains { $0.id == "state" })
        XCTAssertTrue(without.rest.contains { $0.id == "state" })
    }

    func testEverythingElseKeepsItsPlace() {
        let facts = StartupRowFacts.of(Self.details, hasSwitch: true)

        XCTAssertEqual(facts.rest.map(\.id), ["signature", "registration"])
        let shown = Set(facts.rest.map(\.id))
            .union(facts.strip.map(\.id))
            .union([facts.runs?.id].compactMap { $0 })
        XCTAssertEqual(shown, Set(Self.details.map(\.id)).subtracting(["state"]))
    }

    func testARowWithNothingToSayCarriesNothing() {
        let facts = StartupRowFacts.of([], hasSwitch: true)

        XCTAssertNil(facts.runs)
        XCTAssertEqual(facts.strip, [])
        XCTAssertEqual(facts.rest, [])
    }
}
