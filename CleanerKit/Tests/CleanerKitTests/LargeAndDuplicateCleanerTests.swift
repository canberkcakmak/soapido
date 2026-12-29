import Darwin
import XCTest
@testable import CleanerKit

final class LargeAndDuplicateCleanerTests: XCTestCase {
    private var home: URL!
    private let reference = Date(timeIntervalSince1970: 1_800_000_000)
    private static let payloadBytes = 1024 * 1024

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("LargeAndDuplicateCleanerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        chmod(home.path, 0o755)
        try? FileManager.default.removeItem(at: home)
    }

    // MARK: - Fixtures

    @discardableResult
    private func makeFile(_ relativePath: String, fill: UInt8 = 9, bytes: Int? = nil) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: fill, count: bytes ?? Self.payloadBytes).write(to: url)
        return url
    }

    private func clone(_ source: URL, to relativePath: String) throws -> URL {
        let destination = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        XCTAssertEqual(clonefile(source.path, destination.path, 0), 0)
        return destination
    }

    private func cleaner(
        maximumRows: Int = 10,
        ageWindow: TimeInterval = 60,
        now: Date? = nil
    ) -> LargeAndDuplicateCleaner {
        let moment = now ?? reference
        return LargeAndDuplicateCleaner(
            homeDirectory: home,
            thresholds: LargeFileThresholds(
                minimumBytes: 1024,
                ageWindow: ageWindow,
                maximumRows: maximumRows
            ),
            removal: .trash,
            scansPersonalFolders: false,
            now: { moment }
        )
    }

    private func scan(
        maximumRows: Int = 10,
        ageWindow: TimeInterval = 60,
        now: Date? = nil
    ) async -> [CleanupItem] {
        await cleaner(maximumRows: maximumRows, ageWindow: ageWindow, now: now).scan().items
    }

    private func rows(_ items: [CleanupItem], in group: String) -> [CleanupItem] {
        items.filter { $0.groupID == group }
    }

    // MARK: - Nothing is ever ticked for you

    func testNoRowArrivesSelected() async throws {
        try makeFile("a.zip")
        try makeFile("deep/a-copy.zip")

        let items = await scan()

        XCTAssertFalse(items.isEmpty)
        XCTAssertFalse(items.contains { $0.risk == .on })
    }

    func testTheModuleAnswersInDiskBytes() {
        XCTAssertEqual(cleaner().dimension, .disk)
    }

    func testOnlyHeadingsThatCanCarryAnOfferArePlanned() {
        XCTAssertEqual(
            cleaner().plannedGroupIDs,
            [LargeFileGroup.duplicates, LargeFileGroup.largest, LargeFileGroup.old]
        )
    }

    // MARK: - Clones

    func testACloneFamilyIsOfferedWholeRatherThanOneMemberAtATime() async throws {
        let original = try makeFile("original.zip")
        let copy = try clone(original, to: "deep/copy.zip")

        let items = await scan()
        let row = try XCTUnwrap(rows(items, in: LargeFileGroup.duplicates).first)

        XCTAssertEqual(Set(row.effectiveRemovalPaths.map(\.lastPathComponent)),
                       Set([original, copy].map(\.lastPathComponent)))
    }

    func testACloneFamilyIsPricedAtOneCopyRatherThanAtItsMemberCount() async throws {
        let original = try makeFile("original.zip")
        try clone(original, to: "deep/copy.zip")
        let allocated = try FileMeasurement.facts(of: original).allocatedBytes

        let items = await scan()
        let row = try XCTUnwrap(rows(items, in: LargeFileGroup.duplicates).first)

        XCTAssertEqual(row.reclaimableBytes, allocated)
    }

    func testACloneFamilyWithAMemberOutsideTheScanIsCountedRatherThanOffered() async throws {
        let outside = outsideTheScan()
        defer { try? FileManager.default.removeItem(at: outside) }
        let original = try makeFile("original.zip")
        try clone(original, to: "deep/copy.zip")
        XCTAssertEqual(clonefile(original.path, outside.path, 0), 0)

        let items = await scan()

        XCTAssertTrue(rows(items, in: LargeFileGroup.duplicates).isEmpty)
        XCTAssertTrue(rows(items, in: LargeFileGroup.largest).isEmpty)
        XCTAssertTrue(items.contains { $0.id == "large.note.shared" })
    }

    func testAFileWhoseBlocksACopyElsewhereHoldsIsNotOffered() async throws {
        let outside = outsideTheScan()
        defer { try? FileManager.default.removeItem(at: outside) }
        let film = try makeFile("film.mov")
        XCTAssertEqual(clonefile(film.path, outside.path, 0), 0)

        let items = await scan()

        XCTAssertTrue(rows(items, in: LargeFileGroup.largest).isEmpty)
        XCTAssertTrue(items.contains { $0.id == "large.note.shared" })
    }

    func testASetIsPricedWithoutTheCopyThatSharesTheKeptOnesBlocks() async throws {
        let kept = try makeFile("archive.zip")
        try clone(kept, to: "deep/clone.zip")
        try makeFile("deep/copy.zip")
        let allocated = try FileMeasurement.facts(of: kept).allocatedBytes

        let items = await scan()
        let row = try XCTUnwrap(rows(items, in: LargeFileGroup.duplicates).first)

        XCTAssertEqual(row.reclaimableBytes, allocated)
    }

    private func outsideTheScan() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("LargeAndDuplicateOutside-\(UUID().uuidString)")
    }

    // MARK: - Ordinary copies

    func testAnOrdinaryDuplicateKeepsOneCopyAndOffersTheRest() async throws {
        let kept = try makeFile("archive.zip")
        let first = try makeFile("one/archive.zip")
        let second = try makeFile("two/archive.zip")
        let allocated = try FileMeasurement.facts(of: kept).allocatedBytes

        let items = await scan()
        let row = try XCTUnwrap(rows(items, in: LargeFileGroup.duplicates).first)

        XCTAssertEqual(
            Set(row.effectiveRemovalPaths.map(PathIdentity.canonical)),
            Set([first, second].map(PathIdentity.canonical))
        )
        XCTAssertEqual(row.reclaimableBytes, allocated * 2)
    }

    func testACopyInsideAContentAddressedStoreCostsADeliberateStep() async throws {
        try makeFile("loose.a")
        try makeFile(".pub-cache/hosted/thing/libthing.a")

        let items = await scan()
        let row = try XCTUnwrap(rows(items, in: LargeFileGroup.duplicates).first)

        XCTAssertEqual(row.risk, .locked)
    }

    func testAnAndroidPhoneIsNotOfferedDiskByDisk() async throws {
        try makeFile(".android/avd/Pixel.avd/userdata-qemu.img.qcow2")
        try makeFile("film.mov")

        let items = await scan()

        XCTAssertEqual(rows(items, in: LargeFileGroup.largest).map(\.title), ["film.mov"])
    }

    func testACopyOutsideSuchAStoreDoesNotCostOne() async throws {
        try makeFile("a.zip")
        try makeFile("deep/b.zip")

        let items = await scan()
        let row = try XCTUnwrap(rows(items, in: LargeFileGroup.duplicates).first)

        XCTAssertEqual(row.risk, .off)
    }

    func testEveryCopyHasToBeUnchangedWhenTheRemovalRuns() async throws {
        let kept = try makeFile("archive.zip")
        let other = try makeFile("deep/archive.zip")

        let items = await scan()
        let row = try XCTUnwrap(rows(items, in: LargeFileGroup.duplicates).first)

        let guarded = row.preconditions.compactMap { precondition -> URL? in
            guard case .contentUnchanged(let url, _, _) = precondition.check else { return nil }
            return url
        }
        XCTAssertEqual(
            Set(guarded.map(PathIdentity.canonical)),
            Set([kept, other].map(PathIdentity.canonical))
        )
        XCTAssertTrue(row.unmetPreconditions.isEmpty)
    }

    // MARK: - Sparse files

    func testASparseFileNeverHeadsTheBiggestFiles() async throws {
        let image = home.appendingPathComponent("disk.img")
        let descriptor = open(image.path, O_CREAT | O_RDWR, 0o644)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        XCTAssertEqual(ftruncate(descriptor, 512 * 1024 * 1024), 0)
        close(descriptor)
        try makeFile("dense.bin")

        let items = await scan()

        XCTAssertEqual(
            rows(items, in: LargeFileGroup.largest).map(\.title),
            ["dense.bin"]
        )
        XCTAssertEqual(rows(items, in: LargeFileGroup.virtualDisks).map(\.title), ["disk.img"])
    }

    func testASparseFileIsShownRatherThanOffered() async throws {
        let image = home.appendingPathComponent("disk.img")
        let descriptor = open(image.path, O_CREAT | O_RDWR, 0o644)
        XCTAssertEqual(ftruncate(descriptor, 512 * 1024 * 1024), 0)
        close(descriptor)

        let items = await scan()
        let row = try XCTUnwrap(rows(items, in: LargeFileGroup.virtualDisks).first)

        XCTAssertEqual(row.risk, .info)
        XCTAssertFalse(RemovalPlanner.willExecute(row))
        XCTAssertNil(row.reclaimableBytes)
    }

    // MARK: - Packages

    func testNothingInsideAPackageIsEverOffered() async throws {
        try makeFile("Thing.app/Contents/MacOS/thing")

        let items = await scan()

        XCTAssertFalse(
            items.contains { item in
                item.risk.isSelectable
                    && item.effectiveRemovalPaths.contains { $0.path.contains("Thing.app/") }
            }
        )
        XCTAssertEqual(rows(items, in: LargeFileGroup.packages).map(\.title), ["Thing.app"])
    }

    func testAPackageIsShownAsOneItemThatCannotBeRemovedHere() async throws {
        try makeFile("Thing.app/Contents/MacOS/thing")

        let items = await scan()
        let row = try XCTUnwrap(rows(items, in: LargeFileGroup.packages).first)

        XCTAssertEqual(row.risk, .info)
        XCTAssertFalse(RemovalPlanner.willExecute(row))
    }

    // MARK: - What is said instead of left out

    func testARefusedRootCostsAVisibleRowRatherThanAnEmptyList() async throws {
        try makeFile("a.zip")
        XCTAssertEqual(chmod(home.path, 0o000), 0)

        let result = await cleaner().scan()

        XCTAssertEqual(chmod(home.path, 0o755), 0)
        XCTAssertTrue(result.items.contains { $0.id.hasPrefix("large.permission.") })
        XCTAssertFalse(result.unreadablePaths.isEmpty)
    }

    func testAnEmptyHomeStatesTheMeasurementRatherThanSayingNothing() async throws {
        let items = await scan()

        XCTAssertTrue(items.contains { $0.id == "large.note.nothing" })
        XCTAssertTrue(items.contains { $0.id == "large.note.scope" })
    }

    func testTheFoldersThatWereNotWalkedAreNamed() async throws {
        let items = await scan()

        XCTAssertTrue(items.contains { $0.id == "large.note.personal" })
    }

    func testASymbolicLinkThatWasNotFollowedIsReported() async throws {
        try makeFile("real/payload.bin")
        try FileManager.default.createSymbolicLink(
            at: home.appendingPathComponent("mirror"),
            withDestinationURL: home.appendingPathComponent("real")
        )

        let items = await scan()

        XCTAssertTrue(items.contains { $0.id == "large.note.symlinks" })
    }

    func testAFileWithASecondNameIsCountedRatherThanOffered() async throws {
        let file = try makeFile("original.bin")
        let second = home.appendingPathComponent("second-name.bin")
        XCTAssertEqual(link(file.path, second.path), 0)

        let items = await scan()

        XCTAssertTrue(rows(items, in: LargeFileGroup.largest).isEmpty)
        XCTAssertTrue(items.contains { $0.id == "large.note.hardlinks" })
        XCTAssertTrue(items.contains { $0.id == "large.note.shared" })
    }

    // MARK: - Biggest and forgotten

    func testAFileAppearsUnderOneHeadingOnly() async throws {
        try makeFile("big.bin", fill: 1, bytes: 2 * Self.payloadBytes)
        try makeFile("small.bin", fill: 2, bytes: Self.payloadBytes)

        let items = await scan(maximumRows: 1, now: reference.addingTimeInterval(10 * 365 * 24 * 3600))

        XCTAssertEqual(rows(items, in: LargeFileGroup.largest).map(\.title), ["big.bin"])
        XCTAssertEqual(rows(items, in: LargeFileGroup.old).map(\.title), ["small.bin"])
    }

    func testWhatAProgramKeepsIsNotCalledForgotten() async throws {
        try makeFile("big.bin", fill: 1, bytes: 3 * Self.payloadBytes)
        try makeFile(".tool/model.bin", fill: 2, bytes: 2 * Self.payloadBytes)
        try makeFile("small.bin", fill: 3, bytes: Self.payloadBytes)

        let items = await scan(maximumRows: 1, now: reference.addingTimeInterval(10 * 365 * 24 * 3600))

        XCTAssertEqual(rows(items, in: LargeFileGroup.old).map(\.title), ["small.bin"])
    }

    func testAnAIToolsRecordsAreLeftToTheirOwnList() async throws {
        try makeFile(".claude/projects/site/session.jsonl")
        try makeFile("film.mov")

        let items = await scan()

        XCTAssertEqual(rows(items, in: LargeFileGroup.largest).map(\.title), ["film.mov"])
        XCTAssertTrue(rows(items, in: LargeFileGroup.duplicates).isEmpty)
    }

    func testAPackageManagersCacheIsNotWalked() async throws {
        try makeFile(".gradle/caches/8.13/thing.jar")
        try makeFile("film.mov")

        let items = await scan()

        XCTAssertEqual(rows(items, in: LargeFileGroup.largest).map(\.title), ["film.mov"])
        XCTAssertTrue(rows(items, in: LargeFileGroup.duplicates).isEmpty)
    }

    func testAFileTouchedInsideTheWindowIsNotCalledForgotten() async throws {
        try makeFile("big.bin", fill: 1, bytes: 2 * Self.payloadBytes)
        try makeFile("recent.bin", fill: 2, bytes: Self.payloadBytes)

        let items = await scan(maximumRows: 1, ageWindow: 365 * 24 * 3600, now: Date())

        XCTAssertEqual(rows(items, in: LargeFileGroup.largest).map(\.title), ["big.bin"])
        XCTAssertTrue(rows(items, in: LargeFileGroup.old).isEmpty)
        XCTAssertTrue(items.contains { $0.id == "large.note.unlisted" })
    }

    func testTheBiggestListIsRankedByWhatIsOccupiedAndIsStableAcrossRuns() async throws {
        try makeFile("b.bin", fill: 1, bytes: 3 * Self.payloadBytes)
        try makeFile("a.bin", fill: 2, bytes: 2 * Self.payloadBytes)
        try makeFile("c.bin", fill: 3, bytes: Self.payloadBytes)

        let first = rows(await scan(), in: LargeFileGroup.largest).map(\.title)
        let second = rows(await scan(), in: LargeFileGroup.largest).map(\.title)

        XCTAssertEqual(first, ["b.bin", "a.bin", "c.bin"])
        XCTAssertEqual(first, second)
    }

    // MARK: - The guard that makes reading safe

    func testTheKernelAcceptsTheRefusalToMaterialiseFilesKeptInICloud() {
        XCTAssertTrue(DatalessIOPolicy.apply())
    }
}
