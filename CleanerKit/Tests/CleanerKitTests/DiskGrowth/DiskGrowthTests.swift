import XCTest
@testable import CleanerKit

final class DiskGrowthTests: XCTestCase {
    private let giga: Int64 = 1_000_000_000

    private func snapshot(
        _ folders: [String: Int64], daysAgo: Double = 0, free: Int64 = 0, sawPrivate: Bool = true
    ) -> DiskSnapshot {
        DiskSnapshot(
            takenAt: Date(timeIntervalSince1970: 1_800_000_000 - daysAgo * 86_400),
            freeBytes: free * giga, sawPrivateFolders: sawPrivate, folders: folders.mapValues { $0 * giga }
        )
    }

    func testTheFolderThatGrewIsNamedRatherThanTheOnesAroundIt() {
        let old = snapshot(["/": 100, "/Users": 80, "/Users/a": 80, "/Users/a/builds": 10, "/Users/a/music": 60], free: 200)
        let new = snapshot(["/": 160, "/Users": 140, "/Users/a": 140, "/Users/a/builds": 70, "/Users/a/music": 60], free: 140)

        let growth = DiskGrowth(from: old, to: new)

        XCTAssertEqual(growth.filledBytes, 60 * giga)
        XCTAssertEqual(growth.grown, [.init(path: "/Users/a/builds", bytes: 60 * giga)])
        XCTAssertTrue(growth.shrunk.isEmpty)
    }

    func testAFolderAnswersForWhatIsScatteredInsideIt() {
        let old = snapshot(["/": 10, "/work": 10])
        let new = snapshot(["/": 50, "/work": 50, "/work/one": 5])

        XCTAssertEqual(DiskGrowth(from: old, to: new).grown, [.init(path: "/work", bytes: 40 * giga)])
    }

    func testAMoveThatChangesNoTotalStillShowsBothEnds() {
        let old = snapshot(["/": 100, "/work": 100, "/work/a": 40])
        let new = snapshot(["/": 100, "/work": 100, "/work/b": 40])

        let growth = DiskGrowth(from: old, to: new)

        XCTAssertEqual(growth.grown, [.init(path: "/work/b", bytes: 40 * giga)])
        XCTAssertEqual(growth.shrunk, [.init(path: "/work/a", bytes: -40 * giga)])
    }

    func testNothingNotableNamesNothing() {
        let same = snapshot(["/": 100, "/work": 100])
        let growth = DiskGrowth(from: same, to: same)
        XCTAssertTrue(growth.grown.isEmpty)
        XCTAssertTrue(growth.shrunk.isEmpty)
    }

    func testAPeriodTakesTheSnapshotNearestToIt() {
        let all = [snapshot(["/": 1], daysAgo: 7.2), snapshot(["/": 2], daysAgo: 1.1), snapshot(["/": 3], daysAgo: 0.1), snapshot(["/": 9])]

        XCTAssertEqual(GrowthPeriod.day.growth(in: all)?.since, all[1].takenAt)
        XCTAssertEqual(GrowthPeriod.week.growth(in: all)?.since, all[0].takenAt)
    }

    func testWithoutAnEarlierDayThereIsNoAnswer() {
        XCTAssertNil(GrowthPeriod.day.growth(in: []))
        XCTAssertNil(GrowthPeriod.day.growth(in: [snapshot([:], daysAgo: 0.1), snapshot([:])]))
    }

    func testSnapshotsThatSawDifferentPartsOfTheDiskAreNotCompared() {
        XCTAssertNil(GrowthPeriod.day.growth(in: [snapshot([:], daysAgo: 1, sawPrivate: false), snapshot([:])]))
    }

    func testTheLogKeepsTheNewestAndSkipsADamagedFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = DiskSnapshotLog(folder: folder)
        XCTAssertTrue(log.snapshots().isEmpty)
        for day in (0..<DiskSnapshotLog.limit + 2).reversed() { try log.append(snapshot(["/": 1], daysAgo: Double(day))) }
        XCTAssertEqual(log.snapshots().count, DiskSnapshotLog.limit)
        XCTAssertEqual(log.snapshots().last, snapshot(["/": 1]))

        try Data("{".utf8).write(to: folder.appendingPathComponent("1.json"))
        XCTAssertEqual(log.snapshots().count, DiskSnapshotLog.limit)
    }
}
