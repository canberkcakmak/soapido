import XCTest
@testable import CleanerKit

final class UserJunkCleanerTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var volume: URL!
    private let reference = Date(timeIntervalSince1970: 1_800_000_000)
    private static let day: TimeInterval = 24 * 60 * 60

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("UserJunkCleanerTests-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        volume = root.appendingPathComponent("Volumes/Yedek")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    @discardableResult
    private func makeFile(_ relativePath: String, in directory: URL, bytes: Int = 64) throws -> URL {
        let url = directory.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 5, count: bytes).write(to: url)
        return url
    }

    @discardableResult
    private func makeBackup(
        _ udid: String,
        info: [String: Any]? = ["Display Name": "iPhone", "Product Name": "iPhone 17"],
        status: [String: Any]? = nil,
        bytes: Int = 2_048
    ) throws -> URL {
        let directory = home
            .appendingPathComponent("Library/Application Support/MobileSync/Backup")
            .appendingPathComponent(udid)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(repeating: 6, count: bytes).write(to: directory.appendingPathComponent("Manifest.db"))
        if let info {
            try PropertyListSerialization
                .data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: directory.appendingPathComponent("Info.plist"))
        }
        if let status {
            try PropertyListSerialization
                .data(fromPropertyList: status, format: .xml, options: 0)
                .write(to: directory.appendingPathComponent("Status.plist"))
        }
        return directory
    }

    private func makeCleaner(
        sections: UserJunkCleaner.Sections? = .all,
        removal: RemovalPreference = .trash,
        volumes: [TrashInventory.MountedVolume] = [],
        downloadAges: [String: TimeInterval] = [:],
        usesModificationDate: Bool = false,
        attachedImages: Set<String> = [],
        onDownloadsRead: (@Sendable (URL) -> Void)? = nil
    ) -> UserJunkCleaner {
        let reference = reference
        let trash = TrashInventory(homeDirectory: home, userID: 501, volumes: { volumes })
        let downloads = DownloadsInventory(
            downloadsDirectory: home.appendingPathComponent("Downloads"),
            now: { reference },
            readDates: { url in
                onDownloadsRead?(url)
                guard let age = downloadAges[url.lastPathComponent] else { return (nil, nil) }
                let date = reference.addingTimeInterval(-age)
                return usesModificationDate ? (nil, date) : (date, nil)
            }
        )
        guard let sections else {
            return UserJunkCleaner(
                homeDirectory: home,
                removal: removal,
                trash: trash,
                downloads: downloads,
                attachedImages: { attachedImages }
            )
        }
        return UserJunkCleaner(
            homeDirectory: home,
            sections: sections,
            removal: removal,
            trash: trash,
            downloads: downloads,
            attachedImages: { attachedImages }
        )
    }

    private func item(_ id: String, in items: [CleanupItem]) throws -> CleanupItem {
        try XCTUnwrap(items.first { $0.id == id }, "item not found: \(id)")
    }

    private func items(withPrefix prefix: String, in items: [CleanupItem]) -> [CleanupItem] {
        items.filter { $0.id.hasPrefix(prefix) }
    }

    // MARK: - Trash

    func testTrashRowIsPermanentIrreversibleAndNeverPreselected() async throws {
        try makeFile(".Trash/old.dmg", in: home, bytes: 4_096)

        let result = await makeCleaner().scan()
        let row = try XCTUnwrap(items(withPrefix: "junk.trash.", in: result.items).first)

        XCTAssertEqual(row.risk, .off)
        XCTAssertEqual(row.method, .permanent)
        XCTAssertEqual(row.reversibility, .none)
        XCTAssertNotNil(row.warning)
        XCTAssertEqual(row.path?.lastPathComponent, ".Trash")
        XCTAssertEqual(row.removalPaths.map(\.lastPathComponent), ["old.dmg"])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(row.reclaimableBytes), 4_096)
    }

    func testATrashedCloneWhoseOriginalIsOutsideTheScanPromisesNothing() async throws {
        let original = try makeFile("Belgeler/film.mov", in: home, bytes: 4_000_000)
        let trashed = home.appendingPathComponent(".Trash/film copy.mov")
        try FileManager.default.createDirectory(
            at: trashed.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let cloned = original.path.withCString { source in
            trashed.path.withCString { destination in
                clonefile(source, destination, 0)
            }
        }
        try XCTSkipUnless(cloned == 0, "clonefile is not supported (not APFS)")

        let result = await makeCleaner(sections: .trash).scan()
        let row = try XCTUnwrap(items(withPrefix: "junk.trash.", in: result.items).first)

        XCTAssertEqual(row.reclaimableBytes, 0)
        XCTAssertEqual(row.removalPaths.count, 1)
        XCTAssertTrue(result.items.contains { $0.id == "junk.note.shared-clones" })
    }

    func testTwoClonesBothInTheTrashKeepTheirBytes() async throws {
        let first = try makeFile(".Trash/film.mov", in: home, bytes: 4_000_000)
        let second = home.appendingPathComponent(".Trash/film copy.mov")
        let cloned = first.path.withCString { source in
            second.path.withCString { destination in
                clonefile(source, destination, 0)
            }
        }
        try XCTSkipUnless(cloned == 0, "clonefile is not supported (not APFS)")

        let result = await makeCleaner(sections: .trash).scan()
        let row = try XCTUnwrap(items(withPrefix: "junk.trash.", in: result.items).first)

        XCTAssertGreaterThanOrEqual(try XCTUnwrap(row.reclaimableBytes), 4_000_000)
        XCTAssertFalse(result.items.contains { $0.id == "junk.note.shared-clones" })
    }

    func testTheTrashRowStaysPermanentWhateverThePreferenceSays() async throws {
        try makeFile(".Trash/old.dmg", in: home)

        let result = await makeCleaner(removal: .trash).scan()
        let row = try XCTUnwrap(items(withPrefix: "junk.trash.", in: result.items).first)

        XCTAssertEqual(row.method, .permanent)
    }

    func testEveryMountedVolumeContributesItsOwnBin() async throws {
        try makeFile(".Trash/a.bin", in: home)
        try makeFile(".Trashes/501/b.bin", in: volume)

        let result = await makeCleaner(volumes: [(url: volume, name: "Yedek", isReadOnly: false)]).scan()

        XCTAssertEqual(items(withPrefix: "junk.trash.", in: result.items).count, 2)
    }

    // MARK: - Device backups

    func testBackupRowIsLockedFollowsThePreferenceAndCarriesItsWarning() async throws {
        try makeBackup("00008110-AAA")

        let result = await makeCleaner().scan()
        let row = try item("junk.backup.00008110-AAA", in: result.items)

        XCTAssertEqual(row.risk, .locked)
        XCTAssertEqual(row.method, .trash)
        XCTAssertEqual(row.reversibility, .trash)
        XCTAssertNotNil(row.warning)
        XCTAssertTrue(row.unmetPreconditions.isEmpty)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(row.reclaimableBytes), 2_048)
    }

    func testABackupWhoseManifestCouldNotBeReadCarriesTheUnknownWarning() async throws {
        let directory = try makeBackup("00008110-GGG")
        try Data("half written".utf8).write(to: directory.appendingPathComponent("Manifest.plist"))
        try PropertyListSerialization
            .data(fromPropertyList: ["IsEncrypted": true], format: .xml, options: 0)
            .write(to: try makeBackup("00008110-HHH").appendingPathComponent("Manifest.plist"))

        let result = await makeCleaner().scan()

        XCTAssertEqual(
            try item("junk.backup.00008110-GGG", in: result.items).warning,
            L("junk.backup.warning.unknown_encryption")
        )
        XCTAssertEqual(
            try item("junk.backup.00008110-HHH", in: result.items).warning,
            L("junk.backup.warning.encrypted")
        )
    }

    func testTheBackupPreconditionIsRecheckedAgainstTheStatusFile() async throws {
        try makeBackup("00008110-III", status: ["SnapshotState": "finished"])

        let result = await makeCleaner().scan()
        let row = try item("junk.backup.00008110-III", in: result.items)
        let precondition = try XCTUnwrap(row.preconditions.first)

        guard case .fileUnchanged(let url, let modifiedAt) = precondition.check else {
            return XCTFail("beklenen .fileUnchanged, gelen \(precondition.check)")
        }
        XCTAssertEqual(url.lastPathComponent, "Status.plist")
        XCTAssertNotNil(modifiedAt)
    }

    func testAnUnfinishedBackupCarriesAnUnmetPrecondition() async throws {
        try makeBackup("00008110-BBB", status: ["SnapshotState": "uninstall"])

        let result = await makeCleaner().scan()
        let row = try item("junk.backup.00008110-BBB", in: result.items)

        XCTAssertEqual(row.unmetPreconditions.count, 1)
    }

    func testNoDeviceIdentifierFromTheBackupPlistReachesTheRow() async throws {
        try makeBackup(
            "00008110-CCC",
            info: [
                "Display Name": "iPhone",
                "Product Name": "iPhone 17",
                "Serial Number": "F2LW30ABCDEF",
                "IMEI": "353881234567890",
                "ICCID": "8990011234567890123",
            ]
        )

        let result = await makeCleaner().scan()
        let row = try item("junk.backup.00008110-CCC", in: result.items)

        for secret in ["F2LW30ABCDEF", "353881234567890", "8990011234567890123"] {
            XCTAssertFalse(row.id.contains(secret), "the identifier leaked into the row id: \(secret)")
            XCTAssertFalse(row.title.contains(secret), "the identifier leaked into the title: \(secret)")
        }
    }

    // MARK: - Mail

    func testTheMailboxRowIsAnExplanationWithNoFigure() async throws {
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Library/Mail/V10"),
            withIntermediateDirectories: true
        )

        let result = await makeCleaner().scan()
        let row = try item("junk.mail.storage", in: result.items)

        XCTAssertEqual(row.risk, .info)
        XCTAssertNil(row.reclaimableBytes)
        guard case .notRemovable = row.method else {
            return XCTFail("the mailbox row looks removable")
        }
    }

    func testMailDownloadsAreMeasuredAndOptIn() async throws {
        try makeFile(
            "Library/Containers/com.apple.mail/Data/Library/Mail Downloads/1/big.pdf",
            in: home,
            bytes: 8_192
        )

        let result = await makeCleaner().scan()
        let row = try item("junk.mail.downloads", in: result.items)

        XCTAssertEqual(row.risk, .off)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(row.reclaimableBytes), 8_192)
    }

    // MARK: - Downloads

    func testDownloadRowsAreNeverPreselected() async throws {
        try makeFile("Downloads/archive.zip", in: home, bytes: 4_096)

        let result = await makeCleaner(downloadAges: ["archive.zip": 40 * Self.day]).scan()
        let rows = items(withPrefix: "junk.downloads.", in: result.items)
            .filter { $0.risk.isSelectable }

        XCTAssertFalse(rows.isEmpty)
        XCTAssertTrue(rows.allSatisfy { $0.risk == .off })
    }

    func testTheListIsCappedAndTheRemainderIsOneUnselectableRow() async throws {
        var ages: [String: TimeInterval] = [:]
        for index in 1...25 {
            let name = "file-\(index).bin"
            try makeFile("Downloads/\(name)", in: home, bytes: index * 8_192)
            ages[name] = 40 * Self.day
        }

        let result = await makeCleaner(downloadAges: ages).scan()
        let selectable = items(withPrefix: "junk.downloads.", in: result.items)
            .filter { $0.risk.isSelectable }
        let remainder = try item("junk.downloads.remainder", in: result.items)

        XCTAssertEqual(selectable.count, DownloadsInventory.maximumRows)
        XCTAssertEqual(
            Set(selectable.map(\.title)),
            Set((6...25).map { "file-\($0).bin" }),
            "the listed entries are not the largest"
        )
        XCTAssertEqual(remainder.risk, .info)
        XCTAssertNil(remainder.reclaimableBytes)
    }

    func testTheCriterionRowIsEmittedOnceAndWarnsOnlyInTheFallbackCase() async throws {
        try makeFile("Downloads/a.zip", in: home)
        try makeFile("Downloads/b.zip", in: home)
        let ages = ["a.zip": 40 * Self.day, "b.zip": 90 * Self.day]

        let added = await makeCleaner(downloadAges: ages).scan()
        let modified = await makeCleaner(downloadAges: ages, usesModificationDate: true).scan()

        XCTAssertEqual(items(withPrefix: "junk.downloads.criterion", in: added.items).count, 1)
        XCTAssertNil(try item("junk.downloads.criterion", in: added.items).warning)
        XCTAssertNotNil(try item("junk.downloads.criterion", in: modified.items).warning)
    }

    func testTurningTheDownloadsSectionOffLeavesTheFolderAlone() async throws {
        try makeFile("Downloads/installer.dmg", in: home)
        let reads = ReadCounter()

        let result = await makeCleaner(
            sections: [.trash, .deviceBackups, .mail],
            downloadAges: ["installer.dmg": 40 * Self.day],
            onDownloadsRead: { _ in reads.increment() }
        ).scan()

        let rows = items(withPrefix: "junk.downloads.", in: result.items)
        XCTAssertEqual(rows.map(\.id), ["junk.downloads.off"])
        XCTAssertEqual(rows.first?.risk, .info)
        XCTAssertEqual(reads.count, 0)
    }

    func testTheShippedDefaultNeverReachesTheDownloadsFolder() async throws {
        try makeFile("Downloads/installer.dmg", in: home)
        let reads = ReadCounter()

        let result = await makeCleaner(
            sections: nil,
            downloadAges: ["installer.dmg": 40 * Self.day],
            onDownloadsRead: { _ in reads.increment() }
        ).scan()

        XCTAssertEqual(reads.count, 0)
        XCTAssertNil(result.items.first { $0.id.hasPrefix("junk.downloads.") && $0.risk != .info })
    }

    func testTheSkippedDownloadsRowSaysWhatItWouldCoverAndCannotBeActedOn() async throws {
        let result = await makeCleaner(sections: nil).scan()

        let row = try item("junk.downloads.off", in: result.items)
        XCTAssertEqual(row.groupID, JunkGroup.downloads)
        XCTAssertEqual(row.risk, .info)
        XCTAssertNil(row.path)
        XCTAssertNil(row.reclaimableBytes)
        XCTAssertEqual(row.logicalBytes, 0)
        guard case .notRemovable = row.method else {
            return XCTFail("the row looks removable")
        }
        XCTAssertNotNil(row.warning)
    }

    // MARK: - Measurement

    func testAFileLinkedIntoTwoSectionsIsPromisedByNeitherRow() async throws {
        let trashed = try makeFile(".Trash/shared.bin", in: home, bytes: 200_000)
        let download = home.appendingPathComponent("Downloads/shared.bin")
        try FileManager.default.createDirectory(
            at: download.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.linkItem(at: trashed, to: download)

        let result = await makeCleaner(downloadAges: ["shared.bin": 40 * Self.day]).scan()
        let trashRow = try XCTUnwrap(items(withPrefix: "junk.trash.", in: result.items).first)
        let downloadRow = try XCTUnwrap(
            items(withPrefix: "junk.downloads.", in: result.items).first { $0.risk.isSelectable }
        )

        XCTAssertEqual(trashRow.reclaimableBytes, 0)
        XCTAssertEqual(downloadRow.reclaimableBytes, 0)
        XCTAssertTrue(result.items.contains { $0.id == "junk.note.shared-rows" })
    }

    // MARK: - Shape

    func testEveryRowNeedingConsentCarriesAWarning() async throws {
        try makeFile(".Trash/old.dmg", in: home)
        try makeBackup("00008110-DDD")
        try makeFile("Downloads/installer.dmg", in: home)
        try makeFile(
            "Library/Containers/com.apple.mail/Data/Library/Mail Downloads/1/a.pdf",
            in: home
        )

        let result = await makeCleaner(downloadAges: ["installer.dmg": 40 * Self.day]).scan()
        let needingConsent = result.items.filter { $0.risk.requiresWarning }

        XCTAssertFalse(needingConsent.isEmpty)
        for row in needingConsent {
            XCTAssertNotNil(row.warning, "item without a warning: \(row.id)")
        }
    }

    func testIdentifiersAreUniqueAcrossAFullScan() async throws {
        try makeFile(".Trash/a.bin", in: home)
        try makeFile(".Trashes/501/b.bin", in: volume)
        try makeBackup("00008110-EEE")
        try makeBackup("00008110-FFF")
        var ages: [String: TimeInterval] = [:]
        for index in 1...20 {
            let name = "file-\(index).bin"
            try makeFile("Downloads/\(name)", in: home, bytes: index * 4_096)
            ages[name] = 40 * Self.day
        }

        let result = await makeCleaner(
            volumes: [(url: volume, name: "Yedek", isReadOnly: false)],
            downloadAges: ages
        ).scan()
        let ids = result.items.map(\.id)

        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testAnEmptyHomeProducesNoRemovableRows() async {
        let result = await makeCleaner().scan()

        XCTAssertTrue(result.items.allSatisfy { $0.risk == .info })
        XCTAssertTrue(result.unreadablePaths.isEmpty)
    }

    // MARK: - Access

    func testARefusedRootCostsARowAndIsReported() async throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        let downloads = home.appendingPathComponent("Downloads")
        try makeFile("Downloads/installer.dmg", in: home)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: downloads.path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: downloads.path
            )
        }

        let result = await makeCleaner(downloadAges: ["installer.dmg": 40 * Self.day]).scan()
        let row = try XCTUnwrap(
            result.items.first { $0.id.hasPrefix("junk.permission.") },
            "no permission row was produced"
        )

        XCTAssertEqual(row.risk, .info)
        XCTAssertNil(row.reclaimableBytes)
        XCTAssertEqual(row.groupID, JunkGroup.downloads)
        XCTAssertTrue(items(withPrefix: "junk.downloads.", in: result.items).isEmpty)
        XCTAssertEqual(
            result.unreadablePaths.map { $0.url.lastPathComponent },
            ["Downloads"]
        )
    }

    func testAPartlyReadableTreeReportsWhatItCouldReadAndAdmitsIt() async throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        try makeFile(".Trash/readable.bin", in: home, bytes: 4_096)
        let closed = home.appendingPathComponent(".Trash/closed")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 2_048).write(to: closed.appendingPathComponent("hidden.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path)
        }

        let result = await makeCleaner().scan()
        let row = try XCTUnwrap(items(withPrefix: "junk.trash.", in: result.items).first)

        XCTAssertTrue(row.isPartialMeasurement)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(row.reclaimableBytes), 4_096)
        XCTAssertFalse(result.unreadablePaths.isEmpty)
    }

    // MARK: - What it says it is about to look in

    func testOnlyTheSectionsThatRunAreNamedInAdvance() {
        XCTAssertEqual(
            makeCleaner(sections: .default).plannedGroupIDs,
            [JunkGroup.trash, JunkGroup.deviceBackups, JunkGroup.firmware, JunkGroup.mail]
        )
        XCTAssertEqual(
            makeCleaner(sections: .all).plannedGroupIDs,
            [
                JunkGroup.trash, JunkGroup.deviceBackups, JunkGroup.firmware,
                JunkGroup.mail, JunkGroup.installers, JunkGroup.downloads,
            ]
        )
        XCTAssertEqual(makeCleaner(sections: .trash).plannedGroupIDs, [JunkGroup.trash])
    }

    func testEveryHeadingTheScanReportsUnderWasNamedBeforeIt() async throws {
        try makeFile(".Trash/old.dmg", in: home, bytes: 4_096)
        try makeBackup("00008120-001A2D3C")
        try makeFile(
            "Library/Containers/com.apple.mail/Data/Library/Mail Downloads/1/big.pdf",
            in: home,
            bytes: 8_192
        )
        try makeFile("Downloads/installer.dmg", in: home, bytes: 4_096)
        let cleaner = makeCleaner(downloadAges: ["installer.dmg": 40 * Self.day])

        let result = await cleaner.scan()
        let reported = Set(result.items.filter { $0.risk.isSelectable }.compactMap(\.groupID))

        XCTAssertFalse(reported.isEmpty)
        XCTAssertEqual(reported.subtracting(cleaner.plannedGroupIDs), [])
    }

    // MARK: - Installers

    func testAnInstallerIsListedOnceUnderItsOwnHeadingWhateverItsAge() async throws {
        let downloads = home.appendingPathComponent("Downloads")
        try makeFile("Tool.dmg", in: downloads, bytes: 8_192)
        try makeFile("notes.txt", in: downloads)

        let result = await makeCleaner(downloadAges: [
            "Tool.dmg": 90 * Self.day,
            "notes.txt": 90 * Self.day,
        ]).scan()

        let installers = items(withPrefix: "junk.installer.", in: result.items)
        XCTAssertEqual(installers.map(\.title), ["Tool.dmg"])
        XCTAssertEqual(installers.first?.groupID, JunkGroup.installers)
        XCTAssertEqual(installers.first?.risk, .off)
        let stale = items(withPrefix: "junk.downloads.", in: result.items).map(\.title)
        XCTAssertTrue(stale.contains("notes.txt"))
        XCTAssertFalse(stale.contains("Tool.dmg"))
    }

    func testAnAttachedDiskImageCannotBeRemoved() async throws {
        let image = try makeFile("Mounted.dmg", in: home.appendingPathComponent("Downloads"))

        let result = await makeCleaner(attachedImages: [PathIdentity.canonical(image)]).scan()
        let row = try XCTUnwrap(items(withPrefix: "junk.installer.", in: result.items).first)

        XCTAssertTrue(row.preconditions.contains { !$0.isSatisfied })
    }

    func testInstallersAreNotLookedForUntilDownloadsIsConnected() async throws {
        try makeFile("Tool.pkg", in: home.appendingPathComponent("Downloads"))

        let result = await makeCleaner(sections: .default).scan()

        XCTAssertTrue(items(withPrefix: "junk.installer.", in: result.items).isEmpty)
    }

    // MARK: - Device software

    func testARestoreImageIsOfferedUnselectedUnderItsOwnHeading() async throws {
        let directory = home.appendingPathComponent("Library/iTunes/iPad Software Updates")
        try makeFile("iPad_10.2_18.7.10_22H374_Restore.ipsw", in: directory, bytes: 8_192)
        try makeFile("notes.txt", in: directory)

        let result = await makeCleaner().scan()
        let rows = items(withPrefix: "junk.firmware.", in: result.items)

        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.groupID, JunkGroup.firmware)
        XCTAssertEqual(row.risk, .off)
        XCTAssertTrue(row.title.contains("18.7.10"))
        XCTAssertTrue(row.title.contains("iPad"))
        XCTAssertNotNil(row.warning)
    }

    func testRestoreImageNamesAreReadForDeviceAndVersion() {
        XCTAssertEqual(
            FirmwareInventory.parse("iPad_10.2_18.7.10_22H374_Restore").version, "18.7.10"
        )
        let phone = FirmwareInventory.parse("iPhone17,1_26.0_23A341_Restore")
        XCTAssertEqual(phone.device, "iPhone")
        XCTAssertEqual(phone.version, "26.0")
        XCTAssertNil(FirmwareInventory.parse("something_else").device)
    }
}

private final class ReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() {
        lock.lock()
        defer { lock.unlock() }
        value += 1
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
