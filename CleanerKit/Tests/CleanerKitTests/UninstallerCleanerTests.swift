import XCTest
@testable import CleanerKit

final class UninstallerCleanerTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var systemRoot: URL!
    private var applications: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("UninstallerCleanerTests-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        systemRoot = root.appendingPathComponent("system")
        applications = systemRoot.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    @discardableResult
    private func makeApplication(_ name: String, identifier: String?) throws -> URL {
        let url = applications.appendingPathComponent("\(name).app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try Data(repeating: 9, count: 8_192)
            .write(to: contents.appendingPathComponent("MacOS-stub"))
        if let identifier {
            try PropertyListSerialization
                .data(fromPropertyList: ["CFBundleIdentifier": identifier], format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        return url
    }

    @discardableResult
    private func makeDirectory(_ relativePath: String, bytes: Int = 2_048) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(repeating: 4, count: bytes).write(to: url.appendingPathComponent("data.bin"))
        return url
    }

    private func makeCleaner(
        targets: [URL] = [],
        keychain: [KeychainEntry] = [],
        remembered: [URL: [String]] = [:],
        otherCopies: [URL] = []
    ) -> UninstallerCleaner {
        UninstallerCleaner(
            targets: targets,
            homeDirectory: home,
            systemRoot: systemRoot,
            applicationDirectories: [applications],
            keychain: KeychainInventory(read: { keychain }),
            readsSignatures: false,
            rememberedIdentifiers: Dictionary(
                uniqueKeysWithValues: remembered.map { (PathIdentity.location($0.key), $0.value) }
            ),
            otherCopies: otherCopies
        )
    }

    private func items(_ result: ScanResult, in group: String) -> [CleanupItem] {
        result.items.filter { $0.groupID == group }
    }

    // MARK: - What choosing an application already decided

    func testEveryRowOfSeveralChosenApplicationsNamesItsOwner() async throws {
        let first = try makeApplication("First", identifier: "com.example.first")
        let second = try makeApplication("Second", identifier: "com.example.second")
        try makeDirectory("Library/Application Support/com.example.first")
        try makeDirectory("Library/Application Support/com.example.second")

        let result = await makeCleaner(targets: [first, second]).scan()
        let own = items(result, in: UninstallGroup.application)

        XCTAssertEqual(own.filter { $0.owner == first }.count, 2)
        XCTAssertEqual(own.filter { $0.owner == second }.count, 2)
        XCTAssertEqual(Set(result.items.map(\.id)).count, result.items.count)
        XCTAssertTrue(items(result, in: UninstallGroup.leftovers).allSatisfy { $0.owner == nil })
    }

    func testChoosingAnApplicationTicksItsBundle() async throws {
        let bundle = try makeApplication("Sample", identifier: "com.example.sample")

        let result = await makeCleaner(targets: [bundle]).scan()
        let row = try XCTUnwrap(items(result, in: UninstallGroup.application).first {
            $0.id.contains("uninstall.bundle.")
        })

        XCTAssertEqual(row.risk, RiskTier.on)
    }

    func testWhatIsCertainlyTheApplicationsIsTickedWithIt() async throws {
        let bundle = try makeApplication("Sample", identifier: "com.example.sample")
        try makeDirectory("Library/Application Support/com.example.sample")

        let result = await makeCleaner(targets: [bundle]).scan()
        let certain = try XCTUnwrap(items(result, in: UninstallGroup.application).first {
            $0.evidence == .certain && $0.path?.lastPathComponent == "com.example.sample"
        })

        XCTAssertEqual(certain.risk, RiskTier.on)
    }

    func testAFolderNamedExactlyAfterTheApplicationIsNotLocked() async throws {
        let bundle = try makeApplication("Sample", identifier: "com.example.sample")
        try makeDirectory("Library/Application Support/Sample")

        let result = await makeCleaner(targets: [bundle]).scan()
        let named = try XCTUnwrap(items(result, in: UninstallGroup.application).first {
            $0.path?.lastPathComponent == "Sample"
        })

        XCTAssertEqual(named.evidence, EvidenceLevel.nameOnly)
        XCTAssertEqual(named.risk, RiskTier.off)
    }

    private func isBundle(_ url: URL) -> Bool {
        PathIdentity.canonical(url) == PathIdentity.canonical(applications)
            + "/Notes.app"
    }

    // MARK: - The chosen application

    func testTheChosenApplicationIsListedWithWhatItLeftBehind() async throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")
        try makeDirectory("Library/Application Support/com.example.notes")
        try makeDirectory("Library/WebKit/com.example.notes")

        let result = await makeCleaner(targets: [bundle]).scan()
        let rows = items(result, in: UninstallGroup.application)

        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.compactMap(\.path).filter { isBundle($0) }.count, 1)
        XCTAssertTrue(rows.allSatisfy { $0.reclaimableBytes ?? 0 > 0 })
    }

    func testOnlyTheChosenApplicationAndWhatIsCertainlyItsOwnArriveTicked() async throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")
        try makeDirectory("Library/Application Support/com.example.notes")
        try makeDirectory("Library/Application Support/com.gone.app")

        let result = await makeCleaner(targets: [bundle]).scan()
        let ticked = result.items.filter { $0.risk == .on }

        XCTAssertFalse(result.items.isEmpty)
        XCTAssertFalse(ticked.isEmpty)
        XCTAssertTrue(ticked.allSatisfy { $0.groupID == UninstallGroup.application })
        XCTAssertTrue(ticked.allSatisfy { $0.evidence == .certain })
        XCTAssertTrue(items(result, in: UninstallGroup.leftovers).allSatisfy { $0.risk != .on })
    }

    func testNoOfferedPathLiesInsideAnApplicationBundle() async throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")
        try makeDirectory("Library/Application Support/com.example.notes")

        let result = await makeCleaner(targets: [bundle]).scan()

        for item in result.items where RemovalPlanner.willExecute(item) {
            for path in item.effectiveRemovalPaths {
                let inside = path.deletingLastPathComponent().pathComponents
                    .contains { $0.hasSuffix(".app") }
                XCTAssertFalse(inside, path.path)
            }
        }
    }

    func testTheApplicationRowIsGatedOnTheApplicationBeingClosed() async throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")

        let result = await makeCleaner(targets: [bundle]).scan()
        let row = try XCTUnwrap(result.items.first { $0.path.map(isBundle) == true })
        let path = try XCTUnwrap(row.path)

        XCTAssertEqual(row.preconditions.count, 1)
        XCTAssertEqual(row.preconditions.first?.check, .nothingRunningUnder(url: path))
        XCTAssertTrue(row.preconditions.first?.isSatisfied == true)
    }

    func testAGoneApplicationWithoutItsIdentifierLeavesItsDataToTheSweep() async throws {
        let bundle = applications.appendingPathComponent("Notes.app")
        try makeDirectory("Library/Application Support/com.example.notes")

        let result = await makeCleaner(targets: [bundle]).scan()
        let own = items(result, in: UninstallGroup.application)

        XCTAssertEqual(own.count, 1)
        XCTAssertTrue(own.first?.id.hasPrefix("uninstall.bundle.gone.") == true)
        XCTAssertNotNil(own.first?.method.notRemovableReason)
        XCTAssertTrue(items(result, in: UninstallGroup.leftovers).contains {
            $0.path?.lastPathComponent == "com.example.notes"
        })
    }

    func testAGoneApplicationWithARememberedIdentifierStillListsItsData() async throws {
        let bundle = applications.appendingPathComponent("Notes.app")
        try makeDirectory("Library/Application Support/com.example.notes")
        try makeDirectory("Library/Caches/com.example.notes")

        let result = await makeCleaner(
            targets: [bundle],
            remembered: [bundle: ["com.example.notes"]]
        ).scan()
        let own = items(result, in: UninstallGroup.application).filter { $0.path != nil }

        XCTAssertEqual(
            Set(own.compactMap { $0.path?.deletingLastPathComponent().lastPathComponent }),
            ["Application Support", "Caches"]
        )
        XCTAssertTrue(own.allSatisfy { $0.risk == .on })
        XCTAssertFalse(items(result, in: UninstallGroup.leftovers).contains {
            $0.path?.lastPathComponent == "com.example.notes"
        })
    }

    func testARememberedIdentifierAnotherInstalledCopyAnswersToIsSharedWithIt() async throws {
        let gone = applications.appendingPathComponent("Notes.app")
        try makeApplication("Notes Copy", identifier: "com.example.notes")
        try makeDirectory("Library/Application Support/com.example.notes")

        let result = await makeCleaner(
            targets: [gone],
            remembered: [gone: ["com.example.notes"]]
        ).scan()
        let goneRow = try XCTUnwrap(result.items.first { $0.id.hasPrefix("uninstall.bundle.gone.") })

        XCTAssertFalse(items(result, in: UninstallGroup.application).contains {
            $0.path?.lastPathComponent == "com.example.notes"
        })
        XCTAssertTrue(items(result, in: UninstallGroup.shared).contains {
            $0.id.hasPrefix("uninstall.shared-identifier.") && $0.risk == .info
        })
        XCTAssertEqual(goneRow.warning, L("uninstall.bundle.gone.warning"))
    }

    func testRemovingADuplicateLeavesTheKeptCopysDataAlone() async throws {
        try makeApplication("Notes", identifier: "com.example.notes")
        let duplicate = try makeApplication("Notes 2", identifier: "com.example.notes")
        try makeDirectory("Library/Application Support/com.example.notes")
        try makeDirectory("Library/Caches/com.example.notes")

        let result = await makeCleaner(targets: [duplicate]).scan()
        let own = items(result, in: UninstallGroup.application)

        XCTAssertEqual(own.filter { $0.risk.isSelectable }.count, 1, "only the duplicate's own bundle")
        XCTAssertTrue(own.contains(where: UninstallerCleaner.isBundleRow))
        XCTAssertEqual(
            items(result, in: UninstallGroup.shared).filter { $0.id.hasPrefix("uninstall.shared-identifier.") }.count,
            2
        )
    }

    func testACopyMovedElsewhereKeepsItsDataOffTheList() async throws {
        let gone = applications.appendingPathComponent("Notes.app")
        let moved = root.appendingPathComponent("Elsewhere/Deeper/Notes.app")
        try FileManager.default.createDirectory(
            at: moved.appendingPathComponent("Contents"),
            withIntermediateDirectories: true
        )
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleIdentifier": "com.example.notes"], format: .xml, options: 0)
            .write(to: moved.appendingPathComponent("Contents/Info.plist"))
        try makeDirectory("Library/Application Support/com.example.notes")

        let result = await makeCleaner(
            targets: [gone],
            remembered: [gone: ["com.example.notes"]],
            otherCopies: [moved]
        ).scan()

        XCTAssertFalse(items(result, in: UninstallGroup.application).contains { $0.risk.isSelectable })
        XCTAssertFalse(items(result, in: UninstallGroup.leftovers).contains {
            $0.path?.lastPathComponent == "com.example.notes"
        })
    }

    func testAMediaLibraryCacheIsNamedForThePromptItWouldRaise() async throws {
        let music = try makeApplication("Music", identifier: "com.apple.Music")
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Library/Caches/com.apple.Music"),
            withIntermediateDirectories: true
        )

        let result = await makeCleaner(targets: [music]).scan()

        XCTAssertTrue(result.items.contains { $0.id.hasPrefix("uninstall.gated.") })
        XCTAssertFalse(result.items.contains { $0.id.hasPrefix("uninstall.claimed.") })
    }

    func testTheChosenApplicationsOwnCacheFolderGoesWithItButLogsDoNot() async throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")
        try makeDirectory("Library/Caches/com.example.notes")
        try makeDirectory("Library/Caches/com.example.other")
        try makeDirectory("Library/Logs/Notes")

        let result = await makeCleaner(targets: [bundle]).scan()
        let paths = result.items.compactMap(\.path?.path)
        let cache = try XCTUnwrap(items(result, in: UninstallGroup.application).first {
            $0.path?.path.hasSuffix("Library/Caches/com.example.notes") == true
        })

        XCTAssertEqual(cache.risk, .on)
        XCTAssertFalse(paths.contains { $0.hasSuffix("Library/Caches/com.example.other") })
        XCTAssertFalse(paths.contains { $0.contains("/Library/Logs/") })
    }

    func testAGoneApplicationsPrivacyRowPrintsNoCommand() async throws {
        let bundle = applications.appendingPathComponent("Notes.app")

        let result = await makeCleaner(
            targets: [bundle],
            remembered: [bundle: ["com.example.notes"]]
        ).scan()
        let row = try XCTUnwrap(result.items.first { $0.id.hasPrefix("uninstall.tcc.") })

        XCTAssertTrue(row.id.hasPrefix("uninstall.tcc.gone."))
        XCTAssertEqual(row.risk, .info)
        XCTAssertFalse(row.warning?.contains("tccutil reset All") == true)
    }

    func testABundleWithoutAnIdentifierGetsNoCommandEither() async throws {
        let bundle = try makeApplication("Notes", identifier: nil)

        let result = await makeCleaner(targets: [bundle]).scan()
        let row = try XCTUnwrap(result.items.first { $0.id.hasPrefix("uninstall.tcc.") })

        XCTAssertTrue(row.id.hasPrefix("uninstall.tcc.unknown."))
        XCTAssertFalse(row.warning?.contains("tccutil reset All") == true)
    }

    // MARK: - What is only named

    func testThePrivacyRowNamesTheBundleIdentifierInTheCommand() async throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")

        let result = await makeCleaner(targets: [bundle]).scan()
        let row = try XCTUnwrap(result.items.first { $0.id.hasPrefix("uninstall.tcc.") })

        XCTAssertEqual(row.risk, .info)
        XCTAssertNotNil(row.method.notRemovableReason)
        XCTAssertTrue(row.warning?.contains("tccutil reset All com.example.notes") == true)
    }

    func testKeychainEntriesAreListedAndNeverRemovable() async throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")
        let entry = KeychainEntry(
            kind: .generic,
            service: "com.example.notes",
            account: "someone",
            label: "Notes"
        )

        let result = await makeCleaner(targets: [bundle], keychain: [entry]).scan()
        let row = try XCTUnwrap(result.items.first { $0.id.hasPrefix("uninstall.keychain.") })

        XCTAssertEqual(row.risk, .info)
        XCTAssertNil(row.path)
        XCTAssertTrue(row.warning?.contains("com.example.notes · someone") == true)
    }

    func testContainersAreNamedWithoutBeingMeasured() async throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")
        try makeDirectory("Library/Containers/com.example.notes", bytes: 64_000)

        let result = await makeCleaner(targets: [bundle]).scan()
        let row = try XCTUnwrap(result.items.first { $0.id.hasPrefix("uninstall.container.") })

        XCTAssertEqual(row.risk, .info)
        XCTAssertNil(row.reclaimableBytes)
        XCTAssertEqual(row.logicalBytes, 0)
    }

    func testASystemExtensionIsNamedAndNeverRemoved() async throws {
        let bundle = try makeApplication("Tailscale", identifier: "io.tailscale.ipn.macsys")
        let database = systemRoot.appendingPathComponent("Library/SystemExtensions/db.plist")
        try FileManager.default.createDirectory(
            at: database.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try PropertyListSerialization.data(
            fromPropertyList: [
                "extensions": [[
                    "identifier": "io.tailscale.ipn.macsys.network-extension",
                    "teamID": "W5364U7YZB",
                    "state": "activated_enabled",
                    "categories": ["com.apple.system_extension.network_extension"],
                    "container": ["bundlePath": bundle.path],
                ]],
            ],
            format: .xml,
            options: 0
        ).write(to: database)

        let result = await makeCleaner(targets: [bundle]).scan()
        let row = try XCTUnwrap(result.items.first { $0.id.hasPrefix("uninstall.extension.") })

        XCTAssertEqual(row.risk, .info)
        XCTAssertEqual(row.groupID, UninstallGroup.system)
        XCTAssertNotNil(row.method.notRemovableReason)
    }

    func testAnAudioPlugInIsNamedAndNeverRemoved() async throws {
        let bundle = try makeApplication("Microsoft Teams", identifier: "com.microsoft.teams2")
        let plugIn = systemRoot
            .appendingPathComponent("Library/Audio/Plug-Ins/HAL/MSTeamsAudioDevice.driver/Contents")
        try FileManager.default.createDirectory(at: plugIn, withIntermediateDirectories: true)
        try PropertyListSerialization
            .data(
                fromPropertyList: ["CFBundleIdentifier": "com.microsoft.MSTeamsAudioDevice"],
                format: .xml,
                options: 0
            )
            .write(to: plugIn.appendingPathComponent("Info.plist"))

        let result = await makeCleaner(targets: [bundle]).scan()
        let row = try XCTUnwrap(result.items.first { $0.id.hasPrefix("uninstall.plugin.") })

        XCTAssertEqual(row.risk, .info)
        XCTAssertNotNil(row.method.notRemovableReason)
    }

    func testAStartupItemOfTheApplicationIsNamedWithoutASwitch() async throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(
            fromPropertyList: [
                "Label": "com.example.notes.updater",
                "ProgramArguments": [bundle.appendingPathComponent("Contents/MacOS-stub").path],
                "RunAtLoad": true,
            ],
            format: .xml,
            options: 0
        ).write(to: agents.appendingPathComponent("com.example.notes.updater.plist"))

        let result = await makeCleaner(targets: [bundle]).scan()
        let row = try XCTUnwrap(result.items.first { $0.id.hasPrefix("uninstall.startup.") })

        XCTAssertEqual(row.risk, .info)
        XCTAssertNotNil(row.method.notRemovableReason)
        if case .startupSwitch = row.method { XCTFail("the switch belongs to M4") }
    }

    func testAPrivilegedHelperIsNamedAndNeedsAnAdministrator() async throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")
        let helpers = systemRoot.appendingPathComponent("Library/PrivilegedHelperTools")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 128)
            .write(to: helpers.appendingPathComponent("com.example.notes.helper"))

        let result = await makeCleaner(targets: [bundle]).scan()
        let row = try XCTUnwrap(result.items.first { $0.id.hasPrefix("uninstall.helper.") })

        XCTAssertEqual(row.risk, .info)
        XCTAssertNotNil(row.method.notRemovableReason)
    }

    // MARK: - The sweep

    func testDataNamedAfterAMissingApplicationIsOfferedUnticked() async throws {
        try makeApplication("Notes", identifier: "com.example.notes")
        try makeDirectory("Library/Application Support/com.gone.app", bytes: 4_096)

        let result = await makeCleaner().scan()
        let row = try XCTUnwrap(items(result, in: UninstallGroup.leftovers).first)

        XCTAssertEqual(row.risk, .off)
        XCTAssertEqual(row.evidence, .strong)
        XCTAssertTrue(RemovalPlanner.willExecute(row))
        XCTAssertNotNil(row.warning)
    }

    func testTheDataOfAChosenApplicationIsNotAlsoSweptAsOwnerless() async throws {
        let downloads = home.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let contents = downloads.appendingPathComponent("Notes.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleIdentifier": "com.example.notes"], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        try makeDirectory("Library/Application Support/com.example.notes")

        let result = await makeCleaner(
            targets: [downloads.appendingPathComponent("Notes.app")]
        ).scan()

        XCTAssertEqual(items(result, in: UninstallGroup.leftovers).map(\.id), [])
        XCTAssertEqual(
            items(result, in: UninstallGroup.application)
                .compactMap(\.path)
                .filter { $0.lastPathComponent == "com.example.notes" }
                .count,
            1
        )
    }

    func testDataOfAMakerWhoseSoftwareIsStillInstalledIsLocked() async throws {
        try makeApplication("Adobe Photoshop", identifier: "com.adobe.Photoshop")
        try makeDirectory("Library/Application Support/com.adobe.dunamis")

        let result = await makeCleaner().scan()
        let row = try XCTUnwrap(items(result, in: UninstallGroup.leftovers).first)

        XCTAssertEqual(row.risk, .locked)
        XCTAssertNotNil(row.warning)
    }

    func testAScanWithNoChosenApplicationSaysWhatItDidAndDidNotLookAt() async throws {
        try makeApplication("Notes", identifier: "com.example.notes")

        let result = await makeCleaner().scan()
        let notes = items(result, in: UninstallGroup.notes)

        XCTAssertTrue(notes.contains { $0.id == "uninstall.note.no-target" })
        XCTAssertTrue(notes.contains { $0.id == "uninstall.note.swept" })
        XCTAssertTrue(notes.contains { $0.id == "uninstall.note.caches" })
        XCTAssertTrue(notes.contains { $0.id == "uninstall.note.preferences" })
        XCTAssertTrue(notes.contains { $0.id == "uninstall.note.bundle-contents" })
        XCTAssertTrue(notes.allSatisfy { $0.risk == .info })
    }

    func testTheHeadingForAChosenApplicationIsOnlyPlannedWhenThereIsOne() throws {
        let bundle = try makeApplication("Notes", identifier: "com.example.notes")

        XCTAssertEqual(makeCleaner().plannedGroupIDs, [UninstallGroup.leftovers])
        XCTAssertEqual(
            makeCleaner(targets: [bundle]).plannedGroupIDs,
            [UninstallGroup.application, UninstallGroup.leftovers]
        )
    }

    func testEveryMeasuredRowReportsAllocatedBytesRatherThanLength() async throws {
        try makeDirectory("Library/Application Support/com.gone.app", bytes: 100)

        let result = await makeCleaner().scan()
        let row = try XCTUnwrap(items(result, in: UninstallGroup.leftovers).first)

        XCTAssertEqual(row.logicalBytes, 100)
        XCTAssertGreaterThanOrEqual(row.reclaimableBytes ?? 0, 4_096)
    }
}
