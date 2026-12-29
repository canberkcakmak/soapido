import Darwin
import XCTest
@testable import CleanerKit

final class FileInventoryTests: XCTestCase {
    private var root: URL!
    private static let floor: Int64 = 1024

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FileInventoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    @discardableResult
    private func makeFile(_ relativePath: String, bytes: Int = 4096, fill: UInt8 = 1) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: fill, count: bytes).write(to: url)
        return url
    }

    private func scan(excluded: [URL] = []) -> FileInventoryResult {
        FileInventory(
            roots: [FileRoot(url: root, isPersonal: false)],
            excluded: excluded,
            thresholds: LargeFileThresholds(minimumBytes: Self.floor, ageWindow: 60, maximumRows: 10)
        ).scan { _, _ in }
    }

    private func candidatePaths(_ result: FileInventoryResult) -> [String] {
        result.candidates.map(\.url.lastPathComponent).sorted()
    }

    // MARK: - Symbolic links

    func testADirectorySymbolicLinkIsNotFollowed() throws {
        try makeFile("real/payload.bin")
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("mirror"),
            withDestinationURL: root.appendingPathComponent("real")
        )

        let result = scan()

        XCTAssertEqual(candidatePaths(result), ["payload.bin"])
        XCTAssertEqual(result.symbolicLinks, 1)
    }

    func testAFileSymbolicLinkIsCountedAsALinkRatherThanAsAFile() throws {
        let file = try makeFile("payload.bin")
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("shortcut.bin"),
            withDestinationURL: file
        )

        let result = scan()

        XCTAssertEqual(candidatePaths(result), ["payload.bin"])
        XCTAssertEqual(result.symbolicLinks, 1)
    }

    // MARK: - Hard links

    func testTwoNamesForOneFileAreCountedOnce() throws {
        let file = try makeFile("original.bin")
        let second = root.appendingPathComponent("second-name.bin")
        XCTAssertEqual(link(file.path, second.path), 0)

        let result = scan()

        XCTAssertEqual(result.candidates.count, 1)
        XCTAssertEqual(result.hardLinkedNames, 1)
        XCTAssertEqual(result.filesRead, 1)
    }

    // MARK: - Packages

    func testNoFileInsideAPackageBecomesACandidate() throws {
        try makeFile("Thing.app/Contents/MacOS/thing", bytes: 8192)
        try makeFile("Symbols.dSYM/Contents/Resources/DWARF/thing", bytes: 8192)
        try makeFile("loose.bin")

        let result = scan()

        XCTAssertEqual(candidatePaths(result), ["loose.bin"])
        XCTAssertEqual(result.filesInPackages, 2)
        XCTAssertEqual(
            result.packages.map(\.url.lastPathComponent).sorted(),
            ["Symbols.dSYM", "Thing.app"]
        )
    }

    func testWhatXcodeKeepsAsOneIsOnePackage() throws {
        try makeFile("ios/App.xcarchive/Products/Applications/App.app/App", bytes: 8192)
        try makeFile("ios/Run.xcresult/Data/data.0", bytes: 8192)

        let result = scan()

        XCTAssertTrue(result.candidates.isEmpty)
        XCTAssertEqual(
            result.packages.map(\.url.lastPathComponent).sorted(),
            ["App.xcarchive", "Run.xcresult"]
        )
    }

    func testWhatAPackageHoldsIsMeasuredRatherThanSilentlyDropped() throws {
        try makeFile("Thing.app/Contents/MacOS/thing", bytes: 8192)
        try makeFile("Thing.app/Contents/Resources/asset.bin", bytes: 4096)

        let result = scan()

        let package = try XCTUnwrap(result.packages.first)
        XCTAssertEqual(package.fileCount, 2)
        XCTAssertEqual(package.allocatedBytes, 12288)
        XCTAssertEqual(result.bytesInPackages, 12288)
    }

    func testAPackageInsideAPackageDoesNotOpenASecondOne() throws {
        try makeFile("Thing.app/Contents/Frameworks/Inner.framework/Inner", bytes: 8192)

        let result = scan()

        XCTAssertEqual(result.packages.map(\.url.lastPathComponent), ["Thing.app"])
        XCTAssertEqual(result.packages.first?.fileCount, 1)
    }

    // MARK: - Floor and exclusions

    func testAFileBelowTheFloorIsMeasuredButNeverOffered() throws {
        try makeFile("small.bin", bytes: 16)
        try makeFile("big.bin", bytes: 4096)

        let result = scan()

        XCTAssertEqual(candidatePaths(result), ["big.bin"])
        XCTAssertEqual(result.filesRead, 2)
    }

    func testAnExcludedDirectoryIsNotWalked() throws {
        try makeFile("Library/Caches/thing.bin")
        try makeFile("keep.bin")

        let result = scan(excluded: [root.appendingPathComponent("Library")])

        XCTAssertEqual(candidatePaths(result), ["keep.bin"])
        XCTAssertEqual(result.filesRead, 1)
    }

    func testAFolderAToolFillsIsNotWalked() throws {
        try makeFile("project/package.json", bytes: 16)
        try makeFile("project/node_modules/thing/binary.node")
        try makeFile("project/.git/objects/pack/thing.pack")
        try makeFile("project/film.mov")

        let result = scan()

        XCTAssertEqual(candidatePaths(result), ["film.mov"])
        XCTAssertEqual(result.filesRead, 2)
    }

    func testAFolderXcodeBuildsIntoIsNotWalked() throws {
        try writeProperties(["WorkspacePath": "/project/App.xcodeproj"], to: "project/out/info.plist")
        try makeFile("project/out/Build/Products/libthing.a")
        try makeFile("project/Index.noindex/DataStore/record.bin")
        try makeFile("project/film.mov")

        XCTAssertEqual(candidatePaths(scan()), ["film.mov"])
    }

    func testAnotherProgramsPropertyListDoesNotCloseItsFolder() throws {
        try writeProperties(["Title": "Holiday"], to: "holiday/info.plist")
        try makeFile("holiday/film.mov")

        XCTAssertEqual(candidatePaths(scan()), ["film.mov"])
    }

    private func writeProperties(_ properties: [String: Any], to relativePath: String) throws {
        let url = try makeFile(relativePath, bytes: 1)
        try PropertyListSerialization.data(fromPropertyList: properties, format: .xml, options: 0).write(to: url)
    }

    func testAToolsFolderNameAloneIsWalked() throws {
        try makeFile("render/build/film.mov")

        XCTAssertEqual(candidatePaths(scan()), ["film.mov"])
    }

    // MARK: - Sparse

    func testASparseFileIsKeptApartFromTheOrdinaryCandidates() throws {
        let sparse = root.appendingPathComponent("disk.img")
        let descriptor = open(sparse.path, O_CREAT | O_RDWR, 0o644)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        XCTAssertEqual(ftruncate(descriptor, 64 * 1024 * 1024), 0)
        close(descriptor)
        try makeFile("dense.bin", bytes: 4096)

        let result = scan()

        XCTAssertEqual(candidatePaths(result), ["dense.bin"])
        XCTAssertEqual(result.sparse.map(\.url.lastPathComponent), ["disk.img"])
        let image = try XCTUnwrap(result.sparse.first)
        XCTAssertEqual(image.logicalBytes, 64 * 1024 * 1024)
        XCTAssertLessThan(image.allocatedBytes, image.logicalBytes)
    }
}
