import XCTest
@testable import CleanerKit

final class DiskMapWalkTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DiskMapTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ bytes: Int, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 7, count: bytes).write(to: url)
    }

    private func walk(
        _ root: URL? = nil,
        limits: DiskMapWalk.Limits = DiskMapWalk.Limits(),
        entersProtectedFolders: Bool = false
    ) -> DiskMapTree {
        DiskMapWalk(
            root: root ?? directory,
            entersProtectedFolders: entersProtectedFolders,
            limits: limits,
            homeDirectory: directory
        ).run()
    }

    private func child(_ name: String, of tree: DiskMapTree) throws -> DiskMapNode {
        try XCTUnwrap(tree.root.child(named: name), name)
    }

    func testAFolderIsWorthWhatItsFilesOccupy() throws {
        try write(2_000_000, to: directory.appendingPathComponent("first/a.bin"))
        try write(1_000_000, to: directory.appendingPathComponent("first/deep/b.bin"))
        try write(4_000_000, to: directory.appendingPathComponent("second/c.bin"))

        let tree = walk()

        XCTAssertEqual(tree.root.children.map(\.name), ["second", "first"], "largest first")
        XCTAssertGreaterThanOrEqual(try child("first", of: tree).allocatedBytes, 3_000_000)
        XCTAssertLessThan(try child("first", of: tree).allocatedBytes, 3_500_000)
        XCTAssertGreaterThanOrEqual(tree.allocatedBytes, 7_000_000)
        XCTAssertEqual(tree.filesCounted, 3)
        XCTAssertTrue(tree.isComplete)
    }

    func testASparseFileIsDrawnAtWhatItOccupies() throws {
        let file = directory.appendingPathComponent("sparse.bin")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 512 * 1024 * 1024)
        try handle.close()

        let tree = walk()

        XCTAssertLessThan(tree.allocatedBytes, 16 * 1024 * 1024)
    }

    func testAHardLinkedPairIsCountedOnceAndCreditedWhereItWasFirstSeen() throws {
        try write(4_000_000, to: directory.appendingPathComponent("a-first/file.bin"))
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("b-second"),
            withIntermediateDirectories: true
        )
        try FileManager.default.linkItem(
            at: directory.appendingPathComponent("a-first/file.bin"),
            to: directory.appendingPathComponent("b-second/copy.bin")
        )

        let tree = walk()
        let figures = tree.root.children.map(\.allocatedBytes).sorted()

        XCTAssertEqual(figures.first, 0)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(figures.last), 4_000_000)
        XCTAssertLessThan(tree.allocatedBytes, 5_000_000, "the same bytes must not be counted twice")
        XCTAssertEqual(tree.countedOnceFiles, 1)
    }

    func testAnApfsCloneIsCountedOnce() throws {
        let original = directory.appendingPathComponent("a-first/file.bin")
        try write(4_000_000, to: original)
        let clone = directory.appendingPathComponent("b-second/clone.bin")
        try FileManager.default.createDirectory(
            at: clone.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let cloned = original.path.withCString { source in
            clone.path.withCString { destination in clonefile(source, destination, 0) }
        }
        try XCTSkipUnless(cloned == 0, "clonefile is not supported (not APFS)")

        let tree = walk()

        XCTAssertLessThan(tree.allocatedBytes, 5_000_000)
        XCTAssertEqual(tree.countedOnceFiles, 1)
    }

    func testASymbolicLinkToADirectoryIsNotFollowed() throws {
        try write(4_000_000, to: directory.appendingPathComponent("real/file.bin"))
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("alias"),
            withDestinationURL: directory.appendingPathComponent("real")
        )

        let tree = walk()

        XCTAssertNil(tree.root.child(named: "alias")?.children.first)
        XCTAssertLessThan(tree.allocatedBytes, 5_000_000)
    }

    func testAFolderThatWouldNotOpenIsNamedRatherThanDrawn() throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        let closed = directory.appendingPathComponent("closed")
        try write(1_000_000, to: closed.appendingPathComponent("hidden.bin"))
        try write(1_000_000, to: directory.appendingPathComponent("open/seen.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: closed.path
            )
        }

        let tree = walk()

        XCTAssertNil(tree.root.child(named: "closed"), "an unmeasured folder is not a slice")
        XCTAssertEqual(tree.root.omissions.map { $0.url.lastPathComponent }, ["closed"])
        XCTAssertEqual(tree.root.omissions.first?.reason, .denied(errnoValue: EACCES))
        XCTAssertEqual(tree.unreadableCount, 1)
        XCTAssertEqual(tree.omissions.count, 1)
    }

    func testAPackageIsOneSliceAndKeepsAllOfItsBytes() throws {
        let bundle = directory.appendingPathComponent("Thing.framework")
        try write(3_000_000, to: bundle.appendingPathComponent("Versions/A/Thing"))
        try write(1_000_000, to: bundle.appendingPathComponent("Resources/big.plist"))

        let tree = walk()
        let node = try child("Thing.framework", of: tree)

        XCTAssertEqual(node.kind, .package)
        XCTAssertTrue(node.children.isEmpty)
        XCTAssertFalse(node.isEnterable)
        XCTAssertGreaterThanOrEqual(node.allocatedBytes, 4_000_000)
    }

    func testBelowTheDepthLimitAFolderIsMeasuredWholeRatherThanDropped() throws {
        try write(4_000_000, to: directory.appendingPathComponent("one/two/three/file.bin"))

        let tree = walk(limits: DiskMapWalk.Limits(maximumDepth: 2))
        let one = try child("one", of: tree)
        let two = try XCTUnwrap(one.child(named: "two"))

        XCTAssertEqual(two.kind, .folded)
        XCTAssertTrue(two.children.isEmpty)
        XCTAssertGreaterThanOrEqual(two.allocatedBytes, 4_000_000)
        XCTAssertGreaterThanOrEqual(tree.allocatedBytes, 4_000_000)
    }

    func testARefusalIsAlwaysCountedAndRecordedOnlyUpToALimit() throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        let closed = 70
        var paths: [String] = []
        for index in 0..<closed {
            let url = directory.appendingPathComponent("closed-\(index)")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
            paths.append(url.path)
        }
        defer {
            for path in paths {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            }
        }

        let tree = walk()

        XCTAssertEqual(tree.unreadableCount, closed)
        XCTAssertLessThan(tree.omissions.count, closed)
        XCTAssertFalse(tree.omissions.isEmpty)
    }

    func testADenialUnderAFoldedFolderIsStillNamed() throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        let closed = directory.appendingPathComponent("one/two/three/closed")
        try write(1_000, to: closed.appendingPathComponent("hidden.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: closed.path
            )
        }

        let tree = walk(limits: DiskMapWalk.Limits(maximumDepth: 2))
        let two = try XCTUnwrap(child("one", of: tree).child(named: "two"))

        XCTAssertEqual(two.kind, .folded)
        XCTAssertEqual(two.omissions.map { $0.url.lastPathComponent }, ["closed"])
        XCTAssertEqual(tree.omissions.map { $0.url.lastPathComponent }, ["closed"])
        XCTAssertEqual(tree.unreadableCount, 1)
    }

    func testTheSmallestEntriesAreGatheredWithoutLosingTheirBytes() throws {
        for index in 0..<6 {
            try write(1_000_000 * (index + 1), to: directory.appendingPathComponent("f\(index).bin"))
        }

        let tree = walk(limits: DiskMapWalk.Limits(maximumChildren: 2, compactionThreshold: 2))
        let rest = try XCTUnwrap(tree.root.children.first { $0.kind == .rest(items: 4) })

        XCTAssertEqual(tree.root.children.count, 3, "two slices and the tail")
        XCTAssertNil(rest.url)
        XCTAssertEqual(
            tree.root.children.map(\.allocatedBytes).reduce(0, +),
            tree.allocatedBytes,
            "the slices must add up to the folder"
        )
    }

    func testAStoppedWalkSaysItIsUnfinished() throws {
        try write(1_000_000, to: directory.appendingPathComponent("a/file.bin"))

        let tree = DiskMapWalk(root: directory, homeDirectory: directory)
            .run(isCancelled: { true })

        XCTAssertFalse(tree.isComplete)
        XCTAssertFalse(tree.root.isComplete)
    }

    func testTheWalkPublishesReadingsWhileItRuns() throws {
        for index in 0..<1_200 {
            let path = directory
                .appendingPathComponent("d\(index / 100)")
                .appendingPathComponent("f\(index).bin")
            try write(1_024, to: path)
        }

        var readings: [DiskMapTree] = []
        let tree = DiskMapWalk(
            root: directory,
            limits: DiskMapWalk.Limits(publishInterval: 0),
            homeDirectory: directory
        ).run(publish: { readings.append($0) })

        XCTAssertFalse(readings.isEmpty, "no reading was published during the walk")
        XCTAssertTrue(readings.allSatisfy { !$0.isComplete })
        XCTAssertTrue(readings.allSatisfy { $0.allocatedBytes <= tree.allocatedBytes })
        XCTAssertTrue(tree.isComplete)
    }

    func testARootThatIsNotThereIsReportedRatherThanDrawnEmpty() {
        let tree = DiskMapWalk(
            root: directory.appendingPathComponent("missing"),
            homeDirectory: directory
        ).run()

        XCTAssertEqual(tree.allocatedBytes, 0)
        XCTAssertEqual(tree.unreadableCount, 1)
        XCTAssertEqual(tree.omissions.count, 1)
    }

    func testDatalessFilesAreCountedAndLeftOutOfEverySlice() throws {
        guard let dataless = firstDatalessFile() else {
            throw XCTSkip("no dataless file here")
        }
        let tree = DiskMapWalk(
            root: dataless.deletingLastPathComponent(),
            limits: DiskMapWalk.Limits(maximumDepth: 1),
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser
        ).run()

        XCTAssertGreaterThanOrEqual(tree.datalessFiles, 1)
        XCTAssertFalse(
            tree.root.children.contains { $0.url == dataless },
            "a file that is only in iCloud gets no slice"
        )
    }

    private func firstDatalessFile() -> URL? {
        let root = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Mobile Documents")
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil
        ) else { return nil }
        var inspected = 0
        for case let url as URL in enumerator {
            inspected += 1
            if inspected > 20_000 { return nil }
            guard let facts = try? FileMeasurement.facts(of: url), facts.isDataless else { continue }
            return url
        }
        return nil
    }
}

final class DiskMapAdmissionTests: XCTestCase {
    private let home = FileManager.default.homeDirectoryForCurrentUser

    private var documents: URL { home.appendingPathComponent("Documents") }

    func testAPersonalFolderIsNotEnteredFromAWalkOfTheHomeDirectory() {
        XCTAssertFalse(
            DiskMapAdmission.mayEnter(
                documents,
                fromRoot: home,
                home: home,
                entersProtectedFolders: false
            )
        )
    }

    func testTheSettingOpensThePersonalFolders() {
        XCTAssertTrue(
            DiskMapAdmission.mayEnter(
                documents,
                fromRoot: home,
                home: home,
                entersProtectedFolders: true
            )
        )
    }

    func testChoosingAPersonalFolderAsTheRootWalksItsOwnSubtree() {
        XCTAssertTrue(
            DiskMapAdmission.mayEnter(
                documents.appendingPathComponent("Projects"),
                fromRoot: documents,
                home: home,
                entersProtectedFolders: false
            )
        )
    }

    func testAnUngatedFolderIsAlwaysEntered() {
        XCTAssertTrue(
            DiskMapAdmission.mayEnter(
                home.appendingPathComponent("Library/Caches"),
                fromRoot: home,
                home: home,
                entersProtectedFolders: false
            )
        )
    }
}
