import XCTest
@testable import CleanerKit

final class UninstallTargetIdentityTests: XCTestCase {
    private var root: URL!
    private var log: RemovalLog!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("UninstallTargetIdentityTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        log = RemovalLog(directory: root.appendingPathComponent("log"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeBundle(at url: URL, identifier: String) throws {
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleIdentifier": identifier], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    private func recordTrashing(_ target: URL, to trashed: URL?, at timestamp: Date = Date()) throws {
        try log.append(RemovalRecord(
            path: target.path,
            logicalBytes: 1,
            allocatedBytes: 1,
            unreadableFiles: 0,
            cloneStatusUnknownFiles: 0,
            evidence: .certain,
            method: "trash",
            trashedURL: trashed,
            timestamp: timestamp
        ))
    }

    func testAnInstalledTargetNeedsNothingFromTheLog() throws {
        let target = root.appendingPathComponent("Applications/Notes.app")
        try makeBundle(at: target, identifier: "com.example.notes")

        XCTAssertEqual(UninstallTargetIdentity.fromTrashedCopy(of: target, log: log), [])
    }

    func testAGoneTargetIsIdentifiedByTheCopyItWasTrashedTo() throws {
        let target = root.appendingPathComponent("Applications/Notes.app")
        let trashed = root.appendingPathComponent("Trash/Notes.app")
        try makeBundle(at: trashed, identifier: "com.example.notes")
        try recordTrashing(target, to: trashed)

        XCTAssertEqual(UninstallTargetIdentity.fromTrashedCopy(of: target, log: log), ["com.example.notes"])
    }

    func testATrashedCopySinceEmptiedGivesNothing() throws {
        let target = root.appendingPathComponent("Applications/Notes.app")
        try recordTrashing(target, to: root.appendingPathComponent("Trash/Notes.app"))

        XCTAssertEqual(UninstallTargetIdentity.fromTrashedCopy(of: target, log: log), [])
    }

    func testAnOlderRemovalAtTheSamePathIsNotAskedWhenTheLatestIsGone() throws {
        let target = root.appendingPathComponent("Applications/Notes.app")
        let older = root.appendingPathComponent("Trash/Notes 2.app")
        try makeBundle(at: older, identifier: "com.example.oldnotes")
        try recordTrashing(target, to: older, at: Date(timeIntervalSinceNow: -86_400))
        try recordTrashing(target, to: root.appendingPathComponent("Trash/Notes.app"))

        XCTAssertEqual(UninstallTargetIdentity.fromTrashedCopy(of: target, log: log), [])
    }
}
