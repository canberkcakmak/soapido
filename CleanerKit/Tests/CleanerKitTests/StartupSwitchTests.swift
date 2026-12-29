import XCTest
@testable import CleanerKit

private final class RecordingRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var invocations: [(executable: URL, arguments: [String])] = []
    private let output: CommandOutput

    init(output: CommandOutput = CommandOutput(standardOutput: Data(), standardError: "", exitCode: 0)) {
        self.output = output
    }

    var calls: [(executable: URL, arguments: [String])] {
        lock.lock()
        defer { lock.unlock() }
        return invocations
    }

    func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        lock.lock()
        invocations.append((executable, arguments))
        lock.unlock()
        return output
    }
}

final class StartupSwitchTests: XCTestCase {
    private static func list(_ table: [String: Bool]) -> LaunchdDisabledList {
        LaunchdDisabledList(entries: [.gui: table, .system: [:]])
    }

    func testSwitchingOffRunsLaunchctlAgainstTheLoginSession() throws {
        let runner = RecordingRunner()
        let control = LaunchdStartupSwitch(
            runner: runner,
            userID: 501,
            readList: { Self.list(["com.example.agent": true]) }
        )

        let state = try control.setOn(false, label: "com.example.agent", domain: .gui)

        XCTAssertEqual(state, .disabled)
        XCTAssertEqual(runner.calls.count, 1)
        XCTAssertEqual(runner.calls[0].executable, LaunchdStartupSwitch.executable)
        XCTAssertEqual(runner.calls[0].arguments, ["disable", "gui/501/com.example.agent"])
    }

    func testSwitchingOnRunsTheOppositeSubcommand() throws {
        let runner = RecordingRunner()
        let control = LaunchdStartupSwitch(
            runner: runner,
            userID: 501,
            readList: { Self.list(["com.example.agent": false]) }
        )

        let state = try control.setOn(true, label: "com.example.agent", domain: .gui)

        XCTAssertEqual(state, .enabled)
        XCTAssertEqual(runner.calls[0].arguments, ["enable", "gui/501/com.example.agent"])
    }

    func testACommandThatSucceedsAndChangesNothingIsAFailure() {
        let runner = RecordingRunner()
        let control = LaunchdStartupSwitch(
            runner: runner,
            userID: 501,
            readList: { Self.list([:]) },
            settleAttempts: 1
        )

        XCTAssertThrowsError(try control.setOn(false, label: "com.ghost", domain: .gui)) { error in
            XCTAssertEqual(
                error as? StartupSwitchError,
                .notApplied(expected: .disabled, actual: .unrecorded)
            )
        }
        XCTAssertEqual(runner.calls.count, 1)
    }

    func testTheSystemDomainIsRefusedWithoutRunningAnything() {
        let runner = RecordingRunner()
        let control = LaunchdStartupSwitch(runner: runner, userID: 501, readList: { Self.list([:]) })

        XCTAssertThrowsError(try control.setOn(false, label: "com.example", domain: .system)) { error in
            XCTAssertEqual(error as? StartupSwitchError, .administratorRequired)
        }
        XCTAssertEqual(runner.calls.count, 0)
    }

    func testANonZeroExitIsReportedAsACommandFailure() {
        let runner = RecordingRunner(
            output: CommandOutput(
                standardOutput: Data(),
                standardError: "Operation not permitted",
                exitCode: 1
            )
        )
        let control = LaunchdStartupSwitch(
            runner: runner,
            userID: 501,
            readList: { Self.list(["com.example": true]) }
        )

        XCTAssertThrowsError(try control.setOn(false, label: "com.example", domain: .gui)) { error in
            guard case .commandFailed = error as? StartupSwitchError else {
                return XCTFail("expected a command failure, got \(error)")
            }
        }
    }

    func testTheReadBackIsRetriedWhileLaunchdIsStillWriting() throws {
        let reads = Counter()
        let control = LaunchdStartupSwitch(
            runner: RecordingRunner(),
            userID: 501,
            readList: { Self.list(reads.next() < 2 ? [:] : ["com.example.agent": false]) },
            settleAttempts: 5,
            settleInterval: 0
        )

        let state = try control.setOn(true, label: "com.example.agent", domain: .gui)

        XCTAssertEqual(state, .enabled)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count - 1
    }
}
