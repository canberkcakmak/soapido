import XCTest
@testable import CleanerKit

final class DeduplicatingSizerTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DedupTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testHardLinkIsCountedOnce() throws {
        let original = directory.appendingPathComponent("a.bin")
        let link = directory.appendingPathComponent("b.bin")
        try Data(repeating: 1, count: 4_000_000).write(to: original)
        try FileManager.default.linkItem(at: original, to: link)

        var sizer = DeduplicatingSizer()
        sizer.add(url: original)
        sizer.add(url: link)

        XCTAssertEqual(sizer.countedFiles, 1)
        XCTAssertEqual(sizer.duplicateIdentityFiles, 1)
        XCTAssertLessThan(sizer.totalAllocatedBytes, 5_000_000)
        XCTAssertGreaterThanOrEqual(sizer.totalAllocatedBytes, 4_000_000)
    }

    func testApfsCloneDoesNotDoubleCount() throws {
        let original = directory.appendingPathComponent("orig.bin")
        let clone = directory.appendingPathComponent("clone.bin")
        try Data(repeating: 2, count: 4_000_000).write(to: original)

        let cloned = original.path.withCString { source in
            clone.path.withCString { destination in
                clonefile(source, destination, 0)
            }
        }
        try XCTSkipUnless(cloned == 0, "clonefile is not supported (not APFS)")

        var sizer = DeduplicatingSizer()
        sizer.add(url: original)
        sizer.add(url: clone)

        XCTAssertEqual(sizer.countedFiles, 1)
        XCTAssertEqual(sizer.duplicateCloneFiles, 1)
        XCTAssertGreaterThanOrEqual(sizer.totalAllocatedBytes, 4_000_000)
        XCTAssertLessThan(sizer.totalAllocatedBytes, 5_000_000,
                          "a clone sibling must not be counted twice")
    }

    func testSymlinkToCloneOriginalDoesNotHideClonePair() throws {
        let original = directory.appendingPathComponent("sym-orig.bin")
        let clone = directory.appendingPathComponent("sym-clone.bin")
        let symlink = directory.appendingPathComponent("sym-link.bin")
        try Data(repeating: 5, count: 4_000_000).write(to: original)

        let cloned = original.path.withCString { source in
            clone.path.withCString { destination in
                clonefile(source, destination, 0)
            }
        }
        try XCTSkipUnless(cloned == 0, "clonefile is not supported (not APFS)")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: original)

        var sizer = DeduplicatingSizer()
        sizer.add(url: symlink)
        sizer.add(url: original)
        sizer.add(url: clone)

        XCTAssertGreaterThanOrEqual(sizer.totalAllocatedBytes, 4_000_000,
                                     "a symlink must not hide the clone pair's bytes")
        XCTAssertLessThan(sizer.totalAllocatedBytes, 8_000_000,
                          "a clone pair must not be counted twice")
    }

    func testSparseFileContributesAllocatedNotLogicalBytes() throws {
        let file = directory.appendingPathComponent("sparse.bin")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 512 * 1024 * 1024)
        try handle.close()

        var sizer = DeduplicatingSizer()
        sizer.add(url: file)

        XCTAssertLessThan(sizer.totalAllocatedBytes, 16 * 1024 * 1024)
    }

    func testUnreadableFileIsCountedNotSilentlyIgnored() throws {
        var sizer = DeduplicatingSizer()
        let missing = directory.appendingPathComponent("missing.bin")
        sizer.add(url: missing)

        XCTAssertEqual(sizer.countedFiles, 0)
        XCTAssertEqual(sizer.unreadableFiles, 1)
        XCTAssertEqual(sizer.totalAllocatedBytes, 0)
    }

    func testTheSameFileAddedTwiceIsCountedOnce() throws {
        let file = directory.appendingPathComponent("once.bin")
        try Data(repeating: 7, count: 4_000_000).write(to: file)

        var sizer = DeduplicatingSizer()
        sizer.add(url: file)
        sizer.add(url: file)

        XCTAssertEqual(sizer.countedFiles, 1)
        XCTAssertEqual(sizer.duplicateIdentityFiles, 1)
        XCTAssertLessThan(sizer.totalAllocatedBytes, 5_000_000,
                          "bytes reached by two paths count once")
    }

    func testFirmlinkedPathPairIsCountedOnce() throws {
        let file = directory.appendingPathComponent("firmlink.bin")
        try Data(repeating: 9, count: 4_000_000).write(to: file)
        var resolvedPath = [CChar](repeating: 0, count: Int(PATH_MAX))
        try XCTSkipUnless(realpath(file.path, &resolvedPath) != nil, "the real path could not be resolved")
        let resolved = URL(fileURLWithPath: String(cString: resolvedPath))
        let mirrored = URL(fileURLWithPath: "/System/Volumes/Data" + resolved.path)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: mirrored.path),
                          "no /System/Volumes/Data mirror here")

        let direct = try FileMeasurement.facts(of: resolved)
        let throughFirmlink = try FileMeasurement.facts(of: mirrored)
        XCTAssertEqual(direct.inode, throughFirmlink.inode)
        XCTAssertEqual(direct.linkCount, 1, "a firmlink pair does not raise the link count")

        var sizer = DeduplicatingSizer()
        sizer.add(url: resolved)
        sizer.add(url: mirrored)

        XCTAssertEqual(sizer.countedFiles, 1)
        XCTAssertLessThan(sizer.totalAllocatedBytes, 5_000_000)
    }

    func testDirectoryTreeIsMeasuredByItsContentsNotItsOwnInode() throws {
        let tree = directory.appendingPathComponent("tree")
        let nested = tree.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 2_000_000).write(to: tree.appendingPathComponent("a.bin"))
        try Data(repeating: 2, count: 2_000_000).write(to: nested.appendingPathComponent("b.bin"))

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)

        XCTAssertEqual(sizer.countedFiles, 2)
        XCTAssertEqual(sizer.countedDirectories, 2)
        XCTAssertEqual(sizer.totalLogicalBytes, 4_000_000)
        XCTAssertGreaterThanOrEqual(sizer.totalAllocatedBytes, 4_000_000)
        XCTAssertLessThan(sizer.totalAllocatedBytes, 5_000_000)
    }

    func testHardLinkedPairInsideATreeIsCountedOnce() throws {
        let tree = directory.appendingPathComponent("linked-tree")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let original = tree.appendingPathComponent("a.bin")
        try Data(repeating: 3, count: 4_000_000).write(to: original)
        try FileManager.default.linkItem(at: original, to: tree.appendingPathComponent("b.bin"))

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)

        XCTAssertEqual(sizer.countedFiles, 1)
        XCTAssertLessThan(sizer.totalAllocatedBytes, 5_000_000)
    }

    func testUnreadableEntryInsideATreeIsCountedNotSilentlyIgnored() throws {
        let tree = directory.appendingPathComponent("blocked-tree")
        let closed = tree.appendingPathComponent("closed")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        try Data(repeating: 4, count: 1_000_000).write(to: tree.appendingPathComponent("readable.bin"))
        try Data(repeating: 4, count: 1_000_000).write(to: closed.appendingPathComponent("hidden.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)

        XCTAssertEqual(sizer.countedFiles, 1)
        XCTAssertGreaterThan(sizer.unreadableFiles, 0, "an unreadable branch must be reported")
    }

    func testUnreadableEntryCarriesThePathThatFailed() throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        let tree = directory.appendingPathComponent("named-tree")
        let closed = tree.appendingPathComponent("closed")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        try Data(repeating: 4, count: 1_000).write(to: closed.appendingPathComponent("hidden.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)

        XCTAssertEqual(
            sizer.unreadableEntries.map { $0.url.lastPathComponent },
            ["closed"]
        )
        XCTAssertEqual(sizer.unreadableEntries.first?.errnoValue, EACCES)
    }

    func testRecordedFailuresStopAtTheLimitWhileTheCounterKeepsGoing() throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        let tree = directory.appendingPathComponent("many-failures")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let count = DeduplicatingSizer.recordedFailureLimit + 5
        for index in 0..<count {
            let closed = tree.appendingPathComponent("closed-\(index)")
            try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        }
        defer {
            for index in 0..<count {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o755],
                    ofItemAtPath: tree.appendingPathComponent("closed-\(index)").path
                )
            }
        }

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)

        XCTAssertEqual(sizer.unreadableEntries.count, DeduplicatingSizer.recordedFailureLimit)
        XCTAssertGreaterThan(sizer.unreadableFiles, DeduplicatingSizer.recordedFailureLimit)
    }

    func testSectionReportsOnlyItsOwnFailures() throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        var closedPaths: [String] = []
        for name in ["first", "second"] {
            let tree = directory.appendingPathComponent(name)
            let closed = tree.appendingPathComponent("closed-\(name)")
            try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
            closedPaths.append(closed.path)
        }
        defer {
            for path in closedPaths {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            }
        }

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: directory.appendingPathComponent("first"))
        let mark = sizer.mark
        sizer.addRecursively(url: directory.appendingPathComponent("second"))

        XCTAssertEqual(
            sizer.unreadableEntries(since: mark).map { $0.url.lastPathComponent },
            ["closed-second"]
        )
    }

    func testEachSkipReasonIsCountedInItsOwnBucket() throws {
        guard let dataless = firstDatalessFile() else {
            throw XCTSkip("no dataless file here")
        }

        let linked = directory.appendingPathComponent("linked.bin")
        try Data(repeating: 1, count: 1_000_000).write(to: linked)
        let hardLink = directory.appendingPathComponent("linked-again.bin")
        try FileManager.default.linkItem(at: linked, to: hardLink)

        let source = directory.appendingPathComponent("source.bin")
        let clone = directory.appendingPathComponent("cloned.bin")
        try Data(repeating: 2, count: 1_000_000).write(to: source)
        let cloned = source.path.withCString { from in
            clone.path.withCString { to in clonefile(from, to, 0) }
        }
        try XCTSkipUnless(cloned == 0, "clonefile is not supported (not APFS)")

        var sizer = DeduplicatingSizer()
        for url in [linked, hardLink, source, clone, dataless] {
            sizer.add(url: url)
        }

        XCTAssertEqual(sizer.datalessFiles, 1)
        XCTAssertEqual(sizer.duplicateIdentityFiles, 1)
        XCTAssertEqual(sizer.duplicateCloneFiles, 1)
        XCTAssertEqual(sizer.countedFiles, 2, "three of five entries are skipped, two counted")
        XCTAssertEqual(sizer.unreadableFiles, 0, "a skipped file is not an unreadable one")
    }

    func testACloneFamilySplitAcrossTwoRowsIsTakenOutOfBothRowFigures() throws {
        let first = directory.appendingPathComponent("row-a")
        let second = directory.appendingPathComponent("row-b")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let original = first.appendingPathComponent("file.bin")
        try Data(repeating: 7, count: 8_000_000).write(to: original)
        let clone = second.appendingPathComponent("copy.bin")
        let cloned = original.path.withCString { source in
            clone.path.withCString { destination in
                clonefile(source, destination, 0)
            }
        }
        try XCTSkipUnless(cloned == 0, "clonefile is not supported (not APFS)")

        var sizer = DeduplicatingSizer()
        sizer.beginSection()
        let firstStart = sizer.mark
        sizer.addRecursively(url: first)
        let firstEnd = sizer.mark
        sizer.beginSection()
        sizer.addRecursively(url: second)
        let secondEnd = sizer.mark

        XCTAssertEqual(sizer.sharedCloneBytes, 0, "the family is complete, no block is held outside")
        XCTAssertEqual(sizer.sharedBetweenRowsFiles, 1)
        XCTAssertGreaterThanOrEqual(sizer.sharedBetweenRowsBytes, 8_000_000)
        XCTAssertGreaterThanOrEqual(
            sizer.unfreeableBytes(between: firstStart, and: firstEnd),
            8_000_000
        )
        XCTAssertEqual(sizer.unfreeableBytes(between: firstEnd, and: secondEnd), 0)
        XCTAssertTrue(sizer.hasUnfreeableBytes)
        XCTAssertGreaterThanOrEqual(sizer.reclaimableAllocatedBytes, 8_000_000,
                                    "removing both rows frees the blocks")
    }

    func testAHardLinkedPairSplitAcrossTwoRowsIsReportedAsSharedBetweenThem() throws {
        let first = directory.appendingPathComponent("link-a")
        let second = directory.appendingPathComponent("link-b")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let original = first.appendingPathComponent("file.bin")
        try Data(repeating: 6, count: 8_000_000).write(to: original)
        try FileManager.default.linkItem(at: original, to: second.appendingPathComponent("copy.bin"))

        var sizer = DeduplicatingSizer()
        sizer.beginSection()
        sizer.addRecursively(url: first)
        sizer.beginSection()
        sizer.addRecursively(url: second)

        XCTAssertEqual(sizer.externallyLinkedBytes, 0, "both links are inside the scan")
        XCTAssertEqual(sizer.sharedBetweenRowsFiles, 1)
        XCTAssertGreaterThanOrEqual(sizer.sharedBetweenRowsBytes, 8_000_000)
    }

    func testAHardLinkedPairInsideOneRowIsNotSharedBetweenRows() throws {
        let tree = directory.appendingPathComponent("one-row")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let original = tree.appendingPathComponent("file.bin")
        try Data(repeating: 5, count: 8_000_000).write(to: original)
        try FileManager.default.linkItem(at: original, to: tree.appendingPathComponent("copy.bin"))

        var sizer = DeduplicatingSizer()
        sizer.beginSection()
        sizer.addRecursively(url: tree)

        XCTAssertEqual(sizer.sharedBetweenRowsFiles, 0)
        XCTAssertEqual(sizer.sharedBetweenRowsBytes, 0)
    }

    func testBytesAlreadyCorrectedAsExternalAreNotCountedAsSharedBetweenRows() throws {
        let first = directory.appendingPathComponent("both-a")
        let second = directory.appendingPathComponent("both-b")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let original = first.appendingPathComponent("file.bin")
        try Data(repeating: 4, count: 8_000_000).write(to: original)
        try FileManager.default.linkItem(at: original, to: second.appendingPathComponent("copy.bin"))
        try FileManager.default.linkItem(at: original, to: directory.appendingPathComponent("out.bin"))

        var sizer = DeduplicatingSizer()
        sizer.beginSection()
        sizer.addRecursively(url: first)
        sizer.beginSection()
        sizer.addRecursively(url: second)

        XCTAssertGreaterThanOrEqual(sizer.externallyLinkedBytes, 8_000_000)
        XCTAssertEqual(sizer.sharedBetweenRowsBytes, 0)
    }

    func testSparseFileIsCountedSeparatelyButKeepsItsAllocatedBytesInTheTotal() throws {
        let file = directory.appendingPathComponent("holes.bin")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 512 * 1024 * 1024 - 1)
        try handle.seek(toOffset: 512 * 1024 * 1024 - 1)
        try handle.write(contentsOf: Data([0xFF]))
        try handle.close()

        var sizer = DeduplicatingSizer()
        sizer.add(url: file)

        XCTAssertEqual(sizer.sparseFiles, 1)
        XCTAssertEqual(sizer.sparseAllocatedBytes, sizer.totalAllocatedBytes)
        XCTAssertLessThan(sizer.totalAllocatedBytes, 16 * 1024 * 1024)
        XCTAssertGreaterThan(sizer.totalAllocatedBytes, 0)
    }

    func testTreeFileHardLinkedOutsideTheTreeIsNotReportedAsReclaimable() throws {
        let tree = directory.appendingPathComponent("outward-tree")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let inside = tree.appendingPathComponent("shared.bin")
        try Data(repeating: 8, count: 4_000_000).write(to: inside)
        try FileManager.default.linkItem(at: inside, to: directory.appendingPathComponent("outside.bin"))

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)

        XCTAssertEqual(sizer.externallyLinkedFiles, 1)
        XCTAssertGreaterThanOrEqual(sizer.externallyLinkedBytes, 4_000_000)
        XCTAssertEqual(sizer.reclaimableAllocatedBytes, 0)
    }

    func testHardLinkedPairEntirelyInsideTheTreeStaysReclaimable() throws {
        let tree = directory.appendingPathComponent("inward-tree")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let original = tree.appendingPathComponent("a.bin")
        try Data(repeating: 9, count: 4_000_000).write(to: original)
        try FileManager.default.linkItem(at: original, to: tree.appendingPathComponent("b.bin"))

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)

        XCTAssertEqual(sizer.externallyLinkedFiles, 0)
        XCTAssertEqual(sizer.externallyLinkedBytes, 0)
        XCTAssertGreaterThanOrEqual(sizer.reclaimableAllocatedBytes, 4_000_000)
    }

    func testACloneSkippedSiblingCannotPushReclaimableBelowZero() throws {
        let tree = directory.appendingPathComponent("clone-tree")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let original = tree.appendingPathComponent("a.bin")
        let clone = tree.appendingPathComponent("a-clone.bin")
        try Data(repeating: 4, count: 4_000_000).write(to: original)
        let cloned = original.path.withCString { source in
            clone.path.withCString { destination in
                clonefile(source, destination, 0)
            }
        }
        try XCTSkipUnless(cloned == 0, "clonefile is not supported (not APFS)")
        try FileManager.default.linkItem(at: original, to: directory.appendingPathComponent("a-out.bin"))
        try FileManager.default.linkItem(at: clone, to: directory.appendingPathComponent("a-clone-out.bin"))

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)

        XCTAssertGreaterThanOrEqual(sizer.reclaimableAllocatedBytes, 0,
                                    "bytes never added cannot be subtracted")
        XCTAssertEqual(sizer.reclaimableAllocatedBytes, 0,
                       "both siblings are linked outside, removing them frees nothing")
    }

    func testACloneWhoseSiblingLivesOutsideTheScanFreesNothing() throws {
        let tree = directory.appendingPathComponent("split-clone-tree")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let outside = directory.appendingPathComponent("original.bin")
        try Data(repeating: 3, count: 4_000_000).write(to: outside)
        let inside = tree.appendingPathComponent("copy.bin")
        let cloned = outside.path.withCString { source in
            inside.path.withCString { destination in
                clonefile(source, destination, 0)
            }
        }
        try XCTSkipUnless(cloned == 0, "clonefile is not supported (not APFS)")

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)

        XCTAssertGreaterThanOrEqual(sizer.totalAllocatedBytes, 4_000_000)
        XCTAssertEqual(sizer.sharedCloneFiles, 1)
        XCTAssertGreaterThanOrEqual(sizer.sharedCloneBytes, 4_000_000)
        XCTAssertEqual(sizer.reclaimableAllocatedBytes, 0,
                       "the other member is outside the scan, so no block is freed")
    }

    func testACloneFamilyWhollyInsideTheScanKeepsItsBytes() throws {
        let tree = directory.appendingPathComponent("whole-clone-tree")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let original = tree.appendingPathComponent("original.bin")
        try Data(repeating: 3, count: 4_000_000).write(to: original)
        let clone = tree.appendingPathComponent("copy.bin")
        let cloned = original.path.withCString { source in
            clone.path.withCString { destination in
                clonefile(source, destination, 0)
            }
        }
        try XCTSkipUnless(cloned == 0, "clonefile is not supported (not APFS)")

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)

        XCTAssertEqual(sizer.sharedCloneFiles, 0)
        XCTAssertGreaterThanOrEqual(sizer.reclaimableAllocatedBytes, 4_000_000)
    }

    func testASecondPathToOneLinkIsNotASecondLink() throws {
        let tree = directory.appendingPathComponent("overlap-tree")
        let inner = tree.appendingPathComponent("inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let inside = inner.appendingPathComponent("shared.bin")
        try Data(repeating: 6, count: 4_000_000).write(to: inside)
        try FileManager.default.linkItem(at: inside, to: directory.appendingPathComponent("outside.bin"))

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)
        sizer.addRecursively(url: inner)

        XCTAssertEqual(sizer.countedFiles, 1)
        XCTAssertEqual(sizer.externallyLinkedFiles, 1,
                       "overlapping roots visit one link twice, they do not make a second")
        XCTAssertEqual(sizer.reclaimableAllocatedBytes, 0)
    }

    func testAPathReachedThroughASymlinkedDirectoryCountsOnce() throws {
        let real = directory.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let inside = real.appendingPathComponent("shared.bin")
        try Data(repeating: 7, count: 4_000_000).write(to: inside)
        try FileManager.default.linkItem(at: inside, to: directory.appendingPathComponent("outside.bin"))
        let alias = directory.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)

        var sizer = DeduplicatingSizer()
        sizer.add(url: inside)
        sizer.add(url: alias.appendingPathComponent("shared.bin"))

        XCTAssertEqual(sizer.countedFiles, 1)
        XCTAssertEqual(sizer.externallyLinkedFiles, 1,
                       "a path through a symlink is not another hard link")
        XCTAssertEqual(sizer.reclaimableAllocatedBytes, 0)
    }

    private func firstDatalessFile() -> URL? {
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Mobile Documents")
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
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

extension DeduplicatingSizerTests {
    func testWalkingABigTreeDoesNotHoldAnObjectPerEntry() throws {
        let tree = directory.appendingPathComponent("wide")
        let files = 20_000
        try Self.makeTree(at: tree, files: files)

        autoreleasepool {
            var warmUp = DeduplicatingSizer()
            warmUp.addRecursively(url: tree)
        }

        let before = try XCTUnwrap(Self.liveHeapBytes())
        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: tree)
        let held = try XCTUnwrap(Self.liveHeapBytes()) - before

        XCTAssertEqual(sizer.countedFiles, files)
        XCTAssertLessThan(
            held,
            files * 96,
            "\(files) files walked, \(held) bytes held"
        )
    }

    private static func makeTree(at root: URL, files: Int) throws {
        let perDirectory = 500
        for index in 0..<files {
            let directory = root.appendingPathComponent("d\(index / perDirectory)")
            if index % perDirectory == 0 {
                try FileManager.default.createDirectory(
                    at: directory,
                    withIntermediateDirectories: true
                )
            }
            let path = directory.appendingPathComponent("f\(index)").path
            let descriptor = open(path, O_CREAT | O_WRONLY, 0o644)
            guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            close(descriptor)
        }
    }

    static func liveHeapBytes() -> Int? {
        var count: UInt32 = 0
        var zones: UnsafeMutablePointer<vm_address_t>?
        guard malloc_get_all_zones(mach_task_self_, nil, &zones, &count) == KERN_SUCCESS,
              let zones else { return nil }
        var total = 0
        for index in 0..<Int(count) {
            guard let raw = UnsafeMutableRawPointer(bitPattern: UInt(zones[index])) else { continue }
            var statistics = malloc_statistics_t()
            malloc_zone_statistics(raw.assumingMemoryBound(to: malloc_zone_t.self), &statistics)
            total += Int(statistics.size_in_use)
        }
        return total
    }
}
