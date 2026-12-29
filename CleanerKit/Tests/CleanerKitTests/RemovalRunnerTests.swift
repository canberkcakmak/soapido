import XCTest
@testable import CleanerKit

private final class ProgressCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var reported: [RemovalProgress] = []

    func record(_ progress: RemovalProgress) {
        lock.lock()
        defer { lock.unlock() }
        reported.append(progress)
    }

    var collected: [RemovalProgress] {
        lock.lock()
        defer { lock.unlock() }
        return reported
    }
}

final class RemovalRunnerTests: XCTestCase {
    private var directory: URL!
    private var log: RemovalLog!
    private var trashed: [URL] = []

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("RemovalRunnerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        log = RemovalLog(directory: directory.appendingPathComponent("log"))
    }

    override func tearDownWithError() throws {
        for url in trashed { try? FileManager.default.removeItem(at: url) }
        trashed = []
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Rows removed by a call

    func testACallRowIsRunAndItsOwnPathIsLeftWhereItIs() throws {
        let path = try makeFile("device/data.bin")
        let spy = CallSpy()
        let call = RemovalCall.command(RemovalCommand(
            executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["simctl", "delete", "AAA"]
        ))

        let result = runner(spy: spy).run(plan: plan([
            entry("device", paths: [path], action: .run(label: "run"), call: call)
        ]))

        XCTAssertEqual(spy.calls, ["/usr/bin/xcrun simctl delete AAA"])
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
    }

    func testACallThatRanIsLoggedUnderItsTitleWithTheMeasuredSize() throws {
        let call = RemovalCall.command(RemovalCommand(
            executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["simctl", "runtime", "delete", "AAA"]
        ))

        _ = runner(spy: CallSpy()).run(plan: plan([
            entry("iOS 18.6", paths: [], action: .run(label: "run"), call: call)
        ]))

        let records = log.history().flatMap(\.records)
        XCTAssertEqual(records.map(\.path), ["iOS 18.6"])
        XCTAssertEqual(records.map(\.allocatedBytes), [1000])
        XCTAssertEqual(records.map(\.method), [RemovalRecord.callMethod])
    }

    func testACallThatFailedLeavesNoRecord() {
        let call = RemovalCall.command(RemovalCommand(
            executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["simctl", "delete", "AAA"]
        ))

        _ = runner(spy: CallSpy(), exitCode: 1, standardError: "booted")
            .run(plan: plan([entry("device", paths: [], action: .run(label: "run"), call: call)]))

        XCTAssertEqual(log.history().flatMap(\.records).count, 0)
    }

    func testACallThatFailsIsReportedAsFailed() {
        let spy = CallSpy()
        let call = RemovalCall.command(RemovalCommand(
            executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["simctl", "delete", "AAA"]
        ))

        let result = runner(spy: spy, exitCode: 1, standardError: "booted")
            .run(plan: plan([entry("device", paths: [], action: .run(label: "run"), call: call)]))

        XCTAssertEqual(result.failedCount, 1)
        XCTAssertEqual(result.removedCount, 0)
    }

    func testAPreconditionThatFailedSinceThePlanSkipsTheCallWithoutMakingIt() {
        let spy = CallSpy()
        let call = RemovalCall.command(RemovalCommand(
            executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["simctl", "delete", "AAA"]
        ))

        let result = runner(spy: spy).run(plan: plan([
            entry(
                "device",
                paths: [],
                action: .run(label: "run"),
                call: call,
                preconditions: [Precondition(statement: "must be closed", isSatisfied: false)]
            )
        ]))

        XCTAssertEqual(spy.calls, [])
        XCTAssertEqual(result.skippedCount, 1)
    }

    func testARowOfSeveralCallsMakesEachAndLogsEachOnItsOwn() {
        let spy = CallSpy()
        let collector = ProgressCollector()
        let row = callRow([
            deletion(of: "iOS 17.5", bytes: 100),
            deletion(of: "iOS 18.6", bytes: 200),
        ])

        let result = runner(spy: spy).run(plan: plan([row]), reporting: { collector.record($0) })

        XCTAssertEqual(spy.calls, [
            "/usr/bin/xcrun simctl delete iOS 17.5",
            "/usr/bin/xcrun simctl delete iOS 18.6",
        ])
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.removedCount, 2)
        let records = log.history().flatMap(\.records)
        XCTAssertEqual(records.map(\.path).sorted(), ["iOS 17.5", "iOS 18.6"])
        XCTAssertEqual(records.map(\.allocatedBytes).sorted(), [100, 200])
        XCTAssertEqual(collector.collected.map(\.completedPaths), [0, 1])
        XCTAssertEqual(Set(collector.collected.map(\.totalPaths)), [2])
    }

    func testATargetWhosePreconditionNoLongerHoldsIsSkippedAlone() {
        let spy = CallSpy()
        let row = callRow([
            deletion(
                of: "booted",
                bytes: 100,
                preconditions: [Precondition(statement: "must be closed", isSatisfied: false)]
            ),
            deletion(of: "gone", bytes: 100),
        ])

        let result = runner(spy: spy).run(plan: plan([row]))

        XCTAssertEqual(spy.calls, ["/usr/bin/xcrun simctl delete gone"])
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.skippedCount, 1)
    }

    private func deletion(
        of name: String,
        bytes: Int64,
        preconditions: [Precondition] = []
    ) -> CallTarget {
        CallTarget(
            call: .command(RemovalCommand(
                executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: ["simctl", "delete", name]
            )),
            title: name,
            estimatedBytes: bytes,
            preconditions: preconditions
        )
    }

    private func callRow(_ targets: [CallTarget]) -> PlannedRemoval {
        PlannedRemoval(
            itemID: "row",
            groupID: nil,
            title: "row",
            paths: [],
            action: .run(label: "run"),
            calls: targets,
            estimatedBytes: targets.reduce(0) { $0 + ($1.estimatedBytes ?? 0) },
            isPartialMeasurement: false,
            evidence: .certain,
            risk: .on,
            reversibility: .none,
            warning: nil,
            preconditions: []
        )
    }

    private func runner(
        spy: CallSpy,
        exitCode: Int32 = 0,
        standardError: String = ""
    ) -> RemovalRunner {
        RemovalRunner(
            log: log,
            calls: RemovalCallRunner(
                commands: SpyCommands(spy: spy, exitCode: exitCode, standardError: standardError),
                resolveDocker: { throw DockerEndpointError.unsupportedHost("none") }
            )
        )
    }

    // MARK: - Fixtures

    @discardableResult
    private func makeFile(_ name: String, bytes: Int = 1000) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 4, count: bytes).write(to: url)
        return url
    }

    private func entry(
        _ id: String,
        paths: [URL],
        action: PlannedAction = .trash,
        call: RemovalCall? = nil,
        preconditions: [Precondition] = []
    ) -> PlannedRemoval {
        PlannedRemoval(
            itemID: id,
            groupID: nil,
            title: id,
            paths: paths,
            action: action,
            calls: call.map { [CallTarget(call: $0, title: id, estimatedBytes: 1000)] } ?? [],
            estimatedBytes: 1000,
            isPartialMeasurement: false,
            evidence: .certain,
            risk: .on,
            reversibility: action == .delete ? Reversibility.none : .trash,
            warning: nil,
            preconditions: preconditions
        )
    }

    private func plan(_ entries: [PlannedRemoval], volumeURL: URL? = nil) -> RemovalPlan {
        RemovalPlan(
            entries: entries,
            volumeURL: volumeURL ?? directory,
            createdAt: Date()
        )
    }

    private func run(
        _ plan: RemovalPlan,
        now: @escaping @Sendable () -> Date = Date.init,
        reporting: @escaping @Sendable (RemovalProgress) -> Void = { _ in }
    ) -> RemovalRunResult {
        let result = RemovalRunner(log: log, now: now).run(plan: plan, reporting: reporting)
        trashed.append(contentsOf: result.trashURLs)
        return result
    }

    // MARK: - Tests

    func testTrashedPathIsMovedAndItsTrashURLReachesTheResult() throws {
        let file = try makeFile("trash-me.bin")

        let result = run(plan([entry("a", paths: [file])]))

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertTrue(result.movedAnythingToTheTrash)
        let restored = try XCTUnwrap(result.trashURLs.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: restored.path))
    }

    func testPermanentEntryLeavesNoTrashURL() throws {
        let file = try makeFile("gone.bin")

        let result = run(plan([entry("a", paths: [file], action: .delete)]))

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertTrue(result.trashURLs.isEmpty)
        XCTAssertFalse(result.movedAnythingToTheTrash)
    }

    func testOneFailingPathDoesNotStopTheRest() throws {
        let closed = directory.appendingPathComponent("closed")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        let trapped = closed.appendingPathComponent("inside.bin")
        try Data(repeating: 1, count: 500).write(to: trapped)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }
        let survivor = try makeFile("second.bin")

        let result = run(plan([
            entry("trapped", paths: [trapped], action: .delete),
            entry("second", paths: [survivor], action: .delete),
        ]))

        XCTAssertEqual(result.failedCount, 1)
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: survivor.path))
    }

    func testAPathRemovedBetweenPlanAndRunIsSkippedNotFailed() throws {
        let file = try makeFile("vanished.bin")
        let plan = plan([entry("a", paths: [file], action: .delete)])
        try FileManager.default.removeItem(at: file)

        let result = run(plan)

        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(result.failedCount, 0)
    }

    func testATouchedPathIsSkippedEvenWhenTheScanAlreadyReadItsTimestamp() throws {
        let file = try makeFile("busy.bin")
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-7200)],
            ofItemAtPath: file.path
        )
        _ = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let plan = plan([entry(
            "a",
            paths: [file],
            action: .delete,
            preconditions: [Precondition(
                statement: "must be untouched",
                isSatisfied: true,
                check: .untouchedFor(seconds: 3600)
            )]
        )])
        try FileManager.default.setAttributes(
            [.modificationDate: Date()],
            ofItemAtPath: file.path
        )

        let result = run(plan)

        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(result.removedCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testAPathStillStaleIsRemovedDespiteTheRecheck() throws {
        let file = try makeFile("stale.bin")
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-7200)],
            ofItemAtPath: file.path
        )

        let result = run(plan([entry(
            "a",
            paths: [file],
            action: .delete,
            preconditions: [Precondition(
                statement: "must be untouched",
                isSatisfied: true,
                check: .untouchedFor(seconds: 3600)
            )]
        )]))

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAnApplicationOpenedAfterThePlanStopsTheRemoval() throws {
        let running = URL(fileURLWithPath: ProcessList.resolvePath(for: getpid()))
            .deletingLastPathComponent()
        let file = try makeFile("bundle.bin")

        let result = run(plan([entry(
            "bundle",
            paths: [file],
            action: .delete,
            preconditions: [Precondition(
                statement: "the app must be closed",
                isSatisfied: true,
                check: .nothingRunningUnder(url: running)
            )]
        )]))

        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(result.removedCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testAnApplicationStillClosedIsRemovedDespiteTheRecheck() throws {
        let file = try makeFile("bundle.bin")

        let result = run(plan([entry(
            "bundle",
            paths: [file],
            action: .delete,
            preconditions: [Precondition(
                statement: "the app must be closed",
                isSatisfied: true,
                check: .nothingRunningUnder(url: directory.appendingPathComponent("empty"))
            )]
        )]))

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAWatchedFileRewrittenAfterThePlanStopsTheRemoval() throws {
        let backup = try makeFile("backup/Manifest.db")
        let status = try makeFile("backup/Status.plist", bytes: 32)
        let readAtScanTime = PreconditionCheck.modificationDate(of: status)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(60)],
            ofItemAtPath: status.path
        )

        let result = run(plan([entry(
            "backup",
            paths: [backup.deletingLastPathComponent()],
            action: .delete,
            preconditions: [Precondition(
                statement: "the backup must be complete",
                isSatisfied: true,
                check: .fileUnchanged(url: status, modifiedAt: readAtScanTime)
            )]
        )]))

        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(result.removedCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: status.path))
    }

    func testAWatchedFileNobodyTouchedLetsTheRemovalThrough() throws {
        let file = try makeFile("untouched/data.bin")
        let status = try makeFile("untouched/Status.plist", bytes: 32)

        let result = run(plan([entry(
            "untouched",
            paths: [file],
            action: .delete,
            preconditions: [Precondition(
                statement: "the backup must be complete",
                isSatisfied: true,
                check: .fileUnchanged(
                    url: status,
                    modifiedAt: PreconditionCheck.modificationDate(of: status)
                )
            )]
        )]))

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAWatchedFileThatAppearsAfterThePlanStopsTheRemoval() throws {
        let file = try makeFile("appearing/data.bin")
        let status = directory.appendingPathComponent("appearing/Status.plist")
        let precondition = Precondition(
            statement: "the backup must be complete",
            isSatisfied: true,
            check: .fileUnchanged(url: status, modifiedAt: nil)
        )

        let before = run(plan([entry("absent", paths: [file], action: .delete, preconditions: [precondition])]))
        let again = try makeFile("appearing/data.bin")
        try Data("started".utf8).write(to: status)
        let after = run(plan([entry("appeared", paths: [again], action: .delete, preconditions: [precondition])]))

        XCTAssertEqual(before.removedCount, 1)
        XCTAssertEqual(after.skippedCount, 1)
        XCTAssertEqual(after.removedCount, 0)
    }

    // MARK: - Copies changed since the scan

    func testACopyEditedAfterThePlanIsNotRemoved() throws {
        let copy = try makeFile("copies/second.bin")
        let precondition = Precondition(
            statement: "the copy must be unchanged",
            isSatisfied: true,
            check: .contentUnchanged(
                url: copy,
                modifiedAt: PreconditionCheck.modificationDate(of: copy),
                allocatedBytes: PreconditionCheck.allocatedBytes(of: copy)
            )
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(60)],
            ofItemAtPath: copy.path
        )

        let result = run(plan([entry("copy", paths: [copy], action: .delete, preconditions: [precondition])]))

        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
    }

    func testACopyReplacedWithoutMovingItsDateIsNotRemoved() throws {
        let copy = try makeFile("copies/second.bin", bytes: 1000)
        let pinned = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: pinned], ofItemAtPath: copy.path)
        let stamp = try XCTUnwrap(PreconditionCheck.modificationDate(of: copy))
        let precondition = Precondition(
            statement: "the copy must be unchanged",
            isSatisfied: true,
            check: .contentUnchanged(
                url: copy,
                modifiedAt: stamp,
                allocatedBytes: PreconditionCheck.allocatedBytes(of: copy)
            )
        )

        try Data(repeating: 7, count: 300_000).write(to: copy)
        try FileManager.default.setAttributes([.modificationDate: pinned], ofItemAtPath: copy.path)
        XCTAssertEqual(PreconditionCheck.modificationDate(of: copy), stamp)

        let result = run(plan([entry("copy", paths: [copy], action: .delete, preconditions: [precondition])]))

        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
    }

    func testACopyNobodyTouchedIsRemoved() throws {
        let copy = try makeFile("copies/second.bin")

        let result = run(plan([entry(
            "copy",
            paths: [copy],
            action: .delete,
            preconditions: [Precondition(
                statement: "the copy must be unchanged",
                isSatisfied: true,
                check: .contentUnchanged(
                    url: copy,
                    modifiedAt: PreconditionCheck.modificationDate(of: copy),
                    allocatedBytes: PreconditionCheck.allocatedBytes(of: copy)
                )
            )]
        )]))

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    func testAScanTimePreconditionIsTakenAsTheScanLeftIt() throws {
        let file = try makeFile("stated.bin")

        let result = run(plan([entry(
            "a",
            paths: [file],
            action: .delete,
            preconditions: [Precondition(statement: "must be closed", isSatisfied: false)]
        )]))

        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testEveryRemovedPathIsWrittenToTheRemovalLog() throws {
        let first = try makeFile("logged-1.bin")
        let second = try makeFile("logged-2.bin")

        let result = run(plan([entry("a", paths: [first, second], action: .delete)]))

        XCTAssertEqual(result.removedCount, 2)
        let written = try log.records(on: result.finishedAt)
        XCTAssertEqual(Set(written.map(\.path)), [first.path, second.path])
    }

    func testRealisedGainComesFromTheVolumeNotFromItemTotals() throws {
        let file = try makeFile("big.bin", bytes: 200_000_000)

        let result = run(plan([entry("a", paths: [file], action: .delete)]))

        let gain = try XCTUnwrap(result.singleGain)
        XCTAssertGreaterThan(try XCTUnwrap(gain.gainBytes), 100_000_000)
        XCTAssertNil(gain.failure)
        XCTAssertEqual(gain.volumeURL.path, "/")
    }

    func testATrashedRunNeverPresentsItsEstimateAsTheGain() throws {
        let file = try makeFile("big-trash.bin", bytes: 200_000_000)

        let result = run(plan([entry("a", paths: [file])]))

        XCTAssertGreaterThan(result.recordedBytes, 100_000_000)
        let realised = try XCTUnwrap(result.singleGain?.gainBytes)
        XCTAssertLessThan(realised, result.recordedBytes / 2,
                          "moving to the Trash frees no bytes")
    }

    func testTheRunStillHappensWhenTheVolumeCannotBeRead() throws {
        let file = try makeFile("orphan.bin")
        let unreadable = VolumeProbe(
            volumeURL: { $0 },
            volumeName: { _ in nil },
            availableBytes: { throw VolumeCapacityError.capacityUnavailable($0) }
        )

        let result = RemovalRunner(log: log, volumes: unreadable)
            .run(plan: plan([entry("a", paths: [file], action: .delete)]))

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertNil(result.singleGain?.gainBytes)
        XCTAssertNotNil(result.singleGain?.failure)
    }

    func testEveryVolumeThePlanTouchesIsMeasuredOnItsOwn() throws {
        let external = URL(fileURLWithPath: "/Volumes/Test")
        let file = try makeFile("home.bin")
        let onExternal = external.appendingPathComponent("Yedek/big.bin")
        let readings = Readings(values: [
            "/": [1_000, 1_000],
            external.path: [1_000, 51_000],
        ])
        let probe = VolumeProbe(
            volumeURL: { $0.path.hasPrefix(external.path) ? external : URL(fileURLWithPath: "/") },
            volumeName: { $0.path == external.path ? "Yedek" : "boot" },
            availableBytes: { try readings.next(for: $0) }
        )

        let result = RemovalRunner(log: log, volumes: probe).run(plan: plan([
            entry("home", paths: [file], action: .delete),
            entry("external", paths: [onExternal], action: .delete),
        ]))

        XCTAssertEqual(result.gains.map(\.volumeName), ["boot", "Yedek"])
        XCTAssertEqual(result.gains.map(\.gainBytes), [0, 50_000])
        XCTAssertNil(result.singleGain, "a run over two disks has no single figure")
    }

    func testTwoEntriesOnOneVolumeAreMeasuredOnce() throws {
        let first = try makeFile("one.bin")
        let second = try makeFile("two.bin")

        let result = run(plan([
            entry("a", paths: [first], action: .delete),
            entry("b", paths: [second], action: .delete),
        ]))

        XCTAssertEqual(result.gains.count, 1)
    }

    func testUnavailableEntriesAreNeverTouched() throws {
        let file = try makeFile("simulator-data.bin")

        let result = run(plan([entry(
            "sim",
            paths: [file],
            action: .unavailableInThisVersion(reason: "no such command")
        )]))

        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.removedCount, 0)
    }

    func testANestedPathAlreadyRemovedByAnEarlierEntryIsSkippedNotFailed() throws {
        let tree = directory.appendingPathComponent("parent")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let child = tree.appendingPathComponent("child.bin")
        try Data(repeating: 2, count: 1000).write(to: child)

        let result = run(plan([
            entry("parent", paths: [tree], action: .delete),
            entry("child", paths: [child], action: .delete),
        ]))

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(result.failedCount, 0)
    }

    func testProgressIsReportedOncePerPathAndCountsUpToThePlanTotal() throws {
        let files = try (1...3).map { try makeFile("progress-\($0).bin") }
        let collector = ProgressCollector()

        let plan = plan([
            entry("a", paths: Array(files.prefix(2)), action: .delete),
            entry("b", paths: [files[2]], action: .delete),
        ])
        _ = run(plan, reporting: { collector.record($0) })

        let reported = collector.collected
        XCTAssertEqual(reported.count, 3)
        XCTAssertEqual(reported.map(\.completedPaths), [0, 1, 2])
        XCTAssertEqual(Set(reported.map(\.totalPaths)), [3])
        XCTAssertEqual(reported.map(\.subject), files.map(\.path))
    }

    func testMultiPathItemRemovesEveryPathAndReportsOneItemResult() throws {
        let files = try (1...4).map { try makeFile("multi-\($0).bin") }

        let result = run(plan([entry("many", paths: files, action: .delete)]))

        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.removedCount, 4)
        for file in files {
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }
}

private final class Readings: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: [Int64]]

    init(values: [String: [Int64]]) {
        self.values = values
    }

    func next(for url: URL) throws -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        guard var remaining = values[url.path], !remaining.isEmpty else {
            throw VolumeCapacityError.capacityUnavailable(url)
        }
        let value = remaining.removeFirst()
        values[url.path] = remaining
        return value
    }
}

private final class CallSpy: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    var calls: [String] { lock.withLock { recorded } }
    func note(_ call: String) { lock.withLock { recorded.append(call) } }
}

private struct SpyCommands: CommandRunning {
    let spy: CallSpy
    let exitCode: Int32
    let standardError: String

    func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        spy.note(([executable.path] + arguments).joined(separator: " "))
        return CommandOutput(
            standardOutput: Data(),
            standardError: standardError,
            exitCode: exitCode
        )
    }
}
