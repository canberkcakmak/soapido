import XCTest
@testable import CleanerKit

final class RunningProgramsTests: XCTestCase {
    func testNothingIsRunningUnderAFreshDirectory() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("RunningProgramsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(RunningPrograms.status(under: directory), .notRunning)
        XCTAssertFalse(RunningPrograms.isRunning(under: directory))
    }

    func testTheDirectoryOfThisProcessCountsAsRunning() {
        let executable = URL(fileURLWithPath: ProcessList.resolvePath(for: getpid()))
        XCTAssertFalse(executable.path.isEmpty)

        XCTAssertTrue(RunningPrograms.isRunning(under: executable.deletingLastPathComponent()))
        if case .running(let name) = RunningPrograms.status(under: executable.deletingLastPathComponent()) {
            XCTAssertFalse(name.isEmpty)
        } else {
            XCTFail("expected a running program")
        }
    }

    func testTheProcessesUnderADirectoryIncludeThisOneWithItsIdentity() throws {
        let executable = URL(fileURLWithPath: ProcessList.resolvePath(for: getpid()))
        let processes = try XCTUnwrap(RunningPrograms.processes(under: executable.deletingLastPathComponent()))

        let own = try XCTUnwrap(processes.first { $0.pid == getpid() })
        XCTAssertGreaterThan(own.startTime, 0)
        XCTAssertTrue(own.canSignal)
    }

    func testNoProcessesUnderAFreshDirectory() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("RunningProgramsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(RunningPrograms.processes(under: directory)?.count, 0)
    }

    func testTheAnswerDoesNotDependOnTheSpellingOfThePath() {
        let executable = URL(fileURLWithPath: ProcessList.resolvePath(for: getpid()))
        let directory = executable.deletingLastPathComponent()
        let spelled = directory.appendingPathComponent("./").standardizedFileURL

        XCTAssertEqual(
            RunningPrograms.isRunning(under: directory),
            RunningPrograms.isRunning(under: spelled)
        )
    }
}
