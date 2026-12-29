import XCTest
@testable import CleanerKit

private func isNotRemovable(_ method: RemovalMethod) -> Bool {
    if case .notRemovable = method { return true }
    return false
}

private struct UnreadableSource: Error, LocalizedError {
    var errorDescription: String? { "the source could not be read" }
}

final class MemoryCleanerTests: XCTestCase {
    func testCleanerIsAlwaysAvailable() async {
        let availability = await MemoryCleaner().probe()
        XCTAssertEqual(availability, .available)
    }

    func testTheScanDescribesAndOffersNothingToEnd() async {
        let result = await MemoryCleaner().scan()
        XCTAssertFalse(result.items.isEmpty)
        for item in result.items {
            XCTAssertTrue(isNotRemovable(item.method), "the memory module offered an action: \(item.title)")
            XCTAssertEqual(item.risk, .info, item.id)
        }
    }

    func testUnmeasuredProcessesAreCountedNotDropped() async throws {
        let processes = [
            RunningProcess(pid: 101, name: "measured", path: "/usr/bin/measured",
                           footprintBytes: 40_000_000, startTime: 1, canSignal: true),
            RunningProcess(pid: 102, name: "opaque-one", path: "/usr/bin/one",
                           footprintBytes: nil, startTime: 2, canSignal: false),
            RunningProcess(pid: 103, name: "opaque-two", path: "/usr/bin/two",
                           footprintBytes: nil, startTime: 3, canSignal: false),
        ]

        let result = await MemoryCleaner(readProcesses: { processes }).scan()
        let row = try XCTUnwrap(
            result.items.first { $0.id == "memory.unmeasured-processes" },
            "two of the three cannot be measured, so the summary row must exist"
        )

        XCTAssertEqual(row.risk, .info)
        XCTAssertTrue(row.title.contains("2"), row.title)
    }

    func testNothingIsSaidWhenEveryProcessCouldBeMeasured() async throws {
        let processes = [
            RunningProcess(pid: 201, name: "measured", path: "/usr/bin/measured",
                           footprintBytes: 10_000_000, startTime: 1, canSignal: true)
        ]

        let result = await MemoryCleaner(readProcesses: { processes }).scan()

        XCTAssertNil(result.items.first { $0.id == "memory.unmeasured-processes" })
    }

    func testScanReportsAFailureRowWhenTheMemorySnapshotCannotBeRead() async {
        let result = await MemoryCleaner(readSnapshot: { throw UnreadableSource() }).scan()
        let ids = Set(result.items.map(\.id))

        XCTAssertTrue(ids.contains("memory.snapshot-failed"))
        XCTAssertFalse(ids.contains("memory.pressure"))
        XCTAssertFalse(ids.contains("memory.swap"))
        XCTAssertFalse(ids.contains("memory.process-list-failed"))
    }

    func testScanReportsAFailureRowWhenTheProcessListCannotBeRead() async {
        let result = await MemoryCleaner(readProcesses: { throw UnreadableSource() }).scan()
        let ids = Set(result.items.map(\.id))

        XCTAssertTrue(ids.contains("memory.process-list-failed"))
        XCTAssertTrue(ids.contains("memory.pressure"))
        let processGroup = result.items.filter { $0.groupID == "memory.processes" }
        XCTAssertEqual(processGroup.map(\.id), ["memory.process-list-failed"])
    }

    func testBothSourcesFailingStillProducesAReadableNonDestructiveResult() async {
        let cleaner = MemoryCleaner(
            readSnapshot: { throw UnreadableSource() },
            readProcesses: { throw UnreadableSource() }
        )
        let result = await cleaner.scan()

        XCTAssertEqual(
            result.items.map(\.id),
            ["memory.snapshot-failed", "memory.process-list-failed"]
        )
        for item in result.items {
            XCTAssertEqual(item.dimension, .memory, item.id)
            XCTAssertEqual(item.logicalBytes, 0, item.id)
            XCTAssertTrue(isNotRemovable(item.method), "\(item.id): an unreadable source must not look removable")
        }
    }

    func testScanProducesLiveRowsWhenBothSourcesSucceed() async {
        let result = await MemoryCleaner().scan()
        let ids = Set(result.items.map(\.id))

        XCTAssertFalse(ids.contains("memory.snapshot-failed"))
        XCTAssertFalse(ids.contains("memory.process-list-failed"))
        XCTAssertTrue(ids.contains("memory.pressure"))
    }

    func testTerminateRefusesWhenTheProcessWasReplaced() {
        XCTAssertThrowsError(
            try MemoryCleaner.terminate(pid: getpid(), startTime: 1.0)
        ) { error in
            guard case MemoryCleanerError.processReplaced(let pid) = error else {
                return XCTFail("expected processReplaced, got \(error)")
            }
            XCTAssertEqual(pid, getpid())
        }
    }

    func testTerminateRefusesWhenStartTimeIsOffByAMicrosecond() throws {
        let processes = try ProcessList.snapshot()
        let me = try XCTUnwrap(processes.first { $0.pid == getpid() })
        let offByOneMicrosecond = me.startTime + 0.000_001
        XCTAssertNotEqual(offByOneMicrosecond, me.startTime, "the offset must survive floating point rounding for this test to mean anything")

        XCTAssertThrowsError(
            try MemoryCleaner.terminate(pid: me.pid, startTime: offByOneMicrosecond)
        ) { error in
            guard case MemoryCleanerError.processReplaced(let pid) = error else {
                return XCTFail("expected processReplaced, got \(error)")
            }
            XCTAssertEqual(pid, getpid())
        }
    }

    func testEveryItemDeclaresTheMemoryDimension() async {
        let result = await MemoryCleaner().scan()
        XCTAssertFalse(result.items.isEmpty)
        for item in result.items {
            XCTAssertEqual(item.dimension, .memory, item.id)
        }
    }

    func testEndingATreeEndsEverythingUnderItEvenWhatIgnoresTheRequest() throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "trap '' TERM; sleep 30 & wait"]
        try shell.run()
        defer { if shell.isRunning { kill(shell.processIdentifier, SIGKILL) } }

        var child: RunningProcess?
        for _ in 0..<100 where child == nil {
            child = ProcessList.descendants(of: shell.processIdentifier, in: try ProcessList.snapshot()).first
            if child == nil { usleep(20_000) }
        }
        let sleeper = try XCTUnwrap(child)
        let root = try XCTUnwrap(try ProcessList.snapshot().first { $0.pid == shell.processIdentifier })

        try MemoryCleaner.terminateTree(pid: root.pid, startTime: root.startTime, grace: .milliseconds(200))

        shell.waitUntilExit()
        XCTAssertEqual(shell.terminationReason, .uncaughtSignal)
        XCTAssertEqual(shell.terminationStatus, SIGKILL)
        var sleeperGone = false
        for _ in 0..<100 where !sleeperGone {
            sleeperGone = try !ProcessList.snapshot().contains { $0.pid == sleeper.pid && $0.startTime == sleeper.startTime }
            if !sleeperGone { usleep(20_000) }
        }
        XCTAssertTrue(sleeperGone)
    }
}
