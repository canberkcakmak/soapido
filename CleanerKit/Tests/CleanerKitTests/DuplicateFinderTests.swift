import Darwin
import XCTest
@testable import CleanerKit

final class DuplicateFinderTests: XCTestCase {
    private var root: URL!
    private static let payloadBytes = 1024 * 1024

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DuplicateFinderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    @discardableResult
    private func makeFile(_ relativePath: String, fill: UInt8 = 9, bytes: Int? = nil) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: fill, count: bytes ?? Self.payloadBytes).write(to: url)
        return url
    }

    private func clone(_ source: URL, to relativePath: String) throws -> URL {
        let destination = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        XCTAssertEqual(clonefile(source.path, destination.path, 0), 0)
        return destination
    }

    private func scanned(_ urls: [URL]) throws -> [ScannedFile] {
        try urls.map { url in
            let facts = try FileMeasurement.facts(of: url)
            return ScannedFile(
                url: url,
                logicalBytes: facts.logicalBytes,
                allocatedBytes: facts.allocatedBytes
            )
        }
    }

    private func sets(_ urls: [URL]) throws -> [DuplicateSet] {
        DuplicateFinder().sets(in: try scanned(urls)) { _, _ in }.sets
    }

    // MARK: - What is a copy

    func testFilesOfTheSameLengthWithDifferentContentAreNotCopies() throws {
        let first = try makeFile("a.bin", fill: 1)
        let second = try makeFile("b.bin", fill: 2)

        XCTAssertEqual(try sets([first, second]).count, 0)
    }

    func testCopiesAreFoundByContentRatherThanByName() throws {
        let first = try makeFile("archive.zip")
        let second = try makeFile("deep/archive-v1.8.0.zip")

        let found = try sets([first, second])

        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].members.count, 2)
    }

    func testTwoFilesThatOnlyAgreeAtTheirEndsAreNotCopies() throws {
        var payload = Data(repeating: 3, count: Self.payloadBytes)
        let first = root.appendingPathComponent("first.bin")
        let second = root.appendingPathComponent("second.bin")
        try payload.write(to: first)
        payload[Self.payloadBytes / 2] = 4
        try payload.write(to: second)

        XCTAssertEqual(try sets([first, second]).count, 0)
    }

    func testTheKeptCopyIsTheShallowestPathAndDoesNotMoveBetweenRuns() throws {
        let deep = try makeFile("one/two/three/archive.zip")
        let shallow = try makeFile("archive.zip")

        let first = try XCTUnwrap(try sets([deep, shallow]).first)
        let second = try XCTUnwrap(try sets([shallow, deep]).first)

        XCTAssertEqual(first.members[0].file.url, shallow)
        XCTAssertEqual(second.members[0].file.url, shallow)
    }

    // MARK: - Clone families

    func testACloneFamilyIsRecognisedAndReportsNoPrivateBytes() throws {
        let original = try makeFile("original.zip")
        let copy = try clone(original, to: "copy.zip")

        let found = try XCTUnwrap(try sets([original, copy]).first)
        let family = try XCTUnwrap(found.cloneFamily)

        XCTAssertEqual(family.referenceCount, 2)
        XCTAssertEqual(family.privateBytes, 0)
        XCTAssertTrue(found.reachedWholeCloneFamily)
    }

    func testACloneFamilyWithAMemberOutsideTheScanIsNotWhole() throws {
        let original = try makeFile("original.zip")
        let reached = try clone(original, to: "reached.zip")
        _ = try clone(original, to: "elsewhere.zip")

        let found = try XCTUnwrap(try sets([original, reached]).first)

        XCTAssertNotNil(found.cloneFamily)
        XCTAssertFalse(found.reachedWholeCloneFamily)
    }

    func testTwoIndependentCopiesAreNotACloneFamily() throws {
        let first = try makeFile("a.zip")
        let second = try makeFile("b.zip")

        XCTAssertNil(try XCTUnwrap(try sets([first, second]).first).cloneFamily)
    }

    // MARK: - Papers

    func testCopiesCarryingDifferentAttributesAreMarked() throws {
        let plain = try makeFile("plain.zip")
        let tagged = try makeFile("tagged.zip")
        let value = Data("https://example.invalid/thing.zip".utf8)
        XCTAssertEqual(
            value.withUnsafeBytes {
                setxattr(tagged.path, "com.apple.metadata:kMDItemWhereFroms",
                         $0.baseAddress, value.count, 0, XATTR_NOFOLLOW)
            },
            0
        )

        let found = try XCTUnwrap(try sets([plain, tagged]).first)

        XCTAssertTrue(found.hasDifferingAttributes)
    }

    func testCopiesWithTheSameAttributesAreNotMarked() throws {
        let first = try makeFile("a.zip")
        let second = try makeFile("b.zip")

        XCTAssertFalse(try XCTUnwrap(try sets([first, second]).first).hasDifferingAttributes)
    }

    func testTheSameAttributeWithADifferentValueStillCountsAsADifference() throws {
        let first = try makeFile("a.zip")
        let second = try makeFile("b.zip")
        for (url, origin) in [(first, "one"), (second, "two")] {
            let value = Data(origin.utf8)
            XCTAssertEqual(
                value.withUnsafeBytes {
                    setxattr(url.path, "com.apple.metadata:kMDItemWhereFroms",
                             $0.baseAddress, value.count, 0, XATTR_NOFOLLOW)
                },
                0
            )
        }

        XCTAssertTrue(try XCTUnwrap(try sets([first, second]).first).hasDifferingAttributes)
    }

    // MARK: - Content-addressed stores

    func testACopyInsideAGitTreeIsReportedAsBelongingToOne() throws {
        let loose = try makeFile("loose.pack")
        let object = try makeFile("project/.git/objects/pack/thing.pack")

        let found = try XCTUnwrap(try sets([loose, object]).first)

        XCTAssertEqual(found.contentAddressedStore, .git)
    }

    func testACopyInsideADependencyTreeIsReportedAsBelongingToOne() throws {
        let loose = try makeFile("loose.node")
        let dependency = try makeFile("project/node_modules/thing/binary.node")

        let found = try XCTUnwrap(try sets([loose, dependency]).first)

        XCTAssertEqual(found.contentAddressedStore, .nodeModules)
    }

    func testCopiesOutsideAnySuchStoreAreNotLabelledAsBelongingToOne() throws {
        let first = try makeFile("a.bin")
        let second = try makeFile("deep/b.bin")

        XCTAssertNil(try XCTUnwrap(try sets([first, second]).first).contentAddressedStore)
    }

    // MARK: - Ordering

    func testTheSetWhoseExtraCopiesHoldTheMostComesFirst() throws {
        let smallA = try makeFile("small-a.bin", fill: 1, bytes: 256 * 1024)
        let smallB = try makeFile("small-b.bin", fill: 1, bytes: 256 * 1024)
        let smallC = try makeFile("small-c.bin", fill: 1, bytes: 256 * 1024)
        let smallD = try makeFile("small-d.bin", fill: 1, bytes: 256 * 1024)
        let bigA = try makeFile("big-a.bin", fill: 2, bytes: 512 * 1024)
        let bigB = try makeFile("big-b.bin", fill: 2, bytes: 512 * 1024)

        let found = try sets([bigA, bigB, smallA, smallB, smallC, smallD])

        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[0].members.count, 4)
    }
}
