import XCTest
@testable import CleanerKit

private final class StubRunner: CommandRunning, @unchecked Sendable {
    private let result: Result<CommandOutput, CommandError>

    init(_ result: Result<CommandOutput, CommandError>) { self.result = result }

    static func standardOutput(_ text: String) -> StubRunner {
        StubRunner(.success(CommandOutput(
            standardOutput: Data(text.utf8),
            standardError: "",
            exitCode: 0
        )))
    }

    func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        try result.get()
    }
}

final class SecurityCleanerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("security-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Builders

    private static func application(
        name: String,
        signature: ProgramSignature = .identified(name: "Developer ID Application: Someone"),
        team: String? = "ABCDE12345",
        notarisation: Notarisation = .notarised,
        provenance: DownloadProvenance = .unrecorded,
        firstSeen: Date? = Date(timeIntervalSince1970: 0)
    ) -> ApplicationRecord {
        ApplicationRecord(
            url: URL(fileURLWithPath: "/Applications/\(name).app"),
            name: name,
            signature: ApplicationSignature(
                signature: signature,
                teamIdentifier: team,
                notarisation: notarisation
            ),
            provenance: provenance,
            firstSeen: firstSeen
        )
    }

    private static func job(
        label: String,
        command: [String] = ["/usr/local/bin/thing"],
        domain: LaunchdDomain = .gui,
        signature: ProgramSignature = .identified(name: "Someone"),
        writability: ProgramWritability = .no,
        firstSeen: Date? = Date(timeIntervalSince1970: 0)
    ) -> PersistenceRecord {
        PersistenceRecord(
            item: StartupItem(
                job: LaunchdJob(
                    url: URL(fileURLWithPath: "/Library/LaunchAgents/\(label).plist"),
                    domain: domain,
                    label: label,
                    command: command,
                    triggers: [.atLoad],
                    isDisabledInPlist: false,
                    firstSeen: firstSeen
                ),
                kind: .ordinary,
                switchState: .unrecorded,
                registration: .registered,
                signature: signature,
                signedPath: command.first
            ),
            programPath: command.first,
            writability: writability
        )
    }

    private static func assessed(
        label: String,
        command: [String] = ["/usr/local/bin/thing"],
        domain: LaunchdDomain = .gui,
        signature: ProgramSignature = .identified(name: "Someone"),
        writability: ProgramWritability = .no,
        firstSeen: Date? = Date(timeIntervalSince1970: 0),
        applications: [URL] = [],
        now: Date = Date(timeIntervalSince1970: 1_000_000_000)
    ) -> AssessedPersistence {
        let record = job(
            label: label,
            command: command,
            domain: domain,
            signature: signature,
            writability: writability,
            firstSeen: firstSeen
        )
        return AssessedPersistence(
            record: record,
            assessment: BehaviourAssessor(applications: applications, now: now).assess(record)
        )
    }

    private func cleaner(
        assessment: AssessmentState = .enabled,
        components: [ProtectionComponent] = [],
        applications: [ApplicationRecord] = [],
        persistence: [PersistenceRecord] = [],
        now: Date = Date(timeIntervalSince1970: 1_000_000_000)
    ) -> SecurityCleaner {
        SecurityCleaner(
            readProtection: {
                SystemProtectionReport(assessment: assessment, components: components)
            },
            scanApplications: { _ in
                ApplicationInventory.Result(records: applications, failures: [])
            },
            auditPersistence: { _ in PersistenceAudit.Result(records: persistence) },
            now: { now }
        )
    }

    private static func rows(_ result: ScanResult, in group: String) -> [CleanupItem] {
        result.items.filter { $0.groupID == group }
    }

    private static func count(_ result: ScanResult, _ id: String) -> Int? {
        result.counts.first { $0.id == id }?.value
    }

    // MARK: - The measurement contract

    func testNoSecurityRowCarriesAByteFigure() async {
        let result = await cleaner(
            applications: [Self.application(name: "Thing", signature: .unsigned)],
            persistence: [Self.job(label: "com.example.a", signature: .unsigned)]
        ).scan()

        XCTAssertFalse(result.items.isEmpty)
        for item in result.items {
            XCTAssertEqual(item.dimension, .security)
            XCTAssertEqual(item.logicalBytes, 0)
            XCTAssertNil(item.reclaimableBytes)
        }
        XCTAssertFalse(ResourceDimension.security.measuresBytes)
    }

    func testNoSecurityRowEverEntersARemovalPlan() async {
        let result = await cleaner(
            applications: [Self.application(name: "Thing", signature: .unsigned)],
            persistence: [Self.job(label: "com.example.a", writability: .programFile)]
        ).scan()

        for item in result.items {
            XCTAssertEqual(item.risk, .info)
            XCTAssertFalse(item.risk.isSelectable)
            XCTAssertFalse(RemovalPlanner.willExecute(item))
            guard case .notRemovable = item.method else {
                return XCTFail("\(item.id) offers a removal")
            }
        }
    }

    // MARK: - What goes on the list

    func testOnlyApplicationsWithSomethingToReportGetARow() async {
        let result = await cleaner(applications: [
            Self.application(
                name: "Store",
                notarisation: .notApplicable,
                provenance: DownloadProvenance(
                    agent: nil,
                    arrivedAt: nil,
                    addresses: [],
                    isQuarantined: false,
                    isFromAppStore: true
                )
            ),
            Self.application(name: "Fine"),
            Self.application(name: "Unsigned", signature: .unsigned, notarisation: .notApplicable),
        ]).scan()

        XCTAssertEqual(
            Self.rows(result, in: SecurityGroup.applications).map(\.title),
            ["Unsigned"]
        )
    }

    func testAnythingThatArrivedRecentlyIsFiledUnderRecentlyAppeared() async {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        let result = await cleaner(
            applications: [
                Self.application(name: "New", firstSeen: now.addingTimeInterval(-3 * 86_400)),
                Self.application(
                    name: "NewAndUnsigned",
                    signature: .unsigned,
                    notarisation: .notApplicable,
                    firstSeen: now.addingTimeInterval(-2 * 86_400)
                ),
                Self.application(name: "Old", signature: .unsigned, notarisation: .notApplicable),
            ],
            persistence: [
                Self.job(label: "com.example.new", firstSeen: now.addingTimeInterval(-86_400)),
            ],
            now: now
        ).scan()

        XCTAssertEqual(
            Self.rows(result, in: SecurityGroup.recent).map(\.title).sorted(),
            ["New", "NewAndUnsigned", "com.example.new"]
        )
        XCTAssertEqual(Self.rows(result, in: SecurityGroup.applications).map(\.title), ["Old"])
        XCTAssertTrue(Self.rows(result, in: SecurityGroup.persistence).isEmpty
            || Self.rows(result, in: SecurityGroup.persistence).allSatisfy { $0.path == nil })
    }

    func testAStartupItemIsReportedWhenItIsUnvouchedOrReplaceable() async {
        let result = await cleaner(persistence: [
            Self.job(label: "com.example.signed"),
            Self.job(label: "com.example.unsigned", signature: .unsigned),
            Self.job(label: "com.example.writable", writability: .enclosingFolder),
        ]).scan()

        XCTAssertEqual(
            Self.rows(result, in: SecurityGroup.persistence).map(\.title).sorted(),
            ["com.example.unsigned", "com.example.writable"]
        )
    }

    func testASectionThatFoundNothingStatesItRatherThanGoingQuiet() async {
        let result = await cleaner().scan()

        for group in [
            SecurityGroup.applications,
            SecurityGroup.persistence,
            SecurityGroup.recent,
        ] {
            let rows = Self.rows(result, in: group)
            XCTAssertEqual(rows.count, 1, group)
            XCTAssertNotNil(rows.first?.displayedWarning, group)
        }
    }

    func testTheListCarriesItsOwnLimits() async {
        let result = await cleaner().scan()

        let notes = Self.rows(result, in: SecurityGroup.notes)
        XCTAssertEqual(
            notes.map(\.id).sorted(),
            [
                "security.note.behaviour",
                "security.note.never-clean",
                "security.note.not-a-scanner",
                "security.note.records",
                "security.note.scope",
            ]
        )
        XCTAssertTrue(notes.allSatisfy { $0.displayedWarning?.isEmpty == false })
    }

    // MARK: - The figures

    func testTheCountsAnswerForEverythingRead() async {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        let result = await cleaner(
            applications: [
                Self.application(name: "Fine"),
                Self.application(name: "Unsigned", signature: .unsigned, notarisation: .notApplicable),
                Self.application(name: "New", firstSeen: now.addingTimeInterval(-86_400)),
            ],
            persistence: [
                Self.job(label: "com.example.signed"),
                Self.job(label: "com.example.unsigned", signature: .unsigned),
            ],
            now: now
        ).scan()

        XCTAssertEqual(Self.count(result, SecurityCount.examined), 5)
        XCTAssertEqual(Self.count(result, SecurityCount.unvouched), 2)
        XCTAssertEqual(Self.count(result, SecurityCount.recent), 1)
    }

    // MARK: - Reading the papers

    func testAFindingIsReadInTheOrderOfWhatItMayClaim() {
        XCTAssertEqual(
            ApplicationFinding.of(Self.application(name: "a", signature: .unsigned)),
            .unsigned
        )
        XCTAssertEqual(
            ApplicationFinding.of(Self.application(name: "a", signature: .adHoc)),
            .anonymous
        )
        XCTAssertEqual(
            ApplicationFinding.of(Self.application(name: "a", signature: .broken(status: -67061))),
            .signatureBroken(status: -67061)
        )
        XCTAssertEqual(
            ApplicationFinding.of(
                Self.application(name: "a", notarisation: .unconfirmed(status: -67054))
            ),
            .contentsAltered(status: -67054)
        )
        XCTAssertEqual(
            ApplicationFinding.of(
                Self.application(name: "a", notarisation: .unconfirmed(status: -67056))
            ),
            .contentsMissing(status: -67056)
        )
        XCTAssertEqual(
            ApplicationFinding.of(Self.application(name: "a", notarisation: .absent)),
            .notarisationAbsent
        )
        XCTAssertEqual(
            ApplicationFinding.of(Self.application(name: "a", notarisation: .revoked)),
            .notarisationRevoked
        )
        XCTAssertEqual(
            ApplicationFinding.of(Self.application(name: "a", signature: .apple, team: nil, notarisation: .notApplicable)),
            .none
        )
    }

    func testAStatusCodeReachesTheSentenceAsItIsWritten() throws {
        let altered = try XCTUnwrap(
            SecurityCleaner.warning(for: .contentsAltered(status: -67054))
        )
        let broken = try XCTUnwrap(
            SecurityCleaner.warning(for: .signatureBroken(status: -67061))
        )

        XCTAssertTrue(altered.contains("-67054"), altered)
        XCTAssertTrue(broken.contains("-67061"), broken)
        XCTAssertTrue(
            Notarisation.unconfirmed(status: -67054).label.contains("-67054"),
            Notarisation.unconfirmed(status: -67054).label
        )
    }

    func testWhatTheSignatureAnsweredDecidesWhichSentenceTheRowCarries() throws {
        let unsigned = try XCTUnwrap(
            SecurityCleaner.warning(for: Self.assessed(label: "a", signature: .unsigned))
        )
        let unreadable = try XCTUnwrap(
            SecurityCleaner.warning(for: Self.assessed(label: "a", signature: .unreadable(status: -1)))
        )
        let missing = try XCTUnwrap(
            SecurityCleaner.warning(for: Self.assessed(label: "a", signature: .missing))
        )

        XCTAssertNotEqual(unsigned, unreadable)
        XCTAssertNotEqual(unsigned, missing)
        XCTAssertNotEqual(unreadable, missing)
        XCTAssertNil(SecurityCleaner.warning(for: Self.assessed(label: "a", signature: .gated)))
    }

    func testAGatedProgramIsNotAFinding() {
        XCTAssertFalse(ProgramSignature.gated.isUnvouched)
        XCTAssertEqual(
            ApplicationFinding.of(Self.application(name: "a", signature: .gated)),
            .none
        )
    }

    // MARK: - Provenance

    func testTheQuarantineRecordYieldsWhoAndWhen() {
        let record = ProvenanceReader.parseQuarantine("01c1;689c9bf9;Brave;1A2B")

        XCTAssertEqual(record.agent, "Brave")
        XCTAssertEqual(record.arrivedAt, Date(timeIntervalSince1970: 0x689c9bf9))
    }

    func testAHalfWrittenQuarantineRecordLosesOnlyTheMissingHalf() {
        XCTAssertNil(ProvenanceReader.parseQuarantine("0081;689c9bf9;;").agent)
        XCTAssertNil(ProvenanceReader.parseQuarantine("0081;;Safari;").arrivedAt)
        XCTAssertEqual(ProvenanceReader.parseQuarantine("0081;;Safari;").agent, "Safari")
        XCTAssertNil(ProvenanceReader.parseQuarantine("").agent)
    }

    func testWhereFromsIsReadAsAPropertyListRatherThanAsText() throws {
        let addresses = ["https://example.com/thing.dmg", "https://example.com/"]
        let data = try PropertyListSerialization.data(
            fromPropertyList: addresses,
            format: .binary,
            options: 0
        )

        XCTAssertEqual(ProvenanceReader.parseWhereFroms(data), addresses)
        XCTAssertEqual(ProvenanceReader.parseWhereFroms(Data("not a plist".utf8)), [])
    }

    func testAnExtendedAttributeIsReadBackFromDisk() throws {
        let file = root.appendingPathComponent("marked")
        try Data("x".utf8).write(to: file)
        let value = "01c1;689c9bf9;Brave;"
        XCTAssertEqual(
            setxattr(file.path, ProvenanceReader.quarantineAttribute, value, value.utf8.count, 0, 0),
            0
        )

        let provenance = ProvenanceReader.read(file)

        XCTAssertTrue(provenance.isQuarantined)
        XCTAssertEqual(provenance.agent, "Brave")
        XCTAssertFalse(provenance.isFromAppStore)
        let unmarked = ProvenanceReader.read(root)
        XCTAssertFalse(unmarked.isQuarantined)
        XCTAssertTrue(unmarked.addresses.isEmpty)
    }

    // MARK: - Who can write the program

    func testWritabilityAnswersForTheFileAndForTheFolderAroundIt() throws {
        let writable = root.appendingPathComponent("writable")
        try Data("x".utf8).write(to: writable)
        XCTAssertEqual(PersistenceAudit.writability(of: writable.path), .programFile)

        let readOnly = root.appendingPathComponent("read-only")
        try Data("x".utf8).write(to: readOnly)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: readOnly.path)
        XCTAssertEqual(PersistenceAudit.writability(of: readOnly.path), .enclosingFolder)

        let sealed = root.appendingPathComponent("sealed")
        try FileManager.default.createDirectory(at: sealed, withIntermediateDirectories: true)
        let inside = sealed.appendingPathComponent("program")
        try Data("x".utf8).write(to: inside)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: inside.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: sealed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sealed.path) }
        XCTAssertEqual(PersistenceAudit.writability(of: inside.path), .no)

        XCTAssertEqual(
            PersistenceAudit.writability(of: root.appendingPathComponent("gone").path),
            .notChecked
        )
    }

    func testAGatedProgramIsNotProbedForWritability() {
        let document = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/soapido-test-never-created.sh")

        XCTAssertEqual(PersistenceAudit.writability(of: document.path), .notChecked)
    }

    func testRootRunningFromAWritablePlaceIsItsOwnFact() {
        let daemon = Self.job(label: "a", domain: .system, writability: .enclosingFolder)
        let agent = Self.job(label: "b", domain: .gui, writability: .enclosingFolder)

        XCTAssertTrue(daemon.runsAsRootFromAWritablePlace)
        XCTAssertFalse(agent.runsAsRootFromAWritablePlace)
        XCTAssertTrue(agent.isReportable)
    }

    // MARK: - What macOS itself is doing

    func testTheAssessmentIsReadFromWhatTheToolActuallySaid() {
        XCTAssertEqual(
            SystemProtectionInventory(
                runner: StubRunner.standardOutput("assessments enabled\n"),
                systemRoot: root
            ).assessment(),
            .enabled
        )
        XCTAssertEqual(
            SystemProtectionInventory(
                runner: StubRunner.standardOutput("assessments disabled\n"),
                systemRoot: root
            ).assessment(),
            .disabled
        )
    }

    func testAnUnrecognisedAnswerIsUnknownRatherThanEnabled() {
        guard case .unknown = SystemProtectionInventory(
            runner: StubRunner.standardOutput("who knows"),
            systemRoot: root
        ).assessment() else { return XCTFail("an unrecognised answer was resolved") }

        guard case .unknown = SystemProtectionInventory(
            runner: StubRunner(.failure(.launchFailed(executable: "spctl", underlying: "no"))),
            systemRoot: root
        ).assessment() else { return XCTFail("a failed command was resolved") }
    }

    func testAComponentReportsTheVersionAndTheDateOfTheFileItReadThemFrom() throws {
        let bundle = root
            .appendingPathComponent(SystemProtectionInventory.coreServices)
            .appendingPathComponent("XProtect.bundle/Contents")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let plist = bundle.appendingPathComponent("Info.plist")
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleShortVersionString": "5358"], format: .xml, options: 0)
            .write(to: plist)

        let components = SystemProtectionInventory(
            runner: StubRunner.standardOutput(""),
            systemRoot: root
        ).components()

        let signatures = try XCTUnwrap(components.first { $0.kind == .signatures })
        XCTAssertTrue(signatures.isInstalled)
        XCTAssertEqual(signatures.version, "5358")
        XCTAssertNotNil(signatures.updatedAt)

        let removalTool = try XCTUnwrap(components.first { $0.kind == .removalTool })
        XCTAssertFalse(removalTool.isInstalled)
        XCTAssertNil(removalTool.version)
    }

    func testTheProtectionRowsAreOneStateAndOneRowPerComponent() async {
        let result = await cleaner(
            assessment: .disabled,
            components: [
                ProtectionComponent(kind: .signatures, isInstalled: true, version: "1", updatedAt: nil),
            ]
        ).scan()

        let rows = Self.rows(result, in: SecurityGroup.protection)
        XCTAssertEqual(
            rows.map(\.id),
            [
                "security.protection.assessment",
                "security.protection.signatures",
                "security.protection.signature-scanner",
            ]
        )
        XCTAssertTrue(rows.allSatisfy { $0.displayedWarning?.isEmpty == false })
    }

    // MARK: - Finding the applications

    func testTheInventoryReachesOneLevelIntoAVendorFolderAndNoFurther() throws {
        let top = root.appendingPathComponent("Top.app")
        let vendor = root.appendingPathComponent("Vendor")
        let inside = vendor.appendingPathComponent("Inside.app")
        let deeper = vendor.appendingPathComponent("More/TooDeep.app")
        for url in [top, inside, deeper] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        let result = ApplicationInventory(
            directories: [root],
            signatureOf: { _, _ in
                ApplicationSignature(signature: .unsigned, teamIdentifier: nil, notarisation: .notApplicable)
            },
            provenanceOf: { _ in .unrecorded }
        ).scan()

        XCTAssertEqual(result.records.map(\.name).sorted(), ["Inside", "Top"])
        XCTAssertEqual(result.failures.count, 0)
    }

    func testAnUnreadableApplicationsFolderIsReportedRatherThanSwallowed() async throws {
        let sealed = root.appendingPathComponent("Sealed")
        try FileManager.default.createDirectory(at: sealed, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sealed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sealed.path) }

        let inventory = ApplicationInventory(
            directories: [sealed],
            signatureOf: { _, _ in
                ApplicationSignature(signature: .unsigned, teamIdentifier: nil, notarisation: .notApplicable)
            },
            provenanceOf: { _ in .unrecorded }
        )
        let failures = inventory.scan().failures
        XCTAssertEqual(failures.map(\.url.path), [sealed.path])

        let cleaner = SecurityCleaner(
            readProtection: { SystemProtectionReport(assessment: .enabled, components: []) },
            scanApplications: { _ in inventory.scan() },
            auditPersistence: { _ in PersistenceAudit.Result(records: []) },
            now: { Date() }
        )
        let result = await cleaner.scan()

        XCTAssertEqual(result.failures.count, 1)
        XCTAssertEqual(result.unreadableFileCount, 1)
        XCTAssertEqual(result.unreadablePaths.map(\.url.path), [sealed.path])
    }

    // MARK: - What each row is evidence about

    func testEachRowNamesWhatItIsEvidenceAbout() async {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        let result = await cleaner(
            components: [
                ProtectionComponent(kind: .signatures, isInstalled: true, version: "1", updatedAt: nil),
            ],
            applications: [Self.application(name: "Thing", signature: .unsigned)],
            persistence: [Self.job(label: "com.example.a", signature: .unsigned)],
            now: now
        ).scan()

        func subject(_ id: String) -> FindingSubject? {
            result.items.first { $0.id == id }?.finding?.subject
        }
        XCTAssertEqual(subject("security.protection.assessment"), .macosSetting)
        XCTAssertEqual(subject("security.protection.signatures"), .macosReading)
        XCTAssertEqual(
            Self.rows(result, in: SecurityGroup.applications).map(\.finding?.subject),
            [.application]
        )
        XCTAssertEqual(
            Self.rows(result, in: SecurityGroup.persistence).map(\.finding?.subject),
            [.startupItem]
        )
        XCTAssertEqual(
            Set(Self.rows(result, in: SecurityGroup.notes).map(\.finding?.subject)),
            [.note]
        )
    }

    func testTheStandingIsWhatThePapersAnswered() async {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        let recent = now.addingTimeInterval(-86_400)
        let result = await cleaner(
            applications: [
                Self.application(name: "Unsigned", signature: .unsigned),
                Self.application(name: "Withdrawn", notarisation: .revoked),
                Self.application(name: "Gated", signature: .gated, firstSeen: recent),
                Self.application(name: "Held", firstSeen: recent),
            ],
            now: now
        ).scan()

        func standing(_ name: String) -> FindingStanding? {
            result.items.first { $0.title == name }?.finding?.standing
        }
        XCTAssertEqual(standing("Unsigned"), .unvouched)
        XCTAssertEqual(standing("Withdrawn"), .withdrawn)
        XCTAssertEqual(standing("Gated"), .notChecked)
        XCTAssertEqual(standing("Held"), .signed)
    }

    func testTheStandingOfAProgramFollowsItsSignature() {
        XCTAssertEqual(FindingStanding.of(.apple), .signed)
        XCTAssertEqual(FindingStanding.of(.identified(name: "Someone")), .signed)
        XCTAssertEqual(FindingStanding.of(.gated), .notChecked)
        XCTAssertEqual(FindingStanding.of(.unsigned), .unvouched)
        XCTAssertEqual(FindingStanding.of(.adHoc), .unvouched)
        XCTAssertEqual(FindingStanding.of(.script), .unvouched)
        XCTAssertEqual(FindingStanding.of(.broken(status: -1)), .unvouched)
        XCTAssertEqual(FindingStanding.of(.missing), .unvouched)
        XCTAssertEqual(FindingStanding.of(.unreadable(status: -1)), .unvouched)
    }

    func testAMissingNotarisationDoesNotUnvouchASignatureThatHolds() {
        XCTAssertEqual(
            FindingStanding.of(.notarisationAbsent, signature: .identified(name: "Someone")),
            .signed
        )
        XCTAssertEqual(
            FindingStanding.of(.contentsAltered(status: -67054), signature: .identified(name: "Someone")),
            .unvouched
        )
    }

    func testAReadingCarriesNoBadge() {
        XCTAssertNil(FindingStanding.stated.label)
        XCTAssertNotNil(FindingStanding.signed.label)
        XCTAssertNotNil(FindingStanding.unvouched.label)
        XCTAssertNotNil(FindingStanding.withdrawn.label)
        XCTAssertNotNil(FindingStanding.notChecked.label)
    }

    // MARK: - The window

    func testRecencyIsThirtyDaysAndAFutureDateIsNotRecent() {
        let now = Date(timeIntervalSince1970: 1_000_000_000)

        XCTAssertTrue(SecurityCatalogue.isRecent(now.addingTimeInterval(-29 * 86_400), now: now))
        XCTAssertFalse(SecurityCatalogue.isRecent(now.addingTimeInterval(-31 * 86_400), now: now))
        XCTAssertFalse(SecurityCatalogue.isRecent(now.addingTimeInterval(86_400), now: now))
        XCTAssertFalse(SecurityCatalogue.isRecent(nil, now: now))
    }
}
