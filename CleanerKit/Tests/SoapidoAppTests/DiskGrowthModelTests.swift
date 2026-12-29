import CleanerKit
import os
import XCTest
@testable import SoapidoApp

@MainActor
final class DiskGrowthModelTests: XCTestCase {
    private let moment = Date(timeIntervalSince1970: 1_800_000_000)
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("growth-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private nonisolated func snapshot(hoursAgo: Double) -> DiskSnapshot {
        DiskSnapshot(
            takenAt: Date(timeIntervalSince1970: 1_800_000_000 - hoursAgo * 3_600),
            freeBytes: 0, sawPrivateFolders: true, folders: ["/": 1]
        )
    }

    private func model(lastHoursAgo: Double?, quietly: Bool = true, count: OSAllocatedUnfairLock<Int>) throws -> DiskGrowthModel {
        let log = DiskSnapshotLog(folder: folder)
        if let lastHoursAgo { try log.append(snapshot(hoursAgo: lastHoursAgo)) }
        let next = snapshot(hoursAgo: 0)
        return DiskGrowthModel(
            log: log,
            weigh: { count.withLock { $0 += 1 }; return next },
            mayRunQuietly: { quietly },
            now: { [moment] in moment }
        )
    }

    func testTheDiskIsWeighedOnceADay() async throws {
        let count = OSAllocatedUnfairLock(initialState: 0)
        let model = try model(lastHoursAgo: 24, count: count)

        await model.weighIfDue()
        await model.weighIfDue()

        XCTAssertEqual(count.withLock { $0 }, 1)
        XCTAssertEqual(model.snapshots.count, 2)
        XCTAssertNotNil(model.growth)
        XCTAssertFalse(model.isWeighing)
    }

    func testARecentWeighingIsLeftAlone() async throws {
        let count = OSAllocatedUnfairLock(initialState: 0)
        await (try model(lastHoursAgo: 5, count: count)).weighIfDue()
        XCTAssertEqual(count.withLock { $0 }, 0)
    }

    func testLowPowerModeWaitsButAPressDoesNot() async throws {
        let count = OSAllocatedUnfairLock(initialState: 0)
        let model = try model(lastHoursAgo: nil, quietly: false, count: count)
        await model.weighIfDue()
        XCTAssertEqual(count.withLock { $0 }, 0)
        await model.weighNow()
        XCTAssertEqual(count.withLock { $0 }, 1)
        XCTAssertNil(model.growth)
    }
}
