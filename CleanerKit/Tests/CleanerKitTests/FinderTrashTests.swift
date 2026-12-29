import XCTest
@testable import CleanerKit

private final class ScriptedOsascript: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []
    private let output: CommandOutput

    init(standardOutput: String = "", standardError: String = "", exitCode: Int32 = 0) {
        output = CommandOutput(
            standardOutput: Data(standardOutput.utf8),
            standardError: standardError,
            exitCode: exitCode
        )
    }

    var argumentLists: [[String]] { lock.withLock { recorded } }

    func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        XCTAssertEqual(executable.path, "/usr/bin/osascript")
        lock.withLock { recorded.append(arguments) }
        return output
    }
}

final class FinderTrashTests: XCTestCase {
    func testThePathTravelsAsAnArgumentAndNeverInsideTheScript() throws {
        let osascript = ScriptedOsascript(standardOutput: "/Users/x/.Trash/a.app\n")
        let hostile = URL(fileURLWithPath: "/Applications/A\" & do shell script \"touch x.app")

        _ = try FinderTrash(commands: osascript).move(hostile)

        let arguments = try XCTUnwrap(osascript.argumentLists.first)
        XCTAssertEqual(arguments.last, hostile.path)
        let script = arguments.dropLast()
        XCTAssertFalse(script.contains { $0.contains("do shell script") })
        XCTAssertEqual(script.filter { $0 == "-e" }.count, FinderTrash.scriptLines.count)
    }

    func testWhereFinderPutItIsTheWayBack() throws {
        let osascript = ScriptedOsascript(standardOutput: "/Users/x/.Trash/zoom.us.app/\n")

        let landed = try FinderTrash(commands: osascript)
            .move(URL(fileURLWithPath: "/Applications/zoom.us.app"))

        XCTAssertEqual(landed?.path, "/Users/x/.Trash/zoom.us.app")
    }

    func testNoAnswerFromFinderIsAnUnknownLocationNotAFailure() throws {
        let landed = try FinderTrash(commands: ScriptedOsascript())
            .move(URL(fileURLWithPath: "/Applications/A.app"))

        XCTAssertNil(landed)
    }

    func testARefusedAppleEventSaysWhereTheSwitchIs() {
        let osascript = ScriptedOsascript(
            standardError: "12:40: execution error: Not authorized to send Apple events to Finder. (-1743)\n",
            exitCode: 1
        )

        XCTAssertThrowsError(try FinderTrash(commands: osascript).move(URL(fileURLWithPath: "/Applications/A.app"))) {
            XCTAssertEqual($0 as? FinderTrashError, .notAllowed)
        }
    }

    func testACancelledPasswordPromptIsNotReportedAsABreakage() {
        XCTAssertEqual(
            FinderTrash.error(from: "88:120: execution error: Finder got an error: User canceled. (-128)"),
            .cancelled
        )
    }

    func testAnyOtherRefusalCarriesFindersOwnWords() {
        let line = "60:90: execution error: Finder got an error: The operation can’t be completed. (-5000)"

        XCTAssertEqual(FinderTrash.error(from: line), .failed(detail: line))
        XCTAssertNil(FinderTrash.code(in: "no number here"))
    }

    // MARK: - Through the plan and the run

    func testAnApplicationBundleGoesThroughFinderEvenWhenRemovalIsPermanent() throws {
        let item = CleanupItem(
            id: "bundle",
            groupID: UninstallGroup.application,
            title: "A",
            path: URL(fileURLWithPath: "/Applications/A.app"),
            dimension: .disk,
            logicalBytes: 1000,
            reclaimableBytes: 1000,
            evidence: .certain,
            risk: .on,
            method: .finderTrash,
            reversibility: .trash,
            warning: nil,
            preconditions: []
        )

        let plan = RemovalPlanner.plan(
            items: [item],
            selectedIDs: ["bundle"],
            volumeURL: URL(fileURLWithPath: "/"),
            using: .permanent
        )

        let entry = try XCTUnwrap(plan.entries.first)
        XCTAssertEqual(entry.action, .trash)
        XCTAssertTrue(entry.movesThroughFinder)
        XCTAssertEqual(entry.reversibility, .trash)
    }

    func testTheRunAsksFinderAndRecordsWhereTheBundleLanded() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderTrashTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundle = directory.appendingPathComponent("A.app")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4096).write(to: bundle.appendingPathComponent("payload"))
        let osascript = ScriptedOsascript(standardOutput: "/Users/x/.Trash/A.app\n")
        let log = RemovalLog(directory: directory.appendingPathComponent("log"))

        let result = RemovalRunner(log: log, finder: FinderTrash(commands: osascript)).run(
            plan: RemovalPlan(
                entries: [PlannedRemoval(
                    itemID: "bundle",
                    groupID: nil,
                    title: "A",
                    paths: [bundle],
                    action: .trash,
                    movesThroughFinder: true,
                    estimatedBytes: 4096,
                    isPartialMeasurement: false,
                    evidence: .certain,
                    risk: .on,
                    reversibility: .trash,
                    warning: nil,
                    preconditions: []
                )],
                volumeURL: directory,
                createdAt: Date()
            )
        )

        XCTAssertEqual(osascript.argumentLists.last?.last, bundle.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundle.path))
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.trashURLs.map(\.path), ["/Users/x/.Trash/A.app"])
        XCTAssertGreaterThan(result.recordedBytes, 0)
    }
}
