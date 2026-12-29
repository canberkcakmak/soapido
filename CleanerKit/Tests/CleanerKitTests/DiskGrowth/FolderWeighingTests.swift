import Darwin
import XCTest
@testable import CleanerKit

final class FolderWeighingTests: XCTestCase {
    private var root: URL!
    private let block = 1_048_576

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("weighing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, megabytes: Int) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<megabytes * block).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: file)
    }

    private func weigh(floor: Int64 = 1, skipping: @escaping @Sendable (String) -> Bool = { _ in false }) throws -> FolderWeights {
        try XCTUnwrap(FolderWeighing(root: root.path, hiddenPrefix: root.path, floor: floor, skipping: skipping).run())
    }

    func testAFolderWeighsEverythingBeneathIt() throws {
        try write("a/b/one", megabytes: 2)
        try write("a/two", megabytes: 1)

        let weights = try weigh()

        XCTAssertEqual(weights.bytes["/a/b"], Int64(2 * block))
        XCTAssertEqual(weights.bytes["/a"], Int64(3 * block))
        XCTAssertEqual(weights.bytes["/"], Int64(3 * block))
        XCTAssertEqual(weights.totalBytes, Int64(3 * block))
    }

    func testClonesAndHardLinksAreCountedOnceWhereTheOldestStands() throws {
        try write("z/original", megabytes: 2)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("a"), withIntermediateDirectories: true)
        XCTAssertEqual(clonefile(root.path + "/z/original", root.path + "/a/clone", 0), 0)
        XCTAssertEqual(link(root.path + "/z/original", root.path + "/z/link"), 0)

        let weights = try weigh()

        XCTAssertEqual(weights.bytes["/z"], Int64(2 * block))
        XCTAssertNil(weights.bytes["/a"])
        XCTAssertEqual(weights.totalBytes, Int64(2 * block))
    }

    func testALinkIsNotFollowed() throws {
        try write("a/one", megabytes: 1)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)

        XCTAssertEqual(try weigh().totalBytes, Int64(block))
    }

    func testAFileAboveTheFloorIsKeptUnderItsOwnName() throws {
        try write("a/big", megabytes: 3)
        try write("a/small", megabytes: 1)

        XCTAssertEqual(try weigh(floor: Int64(2 * block)).bytes.keys.sorted(), ["/", "/a", "/a/big"])
    }

    func testASkippedFolderIsNotOpened() throws {
        try write("private/one", megabytes: 1)
        try write("open/two", megabytes: 1)

        XCTAssertEqual(try weigh(skipping: { $0 == "/private" }).totalBytes, Int64(block))
    }

    func testAClosedFolderIsCountedRatherThanSilentlyMissing() throws {
        try write("closed/one", megabytes: 1)
        let closed = root.appendingPathComponent("closed").path
        chmod(closed, 0)
        defer { chmod(closed, 0o755) }

        XCTAssertEqual(try weigh().unreadableCount, 1)
    }

    func testAStoppedWeighingGivesNothing() {
        XCTAssertNil(FolderWeighing(root: root.path, hiddenPrefix: root.path).run(isCancelled: { true }))
    }
}
