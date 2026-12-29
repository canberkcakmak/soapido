import XCTest
@testable import CleanerKit

private final class Readings: @unchecked Sendable {
    private var queue: [MemorySnapshot]
    init(_ queue: [MemorySnapshot]) { self.queue = queue }
    func next() -> MemorySnapshot { queue.removeFirst() }
}

final class MemoryPurgeTests: XCTestCase {
    private func snapshot(free: Int64) -> MemorySnapshot {
        MemorySnapshot(
            pageSize: 16_384,
            freeBytes: free,
            activeBytes: 0,
            inactiveBytes: 0,
            wiredBytes: 0,
            compressedBytes: 0,
            swapTotalBytes: 0,
            swapUsedBytes: 0,
            pressure: .normal
        )
    }

    func testWhatCameBackIsTheDifferenceBetweenTwoReadings() async throws {
        let readings = Readings([snapshot(free: 100_000_000), snapshot(free: 340_000_000)])
        let result = try await MemoryPurge.run(purge: { 0 }, readSnapshot: { readings.next() })

        XCTAssertEqual(result.freedBytes, 240_000_000)
        XCTAssertTrue(result.freedAnything)
    }

    func testGivingNothingBackIsStatedAsNothing() async throws {
        let readings = Readings([snapshot(free: 300_000_000), snapshot(free: 299_000_000)])
        let result = try await MemoryPurge.run(purge: { 0 }, readSnapshot: { readings.next() })

        XCTAssertLessThanOrEqual(result.freedBytes, 0)
        XCTAssertFalse(result.freedAnything)
    }

    func testARefusalIsAnErrorRatherThanAQuietZero() async {
        let readings = Readings([snapshot(free: 100), snapshot(free: 100)])
        do {
            _ = try await MemoryPurge.run(purge: { 1 }, readSnapshot: { readings.next() })
            XCTFail("a refused purge must throw")
        } catch {
            XCTAssertEqual(error as? MemoryPurgeError, .refused(exitCode: 1))
        }
    }

    func testAHelperThatCannotBeReachedIsAnError() async {
        let readings = Readings([snapshot(free: 100), snapshot(free: 100)])
        do {
            _ = try await MemoryPurge.run(
                purge: { throw PrivilegedHelperError.noReply },
                readSnapshot: { readings.next() }
            )
            XCTFail("an unreachable helper must throw")
        } catch {
            XCTAssertEqual(error as? PrivilegedHelperError, .noReply)
        }
    }
}
