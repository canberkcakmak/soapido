import XCTest
@testable import CleanerKit

private final class StubRunner: CommandRunning, @unchecked Sendable {
    private let result: Result<CommandOutput, CommandError>
    private(set) var callCount = 0

    init(_ result: Result<CommandOutput, CommandError>) { self.result = result }

    static func standardOutput(_ text: String) -> StubRunner {
        StubRunner(.success(CommandOutput(
            standardOutput: Data(text.utf8),
            standardError: "",
            exitCode: 0
        )))
    }

    func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        callCount += 1
        return try result.get()
    }
}

final class ScheduledJobInventoryTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cron-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testAUserCrontabBecomesOneJobPerLine() {
        let inventory = ScheduledJobInventory(
            runner: StubRunner.standardOutput("""
            17 4 * * * /usr/local/bin/backup
            0 * * * * /opt/homebrew/bin/sync --quiet
            """),
            systemRoot: root
        )

        let result = inventory.scan()

        XCTAssertEqual(result.failures.count, 0)
        XCTAssertEqual(result.jobs.map(\.line), [
            "17 4 * * * /usr/local/bin/backup",
            "0 * * * * /opt/homebrew/bin/sync --quiet",
        ])
        XCTAssertEqual(result.jobs.map(\.source), [.userCrontab, .userCrontab])
    }

    func testNoCrontabIsAnEmptyResultRatherThanAFailure() {
        let inventory = ScheduledJobInventory(
            runner: StubRunner(.success(CommandOutput(
                standardOutput: Data(),
                standardError: "crontab: no crontab for someone\n",
                exitCode: 1
            ))),
            systemRoot: root
        )

        let result = inventory.scan()

        XCTAssertEqual(result.jobs.count, 0)
        XCTAssertEqual(result.failures.count, 0)
    }

    func testAnyOtherNonZeroExitIsAFailure() {
        let inventory = ScheduledJobInventory(
            runner: StubRunner(.success(CommandOutput(
                standardOutput: Data(),
                standardError: "crontab: you are not allowed to use this program\n",
                exitCode: 1
            ))),
            systemRoot: root
        )

        let result = inventory.scan()

        XCTAssertEqual(result.jobs.count, 0)
        XCTAssertEqual(result.failures.map(\.source), [.userCrontab])
    }

    func testCommentsAndEnvironmentAssignmentsAreNotJobs() {
        let lines = ScheduledJobInventory.jobLines(in: """
        # a comment
        SHELL=/bin/sh
        PATH=/usr/bin:/bin

        30 2 * * * /usr/bin/true
        """)

        XCTAssertEqual(lines, ["30 2 * * * /usr/bin/true"])
    }

    func testACommandContainingAnEqualsSignIsStillAJob() {
        let lines = ScheduledJobInventory.jobLines(in: "0 3 * * * /usr/bin/tool --mode=fast")

        XCTAssertEqual(lines, ["0 3 * * * /usr/bin/tool --mode=fast"])
    }

    func testTheAtQueueIsReadAsADirectory() throws {
        let queue = root.appendingPathComponent("var/at/jobs")
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        try Data().write(to: queue.appendingPathComponent("a0000101a2b3c4"))

        let inventory = ScheduledJobInventory(
            runner: StubRunner.standardOutput(""),
            systemRoot: root
        )

        let result = inventory.scan()

        XCTAssertEqual(result.jobs.map(\.source), [.atQueue])
        XCTAssertEqual(result.jobs.map(\.line), ["a0000101a2b3c4"])
    }

    func testTheSystemCrontabIsReadFromDisk() throws {
        let etc = root.appendingPathComponent("etc")
        try FileManager.default.createDirectory(at: etc, withIntermediateDirectories: true)
        try "0 5 * * * root /usr/sbin/daily\n"
            .write(to: etc.appendingPathComponent("crontab"), atomically: true, encoding: .utf8)

        let inventory = ScheduledJobInventory(
            runner: StubRunner.standardOutput(""),
            systemRoot: root
        )

        let result = inventory.scan()

        XCTAssertEqual(result.jobs.map(\.source), [.systemCrontab])
        XCTAssertEqual(result.jobs.map(\.line), ["0 5 * * * root /usr/sbin/daily"])
    }
}
