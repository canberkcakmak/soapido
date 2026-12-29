import XCTest
@testable import CleanerKit

private final class ConcurrentFailureCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var errors: [Error] = []

    func record(_ error: Error) {
        lock.lock()
        defer { lock.unlock() }
        errors.append(error)
    }

    var collected: [Error] {
        lock.lock()
        defer { lock.unlock() }
        return errors
    }
}

final class RemoverTests: XCTestCase {
    private var directory: URL!
    private var log: RemovalLog!
    private var logDirectory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("RemoverTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        logDirectory = directory.appendingPathComponent("log")
        log = RemovalLog(directory: logDirectory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testTrashMovesFileAndRecordsItsNewLocation() throws {
        let file = directory.appendingPathComponent("trashme.bin")
        try Data(repeating: 5, count: 1000).write(to: file)

        let record = try Remover.remove(url: file, method: .trash, evidence: .certain, log: log)

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let restored = try XCTUnwrap(record.trashedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: restored.path))
        try? FileManager.default.removeItem(at: restored)
    }

    func testPermanentRemovalLeavesNoTrashURL() throws {
        let file = directory.appendingPathComponent("gone.bin")
        try Data(repeating: 5, count: 1000).write(to: file)

        let record = try Remover.remove(url: file, method: .permanent, evidence: .certain, log: log)

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(record.trashedURL)
        XCTAssertEqual(record.allocatedBytes > 0, true)
    }

    func testRemovingMissingFileThrowsInsteadOfReportingSuccess() {
        let missing = directory.appendingPathComponent("missing.bin")
        XCTAssertThrowsError(try Remover.remove(url: missing, method: .permanent, evidence: .certain, log: log))
    }

    func testRemovalWritesItsOwnRecordWithoutTheCallerAskingForIt() throws {
        let file = directory.appendingPathComponent("recorded.bin")
        try Data(repeating: 6, count: 4096).write(to: file)

        let record = try Remover.remove(url: file, method: .permanent, evidence: .weak, log: log)
        let written = try log.records(on: record.timestamp)

        XCTAssertEqual(written.count, 1)
        let stored = try XCTUnwrap(written.first)
        XCTAssertEqual(stored.path, file.path)
        XCTAssertEqual(stored.method, "permanent")
        XCTAssertEqual(stored.evidence, .weak)
        XCTAssertEqual(stored.logicalBytes, record.logicalBytes)
        XCTAssertEqual(stored.allocatedBytes, record.allocatedBytes)
        XCTAssertEqual(stored, record)
    }

    func testFailedRecordWriteIsReportedWithoutClaimingTheRemovalFailed() throws {
        let file = directory.appendingPathComponent("unlogged.bin")
        try Data(repeating: 6, count: 4096).write(to: file)
        try Data().write(to: directory.appendingPathComponent("blocked-log"))
        let blockedLog = RemovalLog(directory: directory.appendingPathComponent("blocked-log"))

        XCTAssertThrowsError(
            try Remover.remove(url: file, method: .permanent, evidence: .certain, log: blockedLog)
        ) { error in
            guard case RemovalError.recordNotWritten(let record, _) = error else {
                return XCTFail("expected recordNotWritten, got \(error)")
            }
            XCTAssertEqual(record.path, file.path)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path),
                       "the file is gone even if the record could not be written")
    }

    func testDirectoryRemovalRecordsTheBytesTheTreeActuallyHeld() throws {
        let tree = directory.appendingPathComponent("tree")
        let nested = tree.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 3_000_000).write(to: tree.appendingPathComponent("a.bin"))
        try Data(repeating: 2, count: 2_000_000).write(to: nested.appendingPathComponent("b.bin"))

        let record = try Remover.remove(url: tree, method: .permanent, evidence: .certain, log: log)

        XCTAssertFalse(FileManager.default.fileExists(atPath: tree.path))
        XCTAssertEqual(record.logicalBytes, 5_000_000)
        XCTAssertGreaterThanOrEqual(record.allocatedBytes, 5_000_000)
        XCTAssertLessThan(record.allocatedBytes, 6_000_000)
    }

    func testDirectoryRemovalCountsAHardLinkedPairOnce() throws {
        let tree = directory.appendingPathComponent("linked")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let original = tree.appendingPathComponent("a.bin")
        try Data(repeating: 3, count: 4_000_000).write(to: original)
        try FileManager.default.linkItem(at: original, to: tree.appendingPathComponent("b.bin"))

        let record = try Remover.remove(url: tree, method: .permanent, evidence: .certain, log: log)

        XCTAssertEqual(record.logicalBytes, 4_000_000)
        XCTAssertLessThan(record.allocatedBytes, 5_000_000)
    }

    func testLogRoundTripsRecords() throws {
        let record = RemovalRecord(
            path: "/tmp/x",
            logicalBytes: 10,
            allocatedBytes: 16,
            unreadableFiles: 0,
            cloneStatusUnknownFiles: 0,
            evidence: .certain,
            method: "trash",
            trashedURL: nil,
            timestamp: Date(timeIntervalSince1970: 1_757_000_000.75)
        )

        try log.append(record)
        let read = try log.records(on: record.timestamp)

        XCTAssertEqual(read.count, 1)
        XCTAssertEqual(read.first, record)
        XCTAssertEqual(record.timestamp.timeIntervalSince1970, 1_757_000_000)
    }

    func testCorruptedDayFileIsKeptAsideSoTheDayKeepsRecording() throws {
        try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
        let day = Date()
        try Data("{ yarim".utf8).write(to: dayFileURL(for: day))

        for index in 1...2 {
            let file = directory.appendingPathComponent("after-corruption-\(index).bin")
            try Data(repeating: 7, count: 1000).write(to: file)
            _ = try Remover.remove(url: file, method: .permanent, evidence: .certain, log: log)
        }

        XCTAssertEqual(try log.records(on: day).count, 2)
        let kept = try FileManager.default
            .contentsOfDirectory(atPath: logDirectory.path)
            .filter { $0.contains(".corrupt-") }
        XCTAssertEqual(kept.count, 1)
        let survived = try Data(contentsOf: logDirectory.appendingPathComponent(try XCTUnwrap(kept.first)))
        XCTAssertEqual(String(decoding: survived, as: UTF8.self), "{ yarim")
    }

    func testTwoLogsOnTheSameDirectoryKeepEveryConcurrentRecord() throws {
        let first = RemovalLog(directory: logDirectory)
        let second = RemovalLog(directory: logDirectory)
        let day = Date(timeIntervalSince1970: 1_757_000_000)
        let total = 100
        let failures = ConcurrentFailureCollector()

        DispatchQueue.concurrentPerform(iterations: total) { index in
            let record = RemovalRecord(
                path: "/tmp/\(index)",
                logicalBytes: 1,
                allocatedBytes: 1,
                unreadableFiles: 0,
                cloneStatusUnknownFiles: 0,
                evidence: .certain,
                method: "permanent",
                trashedURL: nil,
                timestamp: day
            )
            do {
                try (index % 2 == 0 ? first : second).append(record)
            } catch {
                failures.record(error)
            }
        }

        XCTAssertEqual(failures.collected.count, 0, "\(failures.collected)")
        XCTAssertEqual(try first.records(on: day).count, total)
    }

    func testUnreadableSubtreeIsMarkedInTheRecordInsteadOfSilentlyShrinkingIt() throws {
        let tree = directory.appendingPathComponent("partial")
        let closed = tree.appendingPathComponent("closed")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 3_000_000).write(to: tree.appendingPathComponent("open.bin"))
        try Data(repeating: 2, count: 2_000_000).write(to: closed.appendingPathComponent("hidden.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)

        let record = try Remover.remove(url: tree, method: .trash, evidence: .certain, log: log)

        if let trashed = record.trashedURL {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: trashed.appendingPathComponent("closed").path
            )
            try? FileManager.default.removeItem(at: trashed)
        }

        XCTAssertEqual(record.logicalBytes, 3_000_000)
        XCTAssertEqual(record.unreadableFiles, 1)
        let stored = try XCTUnwrap(try log.records(on: record.timestamp).first)
        XCTAssertEqual(stored.unreadableFiles, 1)
    }

    func testRecordedSizeIsWhatDeletingFreesNotWhatTheTreeHolds() throws {
        let tree = directory.appendingPathComponent("linked-out")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let inside = tree.appendingPathComponent("shared.bin")
        try Data(repeating: 2, count: 4_000_000).write(to: inside)
        let outside = directory.appendingPathComponent("kept.bin")
        try FileManager.default.linkItem(at: inside, to: outside)

        let record = try Remover.remove(url: tree, method: .permanent, evidence: .certain, log: log)

        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        XCTAssertEqual(record.logicalBytes, 4_000_000)
        XCTAssertEqual(record.allocatedBytes, 0,
                       "an inode linked outside the tree frees no space")
        let stored = try XCTUnwrap(try log.records(on: record.timestamp).first)
        XCTAssertEqual(stored.allocatedBytes, 0)
    }

    func testADayFileWrittenBeforeTheNewFieldsExistedStillDecodes() throws {
        try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
        let day = Date(timeIntervalSince1970: 1_757_000_000)
        let timestamp = ISO8601DateFormatter().string(from: day)
        let legacy = #"""
        [{"allocatedBytes":16,"evidence":3,"logicalBytes":10,\#
        "method":"trash","path":"/tmp/x","timestamp":"\#(timestamp)"}]
        """#
        try Data(legacy.utf8).write(to: dayFileURL(for: day))

        let read = try log.records(on: day)

        XCTAssertEqual(read.count, 1)
        let record = try XCTUnwrap(read.first)
        XCTAssertEqual(record.allocatedBytes, 16)
        XCTAssertEqual(record.unreadableFiles, 0)
        XCTAssertEqual(record.cloneStatusUnknownFiles, 0)
    }

    private func dayFileURL(for date: Date) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.current
        return logDirectory.appendingPathComponent("\(formatter.string(from: date)).json")
    }
}
