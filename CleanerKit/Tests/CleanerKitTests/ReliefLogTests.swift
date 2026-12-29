import XCTest
@testable import CleanerKit

final class ReliefLogTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func record(_ name: String, at seconds: TimeInterval) -> ReliefRecord {
        ReliefRecord(
            closed: [ReliefRecord.Closed(name: name, bytes: 2_000_000_000), ReliefRecord.Closed(name: "Gradle", bytes: 500)],
            before: MemoryLoad(usedBytes: 47, totalBytes: 48, spilledBytes: 43),
            after: MemoryLoad(usedBytes: 40, totalBytes: 48, spilledBytes: 20),
            timestamp: Date(timeIntervalSince1970: seconds)
        )
    }

    func testWhatWasClosedIsReadBackInOrder() throws {
        let log = ReliefLog(file: folder.appendingPathComponent("memory-relief.json"))
        XCTAssertTrue(log.records().isEmpty)
        try log.append(record("iPhone", at: 1_800_000_000.7))
        try log.append(record("iPad", at: 1_800_000_100))

        XCTAssertEqual(log.records(), [record("iPhone", at: 1_800_000_000), record("iPad", at: 1_800_000_100)])
        XCTAssertEqual(log.records().first?.closedBytes, 2_000_000_500)
        XCTAssertEqual(log.records().first?.before.heldBytes, 90)
    }

    func testOnlyTheLatestAreKept() throws {
        let log = ReliefLog(file: folder.appendingPathComponent("memory-relief.json"))
        for index in 0..<(ReliefLog.limit + 5) { try log.append(record("\(index)", at: TimeInterval(index))) }
        XCTAssertEqual(log.records().count, ReliefLog.limit)
        XCTAssertEqual(log.records().first?.closed.first?.name, "5")
    }

    func testADamagedFileIsKeptBesideTheNewOne() throws {
        let file = folder.appendingPathComponent("memory-relief.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not a list".utf8).write(to: file)
        let log = ReliefLog(file: file)
        XCTAssertTrue(log.records().isEmpty)

        try log.append(record("iPhone", at: 1_800_000_000))
        XCTAssertEqual(log.records().count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }
}
