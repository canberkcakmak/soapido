import XCTest
@testable import CleanerKit

final class LocationMeasurerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("LocationMeasurerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func makeFile(_ relativePath: String, bytes: Int) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 4, count: bytes).write(to: url)
        return url
    }

    private func location(
        id: String,
        url: URL?,
        sizing: LocationSizing = .measured,
        showsWhenMissing: Bool = false
    ) -> CleanupLocation {
        CleanupLocation(
            id: id,
            groupID: "test.group",
            title: id,
            url: url,
            sizing: sizing,
            evidence: .certain,
            risk: .off,
            method: .trash,
            reversibility: .trash,
            warning: "warning",
            showsWhenMissing: showsWhenMissing
        )
    }

    func testAMeasuredRowCarriesTheVolumeItsBytesSitOn() throws {
        try makeFile("tree/blob.bin", bytes: 1_000)
        var measurer = LocationMeasurer()

        let item = try XCTUnwrap(measurer.item(for: location(id: "a", url: root)))

        XCTAssertEqual(item.volumeURL?.path, "/")
    }

    func testARowWithNoPathHasNoVolume() throws {
        var measurer = LocationMeasurer()

        let item = try XCTUnwrap(
            measurer.item(for: location(id: "note", url: nil, sizing: .notSized, showsWhenMissing: true))
        )

        XCTAssertNil(item.volumeURL)
    }

    func testSharedDataIsCreditedToWhicheverLocationReachedItFirst() throws {
        let original = try makeFile("first/blob.bin", bytes: 300_000)
        let second = root.appendingPathComponent("second/blob.bin")
        try FileManager.default.createDirectory(
            at: second.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.linkItem(at: original, to: second)

        var measurer = LocationMeasurer()
        let first = try XCTUnwrap(
            measurer.item(for: location(id: "first", url: root.appendingPathComponent("first")))
        )
        let later = try XCTUnwrap(
            measurer.item(for: location(id: "second", url: root.appendingPathComponent("second")))
        )

        XCTAssertGreaterThanOrEqual(try XCTUnwrap(first.reclaimableBytes), 300_000)
        XCTAssertEqual(later.reclaimableBytes, 0)
    }

    func testAMissingPathProducesNothingUnlessItExplainsItself() {
        var measurer = LocationMeasurer()
        let missing = root.appendingPathComponent("absent")

        let removable = measurer.item(for: location(id: "removable", url: missing))
        let explanatory = measurer.item(
            for: location(id: "note", url: missing, sizing: .notSized, showsWhenMissing: true)
        )

        XCTAssertNil(removable)
        XCTAssertNotNil(explanatory)
        XCTAssertNil(explanatory?.reclaimableBytes)
    }

    func testAnUnreadableSubtreeMarksTheItemPartialAndIsRecordedOnce() throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        try makeFile("tree/readable.bin", bytes: 4_096)
        let closed = root.appendingPathComponent("tree/closed")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        try Data(repeating: 2, count: 2_048).write(to: closed.appendingPathComponent("hidden.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path)
        }

        var measurer = LocationMeasurer()
        let item = try XCTUnwrap(
            measurer.item(for: location(id: "tree", url: root.appendingPathComponent("tree")))
        )

        XCTAssertTrue(item.isPartialMeasurement)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(item.reclaimableBytes), 4_096)
        XCTAssertEqual(measurer.unreadablePaths.count, 1)
        XCTAssertEqual(measurer.unreadablePaths.first?.url.lastPathComponent, "closed")
        XCTAssertEqual(measurer.unreadablePaths.first?.root?.lastPathComponent, "tree")
        XCTAssertEqual(measurer.unreadableFileCount, 1)
    }

    func testAFullyReadableTreeIsNotMarkedPartial() throws {
        try makeFile("clean/a.bin", bytes: 1_024)

        var measurer = LocationMeasurer()
        let item = measurer.item(for: location(id: "clean", url: root.appendingPathComponent("clean")))

        XCTAssertEqual(item?.isPartialMeasurement, false)
        XCTAssertTrue(measurer.unreadablePaths.isEmpty)
    }

    func testAReportedFigureIsCarriedThroughUntouched() throws {
        try makeFile("reported/a.bin", bytes: 64)

        var measurer = LocationMeasurer()
        let item = try XCTUnwrap(
            measurer.item(
                for: location(
                    id: "reported",
                    url: root.appendingPathComponent("reported"),
                    sizing: .reported(logicalBytes: 900, reclaimableBytes: nil)
                )
            )
        )

        XCTAssertEqual(item.logicalBytes, 900)
        XCTAssertNil(item.reclaimableBytes)
    }

    func testBytesHeldByALinkOutsideTheScanLeaveTheRowEstimate() throws {
        let inside = try makeFile("tree/shared.bin", bytes: 300_000)
        try FileManager.default.linkItem(at: inside, to: root.appendingPathComponent("outside.bin"))

        var measurer = LocationMeasurer()
        let measured = try XCTUnwrap(
            measurer.item(for: location(id: "tree", url: root.appendingPathComponent("tree")))
        )
        let corrected = try XCTUnwrap(measurer.correctingSharedBytes(in: [measured]).first)

        XCTAssertGreaterThanOrEqual(try XCTUnwrap(measured.reclaimableBytes), 300_000)
        XCTAssertEqual(corrected.reclaimableBytes, 0)
        XCTAssertNotNil(measurer.externalLinkNote(id: "note", groupID: "test.group"))
    }

    func testTheCorrectionComesOffTheRowThatCountedTheBytes() throws {
        let shared = try makeFile("shared/blob.bin", bytes: 300_000)
        try FileManager.default.linkItem(at: shared, to: root.appendingPathComponent("outside.bin"))
        try makeFile("own/blob.bin", bytes: 200_000)

        var measurer = LocationMeasurer()
        let sharedItem = try XCTUnwrap(
            measurer.item(for: location(id: "shared", url: root.appendingPathComponent("shared")))
        )
        let ownItem = try XCTUnwrap(
            measurer.item(for: location(id: "own", url: root.appendingPathComponent("own")))
        )
        let corrected = measurer.correctingSharedBytes(in: [sharedItem, ownItem])

        XCTAssertEqual(corrected.first?.reclaimableBytes, 0)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(corrected.last?.reclaimableBytes), 200_000)
    }

    func testBytesHeldByASecondRowOfTheSameScanLeaveBothRowEstimates() throws {
        let original = try makeFile("first/blob.bin", bytes: 300_000)
        let second = root.appendingPathComponent("second/blob.bin")
        try FileManager.default.createDirectory(
            at: second.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.linkItem(at: original, to: second)

        var measurer = LocationMeasurer()
        let first = try XCTUnwrap(
            measurer.item(for: location(id: "first", url: root.appendingPathComponent("first")))
        )
        let later = try XCTUnwrap(
            measurer.item(for: location(id: "second", url: root.appendingPathComponent("second")))
        )
        let corrected = measurer.correctingSharedBytes(in: [first, later])

        XCTAssertGreaterThanOrEqual(try XCTUnwrap(first.reclaimableBytes), 300_000)
        XCTAssertEqual(corrected.first?.reclaimableBytes, 0)
        XCTAssertEqual(corrected.last?.reclaimableBytes, 0)
        XCTAssertNil(measurer.externalLinkNote(id: "note", groupID: "test.group"))
        XCTAssertNotNil(measurer.sharedBetweenRowsNote(id: "rows", groupID: "test.group"))
    }

    func testARowKeepsWhateverItHoldsAloneWhenOnlyPartOfItIsShared() throws {
        let original = try makeFile("first/blob.bin", bytes: 300_000)
        try makeFile("first/own.bin", bytes: 200_000)
        let second = root.appendingPathComponent("second/blob.bin")
        try FileManager.default.createDirectory(
            at: second.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.linkItem(at: original, to: second)

        var measurer = LocationMeasurer()
        let first = try XCTUnwrap(
            measurer.item(for: location(id: "first", url: root.appendingPathComponent("first")))
        )
        let later = try XCTUnwrap(
            measurer.item(for: location(id: "second", url: root.appendingPathComponent("second")))
        )
        let corrected = measurer.correctingSharedBytes(in: [first, later])

        let firstFigure = try XCTUnwrap(corrected.first?.reclaimableBytes)
        XCTAssertGreaterThanOrEqual(firstFigure, 200_000)
        XCTAssertLessThan(firstFigure, 300_000)
    }

    func testTheRowSharingNoteClaimsNothingItDoesNotDo() throws {
        let original = try makeFile("first/blob.bin", bytes: 300_000)
        let second = root.appendingPathComponent("second/blob.bin")
        try FileManager.default.createDirectory(
            at: second.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.linkItem(at: original, to: second)

        var measurer = LocationMeasurer()
        _ = measurer.item(for: location(id: "first", url: root.appendingPathComponent("first")))
        _ = measurer.item(for: location(id: "second", url: root.appendingPathComponent("second")))
        let note = try XCTUnwrap(measurer.sharedBetweenRowsNote(id: "rows", groupID: "test.group"))

        XCTAssertNil(note.reclaimableBytes)
        XCTAssertEqual(note.risk, .info)
        XCTAssertNotNil(note.displayedWarning)
    }

    func testNoRowSharingNoteWhenBothCopiesSitInTheSameRow() throws {
        let original = try makeFile("only/blob.bin", bytes: 300_000)
        try FileManager.default.linkItem(
            at: original,
            to: root.appendingPathComponent("only/copy.bin")
        )

        var measurer = LocationMeasurer()
        _ = measurer.item(for: location(id: "only", url: root.appendingPathComponent("only")))

        XCTAssertNil(measurer.sharedBetweenRowsNote(id: "rows", groupID: "test.group"))
    }

    func testJoinedWalksSpeakAsOneScan() throws {
        func walk(_ name: String) throws -> LocationMeasurer {
            let file = try makeFile("\(name)/blob.bin", bytes: 300_000)
            try FileManager.default.linkItem(at: file, to: root.appendingPathComponent("\(name)-outside.bin"))
            var measurer = LocationMeasurer()
            _ = measurer.item(for: location(id: name, url: root.appendingPathComponent(name)))
            measurer.recordUnreadable(root: root.appendingPathComponent("\(name)-gated"), errnoValue: EPERM)
            return measurer
        }

        var scan = try walk("first")
        scan.join(try walk("second"))

        let note = try XCTUnwrap(scan.externalLinkNote(id: "note", groupID: "test.group"))
        XCTAssertEqual(note.title, L("measurement.external_links.title", 2))
        XCTAssertEqual(scan.unreadableFileCount, 2)
        XCTAssertEqual(scan.unreadablePaths.map(\.url.lastPathComponent), ["first-gated", "second-gated"])
    }

    func testARootThatWasNeverWalkedIsStillReported() {
        var measurer = LocationMeasurer()
        measurer.recordUnreadable(root: root.appendingPathComponent("gated"), errnoValue: EPERM)

        XCTAssertEqual(measurer.unreadablePaths.map(\.errnoValue), [EPERM])
        XCTAssertEqual(measurer.unreadableFileCount, 1)
    }
}
