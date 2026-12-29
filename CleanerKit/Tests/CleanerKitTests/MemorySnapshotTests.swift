import Darwin
import XCTest
@testable import CleanerKit

final class MemorySnapshotTests: XCTestCase {
    func testSnapshotUsesKernelPageSizeNotAHardcodedValue() throws {
        let snapshot = try MemorySnapshot.current()
        XCTAssertGreaterThan(snapshot.pageSize, 0)
        XCTAssertEqual(snapshot.pageSize % 4096, 0)

        var actualPageSize: Int32 = 0
        var size = MemoryLayout<Int32>.size
        XCTAssertEqual(sysctlbyname("hw.pagesize", &actualPageSize, &size, nil, 0), 0)
        XCTAssertEqual(snapshot.pageSize, Int64(actualPageSize))
    }

    func testTotalsAreConsistentWithPhysicalMemory() throws {
        let snapshot = try MemorySnapshot.current()
        let physical = Int64(ProcessInfo.processInfo.physicalMemory)

        XCTAssertGreaterThan(snapshot.freeBytes, 0)
        XCTAssertLessThan(snapshot.freeBytes, physical)
        XCTAssertGreaterThan(snapshot.compressedBytes, 0)

        let accounted = snapshot.freeBytes + snapshot.activeBytes + snapshot.inactiveBytes
            + snapshot.wiredBytes + snapshot.compressedBytes
        let ratio = Double(accounted) / Double(physical)
        XCTAssertEqual(ratio, 1.0, accuracy: 0.2,
                        "accounted bytes (\(accounted)) should track physical memory (\(physical)); "
                        + "a wrong page size scales this off")
    }

    func testPressureIsAKernelLevelOrExplicitlyUnknown() throws {
        let snapshot = try MemorySnapshot.current()
        XCTAssertTrue([MemoryPressure.normal, .warning, .critical, .unknown].contains(snapshot.pressure))
        XCTAssertFalse(snapshot.pressure.label.isEmpty)
    }

    func testUnrecognisedKernelLevelBecomesUnknownRatherThanNormal() {
        XCTAssertEqual(MemoryPressure.fromKernelLevel(1), .normal)
        XCTAssertEqual(MemoryPressure.fromKernelLevel(2), .warning)
        XCTAssertEqual(MemoryPressure.fromKernelLevel(4), .critical)
        XCTAssertEqual(MemoryPressure.fromKernelLevel(3), .unknown)
        XCTAssertEqual(MemoryPressure.fromKernelLevel(99), .unknown)
    }

    func testRepeatedSnapshotsDoNotLeakHostPortReferences() throws {
        let before = try hostPortSendRights()
        for _ in 0..<500 {
            _ = try MemorySnapshot.current()
        }
        let after = try hostPortSendRights()

        XCTAssertEqual(after, before,
                       "every mach_host_self() adds a port reference; unbalanced, "
                       + "a panel refreshing every second exhausts the limit in two days")
    }

    private func hostPortSendRights() throws -> mach_port_urefs_t {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var references: mach_port_urefs_t = 0
        let status = mach_port_get_refs(mach_task_self_, host, mach_port_right_t(MACH_PORT_RIGHT_SEND), &references)
        try XCTSkipUnless(status == KERN_SUCCESS, "the port reference count could not be read (code \(status))")
        return references
    }

    func testSwapUsageIsReadable() throws {
        let snapshot = try MemorySnapshot.current()
        XCTAssertGreaterThanOrEqual(snapshot.swapTotalBytes, 0)
        XCTAssertGreaterThanOrEqual(snapshot.swapUsedBytes, 0)
        XCTAssertLessThanOrEqual(snapshot.swapUsedBytes, snapshot.swapTotalBytes)
    }
}
