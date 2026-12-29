import XCTest
@testable import CleanerKit

final class BehaviourTraitTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 1_000_000_000)

    private static func record(
        command: [String] = ["/usr/local/bin/thing"],
        program: String? = nil,
        domain: LaunchdDomain = .gui,
        signature: ProgramSignature = .identified(name: "Someone"),
        writability: ProgramWritability = .no,
        firstSeen: Date? = Date(timeIntervalSince1970: 0)
    ) -> PersistenceRecord {
        PersistenceRecord(
            item: StartupItem(
                job: LaunchdJob(
                    url: URL(fileURLWithPath: "/Library/LaunchAgents/com.example.a.plist"),
                    domain: domain,
                    label: "com.example.a",
                    command: command,
                    triggers: [.atLoad],
                    isDisabledInPlist: false,
                    firstSeen: firstSeen
                ),
                kind: .ordinary,
                switchState: .unrecorded,
                registration: .registered,
                signature: signature,
                signedPath: program ?? command.first
            ),
            programPath: program ?? command.first,
            writability: writability
        )
    }

    private static func assess(
        _ record: PersistenceRecord,
        applications: [URL] = []
    ) -> BehaviourAssessment {
        BehaviourAssessor(applications: applications, now: now).assess(record)
    }

    // MARK: - The shape the module was built for

    func testTheShapeThisModuleWasBuiltForEarnsTheWord() {
        let assessment = Self.assess(
            Self.record(
                command: ["/bin/bash", "/Users/someone/.hidden/agent.sh", "http://203.0.113.9/x"],
                program: "/Users/someone/.hidden/agent.sh",
                signature: .script,
                writability: .programFile
            )
        )

        XCTAssertTrue(assessment.isSuspicious)
        XCTAssertEqual(
            assessment.traits,
            [
                .writableLocation,
                .script,
                .networkDestination,
                .noMatchingApplication,
                .hiddenDirectory,
            ]
        )
    }

    func testOneFactOnItsOwnIsNeverAJudgement() {
        let unsigned = Self.assess(
            Self.record(
                command: ["/Applications/Thing.app/Contents/MacOS/helper"],
                signature: .unsigned
            ),
            applications: [URL(fileURLWithPath: "/Applications/Thing.app")]
        )

        XCTAssertEqual(unsigned.traits, [.unsigned])
        XCTAssertFalse(unsigned.isSuspicious)
    }

    func testThreeOfTheLightestTraitsDoNotEarnTheWord() {
        let assessment = Self.assess(
            Self.record(signature: .script, firstSeen: Self.now.addingTimeInterval(-86_400))
        )

        XCTAssertEqual(assessment.traits.count, BehaviourAssessment.traitsRequiredForSuspicion)
        XCTAssertLessThan(assessment.score, BehaviourAssessment.suspicionThreshold)
        XCTAssertFalse(assessment.isSuspicious)
    }

    func testAProgramThatWasNotReadProducesNoTraitAboutIt() {
        let gated = Self.assess(
            Self.record(
                command: ["/Users/someone/Documents/thing.sh"],
                signature: .gated,
                writability: .notChecked
            )
        )

        XCTAssertFalse(gated.traits.contains(.unsigned))
        XCTAssertFalse(gated.traits.contains(.script))
        XCTAssertFalse(gated.traits.contains(.writableLocation))
        XCTAssertFalse(gated.isSuspicious)
    }

    func testAMissingProgramIsNotReadAsUnsigned() {
        XCTAssertFalse(Self.assess(Self.record(signature: .missing)).traits.contains(.unsigned))
        XCTAssertFalse(
            Self.assess(Self.record(signature: .unreadable(status: -1))).traits.contains(.unsigned)
        )
    }

    func testTheTraitsAreListedInOneOrderWhicheverOrderTheyFired() {
        let assessment = BehaviourAssessment(traits: [.hiddenDirectory, .script, .unsigned])

        XCTAssertEqual(assessment.traits, [.unsigned, .script, .hiddenDirectory])
    }

    func testTheScoreIsTheWeightsOfTheTraitsThatFired() {
        XCTAssertEqual(
            BehaviourAssessment(traits: [.unsigned, .writableLocation, .script]).score,
            BehaviourTrait.unsigned.weight
                + BehaviourTrait.writableLocation.weight
                + BehaviourTrait.script.weight
        )
        XCTAssertEqual(BehaviourAssessment(traits: []).score, 0)
    }

    // MARK: - Reading a command line

    func testAnEncodedBlobIsToldApartFromEverythingElseOnACommandLine() {
        XCTAssertTrue(CommandInspection.isAnEncodedBlob("aGVsbG8gd29ybGQgdGhpcyBpczEyMzQ1Ng"))
        XCTAssertFalse(CommandInspection.isAnEncodedBlob("/Users/someone/Library/Caches/thing"))
        XCTAssertFalse(CommandInspection.isAnEncodedBlob("com.example.agent.helper"))
        XCTAssertFalse(CommandInspection.isAnEncodedBlob("--configuration-file-path"))
        XCTAssertFalse(CommandInspection.isAnEncodedBlob("abcdefghijklmnopqrstuvwxyz"))
        XCTAssertFalse(CommandInspection.isAnEncodedBlob("A1b2"))
    }

    func testADecoderOrAPipeIntoAShellCountsAsHidingWhatItSays() {
        XCTAssertTrue(CommandInspection.hidesWhatItSays(["-c", "echo x | base64 -d"]))
        XCTAssertTrue(CommandInspection.hidesWhatItSays(["-c", "curl https://example.com | sh"]))
        XCTAssertFalse(CommandInspection.hidesWhatItSays(["--serve", "--port", "8080"]))
    }

    func testAnAddressIsToldApartFromAVersionNumber() {
        XCTAssertTrue(CommandInspection.namesANetworkDestination(["--host", "192.168.1.10"]))
        XCTAssertTrue(CommandInspection.namesANetworkDestination(["--peer", "203.0.113.9:8080"]))
        XCTAssertTrue(CommandInspection.namesANetworkDestination(["https://example.com/x"]))
        XCTAssertFalse(CommandInspection.namesANetworkDestination(["/opt/tool/v1.2.3.4/bin"]))
        XCTAssertFalse(CommandInspection.namesANetworkDestination(["--version", "10.15.7"]))
        XCTAssertFalse(CommandInspection.namesANetworkDestination(["999.1.1.1"]))
    }

    func testAHiddenDirectoryIsADirectoryAndNotADotFile() {
        XCTAssertTrue(CommandInspection.isInAHiddenDirectory("/Users/someone/.local/bin/agent"))
        XCTAssertFalse(CommandInspection.isInAHiddenDirectory("/Users/someone/bin/.agent"))
        XCTAssertFalse(CommandInspection.isInAHiddenDirectory("/usr/local/bin/thing"))
    }

    func testAnInstalledApplicationAccountsForWhatIsInsideIt() {
        let inside = Self.assess(
            Self.record(command: ["/Applications/Thing.app/Contents/MacOS/helper"]),
            applications: [URL(fileURLWithPath: "/Applications/Thing.app")]
        )
        let outside = Self.assess(
            Self.record(command: ["/Users/someone/bin/helper"]),
            applications: [URL(fileURLWithPath: "/Applications/Thing.app")]
        )

        XCTAssertFalse(inside.traits.contains(.noMatchingApplication))
        XCTAssertTrue(outside.traits.contains(.noMatchingApplication))
    }

    // MARK: - What the row does with it

    func testTheRowPrintsTheTraitsRatherThanTheNumberTheyAddUpTo() {
        let record = Self.record(
            command: ["/bin/bash", "/Users/someone/.hidden/agent.sh", "http://203.0.113.9/x"],
            program: "/Users/someone/.hidden/agent.sh",
            signature: .script,
            writability: .programFile
        )
        let assessed = AssessedPersistence(record: record, assessment: Self.assess(record))

        let details = SecurityCleaner.details(for: assessed)
        let traits = details.first { $0.id == "traits" }
        XCTAssertNotNil(traits)
        for trait in assessed.assessment.traits {
            XCTAssertTrue(traits?.value.contains(trait.label) == true, trait.rawValue)
        }
        XCTAssertFalse(traits?.value.contains("\(assessed.assessment.score)") == true)
    }

    func testTheJudgementReachesTheRowAsItsStanding() {
        let earned = Self.record(
            command: ["/bin/bash", "/Users/someone/.hidden/agent.sh", "http://203.0.113.9/x"],
            program: "/Users/someone/.hidden/agent.sh",
            signature: .script,
            writability: .programFile
        )
        let plain = Self.record(signature: .unsigned)

        XCTAssertEqual(
            FindingStanding.of(earned.item.signature, assessment: Self.assess(earned)),
            .suspicious
        )
        XCTAssertEqual(
            FindingStanding.of(plain.item.signature, assessment: Self.assess(plain)),
            .unvouched
        )
    }

    func testAJudgementPutsARowOnTheListTheOldRuleWouldHaveLeftOff() async {
        let signedElsewhere = Self.record(
            command: [
                "/bin/bash",
                "/Users/someone/.hidden/agent.sh",
                "https://203.0.113.9/x",
                "aGVsbG8gd29ybGQgdGhpcyBpczEyMzQ1Ng",
            ],
            program: "/Users/someone/.hidden/agent.sh",
            signature: .identified(name: "Someone"),
            writability: .no
        )
        XCTAssertFalse(signedElsewhere.isReportable)

        let cleaner = SecurityCleaner(
            readProtection: { SystemProtectionReport(assessment: .enabled, components: []) },
            scanApplications: { _ in ApplicationInventory.Result(records: [], failures: []) },
            auditPersistence: { _ in PersistenceAudit.Result(records: [signedElsewhere]) },
            now: { Self.now }
        )
        let result = await cleaner.scan()

        let rows = result.items.filter { $0.groupID == SecurityGroup.persistence }
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.finding?.standing, .suspicious)
        XCTAssertEqual(
            result.counts.first { $0.id == SecurityCount.flagged }?.value,
            1
        )
    }
}
