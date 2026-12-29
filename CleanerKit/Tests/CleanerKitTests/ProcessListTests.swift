import Darwin
import XCTest
@testable import CleanerKit

private final class ForkStorm: @unchecked Sendable {
    private let burst: Int
    private let condition = NSCondition()
    private var runningWorkers: Int
    private var stopping = false

    init(workers: Int, burst: Int) {
        self.burst = burst
        self.runningWorkers = workers
        for _ in 0..<workers {
            Thread.detachNewThread { [self] in
                while !isStopping() { spawnAndReapBurst() }
                condition.lock()
                runningWorkers -= 1
                condition.broadcast()
                condition.unlock()
            }
        }
    }

    func stop() {
        condition.lock()
        stopping = true
        while runningWorkers > 0 { condition.wait() }
        condition.unlock()
    }

    private func isStopping() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        return stopping
    }

    private func spawnAndReapBurst() {
        var argv: [UnsafeMutablePointer<CChar>?] = [strdup("/usr/bin/true"), nil]
        defer { free(argv[0]) }

        var children: [pid_t] = []
        for _ in 0..<burst {
            var pid: pid_t = 0
            if posix_spawn(&pid, "/usr/bin/true", nil, nil, &argv, environ) == 0 {
                children.append(pid)
            }
        }
        for pid in children {
            var status: Int32 = 0
            waitpid(pid, &status, 0)
        }
    }
}

final class ProcessListTests: XCTestCase {
    func testSnapshotContainsTheTestProcessItself() throws {
        let processes = try ProcessList.snapshot()
        let me = try XCTUnwrap(processes.first { $0.pid == getpid() })
        let footprint = try XCTUnwrap(me.footprintBytes, "the test process must always be able to read its own footprint")
        XCTAssertGreaterThan(footprint, 0)
    }

    func testSnapshotIsNotEmptyAndHasLaunchd() throws {
        let processes = try ProcessList.snapshot()
        XCTAssertGreaterThan(processes.count, 50)
        XCTAssertTrue(processes.contains { $0.pid == 1 })
    }

    func testEveryReportedPathIsAbsolute() throws {
        let processes = try ProcessList.snapshot()
        for process in processes where !process.path.isEmpty {
            XCTAssertTrue(process.path.hasPrefix("/"),
                          "pid \(process.pid) mutlak olmayan yol verdi: \(process.path)")
        }
    }

    func testPathResolutionMatchesProcPidPathSuccess() throws {
        let ownPath = ProcessList.resolvePath(for: getpid())
        XCTAssertFalse(ownPath.isEmpty)
        XCTAssertTrue(ownPath.hasPrefix("/"))

        XCTAssertEqual(ProcessList.resolvePath(for: 0), "")
    }

    func testFootprintIsNilRatherThanZeroWhenItCannotBeMeasured() throws {
        var pid: pid_t = 0
        var argv: [UnsafeMutablePointer<CChar>?] = [strdup("/usr/bin/true"), nil]
        defer { free(argv[0]) }
        XCTAssertEqual(posix_spawn(&pid, "/usr/bin/true", nil, nil, &argv, environ), 0)
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        XCTAssertNil(ProcessList.resolveUsage(for: pid), "an ended pid is unmeasurable, not 0 bytes")

        let ownFootprint = try XCTUnwrap(ProcessList.resolveUsage(for: getpid())?.footprintBytes)
        XCTAssertGreaterThan(ownFootprint, 0)

        let launchd = ProcessList.resolveUsage(for: 1)?.footprintBytes
        if getuid() == 0 {
            XCTAssertGreaterThan(try XCTUnwrap(launchd, "root must be able to measure pid 1"), 0)
        } else {
            XCTAssertNil(launchd, "another user's process is unmeasurable, not 0 bytes")
        }
    }

    func testTableReadSurvivesAProcessTableThatGrowsBetweenTheSizingAndFillingCalls() throws {
        let storm = ForkStorm(workers: 6, burst: 24)
        defer { storm.stop() }

        var failures = 0
        var lastTable: ArraySlice<kinfo_proc> = []
        for _ in 0..<200 {
            do { lastTable = try ProcessList.processTable() } catch { failures += 1 }
        }
        XCTAssertEqual(failures, 0, "of 200 reads while the process table grew, \(failures) failed")

        XCTAssertFalse(lastTable.isEmpty)
        for entry in lastTable {
            var comm = entry.kp_proc.p_comm
            let name = withUnsafePointer(to: &comm) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
            }
            XCTAssertFalse(name.isEmpty, "pid \(entry.kp_proc.p_pid) came back without a name: the unused end of the buffer leaked in")
        }

        XCTAssertFalse(try ProcessList.snapshot().isEmpty)
    }

    func testSignalPermissionIsMeasuredNotAssumed() throws {
        let processes = try ProcessList.snapshot()
        let me = try XCTUnwrap(processes.first { $0.pid == getpid() })
        XCTAssertTrue(me.canSignal)

        let launchd = try XCTUnwrap(processes.first { $0.pid == 1 })
        if getuid() == 0 {
            XCTAssertTrue(launchd.canSignal, "root can signal every process")
        } else {
            XCTAssertFalse(launchd.canSignal, "a non-root user cannot signal launchd")
        }
    }
}

extension ProcessListTests {
    func testDisplayNameUsesTheExecutableFileNameOverTheTruncatedComm() {
        XCTAssertEqual(
            ProcessList.displayName(
                path: "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser Helper (Renderer)",
                fallback: "Brave Browser He"
            ),
            "Brave Browser Helper (Renderer)"
        )
        XCTAssertEqual(
            ProcessList.displayName(path: "", fallback: "com.docker.backe"),
            "com.docker.backe"
        )
    }
}
