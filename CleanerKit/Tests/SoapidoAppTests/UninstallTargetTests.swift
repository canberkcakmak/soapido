@testable import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class UninstallTargetTests: XCTestCase {
    private func makePreferences() -> Preferences {
        Preferences(defaults: InMemoryDefaults())
    }

    private func application(_ name: String) -> URL {
        URL(fileURLWithPath: "/Applications/\(name).app")
    }

    private func makeBundle(at url: URL, identifier: String) throws {
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleIdentifier": identifier], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    func testOnlyAnApplicationBundleIsChosen() {
        let preferences = makePreferences()

        preferences.chooseUninstallTarget(URL(fileURLWithPath: "/Users/someone/Downloads/notes.zip"))
        preferences.chooseUninstallTarget(URL(fileURLWithPath: "/Applications"))

        XCTAssertEqual(preferences.uninstallTargets, [])
    }

    func testChoosingAnotherApplicationReplacesTheFirst() {
        let preferences = makePreferences()

        preferences.chooseUninstallTarget(application("Notes"))
        preferences.chooseUninstallTarget(application("Mail"))

        XCTAssertEqual(preferences.uninstallTargets, [application("Mail")])
    }

    func testTheChosenApplicationSurvivesARelaunch() {
        let store = InMemoryDefaults.Store()
        Preferences(defaults: InMemoryDefaults(store: store))
            .chooseUninstallTarget(application("Notes"))

        XCTAssertEqual(
            Preferences(defaults: InMemoryDefaults(store: store)).uninstallTargets,
            [application("Notes")]
        )
    }

    func testTheChosenApplicationsIdentifierIsRememberedAndOutlivesTheBundle() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("UninstallTargetTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("Notes.app")
        try FileManager.default.createDirectory(
            at: bundle.appendingPathComponent("Contents"),
            withIntermediateDirectories: true
        )
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleIdentifier": "com.example.notes"], format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let store = InMemoryDefaults.Store()
        let preferences = Preferences(defaults: InMemoryDefaults(store: store))

        preferences.chooseUninstallTarget(bundle)
        try FileManager.default.removeItem(at: bundle)
        preferences.chooseUninstallTarget(bundle)

        XCTAssertEqual(preferences.rememberedIdentifiers(for: bundle), ["com.example.notes"])
        XCTAssertEqual(
            Preferences(defaults: InMemoryDefaults(store: store)).rememberedIdentifiers(for: bundle),
            ["com.example.notes"]
        )
    }

    func testAnotherApplicationDoesNotInheritTheFirstOnesIdentifier() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("UninstallTargetTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("Notes.app")
        try FileManager.default.createDirectory(
            at: first.appendingPathComponent("Contents"),
            withIntermediateDirectories: true
        )
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleIdentifier": "com.example.notes"], format: .xml, options: 0)
            .write(to: first.appendingPathComponent("Contents/Info.plist"))
        let preferences = makePreferences()

        preferences.chooseUninstallTarget(first)
        preferences.chooseUninstallTarget(root.appendingPathComponent("Broken.app"))

        XCTAssertEqual(preferences.rememberedIdentifiers(for: root.appendingPathComponent("Broken.app")), [])
        XCTAssertEqual(preferences.rememberedIdentifiers(for: first), [])
    }

    func testTheIdentityIsFoundAgainThroughALinkedFolderOnceTheBundleIsGone() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("UninstallTargetTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("link"),
            withDestinationURL: real
        )
        let bundle = root.appendingPathComponent("link/Notes.app")
        try makeBundle(at: bundle, identifier: "com.example.notes")
        let preferences = makePreferences()

        preferences.chooseUninstallTarget(bundle)
        try FileManager.default.removeItem(at: bundle)
        preferences.chooseUninstallTarget(bundle)

        XCTAssertEqual(preferences.rememberedIdentifiers(for: bundle), ["com.example.notes"])
    }

    func testAnApplicationChosenBeforeIdentitiesWereKeptIsIdentifiedFromTheTrash() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("UninstallTargetTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("Applications/Notes.app")
        let trashed = root.appendingPathComponent("Trash/Notes.app")
        try makeBundle(at: trashed, identifier: "com.example.notes")
        let log = RemovalLog(directory: root.appendingPathComponent("log"))
        try log.append(RemovalRecord(
            path: target.path,
            logicalBytes: 1,
            allocatedBytes: 1,
            unreadableFiles: 0,
            cloneStatusUnknownFiles: 0,
            evidence: .certain,
            method: "finderTrash",
            trashedURL: trashed,
            timestamp: Date()
        ))
        let preferences = makePreferences()

        preferences.chooseUninstallTarget(target, log: log)

        XCTAssertEqual(preferences.rememberedIdentifiers(for: target), ["com.example.notes"])
    }

    func testAnEarlierVersionsListOfTargetsKeepsOnlyTheNewest() {
        let store = InMemoryDefaults.Store()
        let defaults = InMemoryDefaults(store: store)
        defaults.set(
            ["/Applications/Notes.app", "/Applications/Mail.app", "/Applications/Maps.app"],
            forKey: "preferences.uninstall.targets"
        )

        XCTAssertEqual(Preferences(defaults: defaults).uninstallTargets, [application("Maps")])
    }

    // MARK: - When the column is read again

    private func module(_ state: ModuleState, items: [CleanupItem] = []) -> CleanerStore.Module {
        var module = CleanerStore.Module(
            id: ScanModule.uninstaller.id,
            title: "Uninstaller",
            symbolName: "trash",
            dimension: .disk
        )
        module.state = state
        module.items = items
        return module
    }

    private func bundleRow() -> CleanupItem {
        CleanupItem(
            id: "uninstall.bundle.Applications-Notes-app",
            groupID: UninstallGroup.application,
            title: "Notes",
            path: application("Notes"),
            dimension: .disk,
            logicalBytes: 1,
            reclaimableBytes: 1,
            evidence: .certain,
            risk: .on,
            method: .finderTrash,
            reversibility: .trash,
            warning: nil,
            preconditions: []
        )
    }

    func testTheSameApplicationReadWithItsBundleWhereItIsNeedsNothing() {
        XCTAssertFalse(UninstallTargets.needsReading(
            module: module(.ready, items: [bundleRow()]),
            wasChosen: true,
            identitiesChanged: false,
            bundleIsThere: true
        ))
    }

    func testABundleThatCameBackIsReadAgain() {
        XCTAssertTrue(UninstallTargets.needsReading(
            module: module(.ready),
            wasChosen: true,
            identitiesChanged: false,
            bundleIsThere: true
        ))
    }

    func testABundleThatWentIsReadAgain() {
        XCTAssertTrue(UninstallTargets.needsReading(
            module: module(.ready, items: [bundleRow()]),
            wasChosen: true,
            identitiesChanged: false,
            bundleIsThere: false
        ))
    }

    func testAnIdentityRecoveredOnChoosingIsReadAgain() {
        XCTAssertTrue(UninstallTargets.needsReading(
            module: module(.ready),
            wasChosen: true,
            identitiesChanged: true,
            bundleIsThere: false
        ))
    }

    func testAReadingUnderWayForTheSameApplicationIsNotStartedTwice() {
        XCTAssertFalse(UninstallTargets.needsReading(
            module: module(.scanning),
            wasChosen: true,
            identitiesChanged: false,
            bundleIsThere: false
        ))
    }

    func testAnotherApplicationIsAlwaysRead() {
        XCTAssertTrue(UninstallTargets.needsReading(
            module: module(.scanning),
            wasChosen: false,
            identitiesChanged: false,
            bundleIsThere: true
        ))
        XCTAssertTrue(UninstallTargets.needsReading(
            module: nil,
            wasChosen: true,
            identitiesChanged: false,
            bundleIsThere: true
        ))
    }

    func testTheUninstallerIsBuiltWithTheChosenApplication() throws {
        let preferences = makePreferences()
        preferences.chooseUninstallTarget(application("Notes"))

        let cleaner = try XCTUnwrap(
            CleanerModules.production(for: preferences)
                .compactMap { $0 as? UninstallerCleaner }
                .first
        )

        XCTAssertEqual(cleaner.targets, [application("Notes")])
        XCTAssertEqual(cleaner.removal, .trash)
    }

    func testTheRemovalMethodReachesTheUninstaller() throws {
        let preferences = makePreferences()
        preferences.removalMethod = .permanent

        let cleaner = try XCTUnwrap(
            CleanerModules.production(for: preferences)
                .compactMap { $0 as? UninstallerCleaner }
                .first
        )

        XCTAssertEqual(cleaner.removal, .permanent)
    }
}
