import XCTest
@testable import CleanerKit

final class DiskMapCleanerTests: XCTestCase {
    private var directory: URL!
    private var survey: DiskMapSurvey!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DiskMapCleaner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        survey = DiskMapSurvey()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func root(named name: String = "root") throws -> DiskMapRoot {
        let url = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return DiskMapRoot(url: url, name: name, kind: .chosen)
    }

    private func cleaner(roots: [DiskMapRoot]) -> DiskMapCleaner {
        DiskMapCleaner(
            homeDirectory: directory,
            entersProtectedFolders: false,
            survey: survey,
            roots: roots
        )
    }

    private func tree(of root: DiskMapRoot, bytes: Int64, isComplete: Bool) -> DiskMapTree {
        DiskMapTree(
            root: DiskMapNode(
                url: root.url,
                name: root.name,
                allocatedBytes: bytes,
                kind: .directory
            ),
            rootURL: root.url,
            isComplete: isComplete,
            filesCounted: 3
        )
    }

    func testTheModuleIsADiskModuleWithOneHeadingOfItsOwn() async throws {
        let cleaner = cleaner(roots: [try root()])

        XCTAssertEqual(cleaner.id, "disk-map")
        XCTAssertEqual(cleaner.dimension, .disk)
        XCTAssertEqual(cleaner.plannedGroupIDs, [DiskMapGroup.roots])
        let availability = await cleaner.probe()
        XCTAssertEqual(availability, .available)
    }

    func testEveryRowIsAnExplanationAndCarriesNoFigure() async throws {
        survey.finish(tree(of: try root(), bytes: 12_000_000, isComplete: true))
        let result = await cleaner(roots: [try root()]).scan()

        XCTAssertFalse(result.items.isEmpty)
        for item in result.items {
            XCTAssertEqual(item.risk, .info, item.id)
            XCTAssertFalse(item.risk.isSelectable, item.id)
            XCTAssertNotNil(item.method.notRemovableReason, item.id)
            XCTAssertNil(item.reclaimableBytes, item.id)
            XCTAssertEqual(item.logicalBytes, 0, item.id)
            XCTAssertNil(item.displayedEstimateBytes, item.id)
        }
    }

    func testARootNobodyHasMappedStatesNoSize() async throws {
        let root = try root()
        let result = await cleaner(roots: [root]).scan()
        let row = try XCTUnwrap(result.items.first { $0.path == root.url })

        XCTAssertEqual(row.groupID, DiskMapGroup.roots)
        XCTAssertFalse(row.isPartialMeasurement)
        XCTAssertFalse(row.title.contains("B"), "an unmeasured root shows no size: \(row.title)")
    }

    func testAMeasuredRootCarriesTheFigureTheWalkTook() async throws {
        let root = try root()
        survey.finish(tree(of: root, bytes: 12_000_000, isComplete: true))

        let result = await cleaner(roots: [root]).scan()
        let row = try XCTUnwrap(result.items.first { $0.path == root.url })
        let measured = ByteCountFormatter.string(fromByteCount: 12_000_000, countStyle: .file)

        XCTAssertTrue(row.title.contains(measured), row.title)
        XCTAssertFalse(row.isPartialMeasurement)
    }

    func testAStoppedMapIsReportedAsALowerBound() async throws {
        let root = try root()
        survey.finish(tree(of: root, bytes: 9_000_000, isComplete: false))

        let result = await cleaner(roots: [root]).scan()
        let row = try XCTUnwrap(result.items.first { $0.path == root.url })

        XCTAssertTrue(row.isPartialMeasurement)
    }

    func testARootThatWouldNotOpenIsHandedToTheAccessScreen() async throws {
        try XCTSkipIf(getuid() == 0, "root can read every directory")
        let root = try root(named: "closed")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0],
            ofItemAtPath: root.url.path
        )
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: root.url.path
            )
        }

        let result = await cleaner(roots: [root]).scan()

        XCTAssertEqual(result.unreadablePaths.map(\.url), [root.url])
        XCTAssertEqual(result.unreadablePaths.first?.errnoValue, EACCES)
        XCTAssertEqual(result.unreadableFileCount, 1)
    }

    func testAGatedRootIsNeitherOpenedNorReportedAsADenial() async throws {
        let documents = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents")
        let root = DiskMapRoot(url: documents, name: "Documents", kind: .personalFolder)
        XCTAssertTrue(root.isGated)

        let result = await cleaner(roots: [root]).scan()
        let row = try XCTUnwrap(result.items.first { $0.path == documents })

        XCTAssertTrue(result.unreadablePaths.isEmpty)
        XCTAssertNotNil(row.warning)
        XCTAssertNil(row.reclaimableBytes)
    }

    func testTheScanNamesEachRootItIsWorkingOn() async throws {
        let first = try root(named: "first")
        let second = try root(named: "second")
        let subjects = Subjects()

        _ = await cleaner(roots: [first, second]).scan(reporting: { subjects.add($0.subject) })

        XCTAssertEqual(subjects.all, [first.url.path, second.url.path])
    }
}

private final class Subjects: @unchecked Sendable {
    private let lock = NSLock()
    private var subjects: [String] = []

    func add(_ subject: String) {
        lock.lock()
        defer { lock.unlock() }
        subjects.append(subject)
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return subjects
    }
}

final class DiskMapSurveyTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/tmp/soapido-map-survey")

    private func tree(_ url: URL, bytes: Int64, isComplete: Bool, at date: Date = Date()) -> DiskMapTree {
        DiskMapTree(
            root: DiskMapNode(
                url: url,
                name: url.lastPathComponent,
                allocatedBytes: bytes,
                kind: .directory
            ),
            rootURL: url,
            isComplete: isComplete,
            measuredAt: date
        )
    }

    func testAReadingTakenWhileWalkingIsReplacedByTheFinishedOne() {
        let survey = DiskMapSurvey()
        survey.publish(tree(root, bytes: 1_000, isComplete: false))
        XCTAssertEqual(survey.map(of: root)?.allocatedBytes, 1_000)

        survey.finish(tree(root, bytes: 4_000, isComplete: true))

        XCTAssertEqual(survey.map(of: root)?.allocatedBytes, 4_000)
        XCTAssertTrue(survey.map(of: root)?.isComplete ?? false)
        XCTAssertNil(survey.walkingRoot)
    }

    func testAStoppedWalkKeepsWhatItMeasured() {
        let survey = DiskMapSurvey()
        survey.finish(tree(root, bytes: 2_000, isComplete: false))

        XCTAssertEqual(survey.map(of: root)?.allocatedBytes, 2_000)
        XCTAssertFalse(survey.map(of: root)?.isComplete ?? true)
    }

    func testTheOldestMapIsTheOneThatGoes() {
        let survey = DiskMapSurvey()
        let start = Date(timeIntervalSince1970: 0)
        for index in 0...DiskMapSurvey.keptMaps {
            let url = URL(fileURLWithPath: "/tmp/soapido-map-\(index)")
            survey.finish(
                tree(url, bytes: 1, isComplete: true, at: start.addingTimeInterval(Double(index)))
            )
        }

        XCTAssertNil(survey.map(of: URL(fileURLWithPath: "/tmp/soapido-map-0")))
        XCTAssertNotNil(
            survey.map(of: URL(fileURLWithPath: "/tmp/soapido-map-\(DiskMapSurvey.keptMaps)"))
        )
    }

    func testOnlyOneWalkRunsAtATime() {
        let survey = DiskMapSurvey()

        XCTAssertTrue(survey.claimTheWalk(of: root))
        XCTAssertFalse(survey.claimTheWalk(of: URL(fileURLWithPath: "/tmp/somewhere-else")))
        XCTAssertEqual(survey.walkingRoot, root)

        survey.finish(tree(root, bytes: 1, isComplete: true))

        XCTAssertNil(survey.walkingRoot)
        XCTAssertTrue(survey.claimTheWalk(of: root), "a finished walk releases its claim")
    }
}

final class DiskMapTreeTests: XCTestCase {
    private func node(_ name: String, _ children: [DiskMapNode] = []) -> DiskMapNode {
        DiskMapNode(
            url: URL(fileURLWithPath: "/\(name)"),
            name: name,
            allocatedBytes: 1_000,
            kind: .directory,
            children: children
        )
    }

    private var tree: DiskMapTree {
        DiskMapTree(
            root: node("root", [node("Library", [node("Caches")])]),
            rootURL: URL(fileURLWithPath: "/root"),
            isComplete: true
        )
    }

    func testAFocusThatNoLongerLeadsAnywhereFallsBackToWhatIsStillThere() {
        let resolved = tree.resolving(["Library", "Gone", "Deeper"])

        XCTAssertEqual(resolved.node.name, "Library")
        XCTAssertEqual(resolved.names, ["Library"])
    }

    func testAFocusThatStillLeadsSomewhereIsKeptWhole() {
        let resolved = tree.resolving(["Library", "Caches"])

        XCTAssertEqual(resolved.node.name, "Caches")
        XCTAssertEqual(resolved.names, ["Library", "Caches"])
    }
}
