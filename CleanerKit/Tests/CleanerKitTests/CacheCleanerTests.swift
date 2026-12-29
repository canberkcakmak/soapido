import XCTest
@testable import CleanerKit

private struct FakeCommandRunner: CommandRunning {
    var developerDirectory: String?
    var devicesJSON: String = #"{"devices":{}}"#
    var runtimesJSON: String = "{}"
    var failingCommands: Set<String> = []

    func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        if executable.lastPathComponent == "xcode-select" {
            guard let developerDirectory else {
                return CommandOutput(standardOutput: Data(), standardError: "no Xcode", exitCode: 2)
            }
            return CommandOutput(
                standardOutput: Data(developerDirectory.utf8),
                standardError: "",
                exitCode: 0
            )
        }

        let joined = arguments.joined(separator: " ")
        if failingCommands.contains(where: joined.contains) {
            return CommandOutput(standardOutput: Data(), standardError: "boom", exitCode: 1)
        }
        if joined.contains("runtime list") {
            return CommandOutput(standardOutput: Data(runtimesJSON.utf8), standardError: "", exitCode: 0)
        }
        return CommandOutput(standardOutput: Data(devicesJSON.utf8), standardError: "", exitCode: 0)
    }
}

final class CacheCleanerTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var systemRoot: URL!
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("CacheCleanerTests-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        systemRoot = root.appendingPathComponent("system")
        temporaryDirectory = root.appendingPathComponent("tmp")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func makeFile(_ relativePath: String, bytes: Int) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func makeCleaner(
        runner: FakeCommandRunner = FakeCommandRunner(),
        thresholds: TemporaryThresholds = .default,
        removal: RemovalPreference = .trash,
        scansProtectedFolders: Bool = false,
        scansExternalDisks: Bool = false,
        externalDisk: @escaping @Sendable (URL) -> ExternalDisk? = { _ in nil },
        customDerivedData: URL? = nil,
        runningAndroidDevices: Set<String>? = [],
        now: @escaping @Sendable () -> Date = Date.init
    ) -> CacheCleaner {
        CacheCleaner(
            homeDirectory: home,
            systemRoot: systemRoot,
            temporaryDirectories: [temporaryDirectory],
            thresholds: thresholds,
            removal: removal,
            scansProtectedFolders: scansProtectedFolders,
            scansExternalDisks: scansExternalDisks,
            discovery: DerivedDataDiscovery(
                homeDirectory: home,
                readXcodeDefault: { _ in customDerivedData?.path }
            ),
            inventory: SimulatorInventory(runner: runner),
            runningAndroidDevices: { runningAndroidDevices },
            externalDisk: externalDisk,
            now: now
        )
    }

    private func makeSimulatorRunner() throws -> FakeCommandRunner {
        let developer = root.appendingPathComponent("Developer")
        try FileManager.default.createDirectory(
            at: developer.appendingPathComponent("usr/bin"),
            withIntermediateDirectories: true
        )
        try Data().write(to: developer.appendingPathComponent("usr/bin/simctl"))
        return FakeCommandRunner(
            developerDirectory: developer.path,
            devicesJSON: """
            {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-4":[
              {"udid":"AAA","name":"iPhone 17","state":"Shutdown","isAvailable":true,"dataPathSize":900}
            ]}}
            """
        )
    }

    private func makeTemporaryEntry(_ name: String, age: TimeInterval, now: Date) throws -> URL {
        let entry = temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: entry, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 64).write(to: entry.appendingPathComponent("a.bin"))
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-age)],
            ofItemAtPath: entry.path
        )
        return entry
    }

    private func temporaryRow(_ kind: String, in items: [CleanupItem]) -> CleanupItem? {
        let id = "cache.temp.\(kind).\(CacheCleaner.slug(CacheCleaner.canonicalPath(temporaryDirectory)))"
        return items.first { $0.id == id }
    }

    private func item(_ id: String, in items: [CleanupItem]) throws -> CleanupItem {
        try XCTUnwrap(items.first { $0.id == id }, "item not found: \(id)")
    }

    // MARK: - Personal folders

    func testADerivedDataTreeInAPersonalFolderIsNamedButNeverWalked() async throws {
        let derivedData = home.appendingPathComponent("Documents/DerivedData")
        try FileManager.default.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 9_000).write(to: derivedData.appendingPathComponent("big.o"))

        let result = await makeCleaner(customDerivedData: derivedData).scan()

        let row = try item(
            "cache.deriveddata.\(CacheCleaner.slug(CacheCleaner.canonicalPath(derivedData)))",
            in: result.items
        )
        XCTAssertEqual(row.risk, .info)
        XCTAssertEqual(row.logicalBytes, 0)
        XCTAssertNil(row.reclaimableBytes)
        XCTAssertNotNil(row.warning)
        guard case .notRemovable = row.method else {
            return XCTFail("the row looks removable")
        }
    }

    func testTheSameTreeIsMeasuredOncePersonalFoldersAreTurnedOn() async throws {
        let derivedData = home.appendingPathComponent("Documents/DerivedData")
        try FileManager.default.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 9_000).write(to: derivedData.appendingPathComponent("big.o"))

        let result = await makeCleaner(
            scansProtectedFolders: true,
            customDerivedData: derivedData
        ).scan()

        let row = try item(
            "cache.deriveddata.\(CacheCleaner.slug(CacheCleaner.canonicalPath(derivedData)))",
            in: result.items
        )
        XCTAssertEqual(row.risk, .on)
        XCTAssertEqual(row.logicalBytes, 9_000)
        XCTAssertEqual(row.reclaimableBytes, 12_288)
    }

    func testABuildFolderOutsideThePersonalFoldersIsUnaffectedByTheSwitch() async throws {
        let derivedData = home.appendingPathComponent("Library/Developer/Xcode/DerivedData")
        try FileManager.default.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 9_000).write(to: derivedData.appendingPathComponent("big.o"))

        let result = await makeCleaner().scan()

        let row = try item(
            "cache.deriveddata.\(CacheCleaner.slug(CacheCleaner.canonicalPath(derivedData)))",
            in: result.items
        )
        XCTAssertEqual(row.risk, .on)
        XCTAssertEqual(row.reclaimableBytes, 12_288)
    }

    // MARK: - Media library caches

    func testAMediaLibraryCacheIsNamedButNeverWalked() async throws {
        try makeFile("Library/Caches/com.apple.Music/Cache.db", bytes: 9_000)
        try makeFile("Library/Caches/com.apple.AMPLibraryAgent/artwork.db", bytes: 9_000)
        try makeFile("Library/Caches/Homebrew/downloads.txt", bytes: 9_000)

        let result = await makeCleaner().scan()

        for name in ["com.apple.Music", "com.apple.AMPLibraryAgent"] {
            let row = try item("cache.caches.\(CacheCleaner.slug(name))", in: result.items)
            XCTAssertEqual(row.risk, .info, name)
            XCTAssertEqual(row.logicalBytes, 0, name)
            XCTAssertNil(row.reclaimableBytes, name)
            XCTAssertNotNil(row.warning, name)
            guard case .notRemovable = row.method else {
                return XCTFail("\(name) is offered for removal")
            }
        }

        let ordinary = try item("cache.caches.\(CacheCleaner.slug("Homebrew"))", in: result.items)
        XCTAssertEqual(ordinary.risk, .off)
        XCTAssertEqual(ordinary.logicalBytes, 9_000)
    }

    func testThePersonalFoldersSwitchDoesNotOpenTheMediaCaches() async throws {
        try makeFile("Library/Caches/com.apple.Music/Cache.db", bytes: 9_000)

        let result = await makeCleaner(scansProtectedFolders: true).scan()

        let row = try item("cache.caches.\(CacheCleaner.slug("com.apple.Music"))", in: result.items)
        XCTAssertEqual(row.risk, .info)
        XCTAssertEqual(row.logicalBytes, 0)
        XCTAssertNil(row.reclaimableBytes)
    }

    // MARK: - Presence

    func testAbsentPathsProduceNoRemovableRows() async throws {
        let result = await makeCleaner().scan()

        XCTAssertTrue(result.items.allSatisfy { $0.risk == .info })
        XCTAssertTrue(result.items.contains { $0.id == "cache.note.simulator-images" })
    }

    func testExplanatoryRowSurvivesAMissingPath() async throws {
        let result = await makeCleaner().scan()
        let note = try item("cache.note.simulator-images", in: result.items)

        XCTAssertEqual(note.risk, .info)
        XCTAssertNil(note.reclaimableBytes)
    }

    // MARK: - Measurement

    func testMeasuredRowSeparatesLogicalFromReclaimable() async throws {
        try makeFile(".npm/_cacache/blob.bin", bytes: 5_000)

        let result = await makeCleaner().scan()
        let row = try item("cache.package.npm-cacache", in: result.items)

        XCTAssertEqual(row.logicalBytes, 5_000)
        let reclaimable = try XCTUnwrap(row.reclaimableBytes)
        XCTAssertGreaterThanOrEqual(reclaimable, 5_000)
        XCTAssertEqual(reclaimable % 512, 0)
    }

    func testDataTwoRowsHoldIsPromisedByNeitherOfThem() async throws {
        let original = try makeFile(".npm/_cacache/shared.bin", bytes: 400_000)
        let secondPath = home.appendingPathComponent(".cache/shared.bin")
        try FileManager.default.createDirectory(
            at: secondPath.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.linkItem(at: original, to: secondPath)

        let result = await makeCleaner().scan()
        let first = try item("cache.package.npm-cacache", in: result.items)
        let second = try item("cache.package.xdg-cache", in: result.items)

        XCTAssertEqual(first.reclaimableBytes, 0)
        XCTAssertEqual(second.reclaimableBytes, 0)
        let note = try item("cache.note.shared-rows", in: result.items)
        XCTAssertEqual(note.risk, .info)
        XCTAssertNotNil(note.displayedWarning)
    }

    // MARK: - ~/.cache is shared ground

    func testTheSharedCacheFolderLeavesTheModelStoreToTheModuleThatOwnsIt() async throws {
        try makeFile(".cache/huggingface/token", bytes: 64)
        try makeFile(".cache/huggingface/hub/blob", bytes: 400_000)
        try makeFile(".cache/pip/http/blob", bytes: 40_000)

        let result = await makeCleaner().scan()
        let row = try item("cache.package.xdg-cache", in: result.items)
        let names = Set(row.effectiveRemovalPaths.map(\.lastPathComponent))

        XCTAssertEqual(names, ["pip"])
        XCTAssertLessThan(try XCTUnwrap(row.reclaimableBytes), 400_000)
        XCTAssertNotNil(row.displayedWarning)
    }

    func testTheSharedCacheFolderHasNoRowWhenEveryChildBelongsElsewhere() async throws {
        try makeFile(".cache/huggingface/token", bytes: 64)
        try makeFile(".cache/huggingface/hub/blob", bytes: 400_000)

        let result = await makeCleaner().scan()

        XCTAssertNil(result.items.first { $0.id == "cache.package.xdg-cache" })
    }

    func testTheSharedCacheFolderKeepsEverythingNobodyElseNamed() async throws {
        try makeFile(".cache/pip/http/blob", bytes: 40_000)
        try makeFile(".cache/gh/hosts.yml", bytes: 64)

        let result = await makeCleaner().scan()
        let row = try item("cache.package.xdg-cache", in: result.items)

        XCTAssertEqual(Set(row.effectiveRemovalPaths.map(\.lastPathComponent)), ["gh", "pip"])
        XCTAssertNil(row.displayedWarning)
    }

    func testWhatIsHandedToTheOtherModuleIsNamedRatherThanSilentlyDropped() async throws {
        try makeFile("Library/Caches/claude-cli-nodejs/project/log", bytes: 8_000)

        let result = await makeCleaner().scan()
        let note = try item("cache.note.ai", in: result.items)

        XCTAssertEqual(note.risk, .info)
        XCTAssertNil(result.items.first { $0.id == "cache.caches.claude-cli-nodejs" })
    }

    func testTheHandedOverRowCountsOnlyFoldersThisModuleWouldHaveWalked() async throws {
        try makeFile(".claude/settings.json", bytes: 64)
        try makeFile(".claude/projects/a/session.jsonl", bytes: 8_000)

        let result = await makeCleaner().scan()

        XCTAssertNil(result.items.first { $0.id == "cache.note.ai" })
    }

    // MARK: - Catalogue shape

    func testPercentEncodedOrphanDirectoryIsAddressedLiterally() async throws {
        try makeFile("Library/Developer/Xcode/UserData/Previews/Simulator%20Devices/a.bin", bytes: 2_048)

        let result = await makeCleaner().scan()
        let row = try item("cache.xcode.previews-orphan", in: result.items)

        XCTAssertEqual(row.path?.lastPathComponent, "Simulator%20Devices")
        XCTAssertEqual(row.logicalBytes, 2_048)
    }

    func testArchivesAreLockedAndCarryTheirWarning() async throws {
        try makeFile("Library/Developer/Xcode/Archives/App.xcarchive/Info.plist", bytes: 10)

        let result = await makeCleaner().scan()
        let row = try item("cache.xcode.archives", in: result.items)

        XCTAssertEqual(row.risk, .locked)
        XCTAssertEqual(row.reversibility, .none)
        XCTAssertNotNil(row.warning)
    }

    func testEveryRowNeedingConsentCarriesAWarning() async throws {
        try makeFile(".npm/_cacache/a.bin", bytes: 64)
        try makeFile("Library/Caches/SomeApp/b.bin", bytes: 64)
        try makeFile("Library/Logs/app.log", bytes: 64)

        let result = await makeCleaner().scan()
        let needingConsent = result.items.filter { $0.risk.requiresWarning }

        XCTAssertFalse(needingConsent.isEmpty)
        for row in needingConsent {
            XCTAssertNotNil(row.warning, "item without a warning: \(row.id)")
        }
    }

    func testIdentifiersAreUnique() async throws {
        try makeFile(".npm/_cacache/a.bin", bytes: 32)
        try makeFile("Library/Caches/App One/b.bin", bytes: 32)
        try makeFile("Library/Caches/App%20Two/c.bin", bytes: 32)

        let result = await makeCleaner().scan()
        let ids = result.items.map(\.id)

        XCTAssertEqual(Set(ids).count, ids.count)
    }

    // MARK: - Temporary files

    func testStaleTemporaryEntryIsOfferedAndRecentOneIsLocked() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try makeTemporaryEntry("old-build", age: 30 * 24 * 60 * 60, now: now)
        try makeTemporaryEntry("running-agent", age: 60, now: now)

        let result = await makeCleaner(now: { now }).scan()
        let staleRow = try item(
            "cache.temp.stale.\(CacheCleaner.slug(CacheCleaner.canonicalPath(temporaryDirectory)))",
            in: result.items
        )
        let activeRow = try item(
            "cache.temp.active.\(CacheCleaner.slug(CacheCleaner.canonicalPath(temporaryDirectory)))",
            in: result.items
        )

        XCTAssertEqual(staleRow.risk, .off)
        XCTAssertEqual(staleRow.removalPaths.map(\.lastPathComponent), ["old-build"])
        XCTAssertEqual(activeRow.risk, .locked)
        XCTAssertEqual(activeRow.removalPaths.map(\.lastPathComponent), ["running-agent"])
        XCTAssertFalse(activeRow.unmetPreconditions.isEmpty)
    }

    func testStaleTemporaryEntriesCollapseIntoOneRow() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<12 {
            let entry = temporaryDirectory.appendingPathComponent("leftover-\(index)")
            try FileManager.default.createDirectory(at: entry, withIntermediateDirectories: true)
            try Data(repeating: 3, count: 1_000).write(to: entry.appendingPathComponent("a.bin"))
            try FileManager.default.setAttributes(
                [.modificationDate: now.addingTimeInterval(-30 * 24 * 60 * 60)],
                ofItemAtPath: entry.path
            )
        }

        let result = await makeCleaner(now: { now }).scan()
        let temporaryRows = result.items.filter { $0.groupID == CacheGroup.temporary }
        let row = try XCTUnwrap(temporaryRows.first)

        XCTAssertEqual(temporaryRows.count, 1)
        XCTAssertEqual(row.removalPaths.count, 12)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(row.reclaimableBytes), 12_000)
    }

    func testRecentlyIdleTemporaryEntryIsNotOffered() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let middling = temporaryDirectory.appendingPathComponent("two-days-old")
        try FileManager.default.createDirectory(at: middling, withIntermediateDirectories: true)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-2 * 24 * 60 * 60)],
            ofItemAtPath: middling.path
        )

        let result = await makeCleaner(now: { now }).scan()

        XCTAssertNil(result.items.first { $0.path == middling })
    }

    func testConfiguredStaleWindowDecidesWhatIsOffered() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try makeTemporaryEntry("three-days-old", age: 3 * 24 * 60 * 60, now: now)

        let shipped = await makeCleaner(now: { now }).scan()
        let narrowed = await makeCleaner(
            thresholds: TemporaryThresholds(staleAge: 2 * 24 * 60 * 60, activeAge: 60 * 60),
            now: { now }
        ).scan()

        XCTAssertNil(temporaryRow("stale", in: shipped.items))
        let row = try XCTUnwrap(temporaryRow("stale", in: narrowed.items))
        XCTAssertEqual(row.removalPaths.map(\.lastPathComponent), ["three-days-old"])
    }

    func testConfiguredActiveWindowDecidesWhatIsLocked() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try makeTemporaryEntry("two-hours-old", age: 2 * 60 * 60, now: now)

        let shipped = await makeCleaner(now: { now }).scan()
        let widened = await makeCleaner(
            thresholds: TemporaryThresholds(staleAge: 7 * 24 * 60 * 60, activeAge: 6 * 60 * 60),
            now: { now }
        ).scan()

        XCTAssertTrue(shipped.items.allSatisfy { $0.groupID != CacheGroup.temporary })
        let row = try XCTUnwrap(temporaryRow("active", in: widened.items))
        XCTAssertEqual(row.risk, .locked)
        XCTAssertFalse(row.unmetPreconditions.isEmpty)
    }

    func testStaleTemporaryRowCarriesARecheckablePrecondition() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let thresholds = TemporaryThresholds(staleAge: 2 * 24 * 60 * 60, activeAge: 60 * 60)
        try makeTemporaryEntry("three-days-old", age: 3 * 24 * 60 * 60, now: now)

        let result = await makeCleaner(thresholds: thresholds, now: { now }).scan()

        let row = try XCTUnwrap(temporaryRow("stale", in: result.items))
        let precondition = try XCTUnwrap(row.preconditions.first)
        XCTAssertEqual(row.preconditions.count, 1)
        XCTAssertTrue(precondition.isSatisfied)
        XCTAssertEqual(precondition.check, .untouchedFor(seconds: thresholds.staleAge))
    }

    // MARK: - Removal preference

    func testPermanentPreferenceChangesOnlyTheRowsThatWouldHaveBeenTrashed() async throws {
        try makeFile(".npm/_cacache/a.bin", bytes: 64)
        try makeFile("Library/Caches/SomeApp/b.bin", bytes: 64)
        try makeFile("Library/Developer/Xcode/Archives/App.xcarchive/Info.plist", bytes: 10)
        let runner = try makeSimulatorRunner()

        let trashed = await makeCleaner(runner: runner).scan()
        let permanent = await makeCleaner(runner: runner, removal: .permanent).scan()
        let permanentByID = Dictionary(uniqueKeysWithValues: permanent.items.map { ($0.id, $0) })

        let defaultRow = try item("cache.package.npm-cacache", in: trashed.items)
        XCTAssertEqual(defaultRow.method, .trash)
        XCTAssertEqual(defaultRow.reversibility, .trash)

        var changedRows = 0
        var untouchedRows = 0
        for row in trashed.items {
            let counterpart = try XCTUnwrap(permanentByID[row.id], "item went missing: \(row.id)")
            if row.method == .trash {
                XCTAssertEqual(counterpart.method, .permanent, row.id)
                XCTAssertEqual(counterpart.reversibility, .none, row.id)
                changedRows += 1
            } else {
                XCTAssertEqual(counterpart.method, row.method, row.id)
                XCTAssertEqual(counterpart.reversibility, row.reversibility, row.id)
                untouchedRows += 1
            }
        }

        XCTAssertGreaterThan(changedRows, 0)
        XCTAssertGreaterThan(untouchedRows, 0)
        XCTAssertTrue(trashed.items.contains { row in
            if case .command = row.method { return true }
            return false
        })
    }

    // MARK: - Simulators

    func testSimulatorRowsAreAbsentWithoutXcode() async throws {
        let result = await makeCleaner(runner: FakeCommandRunner(developerDirectory: nil)).scan()

        XCTAssertTrue(result.items.allSatisfy { $0.groupID != CacheGroup.simulator })
    }

    func testUnavailableDeviceIsOfferedWhileAvailableOneIsNot() async throws {
        let developer = root.appendingPathComponent("Developer")
        try FileManager.default.createDirectory(
            at: developer.appendingPathComponent("usr/bin"),
            withIntermediateDirectories: true
        )
        try Data().write(to: developer.appendingPathComponent("usr/bin/simctl"))
        let devices = "Library/Developer/CoreSimulator/Devices"
        let data = try makeFile("\(devices)/AAA/data/app.sqlite", bytes: 40_000).deletingLastPathComponent()
        let lastUse = Date(timeIntervalSince1970: 1_790_000_000)
        let description = try makeFile("\(devices)/AAA/device.plist", bytes: 10)
        try FileManager.default.setAttributes([.modificationDate: lastUse], ofItemAtPath: description.path)

        let runner = FakeCommandRunner(
            developerDirectory: developer.path,
            devicesJSON: """
            {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-4":[
              {"udid":"AAA","name":"iPhone 17","state":"Shutdown","isAvailable":true,
               "dataPathSize":900,"dataPath":"\(data.path)"},
              {"udid":"BBB","name":"Eski iPhone","state":"Shutdown","isAvailable":false,"dataPathSize":500}
            ]}}
            """
        )

        let result = await makeCleaner(runner: runner).scan()
        let available = try item("cache.simulator.device.default.AAA", in: result.items)
        let unavailable = try item("cache.simulator.device.default.BBB", in: result.items)

        XCTAssertEqual(available.risk, .off)
        XCTAssertEqual(available.title, "iPhone 17 (iOS 26.4)")
        XCTAssertEqual(available.lastUsedAt, lastUse)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(available.reclaimableBytes), 40_000)
        XCTAssertEqual(unavailable.risk, .on)
    }

    func testAnUnavailableDeviceOnAnotherDiskIsNamedAndNotWalkedUntilAsked() async throws {
        let device = root.appendingPathComponent("disk/BBB/data")
        try FileManager.default.createDirectory(at: device, withIntermediateDirectories: true)
        try Data(count: 300_000).write(to: device.appendingPathComponent("blob"))
        let developer = root.appendingPathComponent("Developer")
        try FileManager.default.createDirectory(
            at: developer.appendingPathComponent("usr/bin"), withIntermediateDirectories: true
        )
        try Data().write(to: developer.appendingPathComponent("usr/bin/simctl"))
        let runner = FakeCommandRunner(
            developerDirectory: developer.path,
            devicesJSON: """
            {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-4":[
              {"udid":"BBB","name":"Old","state":"Shutdown","isAvailable":false,"dataPath":"\(device.path)"}
            ]}}
            """
        )
        let disk = ExternalDisk(name: "Shelf", root: root.appendingPathComponent("disk"))
        let onDisk: @Sendable (URL) -> ExternalDisk? = { $0.path.contains("/disk/") ? disk : nil }

        let apart = await makeCleaner(runner: runner, externalDisk: onDisk).scan()
        let named = try item("cache.external.\(CacheGroup.simulator).\(CacheCleaner.slug("Shelf"))", in: apart.items)
        XCTAssertNil(named.reclaimableBytes)
        XCTAssertEqual(named.risk, .info)
        XCTAssertFalse(apart.items.contains { $0.id == "cache.simulator.device.default.BBB" })

        let asked = await makeCleaner(runner: runner, scansExternalDisks: true, externalDisk: onDisk).scan()
        let measured = try item("cache.simulator.device.default.BBB", in: asked.items)
        XCTAssertGreaterThan(try XCTUnwrap(measured.reclaimableBytes), 0)
        XCTAssertEqual(measured.risk, .off)
        XCTAssertFalse(asked.items.contains { $0.id.hasPrefix("cache.external.") })
    }

    func testOnlyFoldersUnderVolumesAreOnAnotherDisk() {
        XCTAssertNil(ExternalDisk.holding(home))
        XCTAssertNil(ExternalDisk.holding(URL(fileURLWithPath: "/Volumes")))
        XCTAssertEqual(
            ExternalDisk.holding(URL(fileURLWithPath: "/Volumes/No Such Disk/caches"))?.name, "No Such Disk"
        )
    }

    func testBootedDeviceCarriesAnUnmetPrecondition() async throws {
        let developer = root.appendingPathComponent("Developer")
        try FileManager.default.createDirectory(
            at: developer.appendingPathComponent("usr/bin"),
            withIntermediateDirectories: true
        )
        try Data().write(to: developer.appendingPathComponent("usr/bin/simctl"))

        let runner = FakeCommandRunner(
            developerDirectory: developer.path,
            devicesJSON: """
            {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-4":[
              {"udid":"CCC","name":"Booted iPhone","state":"Booted","isAvailable":true,"dataPathSize":10}
            ]}}
            """
        )

        let result = await makeCleaner(runner: runner).scan()
        let row = try item("cache.simulator.device.default.CCC", in: result.items)

        XCTAssertFalse(row.unmetPreconditions.isEmpty)
        XCTAssertNil(row.lastUsedAt, "it is in use")
    }

    // MARK: - Android emulators

    private func makeAndroidDevice(_ name: String, displayName: String? = nil) throws -> URL {
        let folder = try makeFile(".android/avd/\(name).avd/userdata-qemu.img.qcow2", bytes: 60_000)
            .deletingLastPathComponent()
        let config = ["hw.cpu.arch = arm64"] + (displayName.map { ["avd.ini.displayname=\($0)"] } ?? [])
        try config.joined(separator: "\n").write(
            to: folder.appendingPathComponent("config.ini"), atomically: true, encoding: .utf8
        )
        try "avd.ini.encoding=UTF-8\npath=\(folder.path)\ntarget=android-36\n".write(
            to: home.appendingPathComponent(".android/avd/\(name).ini"), atomically: true, encoding: .utf8
        )
        return folder
    }

    func testAnAndroidEmulatorIsOfferedWithEverythingThatMakesItUp() async throws {
        let folder = try makeAndroidDevice("Pixel_9_API_36")
        _ = try makeAndroidDevice("tablet", displayName: "Pixel Tablet")

        let items = await makeCleaner().scan().items.filter { $0.groupID == CacheGroup.androidDevices }

        XCTAssertEqual(Set(items.map(\.title)), ["Pixel 9 API 36", "Pixel Tablet"])
        let phone = try XCTUnwrap(items.first { $0.title == "Pixel 9 API 36" })
        XCTAssertEqual(phone.risk, .off, "nobody's phone is ticked for them")
        XCTAssertEqual(phone.effectiveRemovalPaths.map(\.lastPathComponent), ["Pixel_9_API_36.avd", "Pixel_9_API_36.ini"])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(phone.reclaimableBytes), 60_000)
        XCTAssertEqual(
            phone.lastUsedAt,
            PreconditionCheck.modificationDate(of: folder.appendingPathComponent("userdata-qemu.img.qcow2"))
        )
        XCTAssertEqual(phone.unmetPreconditions.count, 0)
    }

    func testAnAndroidEmulatorThatRunsOrMayRunIsNotRemovable() async throws {
        _ = try makeAndroidDevice("phone")

        for running in [Set(["phone"]), nil] {
            let items = await makeCleaner(runningAndroidDevices: running).scan().items
            let row = try item("cache.android.device.phone", in: items)
            XCTAssertEqual(row.unmetPreconditions.map(\.check), [.androidDeviceOff(name: "phone")])
            XCTAssertNil(row.lastUsedAt)
        }
    }

    func testAnAndroidEmulatorStartedBeforeTheRemovalStays() async throws {
        let folder = try makeAndroidDevice("phone")
        let row = try item("cache.android.device.phone", in: await makeCleaner(removal: .permanent).scan().items)
        let plan = RemovalPlanner.plan(items: [row], selectedIDs: [row.id], volumeURL: home, using: .permanent)
        func remove(whileRunning running: Set<String>?) -> RemovalRunResult {
            RemovalRunner(
                log: RemovalLog(directory: root.appendingPathComponent("log")), runningAndroidDevices: { running }
            ).run(plan: plan)
        }

        for running in [Set(["phone"]), nil] {
            XCTAssertEqual(remove(whileRunning: running).skippedCount, 2)
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        }
        XCTAssertEqual(remove(whileRunning: ["another"]).removedCount, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testAnEmulatorIsKnownByTheNameItWasStartedWith() {
        XCTAssertEqual(AndroidEmulator.deviceName(in: ["qemu-system-aarch64", "-avd", "phone", "-no-window"]), "phone")
        XCTAssertEqual(AndroidEmulator.deviceName(in: ["qemu-system-aarch64", "@Pixel_9"]), "Pixel_9")
        XCTAssertNil(AndroidEmulator.deviceName(in: ["qemu-system-aarch64", "-version"]))
    }

    func testKeepAssetIsOnlyOfferedForRuntimesOutsideTheAssetStore() async throws {
        let developer = root.appendingPathComponent("Developer")
        try FileManager.default.createDirectory(
            at: developer.appendingPathComponent("usr/bin"),
            withIntermediateDirectories: true
        )
        try Data().write(to: developer.appendingPathComponent("usr/bin/simctl"))

        let runner = FakeCommandRunner(
            developerDirectory: developer.path,
            runtimesJSON: """
            {
              "R1":{"identifier":"R1","deletable":true,"sizeBytes":8485014416,"version":"26.4.1",
                    "platformIdentifier":"com.apple.platform.iphonesimulator",
                    "path":"/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime/a.asset/AssetData/Restore/x.dmg"},
              "R2":{"identifier":"R2","deletable":true,"sizeBytes":4000,"version":"18.6",
                    "platformIdentifier":"com.apple.platform.iphonesimulator",
                    "path":"/Library/Developer/CoreSimulator/Cryptex/Images/y.dmg"}
            }
            """
        )

        let result = await makeCleaner(runner: runner).scan()
        let assetBacked = try item("cache.simulator.runtime.R1", in: result.items)
        let cryptexBacked = try item("cache.simulator.runtime.R2", in: result.items)

        guard case .command(let assetCommand) = assetBacked.method,
              case .command(let cryptexCommand) = cryptexBacked.method else {
            return XCTFail("runtime rows must be removed by a command")
        }
        XCTAssertFalse(assetCommand.arguments.contains("--keep-asset"))
        XCTAssertTrue(cryptexCommand.arguments.contains("--keep-asset"))
        XCTAssertEqual(assetCommand.executable.lastPathComponent, "xcrun")
        XCTAssertEqual(assetCommand.arguments.last, "R1")
    }

    func testUnreadablePathIsReportedWithTheRootItWasFoundUnder() async throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        let cacheRoot = home.appendingPathComponent("Library/Caches/SomeApp")
        let closed = cacheRoot.appendingPathComponent("closed")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 512).write(to: closed.appendingPathComponent("blob.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }

        let result = await makeCleaner().scan()

        let reported = try XCTUnwrap(
            result.unreadablePaths.first { $0.url.lastPathComponent == "closed" },
            "the unreadable entry was not reported"
        )
        XCTAssertEqual(reported.root?.lastPathComponent, "SomeApp")
        XCTAssertEqual(reported.errnoValue, EACCES)
        XCTAssertGreaterThan(result.unreadableFileCount, 0)
    }

    func testFailingSimulatorCommandDoesNotEmptyTheWholeScan() async throws {
        let developer = root.appendingPathComponent("Developer")
        try FileManager.default.createDirectory(
            at: developer.appendingPathComponent("usr/bin"),
            withIntermediateDirectories: true
        )
        try Data().write(to: developer.appendingPathComponent("usr/bin/simctl"))
        try makeFile(".npm/_cacache/a.bin", bytes: 128)

        let runner = FakeCommandRunner(
            developerDirectory: developer.path,
            failingCommands: ["list devices"]
        )

        let result = await makeCleaner(runner: runner).scan()

        XCTAssertNotNil(result.items.first { $0.id == "cache.package.npm-cacache" })
    }

    func testSimulatorCommandFailureIsReportedAsAScanFailure() async throws {
        let developer = root.appendingPathComponent("Developer")
        try FileManager.default.createDirectory(
            at: developer.appendingPathComponent("usr/bin"),
            withIntermediateDirectories: true
        )
        try Data().write(to: developer.appendingPathComponent("usr/bin/simctl"))

        let runner = FakeCommandRunner(
            developerDirectory: developer.path,
            failingCommands: ["list devices", "runtime list"]
        )

        let result = await makeCleaner(runner: runner).scan()

        XCTAssertTrue(result.failures.contains { $0.id == "cache.failure.runtimes" })
        XCTAssertTrue(result.failures.contains { $0.id.hasPrefix("cache.failure.devices.") })
        XCTAssertTrue(result.failures.allSatisfy { !$0.detail.isEmpty })
    }

    func testAnEmptyFolderIsNotARow() async throws {
        try makeFile("Library/Caches/SomeApp/b.bin", bytes: 5_000)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Library/Caches/EmptyApp/nested"), withIntermediateDirectories: true
        )

        let result = await makeCleaner().scan()

        XCTAssertNotNil(result.items.first { $0.id == "cache.caches.SomeApp" })
        XCTAssertNil(result.items.first { $0.id == "cache.caches.EmptyApp" })
    }

    // MARK: - What it says it is about to look in

    func testEveryHeadingTheScanReportsUnderWasNamedBeforeIt() async throws {
        try makeFile("Library/Developer/Xcode/DerivedData/App-abc/Build/x.o", bytes: 4_096)
        try makeFile(".npm/_cacache/a.bin", bytes: 5_000)
        try makeFile("Library/Caches/SomeApp/b.bin", bytes: 5_000)
        try makeTemporaryEntry("stale", age: 30 * 24 * 60 * 60, now: Date())
        _ = try makeAndroidDevice("phone")
        let cleaner = makeCleaner(runner: try makeSimulatorRunner())

        let result = await cleaner.scan()
        let reported = Set(result.items.filter { $0.risk.isSelectable }.compactMap(\.groupID))

        XCTAssertEqual(reported.subtracting(cleaner.plannedGroupIDs), [])
        XCTAssertEqual(Set(cleaner.plannedGroupIDs).subtracting(reported), [])
        XCTAssertFalse(cleaner.plannedGroupIDs.contains(CacheGroup.notes))
    }

    // MARK: - Identifiers

    func testSlugKeepsIdentifiersUsableForAwkwardNames() {
        XCTAssertEqual(CacheCleaner.slug("Simulator%20Devices"), "Simulator-20Devices")
        XCTAssertEqual(CacheCleaner.slug("/private/tmp/claude-501"), "private-tmp-claude-501")
        XCTAssertEqual(CacheCleaner.slug("İstasyon"), "İstasyon")
    }

    // MARK: - Versioned browser downloads

    func testSupersededBrowserVersionsAreOfferedApartFromTheCurrentOne() async throws {
        try makeFile("Library/Caches/ms-playwright/chromium-1208/browser", bytes: 30_000)
        try makeFile("Library/Caches/ms-playwright/chromium-1234/browser", bytes: 30_000)
        try makeFile("Library/Caches/ms-playwright/chromium_headless_shell-1208/shell", bytes: 10_000)
        try makeFile("Library/Caches/ms-playwright/chromium_headless_shell-1234/shell", bytes: 10_000)
        try makeFile("Library/Caches/ms-playwright/webkit-2336/browser", bytes: 20_000)

        let result = await makeCleaner().scan()
        let row = try item("cache.caches.\(CacheCleaner.slug("ms-playwright")).superseded", in: result.items)

        XCTAssertEqual(
            Set(row.removalPaths.map(\.lastPathComponent)),
            ["chromium-1208", "chromium_headless_shell-1208"]
        )
    }

    func testTheBrowserCacheRowLeavesTheSupersededVersionsToTheOtherRow() async throws {
        try makeFile("Library/Caches/ms-playwright/chromium-1208/browser", bytes: 30_000)
        try makeFile("Library/Caches/ms-playwright/chromium-1234/browser", bytes: 30_000)
        try makeFile("Library/Caches/ms-playwright/webkit-2336/browser", bytes: 20_000)

        let result = await makeCleaner().scan()
        let row = try item("cache.caches.\(CacheCleaner.slug("ms-playwright"))", in: result.items)

        XCTAssertFalse(
            row.removalPaths.contains { $0.lastPathComponent == "chromium-1208" },
            "the old version is in both rows: \(row.removalPaths.map(\.lastPathComponent))"
        )
        XCTAssertTrue(row.removalPaths.contains { $0.lastPathComponent == "chromium-1234" })
    }

    func testDependencyStoresThatABuildMayBeUsingAreNeverPreselected() {
        let locations = CacheCatalogue(homeDirectory: URL(fileURLWithPath: "/Users/someone")).locations()
        let byID = Dictionary(uniqueKeysWithValues: locations.map { ($0.id, $0) })

        for id in ["cache.package.gradle-caches", "cache.package.pnpm-store", "cache.package.conda-miniforge3"] {
            let location = try? XCTUnwrap(byID[id], id)
            XCTAssertEqual(location?.risk, .off, id)
            XCTAssertNotNil(location?.warning, id)
        }
        XCTAssertEqual(byID["cache.package.cargo-registry-cache"]?.risk, .on)
    }
}
