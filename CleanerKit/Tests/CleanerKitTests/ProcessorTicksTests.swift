import Darwin
import XCTest
@testable import CleanerKit

final class ProcessorTicksTests: XCTestCase {
    func testTheFractionIsTheWorkedShareOfTheTicksInBetween() {
        let mark = ProcessorTicks(busy: 1_000, idle: 9_000)
        let later = ProcessorTicks(busy: 1_300, idle: 9_700)

        XCTAssertEqual(later.busyFraction(since: mark) ?? -1, 0.3, accuracy: 1e-9)
    }

    func testOnlyTheTicksSinceTheMarkCount() {
        let mark = ProcessorTicks(busy: 1_000_000, idle: 9_000_000)
        let later = ProcessorTicks(busy: 1_000_090, idle: 9_000_010)

        XCTAssertEqual(later.busyFraction(since: mark) ?? -1, 0.9, accuracy: 1e-9)
    }

    func testACounterThatDidNotMoveHasNoFractionRatherThanZero() {
        let mark = ProcessorTicks(busy: 500, idle: 500)

        XCTAssertNil(mark.busyFraction(since: mark))
    }

    func testACounterThatWentBackwardsHasNoFraction() {
        let mark = ProcessorTicks(busy: 1_000, idle: 1_000)

        XCTAssertNil(ProcessorTicks(busy: 900, idle: 1_100).busyFraction(since: mark))
        XCTAssertNil(ProcessorTicks(busy: 1_100, idle: 900).busyFraction(since: mark))
    }

    func testTheKernelCounterRisesAndItsFractionIsAShare() throws {
        let mark = try ProcessorTicks.current()
        var later = mark
        var reads = 0
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, later.busyFraction(since: mark) == nil {
            reads += 1
            later = try ProcessorTicks.current()
        }
        XCTAssertGreaterThan(reads, 0)

        XCTAssertGreaterThanOrEqual(later.busy, mark.busy)
        XCTAssertGreaterThanOrEqual(later.idle, mark.idle)
        let fraction = try XCTUnwrap(later.busyFraction(since: mark))
        XCTAssertGreaterThan(fraction, 0)
        XCTAssertLessThanOrEqual(fraction, 1)
    }

    func testRepeatedReadsDoNotLeakHostPortReferences() throws {
        let before = try hostPortSendRights()
        for _ in 0..<500 {
            _ = try ProcessorTicks.current()
        }
        let after = try hostPortSendRights()

        XCTAssertEqual(after, before)
    }

    private func hostPortSendRights() throws -> mach_port_urefs_t {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var references: mach_port_urefs_t = 0
        let status = mach_port_get_refs(
            mach_task_self_,
            host,
            mach_port_right_t(MACH_PORT_RIGHT_SEND),
            &references
        )
        try XCTSkipUnless(status == KERN_SUCCESS, "port references could not be read (code \(status))")
        return references
    }
}
