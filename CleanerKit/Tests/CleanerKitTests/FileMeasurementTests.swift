import XCTest
@testable import CleanerKit

final class FileMeasurementTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FileMeasurementTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testAllocatedSizeIsAtLeastLogicalSizeForDenseFile() throws {
        let file = directory.appendingPathComponent("dense.bin")
        try Data(repeating: 7, count: 1_000_000).write(to: file)

        let facts = try FileMeasurement.facts(of: file)

        XCTAssertEqual(facts.logicalBytes, 1_000_000)
        XCTAssertGreaterThanOrEqual(facts.allocatedBytes, 1_000_000)
        XCTAssertFalse(facts.isSparse)
        XCTAssertFalse(facts.isDataless)
    }

    func testSparseFileIsDetectedAndAllocatesFarLessThanItsLogicalSize() throws {
        let file = directory.appendingPathComponent("sparse.bin")
        let handle = try createSparseFile(at: file, logicalSize: 512 * 1024 * 1024)
        try handle.close()

        let facts = try FileMeasurement.facts(of: file)

        XCTAssertEqual(facts.logicalBytes, 512 * 1024 * 1024)
        XCTAssertLessThan(facts.allocatedBytes, 16 * 1024 * 1024)
        XCTAssertTrue(facts.isSparse)
    }

    func testHardLinkedFilesShareDeviceAndInode() throws {
        let original = directory.appendingPathComponent("original.bin")
        let link = directory.appendingPathComponent("link.bin")
        try Data(repeating: 3, count: 100_000).write(to: original)
        try FileManager.default.linkItem(at: original, to: link)

        let a = try FileMeasurement.facts(of: original)
        let b = try FileMeasurement.facts(of: link)

        XCTAssertEqual(a.device, b.device)
        XCTAssertEqual(a.inode, b.inode)
        XCTAssertEqual(a.linkCount, 2)
    }

    func testASymbolicLinkIsRecognisedWithoutASecondCall() throws {
        let target = directory.appendingPathComponent("target.bin")
        let link = directory.appendingPathComponent("link.bin")
        try Data(repeating: 3, count: 100).write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let linkFacts = try FileMeasurement.facts(of: link)
        let targetFacts = try FileMeasurement.facts(of: target)

        XCTAssertTrue(linkFacts.isSymbolicLink)
        XCTAssertFalse(linkFacts.isRegularFile)
        XCTAssertFalse(targetFacts.isSymbolicLink)
        XCTAssertTrue(targetFacts.isRegularFile)
    }

    func testADirectoryIsNeitherARegularFileNorALink() throws {
        let facts = try FileMeasurement.facts(of: directory)

        XCTAssertTrue(facts.isDirectory)
        XCTAssertFalse(facts.isRegularFile)
        XCTAssertFalse(facts.isSymbolicLink)
    }

    func testDatalessFileIsClassifiedFromItsFlagAndNeverCountedAsSparse() throws {
        let facts = FileMeasurement.facts(from: makeStatus(size: 633, blocks: 0, flags: 0x4000_0060))

        XCTAssertTrue(facts.isDataless)
        XCTAssertEqual(facts.logicalBytes, 633)
        XCTAssertEqual(facts.allocatedBytes, 0)
        XCTAssertFalse(facts.isSparse)
    }

    func testSymbolicLinkIsMeasuredAsTheLinkNotItsTarget() throws {
        let target = directory.appendingPathComponent("target.bin")
        let link = directory.appendingPathComponent("link-to-target.bin")
        try Data(repeating: 6, count: 4_000_000).write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let targetFacts = try FileMeasurement.facts(of: target)
        let linkFacts = try FileMeasurement.facts(of: link)

        XCTAssertNotEqual(linkFacts.inode, targetFacts.inode)
        XCTAssertLessThan(linkFacts.logicalBytes, 4096)
        XCTAssertEqual(linkFacts.allocatedBytes, 0)
        XCTAssertFalse(linkFacts.isSparse)
    }

    func testCompressedFileIsNotReportedAsSparse() throws {
        let facts = FileMeasurement.facts(from: makeStatus(size: 154_624, blocks: 72, flags: 0x8_0020))

        XCTAssertLessThan(facts.allocatedBytes, facts.logicalBytes)
        XCTAssertFalse(facts.isSparse)
    }

    func testFileWithHolesIsReportedAsSparse() throws {
        let facts = FileMeasurement.facts(from: makeStatus(size: 536_870_912, blocks: 32, flags: 0))

        XCTAssertTrue(facts.isSparse)
        XCTAssertEqual(facts.allocatedBytes, 16_384)
    }

    private func makeStatus(size: off_t, blocks: blkcnt_t, flags: UInt32) -> stat {
        var status = stat()
        status.st_mode = mode_t(S_IFREG)
        status.st_size = size
        status.st_blocks = blocks
        status.st_flags = flags
        return status
    }

    private func createSparseFile(at url: URL, logicalSize: Int64) throws -> FileHandle {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(logicalSize) - 1)
        try handle.seek(toOffset: UInt64(logicalSize) - 1)
        try handle.write(contentsOf: Data([0xFF]))
        return handle
    }
}
