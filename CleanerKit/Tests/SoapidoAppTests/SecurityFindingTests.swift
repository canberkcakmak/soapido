import CleanerKit
import XCTest
@testable import SoapidoApp

final class SecurityFindingTests: XCTestCase {
    private static func row(
        subject: FindingSubject,
        standing: FindingStanding = .stated,
        path: URL? = URL(fileURLWithPath: "/Applications/Thing.app"),
        details: [CleanupDetail] = [],
        warning: String? = "what it means",
        reason: String = "why this module does not act"
    ) -> CleanupItem {
        CleanupItem(
            id: "row",
            groupID: SecurityGroup.applications,
            title: "Thing",
            path: path,
            dimension: .security,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: reason),
            reversibility: .full,
            warning: warning,
            preconditions: [],
            details: details,
            finding: Finding(subject: subject, standing: standing)
        )
    }

    // MARK: - Where the person goes to act

    func testAnApplicationSendsTheReaderToTheFileAndNowhereElse() {
        let finding = SecurityFinding.of(
            Self.row(subject: .application),
            canOpenStartupModule: true
        )

        XCTAssertEqual(
            finding.doors,
            [.showInFinder(URL(fileURLWithPath: "/Applications/Thing.app"))]
        )
    }

    func testSomethingThatStartsByItselfSendsTheReaderToTheSwitch() {
        let finding = SecurityFinding.of(
            Self.row(
                subject: .startupItem,
                path: URL(fileURLWithPath: "/Library/LaunchAgents/a.plist")
            ),
            canOpenStartupModule: true
        )

        XCTAssertEqual(
            finding.doors,
            [
                .showInFinder(URL(fileURLWithPath: "/Library/LaunchAgents/a.plist")),
                .startupModule,
            ]
        )
    }

    func testTheSwitchDoorIsNotOfferedWhenThatModuleIsNotInTheScan() {
        let finding = SecurityFinding.of(
            Self.row(
                subject: .startupItem,
                path: URL(fileURLWithPath: "/Library/LaunchAgents/a.plist")
            ),
            canOpenStartupModule: false
        )

        XCTAssertEqual(
            finding.doors,
            [.showInFinder(URL(fileURLWithPath: "/Library/LaunchAgents/a.plist"))]
        )
    }

    func testAMacosSettingSendsTheReaderToSystemSettings() {
        let finding = SecurityFinding.of(
            Self.row(subject: .macosSetting, path: nil),
            canOpenStartupModule: true
        )

        XCTAssertEqual(finding.doors, [.privacySettings])
    }

    func testAReadingAndANoteSendTheReaderNowhere() {
        for subject in [FindingSubject.macosReading, .note] {
            let finding = SecurityFinding.of(
                Self.row(subject: subject, path: nil),
                canOpenStartupModule: true
            )
            XCTAssertEqual(finding.doors, [], String(describing: subject))
        }
    }

    // MARK: - What is known about it

    func testWhereItSitsIsNotPrintedTwice() {
        let finding = SecurityFinding.of(
            Self.row(
                subject: .application,
                details: [
                    CleanupDetail(id: "location", label: "Folder", value: "/Applications"),
                    CleanupDetail(id: "signature", label: "Signature", value: "Someone"),
                ]
            ),
            canOpenStartupModule: true
        )

        XCTAssertEqual(finding.facts.map(\.id), ["signature"])
        XCTAssertNotNil(finding.location)
    }

    func testARowWithNoPathKeepsEveryFactItWasGiven() {
        let finding = SecurityFinding.of(
            Self.row(
                subject: .macosReading,
                path: nil,
                details: [
                    CleanupDetail(id: "location", label: "Folder", value: "/Applications"),
                    CleanupDetail(id: "version", label: "Version", value: "1"),
                ]
            ),
            canOpenStartupModule: true
        )

        XCTAssertEqual(finding.facts.map(\.id), ["location", "version"])
        XCTAssertNil(finding.location)
    }

    // MARK: - The rest of the four parts

    func testAGroupThatAgreesOnWhyNothingIsDoneSaysItOnce() {
        let rows = [
            Self.row(subject: .application, reason: "the row is evidence"),
            Self.row(subject: .application, reason: "the row is evidence"),
        ]

        XCTAssertEqual(SecurityFinding.sharedLimitation(of: rows), "the row is evidence")
    }

    func testAGroupThatDisagreesLeavesEveryRowItsOwnSentence() {
        let rows = [
            Self.row(subject: .application, reason: "the row is evidence"),
            Self.row(subject: .startupItem, reason: "the switch is elsewhere"),
        ]

        XCTAssertNil(SecurityFinding.sharedLimitation(of: rows))
        XCTAssertNil(SecurityFinding.sharedLimitation(of: []))
    }

    func testASingleRowKeepsItsOwnSentence() {
        XCTAssertNil(
            SecurityFinding.sharedLimitation(of: [Self.row(subject: .application)])
        )
    }

    func testWhatItMeansAndWhyNothingIsDoneAboutItComeOffTheRow() {
        let finding = SecurityFinding.of(
            Self.row(subject: .application, standing: .unvouched),
            canOpenStartupModule: true
        )

        XCTAssertEqual(finding.standing, .unvouched)
        XCTAssertEqual(finding.meaning, "what it means")
        XCTAssertEqual(finding.limitation, "why this module does not act")
    }
}
