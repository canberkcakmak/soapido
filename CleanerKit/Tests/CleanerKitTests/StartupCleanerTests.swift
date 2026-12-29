import XCTest
@testable import CleanerKit

private struct StartupFixture {
    let root: URL
    let home: URL

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("startup-\(UUID().uuidString)")
        home = root.appendingPathComponent("Users/test")
        for directory in [
            home.appendingPathComponent("Library/LaunchAgents"),
            root.appendingPathComponent("Library/LaunchAgents"),
            root.appendingPathComponent("Library/LaunchDaemons"),
            LaunchdDisabledList.directory(root: root),
        ] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    func destroy() { try? FileManager.default.removeItem(at: root) }

    enum Place {
        case userAgent
        case systemAgent
        case systemDaemon

        func directory(root: URL, home: URL) -> URL {
            switch self {
            case .userAgent: return home.appendingPathComponent("Library/LaunchAgents")
            case .systemAgent: return root.appendingPathComponent("Library/LaunchAgents")
            case .systemDaemon: return root.appendingPathComponent("Library/LaunchDaemons")
            }
        }
    }

    @discardableResult
    func write(
        _ place: Place,
        label: String?,
        command: [String] = ["/bin/echo"],
        runAtLoad: Bool = true,
        fileName: String? = nil
    ) throws -> URL {
        var entries: [String: Any] = [:]
        if let label { entries["Label"] = label }
        if !command.isEmpty { entries["ProgramArguments"] = command }
        entries["RunAtLoad"] = runAtLoad
        let url = place.directory(root: root, home: home)
            .appendingPathComponent(fileName ?? "\(label ?? "empty").plist")
        let data = try PropertyListSerialization.data(
            fromPropertyList: entries,
            format: .xml,
            options: 0
        )
        try data.write(to: url)
        return url
    }

    func writeRaw(_ place: Place, named name: String, contents: String) throws {
        try contents.write(
            to: place.directory(root: root, home: home).appendingPathComponent(name),
            atomically: true,
            encoding: .utf8
        )
    }

    func writeDisabled(_ table: [String: Bool], domain: LaunchdDomain = .gui) throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: table,
            format: .xml,
            options: 0
        )
        try data.write(to: LaunchdDisabledList.url(for: domain, userID: 501, root: root))
    }

    func cleaner(
        registration: @escaping @Sendable (URL) -> LegacyRegistration = { _ in .unregistered },
        signature: @escaping @Sendable (URL) -> ProgramSignature = { _ in .identified(name: "Test Ltd") },
        crontab: String = ""
    ) -> StartupCleaner {
        let directories = StartupInventory.defaultDirectories(homeDirectory: home, systemRoot: root)
        let root = self.root
        let home = self.home
        return StartupCleaner(
            directories: directories,
            homeDirectory: home,
            systemRoot: root,
            userID: 501,
            readDisabledList: { LaunchdDisabledList.read(userID: 501, root: root) },
            makeInventory: {
                StartupInventory(
                    directories: directories,
                    disabled: $0,
                    registrationOf: registration,
                    signatureOf: signature
                )
            },
            scheduled: ScheduledJobInventory(
                runner: FixedRunner(standardOutput: crontab),
                systemRoot: root
            )
        )
    }
}

private struct FixedRunner: CommandRunning {
    let standardOutput: String

    func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        CommandOutput(standardOutput: Data(standardOutput.utf8), standardError: "", exitCode: 0)
    }
}

final class StartupCleanerTests: XCTestCase {
    private var fixture: StartupFixture!

    override func setUpWithError() throws {
        fixture = try StartupFixture()
    }

    override func tearDownWithError() throws {
        fixture.destroy()
    }

    private func items(_ cleaner: StartupCleaner) async -> [CleanupItem] {
        await cleaner.scan().items
    }

    private func item(_ items: [CleanupItem], titled title: String) throws -> CleanupItem {
        try XCTUnwrap(items.first { $0.title == title }, "no row titled \(title)")
    }

    // MARK: - The dimension

    func testNoStartupRowCarriesAByteFigure() async throws {
        try fixture.write(.userAgent, label: "com.example.agent")

        for row in await items(fixture.cleaner()) {
            XCTAssertEqual(row.dimension, .startup, row.id)
            XCTAssertEqual(row.logicalBytes, 0, row.id)
            XCTAssertNil(row.reclaimableBytes, row.id)
            XCTAssertNil(row.displayedEstimateBytes, row.id)
        }
        XCTAssertFalse(ResourceDimension.startup.measuresBytes)
        XCTAssertTrue(ResourceDimension.disk.measuresBytes)
        XCTAssertTrue(ResourceDimension.memory.measuresBytes)
    }

    func testNoStartupRowEverEntersARemovalPlan() async throws {
        try fixture.write(.userAgent, label: "com.example.agent")
        let rows = await items(fixture.cleaner())

        for row in rows {
            XCTAssertFalse(RemovalPlanner.willExecute(row), row.id)
        }
        let plan = RemovalPlanner.plan(
            items: rows,
            selectedIDs: Set(rows.map(\.id)),
            volumeURL: fixture.home
        )
        XCTAssertEqual(plan.executable.count, 0)
        XCTAssertEqual(plan.estimatedBytes.bytes, 0)
    }

    // MARK: - What the row answers

    func testARowSaysWhatItRunsWhenItAppearedAndWhoSignedIt() async throws {
        try fixture.write(
            .userAgent,
            label: "com.example.agent",
            command: ["/bin/bash", "/opt/example/run.sh"]
        )

        let row = try item(await items(fixture.cleaner()), titled: "com.example.agent")
        let details = Dictionary(uniqueKeysWithValues: row.details.map { ($0.id, $0.value) })

        XCTAssertEqual(details["runs"], "/bin/bash /opt/example/run.sh")
        XCTAssertEqual(details["signature"], "Test Ltd")
        XCTAssertNotNil(details["when"])
        XCTAssertNotNil(details["first-seen"])
        XCTAssertNotNil(details["state"])
    }

    func testASwitchableRowCarriesTheLabelAndDomainTheSwitchNeeds() async throws {
        try fixture.write(.userAgent, label: "com.example.agent")

        let row = try item(await items(fixture.cleaner()), titled: "com.example.agent")

        guard case .startupSwitch(let label, let domain, let isOn) = row.method else {
            return XCTFail("expected a switch, got \(row.method)")
        }
        XCTAssertEqual(label, "com.example.agent")
        XCTAssertEqual(domain, .gui)
        XCTAssertTrue(isOn)
        XCTAssertEqual(row.risk, .off)
        XCTAssertEqual(row.reversibility, .full)
    }

    func testAnItemLaunchdHasSwitchedOffReadsAsOff() async throws {
        try fixture.write(.userAgent, label: "com.example.agent")
        try fixture.writeDisabled(["com.example.agent": true])

        let row = try item(await items(fixture.cleaner()), titled: "com.example.agent")

        guard case .startupSwitch(_, _, let isOn) = row.method else {
            return XCTFail("expected a switch, got \(row.method)")
        }
        XCTAssertFalse(isOn)
    }

    // MARK: - Protected items

    func testACriticalAppleLabelIsListedAndHasNoSwitch() async throws {
        try fixture.write(.userAgent, label: "com.apple.Dock.agent")

        let row = try item(await items(fixture.cleaner()), titled: "com.apple.Dock.agent")

        XCTAssertEqual(row.risk, .info)
        guard case .notRemovable = row.method else {
            return XCTFail("a critical label must have no switch, got \(row.method)")
        }
        XCTAssertNotNil(row.warning)
    }

    func testASecurityOrVpnItemIsLockedAndSaysWhatIsLost() async throws {
        try fixture.write(.userAgent, label: "com.kaspersky.ksec.loginitem")
        try fixture.write(.userAgent, label: "io.tailscale.ipn.macsys.network-extension")

        let rows = await items(fixture.cleaner())

        for title in ["com.kaspersky.ksec.loginitem", "io.tailscale.ipn.macsys.network-extension"] {
            let row = try item(rows, titled: title)
            XCTAssertEqual(row.risk, .locked, title)
            XCTAssertNotNil(row.warning, title)
            guard case .startupSwitch = row.method else {
                return XCTFail("a locked row still has a switch behind its gate: \(title)")
            }
        }
    }

    func testASystemDaemonIsExplainedRatherThanOffered() async throws {
        try fixture.write(.systemDaemon, label: "com.docker.vmnetd")

        let row = try item(await items(fixture.cleaner()), titled: "com.docker.vmnetd")

        XCTAssertEqual(row.risk, .info)
        XCTAssertEqual(row.groupID, StartupGroup.machine)
        guard case .notRemovable = row.method else {
            return XCTFail("expected no switch, got \(row.method)")
        }
    }

    func testAnAppleLabelCanBeSwitchedBackOnButNeverOff() async throws {
        try fixture.write(.userAgent, label: "com.apple.Siri.agent")
        try fixture.writeDisabled(["com.apple.Siri.agent": true])

        let switchedOff = try item(await items(fixture.cleaner()), titled: "com.apple.Siri.agent")
        XCTAssertEqual(switchedOff.risk, .off)
        guard case .startupSwitch(_, _, let isOn) = switchedOff.method else {
            return XCTFail("expected a switch back on, got \(switchedOff.method)")
        }
        XCTAssertFalse(isOn)

        try fixture.writeDisabled(["com.apple.Siri.agent": false])
        let switchedOn = try item(await items(fixture.cleaner()), titled: "com.apple.Siri.agent")
        XCTAssertEqual(switchedOn.risk, .info)
        guard case .notRemovable = switchedOn.method else {
            return XCTFail("an Apple label may not be switched off, got \(switchedOn.method)")
        }
    }

    func testALabelWithNoFileThatIsSwitchedOffCanStillBeSwitchedBackOn() async throws {
        try fixture.writeDisabled(["com.spotify.client.startuphelper": true])

        let row = try item(
            await items(fixture.cleaner()),
            titled: "com.spotify.client.startuphelper"
        )

        XCTAssertEqual(row.risk, .off)
        guard case .startupSwitch(let label, let domain, let isOn) = row.method else {
            return XCTFail("expected a switch, got \(row.method)")
        }
        XCTAssertEqual(label, "com.spotify.client.startuphelper")
        XCTAssertEqual(domain, .gui)
        XCTAssertFalse(isOn)
    }

    func testALabelWithNoFileThatIsNotSwitchedOffIsNotListed() async throws {
        try fixture.writeDisabled(["com.claudeprobe.doesnotexist.test": false])

        let rows = await items(fixture.cleaner())

        XCTAssertFalse(rows.contains { $0.title == "com.claudeprobe.doesnotexist.test" })
    }

    // MARK: - Danger map 30

    func testTheSettingsDisagreementIsWarnedAboutOnlyWhereItIsTrue() async throws {
        try fixture.write(.userAgent, label: "com.example.registered")
        try fixture.write(.userAgent, label: "com.example.unregistered")

        let rows = await items(
            fixture.cleaner(registration: { url in
                url.lastPathComponent.contains("com.example.registered")
                    ? .registered
                    : .unregistered
            })
        )

        let registered = try item(rows, titled: "com.example.registered")
        let unregistered = try item(rows, titled: "com.example.unregistered")
        let sentence = L("startup.warning.settings_disagree")

        XCTAssertTrue(registered.warning?.contains(sentence) ?? false)
        XCTAssertFalse(unregistered.warning?.contains(sentence) ?? true)
    }

    func testTheOneSessionCaveatAppearsOnlyForAMachineWideFile() async throws {
        try fixture.write(.userAgent, label: "com.example.mine")
        try fixture.write(.systemAgent, label: "com.example.shared")

        let rows = await items(fixture.cleaner())
        let sentence = L("startup.warning.this_session_only")

        XCTAssertFalse(try item(rows, titled: "com.example.mine").warning?.contains(sentence) ?? true)
        XCTAssertTrue(try item(rows, titled: "com.example.shared").warning?.contains(sentence) ?? false)
    }

    // MARK: - Leftovers

    func testAnEmptyPlistIsALeftoverWithNoSwitch() async throws {
        try fixture.write(.userAgent, label: nil, command: [], fileName: "com.google.keystone.agent.plist")

        let row = try item(await items(fixture.cleaner()), titled: "com.google.keystone.agent.plist")

        XCTAssertEqual(row.groupID, StartupGroup.leftovers)
        XCTAssertEqual(row.risk, .info)
        guard case .notRemovable = row.method else {
            return XCTFail("expected no switch, got \(row.method)")
        }
    }

    func testAnItemWhoseProgramIsGoneIsALeftover() async throws {
        try fixture.write(
            .userAgent,
            label: "com.anthropic.helper",
            command: ["/opt/removed/helper"]
        )

        let row = try item(
            await items(fixture.cleaner(signature: { _ in .missing })),
            titled: "com.anthropic.helper"
        )

        XCTAssertEqual(row.groupID, StartupGroup.leftovers)
    }

    func testASystemDomainLabelWithNoFileIsExplainedRatherThanOffered() async throws {
        try fixture.writeDisabled(["com.apple.ftpd": true], domain: .system)

        let row = try item(await items(fixture.cleaner()), titled: "com.apple.ftpd")

        XCTAssertEqual(row.risk, .info)
        XCTAssertEqual(row.groupID, StartupGroup.machine)
        guard case .notRemovable(let reason) = row.method else {
            return XCTFail("expected no switch, got \(row.method)")
        }
        XCTAssertEqual(reason, L("startup.reason.administrator"))
        XCTAssertEqual(row.warning, L("startup.warning.switched_off_locked"))
    }

    func testASecretOnTheCommandLineDoesNotReachTheRow() async throws {
        try fixture.write(
            .userAgent,
            label: "com.example.tunnel",
            command: ["/opt/homebrew/bin/tunnel", "run", "--token", "eyJhIjoiNGZmMzUx"]
        )

        let row = try item(await items(fixture.cleaner()), titled: "com.example.tunnel")
        let runs = try XCTUnwrap(row.details.first { $0.id == "runs" }?.value)

        XCTAssertFalse(runs.contains("eyJhIjoiNGZmMzUx"))
        XCTAssertTrue(runs.contains("--token"))
        XCTAssertTrue(runs.contains("/opt/homebrew/bin/tunnel"))
    }

    func testALeftoverThatDeclaresNothingHasNoStateLine() async throws {
        try fixture.write(.userAgent, label: nil, command: [], fileName: "com.google.keystone.agent.plist")

        let row = try item(await items(fixture.cleaner()), titled: "com.google.keystone.agent.plist")

        XCTAssertNil(row.details.first { $0.id == "state" })
    }

    // MARK: - The other scheduler

    func testCronJobsAreListedAlongsideTheLaunchdItems() async throws {
        let rows = await items(fixture.cleaner(crontab: "17 4 * * * /usr/local/bin/backup\n"))

        let row = try item(rows, titled: "17 4 * * * /usr/local/bin/backup")
        XCTAssertEqual(row.groupID, StartupGroup.scheduled)
        XCTAssertEqual(row.risk, .info)
    }

    func testAnEmptySchedulerStatesThatItWasLookedAt() async throws {
        let rows = await items(fixture.cleaner())

        XCTAssertTrue(rows.contains { $0.id == "startup.scheduled.none" })
    }

    // MARK: - Rows about the list itself

    func testTheScanAlwaysStatesWhatItCannotReach() async throws {
        let ids = await items(fixture.cleaner()).map(\.id)

        XCTAssertTrue(ids.contains("startup.note.beyond-files"))
        XCTAssertTrue(ids.contains("startup.note.not-a-scanner"))
        XCTAssertTrue(ids.contains("startup.note.first-seen"))
    }

    func testADamagedPlistCostsARowAndAnUnreadablePathRatherThanSilence() async throws {
        try fixture.writeRaw(.userAgent, named: "broken.plist", contents: "not a plist")

        let result = await fixture.cleaner().scan()

        XCTAssertEqual(result.unreadablePaths.map(\.url.lastPathComponent), ["broken.plist"])
        XCTAssertEqual(result.unreadableFileCount, 1)
        XCTAssertTrue(result.items.contains { $0.title == "broken.plist" })
    }

    func testAnUnreadableDisabledRecordIsCarriedAsAScanFailure() async throws {
        let url = LaunchdDisabledList.url(for: .gui, userID: 501, root: fixture.root)
        try "not a plist".write(to: url, atomically: true, encoding: .utf8)

        let result = await fixture.cleaner().scan()

        XCTAssertEqual(result.failures.map(\.id), ["startup.failure.disabled-list"])
    }

    // MARK: - Classification

    func testPrefixMatchingStopsAtAComponentBoundary() {
        XCTAssertTrue(StartupCatalogue.isAppleOwned("com.apple.Finder"))
        XCTAssertFalse(StartupCatalogue.isAppleOwned("com.applesauce.agent"))
        XCTAssertTrue(StartupCatalogue.matches("io.tailscale.ipn.macsys", StartupCatalogue.securityPrefixes))
        XCTAssertFalse(StartupCatalogue.matches("io.tailscaled.other", StartupCatalogue.securityPrefixes))
    }

    func testSecurityBeatsEveryOtherClassification() {
        XCTAssertEqual(
            StartupCatalogue.kind(of: "com.cloudflare.cloudflared", domain: .gui, isHelper: false),
            .securityOrNetwork
        )
        XCTAssertEqual(
            StartupCatalogue.kind(of: "com.google.keystone.agent", domain: .gui, isHelper: false),
            .updater
        )
        XCTAssertEqual(
            StartupCatalogue.kind(of: "com.docker.helper", domain: .gui, isHelper: true),
            .privilegedHelper
        )
    }
}
