import XCTest
@testable import CleanerKit

final class DeviceBackupInventoryTests: XCTestCase {
    private var root: URL!
    private var home: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DeviceBackupTests-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var inventory: DeviceBackupInventory { DeviceBackupInventory(homeDirectory: home) }

    @discardableResult
    private func makeBackup(
        _ udid: String,
        info: [String: Any]? = nil,
        manifest: [String: Any]? = nil,
        status: [String: Any]? = nil
    ) throws -> URL {
        let directory = inventory.directory.appendingPathComponent(udid)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(info, to: directory.appendingPathComponent("Info.plist"))
        try write(manifest, to: directory.appendingPathComponent("Manifest.plist"))
        try write(status, to: directory.appendingPathComponent("Status.plist"))
        return directory
    }

    private func write(_ value: [String: Any]?, to url: URL) throws {
        guard let value else { return }
        let data = try PropertyListSerialization.data(
            fromPropertyList: value,
            format: .xml,
            options: 0
        )
        try data.write(to: url)
    }

    func testMetadataIsReadFromTheThreePlists() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try makeBackup(
            "00008110-000A1B2C3D",
            info: [
                "Display Name": "Someone's iPhone",
                "Product Name": "iPhone 17 Pro",
                "Product Version": "26.4",
                "Last Backup Date": date,
            ],
            manifest: ["IsEncrypted": true],
            status: ["SnapshotState": "finished"]
        )

        let backup = try XCTUnwrap(inventory.backups().first)

        XCTAssertEqual(backup.deviceName, "Someone's iPhone")
        XCTAssertEqual(backup.productName, "iPhone 17 Pro")
        XCTAssertEqual(backup.productVersion, "26.4")
        XCTAssertEqual(backup.lastBackupDate, date)
        XCTAssertEqual(backup.isEncrypted, true)
        XCTAssertTrue(backup.isFinished)
        XCTAssertTrue(backup.hasMetadata)
    }

    func testUnreadableInfoPlistStillProducesABackup() throws {
        let directory = try makeBackup("11112222-3333")
        try Data("not a plist".utf8).write(to: directory.appendingPathComponent("Info.plist"))

        let backup = try XCTUnwrap(inventory.backups().first)

        XCTAssertFalse(backup.hasMetadata)
        XCTAssertNil(backup.deviceName)
        XCTAssertEqual(backup.url.lastPathComponent, "11112222-3333")
    }

    func testUnfinishedSnapshotIsReportedAndAMissingStatusIsNot() throws {
        try makeBackup("aaaa", info: ["Display Name": "iPad"], status: ["SnapshotState": "uninstall"])
        try makeBackup("bbbb", info: ["Display Name": "iPhone"])

        let backups = inventory.backups()

        XCTAssertEqual(backups.map(\.isFinished), [false, true])
    }

    func testBothDirectorySpellingsAreListedAndOrdered() throws {
        try makeBackup("00008110-ABC")
        try makeBackup("00008110-ABC-20260101-120000")

        XCTAssertEqual(
            inventory.backups().map { $0.url.lastPathComponent },
            ["00008110-ABC", "00008110-ABC-20260101-120000"]
        )
    }

    func testAnUnreadableManifestLeavesTheEncryptionStateUnknown() throws {
        let directory = try makeBackup("cccc", info: ["Display Name": "iPhone"])
        try Data("half written".utf8).write(to: directory.appendingPathComponent("Manifest.plist"))

        let backup = try XCTUnwrap(inventory.backups().first)

        XCTAssertNil(backup.isEncrypted)
    }

    func testAnAbsentManifestLeavesTheEncryptionStateUnknownToo() throws {
        try makeBackup("dddd", info: ["Display Name": "iPhone"])

        XCTAssertNil(try XCTUnwrap(inventory.backups().first).isEncrypted)
    }

    func testAnUnencryptedManifestSaysSo() throws {
        try makeBackup("eeee", manifest: ["IsEncrypted": false])

        XCTAssertEqual(try XCTUnwrap(inventory.backups().first).isEncrypted, false)
    }

    func testTheStatusFileIsCarriedWithTheDateItWasReadAt() throws {
        try makeBackup("ffff", status: ["SnapshotState": "finished"])
        try makeBackup("gggg", info: ["Display Name": "iPad"])

        let backups = inventory.backups()

        XCTAssertEqual(backups[0].statusURL.lastPathComponent, "Status.plist")
        XCTAssertNotNil(backups[0].statusModificationDate)
        XCTAssertNil(backups[1].statusModificationDate, "a missing file has no date")
    }

    func testAMissingBackupDirectoryIsAnEmptyList() {
        XCTAssertTrue(inventory.backups().isEmpty)
    }
}
